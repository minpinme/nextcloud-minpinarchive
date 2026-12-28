<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Listener;

use OCA\Mail\Db\MailAccount;
use OCA\Mail\Events\BeforeImapClientCreated;
use OCA\Mail\Exception\ServiceException;
use OCA\Mail\Service\AccountService;
use OCA\MinpinArchive\Service\ArchiveAccounts;
use OCA\MinpinArchive\Service\ServerSettings;
use OCA\MinpinArchive\Service\Vault;
use OCP\EventDispatcher\Event;
use OCP\EventDispatcher\IEventListener;

/**
 * Hands the real password to Mail for one IMAP connection, in memory only, and
 * only while every connection setting still equals the pinned one and Mail checks
 * the server's certificate. Mail reads host and password from this same object right after the event.
 *
 * @template-implements IEventListener<BeforeImapClientCreated>
 */
class InjectPasswordListener implements IEventListener {
	public function __construct(
		private Vault $vault,
		private ArchiveAccounts $accounts,
		private AccountService $mail,
		private ServerSettings $server,
	) {
	}

	#[\Override]
	public function handle(Event $event): void {
		if (!$event instanceof BeforeImapClientCreated) {
			return;
		}
		$account = $event->getAccount()->getMailAccount();
		$id = $account->getId();
		$row = $id === null ? null : $this->vault->byAccountId((int)$id);
		if ($row === null) {
			return;
		}
		if (!$this->accounts->isIntact($account, $row)) {
			throw new ServiceException('Managed archive account was altered; refusing to connect');
		}
		if (!$this->server->verifiesTls()) {
			throw new ServiceException('app.mail.verify-tls-peer is off; refusing to connect the managed archive account');
		}
		$this->forgetCached($account->getUserId());
		// Written past the setter so the entity does not mark the field as changed:
		// a later save by Mail must not copy the real password into its table.
		\Closure::bind(function (string $encrypted): void {
			$this->inboundPassword = $encrypted;
		}, $account, MailAccount::class)($row['password_enc']);
	}

	/**
	 * Mail keeps the accounts it has loaded for a user, and cron.php runs many jobs in one
	 * process. If this object stayed in that cache, a later job could read the real password
	 * from it; the export for user_migration would write it into the customer's file.
	 *
	 * Mail drops the cache on every update. Updating an entity without changes does only that.
	 */
	private function forgetCached(string $uid): void {
		$unchanged = new MailAccount();
		$unchanged->setUserId($uid);
		$unchanged->resetUpdatedFields();
		$this->mail->update($unchanged);
	}
}
