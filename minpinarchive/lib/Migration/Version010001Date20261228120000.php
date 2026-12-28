<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Migration;

use Closure;
use OCA\MinpinArchive\Service\UserLock;
use OCP\DB\ISchemaWrapper;
use OCP\DB\Types;
use OCP\Migration\IOutput;
use OCP\Migration\SimpleMigrationStep;

/** The rows that UserLock locks. It adds them itself. */
class Version010001Date20261228120000 extends SimpleMigrationStep {
	#[\Override]
	public function changeSchema(IOutput $output, Closure $schemaClosure, array $options): ?ISchemaWrapper {
		/** @var ISchemaWrapper $schema */
		$schema = $schemaClosure();
		if ($schema->hasTable(UserLock::TABLE)) {
			return null;
		}
		$table = $schema->createTable(UserLock::TABLE);
		$table->addColumn('id', Types::INTEGER, ['notnull' => true]);
		$table->addColumn('turn', Types::INTEGER, ['notnull' => true, 'default' => 0]);
		$table->setPrimaryKey(['id']);
		return $schema;
	}
}
