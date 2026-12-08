# CLAUDE.md — Simple Server

Context for AI coding agents (and humans) working in this repo. This file is always loaded. More detailed context for specific areas lives in `.claude/rules/` and loads automatically when you work on matching files (see "Where to find more" at the bottom).

## What this is

Simple Server is the backend for [Simple](https://simple.org). It serves three clients:

- **Simple app** ([Play Store](https://play.google.com/store/apps/details?id=org.simple.clinic), package `org.simple.clinic`, source: [simple-android](https://github.com/simpledotorg/simple-android)): an offline-first Android app that healthcare workers in public health systems use to register, track, and treat patients with **hypertension** (and diabetes). This is the main API client, through the `/api/v3` and `/api/v4` sync endpoints.
- **BP Passport app** ([Play Store](https://play.google.com/store/apps/details?id=org.simple.bppassport), package `org.simple.bppassport`): a patient-facing app. Patients log in with the ID on their BP Passport card and see their own records. It uses `Api::V4::PatientController`.
- **Simple Dashboard**: a web app served from this repo, which program managers use for reports, facility and user administration, and overdue-patient call lists.

It runs as **separate deployments per country** (India, Bangladesh, Ethiopia, Sri Lanka, plus demo, sandbox, and QA). Each deployment has its own database, config, and SMS provider. The code is open source and a verified Digital Public Good.

**The data is real patient health data (PHI) from government health programs.** Correctness, privacy, and backwards compatibility with apps already in the field matter more than speed.

## Tech stack

- **Ruby 2.7.8, Rails 6.1.7.x**, with `load_defaults 5.1` and the **classic autoloader** (not Zeitwerk). All old, so don't use syntax or APIs from newer versions.
- **PostgreSQL 14**. The schema is `db/structure.sql`, not `schema.rb`. Uses `ltree`, `pg_search`, scenic materialized views, and partitioned tables. `data_migrate` handles data migrations.
- **Sidekiq** on Redis for jobs, **`whenever`** for cron (`config/schedule.rb`), and Redis for `Rails.cache`.
- **Devise** (dashboard), custom token auth (mobile apps), **Doorkeeper** OAuth2 (external systems). Feature flags are **Flipper**.
- Server-rendered ERB + **ViewComponent**, Bootstrap, jQuery, Chart.js, Webpacker 6 rc + Sprockets.
- **rswag** generates Swagger docs from specs (`/api-docs`).
- Sentry, Datadog, Prometheus (`lib/metrics.rb`), structured JSON logs.
- **CI/CD on Semaphore** (`.semaphore/`): StandardRB + RSpec → Docker → deploy. Argo CD deploys everything except Ethiopia, which deploys through Ansible (`simple-standalone`).

## Repo map

```
app/controllers/api/{v3,v4}/   Mobile API (sync). Base classes: APIController, PatientAPIController
app/controllers/{admin,reports,my_facilities}/   Dashboard. Base class: AdminController
app/models/                    ActiveRecord; models/reports/ = reporting views + Repository
app/services/                  Service objects (business logic)
app/queries/                   Reporting query objects
app/transformers/, app/validators/api/, app/schema/api/   API payload handling
app/components/                ViewComponents
app/jobs/                      Sidekiq jobs
config/initializers/country_config.rb   Per-country config
db/structure.sql, db/migrate/, db/data/, db/views/
doc/arch/ (ADRs), doc/howto/ (runbooks), doc/wiki/
spec/                          RSpec, mirrors app/; spec/api/ = rswag specs
```

## Common commands

```bash
bin/setup                                  # first-time setup (postgres@14, redis, rbenv, yarn)
foreman start -f Procfile.dev              # rails + sidekiq + whenever (trial)

bin/rspec spec/path/to_spec.rb[:line]      # run targeted specs (full suite is slow)
bundle exec standardrb --fix               # lint + autofix (CI fails on any offense)
bundle exec rake docs                      # regenerate swagger from spec/api

bin/rails db:setup                         # fresh DB from structure.sql (NOT db:migrate)
bin/rails db:migrate                       # also updates structure.sql
bin/rails data:migrate                     # data migrations
SEED_TYPE=small|medium|large bin/rails db:reset   # drop, recreate, seed, refresh views
bin/rails get_user_credentials             # API headers for testing locally
```

The local dashboard login after docker setup is `admin@simple.org` / `Resolve2SaveLives`. Seeds create several admins too.

## Rules that apply everywhere

1. **Don't break apps in the field.** Old app versions stay installed for a long time. Never make breaking changes to existing API endpoints or payloads. Add optional fields or new endpoints instead (ADR 003).
2. **Soft delete.** Every model has `default_scope { kept }` (Discard on `deleted_at`). Use `discard`, never `destroy`, for synced data. Raw SQL and views must filter `deleted_at IS NULL` themselves.
3. **Protect patient data.** Never log PHI: patient names, DOB, phone numbers, addresses, or business identifiers. Add new sensitive params to `config/initializers/filter_parameter_logging.rb`.
4. **Authorize every dashboard action.** `AdminController` raises if an action doesn't call `authorize { ... }`. Scope queries with `current_admin.accessible_*`.
5. **Think in every country.** Time zones, genders, region levels, SMS providers and cron all vary by country (`CountryConfig`). Use `SimpleServer.env.production?`, not `Rails.env.production?`, for "real production".
6. **Indicator changes need product sign-off.** Anything that changes how a dashboard indicator is calculated needs product/design review (see `.claude/rules/reporting.md`).
7. **Lint and test.** `standardrb` must pass. Every behavior change needs a spec.

## Core domain

- **Patient** with clinical records: `BloodPressure`, `BloodSugar`, `PrescriptionDrug`, `MedicalHistory`, `Appointment`, `CvdRisk`, `CallResult`, `Teleconsultation`, `QuestionnaireResponse`, etc. BPs and blood sugars hang off an `Encounter` through `Observation`s. A patient has `PatientPhoneNumber`s, `PatientBusinessIdentifier`s (e.g. BP Passport ID), and an `Address`.
- **User** is one model for both app users (phone + PIN, must be sync-approved) and dashboard admins (email via Devise, with an `access_level`) (ADR 009).
- **Regions** (ADR `012-regions`): an `ltree` hierarchy `root → organization → state → district → block → facility`. The legacy `Organization → FacilityGroup → Facility` models are still live and linked through `region.source`. Keep both consistent.
- **Protocol / ProtocolDrug**: treatment protocols. The canonical medication list is `config/data/medications.yml`.
- **Period**: month/quarter value objects that reporting runs on, in `Period::REPORTING_TIME_ZONE`.
- **Dr. Rai** (quarterly indicator targets + action plans, see `doc/howto/dr_rai.md`), **experiments** (A/B-tested SMS reminders), and **questionnaires** (dynamic forms for the app).

## Code conventions

- **Thin controllers.** Business logic goes in `app/services` (plain Ruby, `initialize` + `call` or a verb like `merge`). Queries go in `app/queries`, view logic in `app/components` or `app/presenters`.
- API payloads always go **validator → transformer → `Model.merge`**.
- Enums are string-backed (`enum status: STATUSES.zip(STATUSES).to_h`), usually with `_prefix`. Model constants are frozen.
- Metrics use `Metrics.increment / gauge / benchmark_and_gauge`. Logs are structured hashes (`Rails.logger.info(msg: "...", ...)`).
- Gate new user-facing behavior with Flipper (`Flipper.enabled?(:flag, actor)`), add the flag to `doc/wiki/feature-flags.md`, and test both states (`enable_flag(:name)`).
- I18n: dashboard strings go in `config/locales/*.yml` (per-country `en_IN.yml`, etc.), app-facing strings in `config/locales/api`.
- StandardRB 1.6.0 is the only linter, and the repo has zero inline `standard:disable` comments. Keep it that way. There's no JS/CSS linter.
- Comments are sparse and explain *why*. Match that.
- Prosopite logs N+1 queries in dev and test (it doesn't fail the build). Don't add new ones.

## Workflow

- **Jira** at https://rtsl.atlassian.net/. Name branches after the ticket key (`SIMPLEBACK-34`, `SIMPLEETH-40`, `SIMPLEBGD-24`, `SIMPLELKA-32`), optionally prefixed with your handle (`<handle>/SIMPLEBACK-33`). Older docs and the PR template still mention Shortcut (`sc-XXXX`), from before the switch, so link the Jira ticket instead.
- PR template: **Story card** (Jira link, `https://rtsl.atlassian.net/browse/<KEY>`), **Because**, **This addresses**, **Test instructions**.
- Commit messages are short imperative sentences ("Add upazilas to BD Dec 2026 SMS reminders"), with no conventional-commit prefixes.
- CODEOWNERS: `app/queries/`, `config/data/medications.yml`, and `*dr_rai*` have required reviewers.
- **Deploys** (Semaphore promotion chain):
  - A green `master` build (or `release-*` tag) deploys automatically to **sandbox + QA**.
  - **India production** and the **BD / ET / LK demo** deploys auto-promote only for `release/vNN...` branches (e.g. `release/v25.2.1`). Otherwise someone promotes them manually in Semaphore.
  - Each country's production follows its demo deploy automatically.
  - Master should always be releasable. `bin/release` (`release-*` tags) last ran in 2021, so confirm the current release practice with the team.
- The README mentions per-PR Heroku review apps (`simple-review-pr-<N>.herokuapp.com`), but that hasn't been verified recently.
- `CHANGELOG.md` is stale (2019). Don't update it.

## Gotchas

- Use `bin/rails db:setup`, not `db:migrate`, for a fresh database (old migrations get pruned).
- Different Postgres minor versions, not just major ones, produce different `db/structure.sql` output (e.g. 14.19+ adds `\restrict` lines). Check your diff for lines unrelated to your change (see `.claude/rules/database.md`).
- Tune local Postgres (PGTune), or view refreshes and seeds crawl.
- Time zones: the DB stores UTC, reporting uses the country zone, and sync timestamps use the format `%FT%T.%3NZ`.
- Every deployed environment runs `Rails.env == "production"`. `SimpleServer.env` tells them apart.
- Ruby 2.7: no hash shorthand (`{x:}`), no endless methods, no `it` block param.
- The classic autoloader is why `APIController` / `PatientAPIController` work without inflections. Don't assume Zeitwerk.
- Temporary code you shouldn't build on: `Admin::FixZoneDataController` (and the `diffy` gem it uses), and the `csv_maker` route marked "DO I KEEP THIS". The `pundit_user` methods are leftovers: authorization is custom, not Pundit.
- Don't add `mailcatcher` to the Gemfile.

## Where to find more

Area rules load automatically when you touch matching files. Read them directly if you need them earlier:

| File | Covers |
|---|---|
| `.claude/rules/sync-api.md` | Sync protocol, API auth (app users, BP Passport, OAuth), versioning, adding sync fields |
| `.claude/rules/dashboard-auth.md` | Dashboard access levels, `authorize`, Devise |
| `.claude/rules/reporting.md` | Reporting views and tables, `Reports::Repository`, caching, indicators, Dr. Rai |
| `.claude/rules/database.md` | Migrations, `structure.sql`, data migrations, large tables |
| `.claude/rules/jobs-and-messaging.md` | Sidekiq, cron, SMS providers, reminders, experiments |
| `.claude/rules/country-config.md` | What varies by country, env files, white-labelling |
| `.claude/rules/testing.md` | RSpec conventions, ratchets, reporting helpers, rswag |

Reference docs (not auto-loaded): `README.md`, `doc/arch/` (ADRs), `doc/howto/` (runbooks), `doc/wiki/` (feature flags, table lists, dedup, localization), and `/api-docs` on a running server.
