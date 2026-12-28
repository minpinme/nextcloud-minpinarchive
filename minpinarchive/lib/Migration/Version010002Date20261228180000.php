<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Migration;

use Closure;
use OCP\BackgroundJob\IJobList;
use OCP\Migration\IOutput;
use OCP\Migration\SimpleMigrationStep;

/** Version 1.0.1 erased every account whose user could not be found, also while a sign-in app was off. */
class Version010002Date20261228180000 extends SimpleMigrationStep {
	public function __construct(
		private IJobList $jobs,
	) {
	}

	#[\Override]
	public function postSchemaChange(IOutput $output, Closure $schemaClosure, array $options): void {
		// By name: the class is gone.
		$this->jobs->remove('OCA\MinpinArchive\BackgroundJob\EraseDeletedUsers');
	}
}
