<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Service;

/** Strict checks on what the broker sends. Every pattern is anchored with \A and \z, so a trailing newline fails. */
class BrokerInput {
	/** Nextcloud's own user ID alphabet without the space, and its 64-character limit. */
	public static function isUserId(string $value): bool {
		return preg_match('/\A[A-Za-z0-9_.@\'-]{1,64}\z/', $value) === 1;
	}

	public static function isEmail(string $value): bool {
		return strlen($value) <= 255 && filter_var($value, FILTER_VALIDATE_EMAIL) !== false;
	}

	/**
	 * IMAP login name. Deliberately without '*': Dovecot commonly uses it as the
	 * master-user separator, so "someone*master" would log in as another person.
	 */
	public static function isImapUser(string $value): bool {
		return preg_match('/\A[A-Za-z0-9][A-Za-z0-9._+@-]{0,254}\z/', $value) === 1;
	}

	/** Printable ASCII. Control characters have no place in a generated password. */
	public static function isPassword(#[\SensitiveParameter] string $value): bool {
		return preg_match('/\A[\x20-\x7e]{1,1024}\z/', $value) === 1;
	}

	/** Display name of the account: any language, no control characters. */
	public static function isName(string $value): bool {
		return preg_match('/\A[^\p{C}]{1,64}\z/u', $value) === 1;
	}
}
