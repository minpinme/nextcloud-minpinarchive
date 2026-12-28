<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MpaSignin;

use OCP\User\Backend\ABackend;

/** Knows one user, erin. */
class Backend extends ABackend {
	public function getBackendName(): string {
		return 'mpasignin';
	}

	public function deleteUser($uid): bool {
		return false;
	}

	public function getUsers($search = '', $limit = null, $offset = null): array {
		return $search === '' || str_contains('erin', $search) ? ['erin'] : [];
	}

	public function userExists($uid): bool {
		return $uid === 'erin';
	}

	public function getDisplayName($uid): string {
		return $uid;
	}

	public function getDisplayNames($search = '', $limit = null, $offset = null): array {
		return $this->getUsers($search) === [] ? [] : ['erin' => 'erin'];
	}

	public function hasUserListings(): bool {
		return true;
	}
}
