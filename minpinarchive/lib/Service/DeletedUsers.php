<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Service;

/**
 * Removes what is left of a user whom Nextcloud says it is deleting. Never call this
 * because a user cannot be found: with a sign-in app off or failing, that is everybody.
 *
 * Uses no class of Mail, so it also works while Mail is disabled.
 */
class DeletedUsers {
	public function __construct(
		private Vault $vault,
		private MailCache $cache,
		private UserLock $lock,
	) {
	}

	public function erase(string $uid): void {
		if (!$this->cache->isInstalled()) {
			return; // without Mail's tables there never was an account
		}
		// The bulk of it outside the lock, in small steps that a repeated call need not do again.
		$this->purge($uid, false);
		// Look again: a broker call may have been busy with this user.
		$this->lock->run($uid, function () use ($uid): void {
			$this->purge($uid, true);
			// Last: if something fails before, the row lets the broker finish.
			$this->vault->delete($uid);
		});
	}

	/** Every account they have, also ones this app does not manage, and what Mail keeps for the person. */
	private function purge(string $uid, bool $accountsToo): void {
		$accounts = $this->cache->accounts($uid);
		$row = $this->vault->byUid($uid);
		if ($row !== null) {
			$accounts[] = $row['account_id'];
		}
		foreach (array_unique($accounts) as $id) {
			$this->cache->purgeAccount($uid, $id);
			if ($accountsToo) { // only under the lock, or a PUT at work would lose its account
				$this->cache->deleteAccount($id);
			}
		}
		$this->cache->purgeDeletedUser($uid);
	}
}
