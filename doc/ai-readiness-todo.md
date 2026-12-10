# AI-readiness TODO

Cleanup items found while writing `CLAUDE.md`. Each one either misleads AI agents (and new developers) or leaves out context they need.

This list is for humans. Don't link it from `CLAUDE.md`: agents load that file in every session and would treat these as instructions.

Track each item as a Jira ticket in https://rtsl.atlassian.net/ and tick it off here (or delete the line) when done.

## Stale or misleading references

- [ ] **Update `PULL_REQUEST_TEMPLATE.md` for Jira.** It still asks for a Shortcut "Story card: [sc-XXXX](URL)". Change it to the Jira ticket, e.g. `**Jira:** [SIMPLEBACK-XXX](https://rtsl.atlassian.net/browse/SIMPLEBACK-XXX)`. Then remove the "Older docs and the PR template still mention Shortcut" note from `CLAUDE.md`.
- [ ] **Replace Shortcut links in docs.** `doc/wiki/feature-flags.md` and `doc/howto/sms_reminder_experiments.md` link to app.shortcut.com. Point them at the matching Jira epics, or drop the links.
- [ ] **Delete or revive `CHANGELOG.md`.** It was last updated in December 2019. Releases are tracked through Semaphore promotions and #releases (see "Document the real release process" below). Either delete the file or start maintaining it again (e.g. generated from `bin/changelog`). After that, update the "`CHANGELOG.md` is stale" line in `CLAUDE.md`.

- [ ] **Verify whether the Heroku references are still valid.** Deploys now go through Semaphore → Argo CD (and Ansible for Ethiopia), so check whether per-PR Heroku review apps (`simple-review-pr-<N>.herokuapp.com`) still exist. Then keep or remove:
  - `README.md`: the "Review Apps" and "Testing messages" sections, and the Heroku pipeline links
  - `.github/workflows/review-mobile-app-build.yml`: builds an APK pointing at the Heroku review app URL
  - `app.json`, `Procfile`, `config/sidekiq-heroku.yml`, `bin/heroku-setup`, `buildpack-run.sh`
  - `config/environments/production.rb`: the `HEROKU_APP_NAME` host override
  - `lib/tasks/support_pg_extensions_in_heroku.rake`, and the hook that runs it before `db:schema:load` in `Rakefile`
  - `config/initializers/config.rb` and `content_security_policy.rb`: comments linking to app.clubhouse.io (Clubhouse was Shortcut's old name, so these are dead links too)

  Then update the Heroku review-app line in `CLAUDE.md`'s workflow section.

- [ ] **Check whether Capistrano is still used, and for what.** No Semaphore pipeline deploys with it any more. Bangladesh, India, Sri Lanka, sandbox and QA deploy through Argo CD (`script/argocd_deployment.sh`). Ethiopia deploys through Ansible (`simple-standalone`, `make deploy`). But it hasn't clearly been retired:
  - `doc/howto/move-regions-between-parents.md` (edited Oct 2026) tells people to run production rake tasks with `bundle exec cap ethiopia-production deploy:rake ...`
  - `README.md` uses `bundle exec cap sandbox db:pull` to copy sandbox data locally
  - `bin/deploy` and `script/semaphore_deploy` both shell out to `cap ... deploy`
  - `config/schedule.rb` assigns cron entries to Capistrano server roles (`:cron`, `:sidekiq`, `:whitelist_phone_numbers`). Check how cron is scheduled on Argo CD (`bin/docker-cron`?) versus Ansible hosts.
  - Files involved: `Capfile`, `config/deploy.rb`, `config/deploy/{bangladesh,ethiopia,sri-lanka}/*.rb`, `config/deploy/security.rb` (no India config), `lib/capistrano/tasks/`, and the `capistrano*` gems in the `Gemfile`

  Decide: keep Capistrano only as a remote rake-task runner for VM-based deployments (and document that), or replace those uses (e.g. `kubectl exec` / Argo CD jobs, Ansible ad-hoc commands) and delete it. Then update the howto docs, and record the decision in `CLAUDE.md` (workflow section) or `.claude/rules/database.md` (for remote rake tasks).

- [ ] **Document the real release process.** `README.md` says master "is continuously deployed ... to all environments", and that `bin/release` tags trigger production. In `.semaphore/`, master only auto-deploys to sandbox/QA. India production and the BD/ET/LK demo deploys auto-promote from `release/vNN...` branches (or are promoted manually), and each country's production follows its demo. The last `release-*` tag is from 2021. Write down the current flow (release branches? who promotes? how are versions numbered?), fix the README, retire `bin/release` if it's unused, and update the workflow section of `CLAUDE.md`.

## Architecture docs (ADRs)

- [ ] **Write an ADR for Dr. Rai.** `doc/howto/dr_rai.md` says it is the only reference beyond the code. Add an ADR covering the indicator/target/action-plan model and the nightly data tables.
- [ ] **Fix ADR statuses that don't match reality.**
  - `003-api-versioning.md`: still "Proposed", but v3/v4 versioning is how the API works.
  - `004-reporting.md`: still "Proposed". Mark it accepted, or superseded by 013/016.
  - `013-repository-layer-for-reporting-data.md`: "Proposed – partially implemented", but `Reports::Repository` is the main reporting entry point. Mark it accepted and note what remains unmigrated.
  - `017-ab-testing.md`, `018-imo-messaging.md`: no status. Add one (is IMO messaging still in use?).
  - `012-regions.md`: says legacy `zone`/`state` fields and `FacilityGroup` aren't deprecated yet. Confirm that is still true, and add a plan or a "won't do".
- [ ] **Resolve the duplicate ADR number 012.** Both `012-regions.md` and `012-simplified-user-permissions.md` exist. Renumber one, or add a note, so references are unambiguous.

## Temporary and dead code (agents copy whatever patterns they see)

- [ ] **Remove `Admin::FixZoneDataController`** (marked "temporary page to assist in clean up" in `config/routes.rb`) if the clean-up is done. Also drop the `diffy` gem, which exists only for this controller.
- [ ] **Decide on the `csv_maker` route** in `config/routes.rb` (`my_facilities` namespace), commented `##################### DO I KEEP THIS ROUTE I MADE`. Keep it properly or delete it.
- [ ] **Remove the leftover `pundit_user` methods** in `AdminController` and `EmailAuthentications::InvitationsController`. Pundit isn't in the Gemfile, and authorization is the custom `UserAccess` / `authorize { }` system. The methods suggest otherwise.
- [ ] Once the above are gone, remove the matching gotcha lines from `CLAUDE.md`, and the `pundit_user` note in `.claude/rules/dashboard-auth.md`.

## Tooling gaps

- [ ] **Add JS/CSS linting.** StandardRB only covers Ruby. Consider ESLint + Prettier (or `standard` for JS) for `app/javascript` and `app/assets/javascripts`, and Stylelint for SCSS, and run them in Semaphore.
- [ ] **Catch a missing `db/data_schema.rb` bump in CI.** It has needed follow-up commits before (e.g. "Update data_schema.rb version for new migration"). A spec or CI step could check that the version matches the latest file in `db/data/`.

## Missing domain context

- [ ] **Add an indicator glossary to the repo.** Indicator definitions (BP controlled/uncontrolled, missed visits, LTFU, registrations, follow-ups, overdue, diabetes indicators, Dr. Rai indicators) live at docs.simple.org, which agents can't reliably reach. A short `doc/wiki/indicators.md` should give each definition in plain words, the query or view that implements it (`app/queries`, `db/views/reporting_*`, `Reports::Repository`), and which dashboard and app surfaces show it. This is the most valuable item for AI-assisted reporting work.

## Recipes to turn into skills (`.claude/skills/`)

Step-by-step recipes that load only when someone asks for the task, not in every session. Each one is currently drafted as a "Recipe" section in a `.claude/rules/` file (linked below). Turn each into `.claude/skills/<name>/SKILL.md`, then replace the draft with a one-line pointer to the skill.

- [ ] **`add-sync-field`**: add a sync resource or field. Migration + model (`Mergeable`, device timestamps, `deleted_at`) → JSON schema → payload validator → transformer → controller + permitted params → routes → request + rswag specs → `bundle exec rake docs`. It must stay backwards compatible.
  Draft: [`.claude/rules/sync-api.md` → Recipe](../.claude/rules/sync-api.md#recipe-add-a-sync-resource-or-field)
  Sources: [README → API](../README.md#api), [ADR 001 (sync)](arch/001-synchronization.md), [ADR 003 (API versioning)](arch/003-api-versioning.md), [ADR 006 (discarded records)](arch/006-no-op-updates-on-discarded-records.md)
- [ ] **`add-migration`**: generate it, run it, commit `db/structure.sql`. Build indexes on large tables `concurrently`, and don't rely on old migrations (they get pruned).
  Draft: [`.claude/rules/database.md` → Recipe](../.claude/rules/database.md#recipe-add-a-schema-migration)
  Sources: [README → Manual Setup](../README.md#manual-setup) (why `db:setup`, not `db:migrate`), [README → Development](../README.md#development) (Postgres tuning)
- [ ] **`add-data-migration`**: `data_migrate` generator, bump `db/data_schema.rb`, guard by country and environment, make it idempotent, hand large work to Sidekiq.
  Draft: [`.claude/rules/database.md` → Recipe](../.claude/rules/database.md#recipe-add-a-data-migration-backfill-sms-campaign-setup-etc)
  Sources: [ADR 007 (robust data migrations)](arch/007-robust-data-migrations.md), [howto: SMS reminder experiments](howto/sms_reminder_experiments.md)
- [ ] **`add-reporting-view`**: scenic view or new version, `Reports::*` model, refresh order in `RefreshReportingViews`, specs using `refresh_views`.
  Draft: [`.claude/rules/reporting.md` → Recipe](../.claude/rules/reporting.md#recipe-add-or-change-a-reporting-view)
  Sources: [ADR 008 (materialized views)](arch/008-materialized-views-for-dashboards.md), [ADR 016 (reporting schema)](arch/016-reporting-schema.md), [README → Generating seed data](../README.md#generating-seed-data)
- [ ] **`add-feature-flag`**: `Flipper.enabled?`, add a row to the flags table, specs for both states (`enable_flag`).
  Draft: [`CLAUDE.md` → Code conventions](../CLAUDE.md#code-conventions) (one bullet)
  Sources: [wiki: feature flags](wiki/feature-flags.md)
- [ ] Later: operational skills built from `doc/howto/` (moving patients or regions, setting up OAuth apps, SMS campaigns).

## Restructuring `CLAUDE.md`

- [x] **Split `CLAUDE.md` into a short root file plus area rules.** Done: the root `CLAUDE.md` (always loaded) plus `.claude/rules/{sync-api,dashboard-auth,reporting,database,jobs-and-messaging,country-config,testing}.md`, each scoped with `paths:` frontmatter so it loads only when an agent touches matching files. Path-scoped rules were chosen over nested `CLAUDE.md` files because most areas span several folders (sync touches controllers, transformers, validators, schema and `spec/api`).
- [x] **Add an `AGENTS.md` symlink** to `CLAUDE.md`, so Cursor, Codex and similar tools get the same base context. Those tools don't auto-load `.claude/rules/`, but the root file's "Where to find more" table tells them which rules file to read for each area. On Windows, git needs `core.symlinks=true` (and Developer Mode) to check out the symlink as a link instead of a text file containing `CLAUDE.md`.
- [ ] **Keep the `paths:` globs in `.claude/rules/` current** as folders move or new areas appear. A rule whose globs match nothing silently never loads.
- [ ] **Review `CLAUDE.md` and `.claude/rules/` with the team.** It was written by an AI audit of the code, CI config, ADRs and git history, and still needs a human check for accuracy.
