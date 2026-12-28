<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Service;

use OCP\DB\QueryBuilder\IQueryBuilder;
use OCP\Files\AppData\IAppDataFactory;
use OCP\Files\NotFoundException;
use OCP\IDBConnection;

/**
 * Removes what Mail 6.0.0 has stored about one account. Mail itself has no such
 * call: it deletes the account row and leaves the rest to a daily job that works
 * on all accounts at once.
 *
 * Uses no class of Mail, so deleting a user also works while Mail is disabled.
 * Every step removes the dependent rows first, so a call that failed half-way
 * can be repeated and finds the rest.
 */
class MailCache {
	private const BATCH = 1000;

	/**
	 * Table => column with the user ID, for what belongs to a person rather than an account.
	 * tests/checks/45-erase.sh lists every table of Mail and fails when there is a new one.
	 */
	private const USER_TABLES = [
		'mail_coll_addresses' => 'user_id',
		'mail_trusted_senders' => 'user_id',
		'mail_internal_address' => 'user_id',
		'mail_attachments' => 'user_id',
		'mail_tags' => 'user_id',
		'mail_smime_certificates' => 'user_id', // with private keys
		'mail_text_blocks' => 'owner', // the database removes their shares with them
		'mail_delegations' => 'user_id', // access given to this user by others
	];

	public function __construct(
		private IDBConnection $db,
		private IAppDataFactory $appData,
	) {
	}

	public function isInstalled(): bool {
		return $this->db->tableExists('mail_accounts');
	}

	/** @return list<int> the user's accounts, managed or not */
	public function accounts(string $uid): array {
		return $this->ids('mail_accounts', 'user_id', $uid);
	}

	/** The account itself, without Mail's own classes. */
	public function deleteAccount(int $accountId): void {
		$this->delete('mail_aliases', 'account_id', [$accountId]);
		$this->delete('mail_accounts', 'id', [$accountId]);
	}

	/** Works by ID alone: the account row may be gone already. */
	public function purgeAccount(string $uid, int $accountId): void {
		$tags = $this->ids('mail_tags', 'user_id', $uid);
		$others = array_values(array_diff($this->accounts($uid), [$accountId]));
		foreach ($this->ids('mail_mailboxes', 'account_id', $accountId) as $mailbox) {
			while (($messages = $this->messages($mailbox)) !== []) {
				// Tag links name a Message-ID, which other customers may have too; the tags are this user's.
				// The same message in another account of theirs keeps its labels.
				$messageIds = array_values(array_unique(array_filter($messages, 'is_string')));
				$messageIds = array_values(array_diff($messageIds, $this->messageIdsIn($others, $messageIds)));
				foreach (array_chunk($tags, self::BATCH) as $some) {
					$this->deleteTagLinks($some, $messageIds);
				}
				$this->delete('mail_recipients', 'message_id', array_keys($messages));
				$this->delete('mail_messages', 'id', array_keys($messages));
			}
			$this->delete('mail_messages_retention', 'mailbox_id', [$mailbox]);
			$this->delete('mail_messages_snoozed', 'mailbox_id', [$mailbox]);
			$this->delete('mail_messages_snoozed', 'src_mailbox_id', [$mailbox]);
			$this->delete('mail_cc_tasks', 'mailbox_id', [$mailbox]);
			$this->delete('mail_mailboxes', 'id', [$mailbox]);
		}
		$this->delete('mail_actions', 'account_id', [$accountId]); // and, in the database, their steps
		$this->delete('mail_delegations', 'account_id', [$accountId]);
		// The database removes their recipients and attachment rows with them.
		$this->delete('mail_local_messages', 'account_id', [$accountId]);
	}

	/** What Mail keeps for the person: addresses, tags, certificates, text blocks, uploads. Does nothing while they have another Mail account. */
	public function purgeUser(string $uid, int $exceptAccountId): void {
		if (array_diff($this->accounts($uid), [$exceptAccountId]) !== []) {
			return;
		}
		$this->purgeDeletedUser($uid);
	}

	/** The same without looking for other accounts, for a user who no longer exists. */
	public function purgeDeletedUser(string $uid): void {
		$this->delete('mail_message_tags', 'tag_id', $this->ids('mail_tags', 'user_id', $uid));
		try {
			$this->appData->get('mail')->getFolder('mail_' . $uid)->delete();
		} catch (NotFoundException) {
			// Nothing was ever uploaded.
		}
		$qb = $this->db->getQueryBuilder();
		$qb->delete('mail_blocks_shares') // text blocks that others shared with this user
			->where($qb->expr()->eq('type', $qb->createNamedParameter('user')))
			->andWhere($qb->expr()->eq('share_with', $qb->createNamedParameter($uid)))
			->executeStatement();
		foreach (self::USER_TABLES as $table => $column) {
			$qb = $this->db->getQueryBuilder();
			$qb->delete($table)->where($qb->expr()->eq($column, $qb->createNamedParameter($uid)))->executeStatement();
		}
	}

	/** @return list<int> */
	private function ids(string $table, string $column, string|int $value): array {
		$qb = $this->db->getQueryBuilder();
		$qb->select('id')->from($table)->where($qb->expr()->eq($column, $qb->createNamedParameter($value)));
		$result = $qb->executeQuery();
		$ids = array_map('intval', $result->fetchAll(\PDO::FETCH_COLUMN));
		$result->closeCursor();
		return $ids;
	}

	/** @return array<int, string|null> Message-ID by row ID, one batch */
	private function messages(int $mailbox): array {
		$qb = $this->db->getQueryBuilder();
		$qb->select('id', 'message_id')->from('mail_messages')
			->where($qb->expr()->eq('mailbox_id', $qb->createNamedParameter($mailbox, IQueryBuilder::PARAM_INT)))
			->setMaxResults(self::BATCH);
		$result = $qb->executeQuery();
		$messages = [];
		while ($row = $result->fetch()) {
			$messages[(int)$row['id']] = $row['message_id'];
		}
		$result->closeCursor();
		return $messages;
	}

	/**
	 * @param list<int> $accounts
	 * @param list<string> $messageIds
	 * @return list<string> those of $messageIds that a message in one of $accounts has
	 */
	private function messageIdsIn(array $accounts, array $messageIds): array {
		if ($accounts === [] || $messageIds === []) {
			return [];
		}
		$qb = $this->db->getQueryBuilder();
		$result = $qb->selectDistinct('m.message_id')->from('mail_messages', 'm')
			->join('m', 'mail_mailboxes', 'b', $qb->expr()->eq('b.id', 'm.mailbox_id'))
			->where($qb->expr()->in('b.account_id', $qb->createNamedParameter($accounts, IQueryBuilder::PARAM_INT_ARRAY)))
			->andWhere($qb->expr()->in('m.message_id', $qb->createNamedParameter($messageIds, IQueryBuilder::PARAM_STR_ARRAY)))
			->executeQuery();
		$found = $result->fetchAll(\PDO::FETCH_COLUMN);
		$result->closeCursor();
		return $found;
	}

	/** @param list<int> $ids */
	private function delete(string $table, string $column, array $ids): void {
		foreach (array_chunk($ids, self::BATCH) as $some) {
			$qb = $this->db->getQueryBuilder();
			$qb->delete($table)
				->where($qb->expr()->in($column, $qb->createNamedParameter($some, IQueryBuilder::PARAM_INT_ARRAY)))
				->executeStatement();
		}
	}

	/**
	 * @param list<int> $tags
	 * @param list<string> $messageIds
	 */
	private function deleteTagLinks(array $tags, array $messageIds): void {
		if ($messageIds === []) {
			return;
		}
		$qb = $this->db->getQueryBuilder();
		$qb->delete('mail_message_tags')
			->where($qb->expr()->in('tag_id', $qb->createNamedParameter($tags, IQueryBuilder::PARAM_INT_ARRAY)))
			->andWhere($qb->expr()->in('imap_message_id', $qb->createNamedParameter($messageIds, IQueryBuilder::PARAM_STR_ARRAY)))
			->executeStatement();
	}
}
