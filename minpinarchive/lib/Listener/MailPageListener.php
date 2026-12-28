<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Listener;

use OCA\MinpinArchive\AppInfo\Application;
use OCP\App\IAppManager;
use OCP\AppFramework\Http\Events\BeforeTemplateRenderedEvent;
use OCP\AppFramework\Services\IInitialState;
use OCP\EventDispatcher\Event;
use OCP\EventDispatcher\IEventListener;
use OCP\Util;

/**
 * Adds the stylesheet and script to Mail's page. Neither is a security control.
 *
 * @template-implements IEventListener<BeforeTemplateRenderedEvent>
 */
class MailPageListener implements IEventListener {
	public function __construct(
		private IAppManager $apps,
		private IInitialState $state,
	) {
	}

	#[\Override]
	public function handle(Event $event): void {
		if (!$event instanceof BeforeTemplateRenderedEvent || !$event->isLoggedIn() || $event->getResponse()->getApp() !== 'mail') {
			return;
		}
		// AGPL section 13: people using this over a network must be offered its source.
		$this->state->provideInitialState('source', $this->apps->getAppInfo(Application::APP_ID)['repository'] ?? '');
		Util::addStyle(Application::APP_ID, 'archive');
		Util::addScript(Application::APP_ID, 'archive');
	}
}
