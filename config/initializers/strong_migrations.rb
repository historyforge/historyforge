# frozen_string_literal: true

# Keep this cutoff fixed so future migrations are checked on every installation.
StrongMigrations.start_after = 20261229000000
StrongMigrations.check_down = true
StrongMigrations.enable_check(:remove_index)

# Limit time waiting for locks while allowing long concurrent index builds.
StrongMigrations.lock_timeout = 10.seconds
StrongMigrations.statement_timeout = 1.hour
