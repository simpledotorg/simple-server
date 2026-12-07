---
paths:
  - "db/**"
  - "lib/tasks/db.rake"
  - "lib/tasks/data_fixes.rake"
  - "lib/data_script.rb"
  - "lib/data_scripts/**"
  - "app/services/one_off/**"
---

# Database, migrations, and data migrations

- **`db/structure.sql` is the authoritative schema** (`schema_format = :sql`). Always commit it alongside migrations. There is no `schema.rb`.
- Old migrations in `db/migrate/` are pruned periodically, so `db:migrate` can't build a fresh database. Use `bin/rails db:setup`, which loads `structure.sql`.
- Scenic view SQL lives in `db/views/`. See `.claude/rules/reporting.md`.
- Data migrations (`data_migrate`) live in `db/data/`, and their version is tracked in `db/data_schema.rb`.
- Soft deletes: every model has `default_scope { kept }` on `deleted_at`. Raw SQL must filter it explicitly.
- Production tables like `patients`, `blood_pressures`, `encounters`, `observations`, `appointments`, and audit logs are large, especially in India. See `doc/wiki/master-table-list.md` and `doc/wiki/transaction-tables-list.md`.

## Recipe: add a schema migration

1. `bin/rails g migration ...`, then `bin/rails db:migrate`. Commit both the migration **and** the regenerated `db/structure.sql`.
2. On large tables, add indexes `concurrently` (with `disable_ddl_transaction!`), and avoid table-rewriting operations such as volatile defaults or type changes.
3. Never edit or rely on very old migrations.
4. If the change touches a synced model, new columns must be optional for older app versions (see `.claude/rules/sync-api.md`).

## Recipe: add a data migration (backfill, SMS campaign setup, etc.)

1. `bin/rails g data_migration <name>` → `db/data/`. **Bump the version in `db/data_schema.rb`.** It's easy to forget and has needed follow-up commits before.
2. Make it **idempotent** and **guard it by country and environment**. Data migrations run in every deployment:
   ```ruby
   return unless CountryConfig.current_country?("Bangladesh") && SimpleServer.env.production?
   ```
3. Hand large work to Sidekiq in small, atomic jobs (ADR 007). Never run long-blocking work inline in a migration.
4. Names and IDs (facilities, regions) must match production data. Verify them, don't guess.
