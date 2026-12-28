<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Controller;

use OCA\MinpinArchive\Service\ArchiveAccounts;
use OCA\MinpinArchive\Service\BrokerInput;
use OCA\MinpinArchive\Service\BrokerToken;
use OCA\MinpinArchive\Service\OtherSpelling;
use OCA\MinpinArchive\Service\ServerSettings;
use OCP\AppFramework\Controller;
use OCP\AppFramework\Http;
use OCP\AppFramework\Http\Attribute\BruteForceProtection;
use OCP\AppFramework\Http\Attribute\FrontpageRoute;
use OCP\AppFramework\Http\Attribute\NoCSRFRequired;
use OCP\AppFramework\Http\Attribute\PublicPage;
use OCP\AppFramework\Http\JSONResponse;
use OCP\IRequest;
use Psr\Log\LoggerInterface;

/**
 * Broker API. PublicPage means "no Nextcloud login"; the shared token is the
 * check, so every action must run inside guarded() or authorized().
 */
class BrokerController extends Controller {
	public function __construct(
		string $appName,
		IRequest $request,
		private ArchiveAccounts $accounts,
		private BrokerToken $token,
		private ServerSettings $server,
		private LoggerInterface $logger,
	) {
		parent::__construct($appName, $request);
	}

	#[PublicPage]
	#[NoCSRFRequired]
	#[BruteForceProtection(action: 'minpinarchive')]
	#[FrontpageRoute(verb: 'PUT', url: '/api/v1/accounts/{uid}')]
	public function put(string $uid): JSONResponse {
		return $this->guarded($uid, function (string $uid): JSONResponse {
			$email = $this->request->getParam('email');
			$imapUser = $this->request->getParam('imapUser');
			$password = $this->request->getParam('password');
			$name = $this->request->getParam('name') ?? 'Archive';
			// Name the field, never the value: the answer may be logged by the broker.
			$invalid = match (false) {
				is_string($email) && BrokerInput::isEmail($email) => 'email',
				is_string($imapUser) && BrokerInput::isImapUser($imapUser) => 'imapUser',
				is_string($password) && BrokerInput::isPassword($password) => 'password',
				is_string($name) && BrokerInput::isName($name) => 'name',
				default => null,
			};
			if ($invalid !== null) {
				return $this->fail("missing or invalid: $invalid", Http::STATUS_UNPROCESSABLE_ENTITY);
			}
			$problems = $this->server->problems();
			if ($problems !== []) {
				return $this->fail('server not ready: ' . implode(', ', $problems), Http::STATUS_SERVICE_UNAVAILABLE);
			}
			$done = $this->accounts->put($uid, $email, $imapUser, $name, $password);
			return $done === null
				? $this->fail('no such user', Http::STATUS_NOT_FOUND)
				: new JSONResponse($done['status'], $done['created'] ? Http::STATUS_CREATED : Http::STATUS_OK);
		});
	}

	#[PublicPage]
	#[NoCSRFRequired]
	#[BruteForceProtection(action: 'minpinarchive')]
	#[FrontpageRoute(verb: 'PUT', url: '/api/v1/accounts/{uid}/password')]
	public function password(string $uid): JSONResponse {
		return $this->guarded($uid, function (string $uid): JSONResponse {
			$password = $this->request->getParam('password');
			if (!is_string($password) || !BrokerInput::isPassword($password)) {
				return $this->fail('missing or invalid: password', Http::STATUS_UNPROCESSABLE_ENTITY);
			}
			$status = $this->accounts->setPassword($this->accounts->exact($uid), $password);
			return $status === null ? $this->fail('no managed account', Http::STATUS_NOT_FOUND) : new JSONResponse($status);
		});
	}

	#[PublicPage]
	#[NoCSRFRequired]
	#[BruteForceProtection(action: 'minpinarchive')]
	#[FrontpageRoute(verb: 'GET', url: '/api/v1/accounts/{uid}')]
	public function status(string $uid): JSONResponse {
		return $this->guarded($uid, function (string $uid): JSONResponse {
			$status = $this->accounts->status($this->accounts->exact($uid), $this->request->getParam('verify') === '1');
			return $status === null ? $this->fail('no managed account', Http::STATUS_NOT_FOUND) : new JSONResponse($status);
		});
	}

	#[PublicPage]
	#[NoCSRFRequired]
	#[BruteForceProtection(action: 'minpinarchive')]
	#[FrontpageRoute(verb: 'DELETE', url: '/api/v1/accounts/{uid}')]
	public function remove(string $uid): JSONResponse {
		return $this->guarded($uid, fn (string $uid): JSONResponse => new JSONResponse(['removed' => $this->accounts->remove($this->accounts->exact($uid))]));
	}

	/** Read-only. For the broker to compare with its own list; it says nothing about who was deleted. */
	#[PublicPage]
	#[NoCSRFRequired]
	#[BruteForceProtection(action: 'minpinarchive')]
	#[FrontpageRoute(verb: 'GET', url: '/api/v1/unknown-users')]
	public function unknownUsers(): JSONResponse {
		return $this->authorized(fn (): JSONResponse => new JSONResponse($this->accounts->unknownUsers()));
	}

	/** @param \Closure(string): JSONResponse $action receives a valid user ID, spelled as the broker did */
	private function guarded(string $uid, \Closure $action): JSONResponse {
		return $this->authorized(fn (): JSONResponse => BrokerInput::isUserId($uid)
			? $action($uid)
			: $this->fail('missing or invalid: user ID', Http::STATUS_UNPROCESSABLE_ENTITY));
	}

	/** @param \Closure(): JSONResponse $action */
	private function authorized(\Closure $action): JSONResponse {
		if (!$this->token->isValid($this->request->getHeader('X-MinPin-Broker-Token'))) {
			$response = $this->fail('unauthorized', Http::STATUS_UNAUTHORIZED);
			$response->throttle();
			return $response;
		}
		try {
			return $action();
		} catch (OtherSpelling) {
			return $this->fail('user ID differs in upper and lower case', Http::STATUS_CONFLICT);
		} catch (\Throwable $e) {
			// Class only: a message or trace could carry a parameter value.
			$this->logger->error('Archive broker call failed: ' . $e::class);
			return $this->fail('internal error', Http::STATUS_INTERNAL_SERVER_ERROR);
		}
	}

	private function fail(string $message, int $status): JSONResponse {
		return new JSONResponse(['error' => $message], $status);
	}
}
