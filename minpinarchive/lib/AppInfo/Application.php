<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\AppInfo;

use OCA\Mail\Events\BeforeImapClientCreated;
use OCA\MinpinArchive\Listener\InjectPasswordListener;
use OCA\MinpinArchive\Listener\MailPageListener;
use OCA\MinpinArchive\Listener\UserDeletedListener;
use OCA\MinpinArchive\Middleware\MailLockMiddleware;
use OCA\MinpinArchive\Service\ArchiveAccounts;
use OCA\MinpinArchive\Service\BrokerToken;
use OCA\MinpinArchive\Service\Vault;
use OCP\AppFramework\App;
use OCP\AppFramework\Bootstrap\IBootContext;
use OCP\AppFramework\Bootstrap\IBootstrap;
use OCP\AppFramework\Bootstrap\IRegistrationContext;
use OCP\AppFramework\Http\Events\BeforeTemplateRenderedEvent;
use OCP\User\Events\UserDeletedEvent;

class Application extends App implements IBootstrap {
	public const APP_ID = 'minpinarchive';

	public function __construct(array $params = []) {
		parent::__construct(self::APP_ID, $params);
	}

	public function register(IRegistrationContext $context): void {
		// global: true makes it run for other apps' controllers, which is how it reaches Mail's.
		$context->registerMiddleware(MailLockMiddleware::class, true);
		$context->registerEventListener(BeforeImapClientCreated::class, InjectPasswordListener::class);
		$context->registerEventListener(BeforeTemplateRenderedEvent::class, MailPageListener::class);
		$context->registerEventListener(UserDeletedEvent::class, UserDeletedListener::class);
		// Keeps these arguments out of logged stack traces.
		$context->registerSensitiveMethods(ArchiveAccounts::class, ['put', 'setPassword']);
		$context->registerSensitiveMethods(Vault::class, ['insert', 'update', 'setPassword']);
		$context->registerSensitiveMethods(BrokerToken::class, ['isValid']);
	}

	public function boot(IBootContext $context): void {
	}
}
