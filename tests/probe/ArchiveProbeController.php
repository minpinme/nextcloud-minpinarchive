<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\Mail\Controller;

use OCP\AppFramework\Controller;
use OCP\AppFramework\Http\Attribute\FrontpageRoute;
use OCP\AppFramework\Http\Attribute\NoAdminRequired;
use OCP\AppFramework\Http\Attribute\NoCSRFRequired;
use OCP\AppFramework\Http\JSONResponse;

/** Copied into the test server's Mail app: a whole controller that a later Mail version might add. */
class ArchiveProbeController extends Controller {
	#[NoAdminRequired]
	#[NoCSRFRequired]
	#[FrontpageRoute(verb: 'POST', url: '/api/archive-probe/controller')]
	public function show(): JSONResponse {
		return new JSONResponse(['probe' => 'reached']);
	}
}
