<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

// Calls Mail's own classes inside the server, past every route and so past the lock. See probe() in lib.sh.
require '/var/www/html/lib/base.php';

use OCA\Mail\Service\AccountService;
use OCP\IDBConnection;
use OCP\Mail\Provider\Address;
use OCP\Mail\Provider\IManager;
use OCP\Server;

Server::get(\OCP\App\IAppManager::class)->loadApps();
[, $action, $uid] = $argv;
$id = (int)($argv[3] ?? 0);

// The same client the background job uses.
$imap = static function (\OCA\Mail\Account $account): string {
	try {
		$client = Server::get(\OCA\Mail\IMAP\IMAPClientFactory::class)->getClient($account);
		$client->login();
		$client->logout();
		return 'connected';
	} catch (\Throwable $e) {
		// withheld: the add-on refused, before any connection. refused: anything else.
		return preg_match('/managed archive account/i', $e->getMessage()) ? 'withheld' : 'refused';
	}
};
$sieve = static function (callable $connect): string {
	try {
		$connect();
		return 'connected';
	} catch (\Throwable) {
		return 'refused'; // the fake server never accepts a login; what it was sent is in its log
	}
};

switch ($action) {
	case 'stored': // every password in Mail's row, decrypted
		$row = Server::get(IDBConnection::class)->executeQuery('SELECT * FROM *PREFIX*mail_accounts WHERE id = ?', [$id])->fetch();
		foreach (['inbound_password', 'outbound_password', 'sieve_password'] as $column) {
			echo $column, '=', $row[$column] ? Server::get(\OCP\Security\ICrypto::class)->decrypt($row[$column]) : '', "\n";
		}
		break;
	case 'imap':
		echo $imap(Server::get(AccountService::class)->find($uid, $id)), "\n";
		break;
	case 'export': // two background jobs in one process: one connects, the next exports the user's data
		$accounts = Server::get(AccountService::class);
		$accounts->findByUserId($uid); // fills Mail's cache, so that find() returns the cached object
		$account = $accounts->find($uid, $id);
		echo 'cached ', $account === $accounts->find($uid, $id) ? 'yes' : 'no', "\n";
		echo 'imap ', $imap($account), "\n";
		$files = new class implements \OCP\UserMigration\IExportDestination {
			public function addFileContents(string $path, string $content): void {
				$data = json_decode($content, true);
				echo 'exported ', $data['inboundPassword'] ?? 'nothing', "\n";
			}
			public function addFileAsStream(string $path, $stream): void {
			}
			public function copyFolder(\OCP\Files\Folder $folder, string $destinationPath, ?callable $nodeFilter = null): void {
			}
			public function setMigratorVersions(array $versions): void {
			}
			public function close(): void {
			}
		};
		Server::get(\OCA\Mail\UserMigration\Service\AccountMigrationService::class)->exportAccounts(
			Server::get(\OCP\IUserManager::class)->get($uid), $files, new \Symfony\Component\Console\Output\NullOutput());
		break;
	case 'sieve': // IMAP first and Sieve second with one account object, which is when a password put on it would leak
		$account = Server::get(AccountService::class)->find($uid, $id);
		echo 'imap ', $imap($account), "\n";
		echo 'sieve ', $sieve(static fn () => Server::get(\OCA\Mail\Sieve\SieveClientFactory::class)->getClient($account)), "\n";
		break;
	case 'sieve-late': // IMAP with the untouched row, then the settings change, then Sieve, all in one process
		echo 'imap ', $imap(Server::get(AccountService::class)->find($uid, $id)), "\n";
		Server::get(IDBConnection::class)->executeStatement($argv[4]);
		echo 'sieve ', $sieve(static fn () => Server::get(\OCA\Mail\Service\SieveService::class)->getActiveScript($uid, $id)), "\n";
		break;
	case 'send': // as any app may, through the public provider interface
		$service = Server::get(IManager::class)->findServiceById($uid, (string)$id);
		if ($service === null) {
			echo "no service\n";
			break;
		}
		$message = $service->initiateMessage();
		$message->setFrom(new Address($argv[4]));
		$message->setTo(new Address('outsider@example.test'));
		$message->setSubject('Provider probe');
		$message->setBodyPlain('Synthetic.');
		try {
			$service->sendMessage($message);
			echo "returned\n";
		} catch (\Throwable $e) {
			echo 'threw ', $e::class, "\n";
		}
		break;
	case 'log':
		Server::get(\Psr\Log\LoggerInterface::class)->debug($argv[3]);
		break;
}
