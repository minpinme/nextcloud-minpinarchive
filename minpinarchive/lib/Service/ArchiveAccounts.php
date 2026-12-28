<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Service;

use OCA\Mail\Db\MailAccount;
use OCA\Mail\Db\TagMapper;
use OCA\Mail\Exception\ClientException;
use OCA\Mail\Service\AccountService;
use OCP\DB\QueryBuilder\IQueryBuilder;
use OCP\IConfig;
use OCP\IDBConnection;
use OCP\IUserManager;
use OCP\Security\ICrypto;

/**
 * Creates, checks and removes the one managed Mail account a user may have.
 *
 * @psalm-import-type VaultRow from Vault
 */
class ArchiveAccounts {
	/** Mail has a setting for each that says which folder it is. */
	private const ROLES = ['drafts', 'sent', 'trash', 'archive', 'junk', 'snooze'];

	public function __construct(
		private AccountService $mail,
		private TagMapper $tags,
		private Vault $vault,
		private MailCache $cache,
		private ICrypto $crypto,
		private IConfig $config,
		private IDBConnection $db,
		private UserLock $lock,
		private IUserManager $users,
		private ServerSettings $server,
	) {
	}

	/** @return array{created: bool, status: array<string, mixed>}|null null when Nextcloud has no such user */
	public function put(string $uid, string $email, string $imapUser, string $name, #[\SensitiveParameter] string $password): ?array {
		$pins = $this->pins($email, $imapUser);
		if ($pins === null) {
			throw new \RuntimeException('minpinarchive.imap_* is not configured');
		}
		return $this->lock->run($uid, function () use ($uid, $email, $imapUser, $name, $password, $pins): ?array {
			// Nextcloud remembers users it has looked up. Nobody may ask before the lock is held,
			// or an account could be made for a user deleted in the meantime.
			$known = $this->users->get($uid)?->getUID();
			if ($known === null) {
				return null;
			}
			if ($known !== $uid) {
				throw new OtherSpelling(); // else "Alice" could give her mailbox to alice
			}
			$row = $this->vault->byUid($uid);
			$account = $row === null ? null : $this->load($uid, $row['account_id']);
			$created = $account === null;
			if ($row !== null && $created) {
				// Mail lost the account. Once our row names the new one, nobody remembers this ID.
				$this->cache->purgeAccount($uid, $row['account_id']);
			}
			$account ??= new MailAccount();
			$account->setUserId($uid);
			$account->setName($name);
			foreach ($pins as $field => $value) {
				$account->{'set' . $field}($value);
			}
			foreach ($this->misusedFolders($account) as $field) {
				$account->{'set' . $field}(null); // Mail finds the right folder at the next synchronization
			}
			$placeholder = $this->crypto->encrypt(Vault::PLACEHOLDER);
			$account->setInboundPassword($placeholder);
			$account->setOutboundPassword($placeholder);
			$account = $this->mail->save($account, $created); // second argument: schedule Mail's sync jobs
			if ($row === null) {
				$this->vault->insert($uid, $account->getId(), $email, $imapUser, $password);
			} else {
				$this->vault->update($uid, $account->getId(), $email, $imapUser, $password);
			}
			$this->tags->createDefaultTags($account); // without these Mail's Important and default tags answer 403
			$status = $this->status($uid, false);
			if ($status === null || !$status['intact']) {
				throw new \RuntimeException('Mail did not keep the account'); // for example, deleted meanwhile
			}
			return ['created' => $created, 'status' => $status];
		});
	}

	/**
	 * Nextcloud looks users up without regard to case, but our table does not. DELETE for "Alice"
	 * must neither answer "nothing to remove" while alice's account stays, nor erase alice, who
	 * may be another person from another sign-in app. PUT checks for itself, under the lock.
	 *
	 * @throws OtherSpelling when only another spelling is known
	 */
	public function exact(string $uid): string {
		if (($this->vault->byUid($uid)['uid'] ?? null) !== $uid) {
			$known = $this->users->get($uid)?->getUID();
			if ($known !== null && $known !== $uid) {
				throw new OtherSpelling();
			}
		}
		return $uid;
	}

	/** @return array<string, mixed>|null the status, or null when the user has no managed account */
	public function setPassword(string $uid, #[\SensitiveParameter] string $password): ?array {
		return $this->lock->run($uid, fn (): ?array => $this->vault->setPassword($uid, $password) ? $this->status($uid, false) : null);
	}

	/** @return array<string, mixed>|null null when the user has no managed account */
	public function status(string $uid, bool $verify): ?array {
		$row = $this->vault->byUid($uid);
		if ($row === null) {
			return null;
		}
		$account = $this->load($uid, $row['account_id']);
		$status = [
			'uid' => $uid,
			'accountId' => $row['account_id'],
			'email' => $row['email'],
			'present' => $account !== null,
			'intact' => $account !== null && $this->isIntact($account, $row),
			'lastSync' => $account?->getLastMailboxSync(),
			'serverProblems' => $this->server->problems(),
		];
		if ($verify) {
			// Mail reports any connection failure as false, not as an exception.
			$status['login'] = $status['intact'] && $this->mail->testAccountConnection($uid, $row['account_id']);
		}
		return $status;
	}

	/**
	 * The accounts whose user Nextcloud cannot find at this moment. That does not mean deleted:
	 * with the sign-in app off or failing, it is everybody.
	 *
	 * @return array{managed: int, unknownToNextcloudNow: list<array{uid: string, accountId: int, email: string}>}
	 */
	public function unknownUsers(): array {
		$all = $this->vault->all();
		return [
			'managed' => count($all),
			'unknownToNextcloudNow' => array_values(array_filter($all, fn (array $account): bool => !$this->users->userExists($account['uid']))),
		];
	}

	/** Also for a user who no longer exists. */
	public function remove(string $uid): bool {
		$row = $this->vault->byUid($uid);
		if ($row !== null) {
			// The bulk of it outside the lock, in small steps that a repeated call need not do again.
			$this->purge($uid, $row['account_id']);
		}
		// Look again: another call may have been busy with this user.
		return $this->lock->run($uid, function () use ($uid): bool {
			$row = $this->vault->byUid($uid);
			if ($row === null) {
				return false;
			}
			try {
				// By ID only: the row in Mail's table may have been given to another user.
				$this->mail->deleteByAccountId($row['account_id']);
			} catch (ClientException) {
				// Already gone in Mail.
			}
			$this->purge($uid, $row['account_id']);
			$this->vault->delete($uid);
			return true;
		});
	}

	private function purge(string $uid, int $accountId): void {
		$this->cache->purgeAccount($uid, $accountId);
		$this->cache->purgeUser($uid, $accountId);
	}

	/**
	 * Whether the account still points at the pinned endpoint and nowhere else, and has
	 * no setting that makes Mail write, delete or send by itself.
	 *
	 * @param VaultRow $row
	 */
	public function isIntact(MailAccount $account, array $row): bool {
		$pins = $this->pins($row['email'], $row['imap_user']);
		if ($pins === null || $account->getUserId() !== $row['uid']) {
			return false;
		}
		foreach ($pins as $field => $value) {
			// Mail stores "no Sieve host" as null or ''.
			if (($account->{'get' . $field}() ?: null) !== ($value ?: null)) {
				return false;
			}
		}
		return $this->misusedFolders($account) === [];
	}

	/**
	 * Folder roles given to a folder that does not have that role: with Trash set to
	 * INBOX, Mail would expunge INBOX. Mail fills these in at the first synchronization,
	 * by the same rule. An ID without a folder is harmless; Mail replaces it.
	 *
	 * @return list<string> field names
	 */
	private function misusedFolders(MailAccount $account): array {
		$ids = [];
		foreach (self::ROLES as $role) {
			$field = ucfirst($role) . 'MailboxId';
			if (($id = $account->{'get' . $field}()) !== null) {
				$ids[$field] = $id;
			}
		}
		if ($ids === []) {
			return [];
		}
		$qb = $this->db->getQueryBuilder();
		$result = $qb->select('id', 'account_id', 'name', 'special_use')->from('mail_mailboxes')
			->where($qb->expr()->in('id', $qb->createNamedParameter(array_values($ids), IQueryBuilder::PARAM_INT_ARRAY)))
			->executeQuery();
		$folders = array_column($result->fetchAll(), null, 'id');
		$result->closeCursor();
		$misused = [];
		foreach ($ids as $field => $id) {
			$role = strtolower(substr($field, 0, -strlen('MailboxId')));
			$folder = $folders[$id] ?? null;
			if ($folder !== null && ((int)$folder['account_id'] !== $account->getId()
				|| (strtolower($folder['name']) !== $role && !in_array($role, json_decode($folder['special_use'] ?? '', true) ?? [], true)))) {
				$misused[] = $field;
			}
		}
		return $misused;
	}

	/**
	 * The only settings a managed account may have. The endpoint comes
	 * from config.php, never from the broker. SMTP goes nowhere and Sieve is off,
	 * because Mail would otherwise offer the IMAP password to a Sieve host.
	 *
	 * @return array<string, mixed>|null null when the endpoint is missing or would not be encrypted
	 */
	private function pins(string $email, string $imapUser): ?array {
		$host = $this->config->getSystemValueString('minpinarchive.imap_host');
		$port = $this->config->getSystemValueInt('minpinarchive.imap_port', 993);
		$ssl = $this->config->getSystemValueString('minpinarchive.imap_ssl', 'ssl');
		if ($host === '' || $port < 1 || $port > 65535 || !in_array($ssl, ['ssl', 'tls'], true)) {
			return null;
		}
		return [
			'Email' => $email,
			'InboundHost' => $host,
			'InboundPort' => $port,
			'InboundSslMode' => $ssl,
			'InboundUser' => $imapUser,
			'OutboundHost' => 'smtp.invalid',
			'OutboundPort' => 25,
			'OutboundSslMode' => 'none',
			'OutboundUser' => 'none',
			'AuthMethod' => 'password',
			'Protocol' => MailAccount::PROTOCOL_IMAP,
			'SieveEnabled' => false,
			'SieveHost' => null,
			'TrashRetentionDays' => null, // else a daily job deletes from the Trash folder
			'OooFollowsSystem' => false,
			'ImipCreate' => false, // else invitations in the mail are added to the calendar
			'ClassificationEnabled' => false, // else Mail sets the Important flag by itself
		];
	}

	private function load(string $uid, int $id): ?MailAccount {
		try {
			return $this->mail->find($uid, $id)->getMailAccount();
		} catch (ClientException) {
			return null;
		}
	}
}
