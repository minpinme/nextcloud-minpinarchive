<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Service;

use OCP\IAppConfig;
use OCP\IConfig;

/** Settings outside this app without which an archive account is not safe to offer. */
class ServerSettings {
	/** App, key: each is true by default and must be false. */
	private const MUST_BE_OFF = [
		['core', 'mail_providers_enabled'], // calendar invitations would vanish in Mail's outbox
		['mail', 'allow_new_mail_accounts'], // a user_migration import would add accounts past the locked routes
	];

	public function __construct(
		private IAppConfig $config,
		private IConfig $system,
	) {
	}

	/** @return list<string> what an administrator has to change; empty when all is well */
	public function problems(): array {
		$problems = [];
		foreach (self::MUST_BE_OFF as [$app, $key]) {
			if ($this->config->getValueBool($app, $key, true)) {
				$problems[] = "$app $key must be false";
			}
		}
		if (!$this->verifiesTls()) {
			$problems[] = 'app.mail.verify-tls-peer must be true';
		}
		return $problems;
	}

	/** Whether Mail checks the IMAP server's certificate. If not, anyone in between could read the password. */
	public function verifiesTls(): bool {
		return $this->system->getSystemValueBool('app.mail.verify-tls-peer', true);
	}
}
