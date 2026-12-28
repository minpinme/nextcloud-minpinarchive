<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

// Run inside the test server: adds a method to a Mail controller that is on the allow-list,
// as a later Mail version might.
$file = '/var/www/html/custom_apps/mail/lib/Controller/MailboxesController.php';
$code = file_get_contents($file);
$end = strrpos($code, '}');
if ($end === false || str_contains($code, 'archiveProbe')) {
	fwrite(STDERR, "cannot add the probe method\n");
	exit(1);
}
$method = <<<'PHP'

	#[\OCP\AppFramework\Http\Attribute\NoAdminRequired]
	#[\OCP\AppFramework\Http\Attribute\NoCSRFRequired]
	#[\OCP\AppFramework\Http\Attribute\FrontpageRoute(verb: 'POST', url: '/api/archive-probe/method')]
	public function archiveProbe(): \OCP\AppFramework\Http\JSONResponse {
		return new \OCP\AppFramework\Http\JSONResponse(['probe' => 'reached']);
	}

PHP;
file_put_contents($file, substr($code, 0, $end) . $method . "}\n");
