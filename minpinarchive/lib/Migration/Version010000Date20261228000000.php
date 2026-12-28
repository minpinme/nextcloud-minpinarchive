<?php

// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later

declare(strict_types=1);

namespace OCA\MinpinArchive\Migration;

use Closure;
use OCP\DB\ISchemaWrapper;
use OCP\DB\Types;
use OCP\Migration\IOutput;
use OCP\Migration\SimpleMigrationStep;

class Version010000Date20261228000000 extends SimpleMigrationStep {
	#[\Override]
	public function changeSchema(IOutput $output, Closure $schemaClosure, array $options): ?ISchemaWrapper {
		/** @var ISchemaWrapper $schema */
		$schema = $schemaClosure();
		if ($schema->hasTable('minpinarchive_vault')) {
			return null;
		}
		$table = $schema->createTable('minpinarchive_vault');
		$table->addColumn('uid', Types::STRING, ['length' => 64, 'notnull' => true]);
		$table->addColumn('account_id', Types::BIGINT, ['notnull' => true]);
		$table->addColumn('email', Types::STRING, ['length' => 255, 'notnull' => true]);
		$table->addColumn('imap_user', Types::STRING, ['length' => 255, 'notnull' => true]);
		$table->addColumn('password_enc', Types::TEXT, ['notnull' => true]);
		$table->setPrimaryKey(['uid']);
		$table->addUniqueIndex(['account_id'], 'minpinarchive_acc');
		return $schema;
	}
}
