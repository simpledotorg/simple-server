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
- **Use Postgres 14.** Production, CI (`postgres:14`), docker-compose (`14.3-alpine`), and the `Brewfile` (`postgresql@14`) all run 14. `db:migrate` regenerates `structure.sql` with your local `pg_dump`, and other versions add lines that have nothing to do with your change. Postgres 12+ added `SET default_table_access_method = heap;`, which kept appearing and disappearing in 2022 PRs (#4303, #4284, #4315). Postgres 17 adds `SET transaction_timeout`. Recent minor releases (14.19+ and the matching 15/16/17 releases) add `\restrict` / `\unrestrict` lines with a random key. Strip any of these from your diff before committing.
- **`structure.sql` appears to be partly hand-written.** The partitioned-table sections in `simple_reporting` use `CREATE TABLE IF NOT EXISTS`, `CREATE OR REPLACE VIEW/FUNCTION`, and some indexes without `USING btree`. `pg_dump` doesn't produce any of these, so they appear to have been written by hand rather than dumped (e.g. #5875). A fresh dump may therefore rewrite those sections. Keep only the parts of the diff that belong to your change.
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
