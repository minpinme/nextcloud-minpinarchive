<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Middleware;

use OCP\AppFramework\Controller;
use OCP\AppFramework\Http;
use OCP\AppFramework\Http\JSONResponse;
use OCP\AppFramework\Http\RedirectResponse;
use OCP\AppFramework\Http\Response;
use OCP\AppFramework\Middleware;
use OCP\IRequest;
use OCP\IURLGenerator;

/**
 * Default-deny for every Mail controller method, for every user, administrators
 * included. A route Mail adds later is refused until someone lists it here.
 */
class MailLockMiddleware extends Middleware {
	private const MAIL = 'OCA\\Mail\\';
	private const MAIL_CONTROLLERS = self::MAIL . 'Controller\\';

	/** Before adding a line, read the method in Mail's source: it must not send, append, move, delete or change an endpoint. */
	private const ALLOW = [
		'AccountApiController' => ['list'],
		'AccountsController' => ['index', 'show', 'getQuota', 'testAccountConnection'],
		'AliasesController' => ['index', 'show'],
		'AutoCompleteController' => ['index'],
		'AvatarsController' => ['url', 'image'],
		'ContactIntegrationController' => ['match', 'autoComplete'],
		'DeepLinkController' => ['open'],
		'InternalAddressController' => ['list'],
		'MailboxesApiController' => ['list', 'listMessages'],
		'MailboxesController' => ['index', 'show', 'stats', 'sync', 'clearCache', 'repair', 'markAllAsRead'],
		'MessageApiController' => ['get', 'getRaw', 'getAttachment'],
		'MessagesController' => ['index', 'show', 'getBody', 'getHtmlBody', 'getItineraries', 'getDkim', 'getSenderTrust',
			'getThread', 'getSource', 'export', 'downloadAttachment', 'downloadAttachments', 'setFlags', 'setTag', 'removeTag'],
		'PageController' => ['index', 'setup', 'mailbox', 'mailboxStarred', 'thread', 'filteredThread'],
		'PreferencesController' => ['show', 'update'],
		'ProxyController' => ['proxy'],
		'QuickActionsController' => ['index'],
		'TagsController' => ['create', 'update', 'delete'],
		'TextBlockController' => ['index'],
		'TextBlockSharesController' => ['index'],
		'TrustedSendersController' => ['list', 'setTrusted', 'removeTrust'],
	];

	/** Flags a customer may set. Notably absent: deleted, draft, answered, junk. */
	private const FLAGS = ['seen', 'flagged', 'important', '$important'];

	/**
	 * Labels with a meaning to mail software, compared without "$" and case. A customer can
	 * create a label "junk", and Mail reacts to it by moving the message.
	 */
	private const RESERVED_LABELS = ['junk', 'notjunk', 'nonjunk', 'phishing', 'forwarded', 'mdnsent', 'submitted', 'submitpending'];

	public function __construct(
		private IRequest $request,
		private IURLGenerator $urls,
	) {
	}

	#[\Override]
	public function beforeController(Controller $controller, string $methodName): void {
		$class = $controller::class;
		if (!str_starts_with($class, self::MAIL)) {
			return;
		}
		// The whole class name counts: a same-named class elsewhere in Mail must not inherit an entry.
		$name = str_starts_with($class, self::MAIL_CONTROLLERS) ? substr($class, strlen(self::MAIL_CONTROLLERS)) : '';
		if (!in_array($methodName, self::ALLOW[$name] ?? [], true)) {
			throw new MailLockedException("$class::$methodName");
		}
		if ($methodName === 'setFlags') {
			$flags = $this->request->getParam('flags');
			if (!is_array($flags) || array_diff(array_map('strval', array_keys($flags)), self::FLAGS) !== []) {
				throw new MailLockedException('flag not allowed');
			}
		}
		if ($methodName === 'setTag' || $methodName === 'removeTag') {
			$label = $this->request->getParam('imapLabel');
			// A backslash starts a system flag, such as \Deleted. An imported label can have one.
			if (!is_string($label) || str_starts_with($label, '\\') || in_array(strtolower(ltrim($label, '$')), self::RESERVED_LABELS, true)) {
				throw new MailLockedException('label not allowed');
			}
		}
	}

	#[\Override]
	public function afterException(Controller $controller, string $methodName, \Exception $exception): Response {
		if (!$exception instanceof MailLockedException) {
			throw $exception;
		}
		// A person following a link should land in the archive, not on a JSON error.
		if ($controller::class === self::MAIL_CONTROLLERS . 'PageController') {
			return new RedirectResponse($this->urls->linkToRoute('mail.page.index'));
		}
		return new JSONResponse(['status' => 'fail', 'message' => 'This mail archive is read-only.'], Http::STATUS_FORBIDDEN);
	}
}
