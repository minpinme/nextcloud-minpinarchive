<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Service;

use OCP\IDBConnection;

/**
 * Lets one change at a time run for a user, across processes and servers, in one
 * database transaction. ILockingProvider will not do: it can be configured to do nothing.
 *
 * The lock is one of a fixed set of rows, chosen by a hash of the user ID. So nothing
 * about a user stays behind, and at worst two users wait for each other.
 */
class UserLock {
	public const TABLE = 'minpinarchive_locks';
	private const ROWS = 64;

	public function __construct(
		private IDBConnection $db,
	) {
	}

	/**
	 * What $action reads is current, unless the process read and cached it before.
	 *
	 * @template T
	 * @param \Closure(): T $action
	 * @return T
	 */
	public function run(string $uid, \Closure $action): mixed {
		$this->db->beginTransaction();
		try {
			$id = crc32(strtolower($uid)) % self::ROWS;
			if (!$this->lockRow($id)) {
				// Not in the migration: Nextcloud skips its data steps on a first installation.
				// If another process is adding the row, this waits for it.
				$this->db->insertIgnoreConflict(self::TABLE, ['id' => $id, 'turn' => 0]);
				if (!$this->lockRow($id)) {
					throw new \RuntimeException('could not lock');
				}
			}
			$result = $action();
			$this->db->commit();
			return $result;
		} catch (\Throwable $e) {
			$this->db->rollBack();
			throw $e;
		}
	}

	private function lockRow(int $id): bool {
		$qb = $this->db->getQueryBuilder();
		// An UPDATE, because SELECT ... FOR UPDATE does not lock on every database.
		return $qb->update(self::TABLE)
			->set('turn', $qb->createFunction('1 - ' . $qb->getColumnName('turn')))
			->where($qb->expr()->eq('id', $qb->createNamedParameter($id)))
			->executeStatement() === 1;
	}
}
