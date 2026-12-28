<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Service;

use OCP\IDBConnection;
use OCP\Security\ICrypto;

/**
 * Holds the real IMAP password, encrypted with the server's own secret.
 * Mail's table only ever holds PLACEHOLDER.
 *
 * @psalm-type VaultRow = array{uid: string, account_id: int, email: string, imap_user: string, password_enc: string}
 */
class Vault {
	public const PLACEHOLDER = 'managed-by-minpinarchive';
	private const TABLE = 'minpinarchive_vault';

	public function __construct(
		private IDBConnection $db,
		private ICrypto $crypto,
	) {
	}

	/** @return VaultRow|null */
	public function byUid(string $uid): ?array {
		return $this->one('uid', $uid);
	}

	/** @return VaultRow|null */
	public function byAccountId(int $id): ?array {
		return $this->one('account_id', $id);
	}

	/** Fails if the user already has a row, so two simultaneous first calls cannot both succeed. */
	public function insert(string $uid, int $accountId, string $email, string $imapUser, #[\SensitiveParameter] string $password): void {
		$qb = $this->db->getQueryBuilder();
		$qb->insert(self::TABLE)->values([
			'uid' => $qb->createNamedParameter($uid),
			'account_id' => $qb->createNamedParameter($accountId),
			'email' => $qb->createNamedParameter($email),
			'imap_user' => $qb->createNamedParameter($imapUser),
			'password_enc' => $qb->createNamedParameter($this->crypto->encrypt($password)),
		])->executeStatement();
	}

	/** Fails if the user has no row. */
	public function update(string $uid, int $accountId, string $email, string $imapUser, #[\SensitiveParameter] string $password): void {
		$qb = $this->db->getQueryBuilder();
		$changed = $qb->update(self::TABLE)
			->set('account_id', $qb->createNamedParameter($accountId))
			->set('email', $qb->createNamedParameter($email))
			->set('imap_user', $qb->createNamedParameter($imapUser))
			->set('password_enc', $qb->createNamedParameter($this->crypto->encrypt($password)))
			->where($qb->expr()->eq('uid', $qb->createNamedParameter($uid)))
			->executeStatement();
		if ($changed !== 1) {
			throw new \RuntimeException('no such row');
		}
	}

	/** @return bool whether the user has a row */
	public function setPassword(string $uid, #[\SensitiveParameter] string $password): bool {
		$qb = $this->db->getQueryBuilder();
		return $qb->update(self::TABLE)
			->set('password_enc', $qb->createNamedParameter($this->crypto->encrypt($password)))
			->where($qb->expr()->eq('uid', $qb->createNamedParameter($uid)))
			->executeStatement() > 0;
	}

	public function delete(string $uid): void {
		$qb = $this->db->getQueryBuilder();
		$qb->delete(self::TABLE)->where($qb->expr()->eq('uid', $qb->createNamedParameter($uid)))->executeStatement();
	}

	/** @return list<array{uid: string, accountId: int, email: string}> every managed account */
	public function all(): array {
		$qb = $this->db->getQueryBuilder();
		$result = $qb->select('uid', 'account_id', 'email')->from(self::TABLE)->orderBy('uid')->executeQuery();
		$rows = $result->fetchAll();
		$result->closeCursor();
		return array_map(static fn (array $row): array => ['uid' => $row['uid'], 'accountId' => (int)$row['account_id'], 'email' => $row['email']], $rows);
	}

	/** @return VaultRow|null */
	private function one(string $column, string|int $value): ?array {
		$qb = $this->db->getQueryBuilder();
		$qb->select('*')->from(self::TABLE)->where($qb->expr()->eq($column, $qb->createNamedParameter($value)));
		$result = $qb->executeQuery();
		$row = $result->fetch();
		$result->closeCursor();
		if ($row === false) {
			return null;
		}
		$row['account_id'] = (int)$row['account_id'];
		return $row;
	}
}
