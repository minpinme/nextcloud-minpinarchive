<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Service;

use OCP\IConfig;

/**
 * Checks the broker's shared token against the hashes in config.php.
 * Two hashes are accepted so a token can be replaced without an outage.
 */
class BrokerToken {
	public const CURRENT = 'minpinarchive.broker_token_sha256';
	public const NEXT = 'minpinarchive.broker_token_sha256_next';

	/** Refuses a token too short to be random, even if its hash was configured by mistake. */
	private const MIN_LENGTH = 32;

	public function __construct(
		private IConfig $config,
	) {
	}

	public function isValid(#[\SensitiveParameter] string $token): bool {
		if (strlen($token) < self::MIN_LENGTH) {
			return false;
		}
		$given = hash('sha256', $token);
		$valid = false;
		// No early return: the time taken must not show which hash matched.
		foreach ([self::CURRENT, self::NEXT] as $key) {
			$expected = $this->config->getSystemValue($key, '');
			// Anything but a complete lower-case hash counts as "not configured", and never matches.
			if (is_string($expected) && preg_match('/\A[0-9a-f]{64}\z/', $expected) === 1) {
				$valid = hash_equals($expected, $given) || $valid;
			}
		}
		return $valid;
	}
}
