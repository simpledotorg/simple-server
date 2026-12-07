# CLAUDE.md — Simple Server

Context for AI coding agents (and humans) working in this repo. Read this before making changes.

## What this is

Simple Server is the backend for [Simple](https://simple.org). It serves three clients:

- **Simple app** ([Play Store](https://play.google.com/store/apps/details?id=org.simple.clinic), package `org.simple.clinic`, source: [simple-android](https://github.com/simpledotorg/simple-android)): a free, offline-first Android app that healthcare workers in public health systems use to register, track, and treat patients with **hypertension** (and diabetes). This is the main API client, through the `/api/v3` and `/api/v4` sync endpoints.
- **BP Passport app** ([Play Store](https://play.google.com/store/apps/details?id=org.simple.bppassport), package `org.simple.bppassport`): a patient-facing app. Patients log in with the ID on their BP Passport card and see their own records. It uses the patient API (`Api::V4::PatientController`, see Authentication below).
- **Simple Dashboard**: a web app served from this repo, which program managers use for reports, facility and user administration, and overdue-patient call lists.

It runs as **separate deployments per country** (India, Bangladesh, Ethiopia, Sri Lanka, plus demo, sandbox, and QA). Each deployment has its own database, config, and SMS provider. The code is open source and a verified Digital Public Good.

**The data is real patient health data (PHI) from government health programs.** Correctness, privacy, and backwards compatibility with apps already in the field matter more than speed.

## Tech stack

| Area | What's used |
|---|---|
| Language / framework | **Ruby 2.7.8**, **Rails 6.1.7.x** with `load_defaults 5.1` and the classic autoloader (all old; don't use syntax or APIs from newer versions) |
| Database | **PostgreSQL 14**. Schema is `db/structure.sql` (`schema_format = :sql`), **not** `schema.rb`. Uses `ltree` (region paths), `pg_search`, materialized views, and partitioned tables |
| DB views | `scenic` gem. SQL lives in `db/views/<name>_vNN.sql` |
| Data migrations | `data_migrate` gem: `db/data/*.rb`, tracked in `db/data_schema.rb` |
| Background jobs | **Sidekiq** (+ `sidekiq-throttled`, `sidekiq-unique-jobs`) on Redis. Cron via the **`whenever`** gem (`config/schedule.rb`), which is country- and time-zone-aware |
| Cache | Redis (`Rails.cache`), used heavily for dashboard reports |
| Auth | Devise + devise_invitable (dashboard admins), custom token auth (mobile app), Doorkeeper OAuth2 client-credentials (external integrations) |
| Feature flags | **Flipper** (ActiveRecord adapter). UI at `/flipper` (power users only) |
| API docs | **rswag**: Swagger generated from request specs into `swagger/v3`, `swagger/v4`, and served at `/api-docs` |
| Frontend | Server-rendered ERB, **ViewComponent** (`app/components`), Bootstrap 4/5, jQuery, Chart.js, Webpacker 6 rc (`app/javascript`) + Sprockets (`app/assets`) |
| JSON | `jbuilder` views, `Oj` for hot paths (sync) |
| Observability | Sentry, Datadog statsd, Prometheus exporter (`lib/metrics.rb`), Ougai/Lograge JSON logs, custom `Traceability` spans in sync |
| SMS / voice | Twilio (+ WhatsApp), BSNL (India), AlphaSMS (Bangladesh), Mobitel (Sri Lanka), Exotel (India phone masking and whitelisting) |
| Integrations | DHIS2 export (`app/jobs/dhis2`), CPHC migration (India), FHIR / OpenSRP one-offs (`app/services/one_off`) |
| CI/CD | **Semaphore** (`.semaphore/`): StandardRB + RSpec (32-way parallel) → Docker build → deploy. Sandbox, QA, India, Bangladesh and Sri Lanka deploy through **Argo CD** (`script/argocd_deployment.sh`). **Ethiopia deploys through Ansible** (`simple-standalone` repo). GitHub Actions are only used for stale bot, mobile review builds, and the deploy manifest. Capistrano config is still present, but no pipeline deploys with it. Some howtos still use `cap <env> deploy:rake` to run rake tasks remotely, and `cap sandbox db:pull` copies sandbox data locally. Heroku review apps are mentioned in the README (status unverified) |

## Repo map

```
app/
  controllers/
    api/v3/, api/v4/      Mobile-app API (sync + misc). Base: APIController
    api/manifests_...     /api/manifest.json — tells the app which country endpoints exist
    admin/                Dashboard admin CRUD (facilities, users, protocols, region moves, dedup...)
    reports/              Dashboard reports (regions, progress, patient lists)
    my_facilities/        "My facilities" dashboard views, drug stocks
    webview/              HTML pages rendered inside the Android app
    dr_rai/               Dr. Rai action plans
    concerns/api/v3/      Sync mixins (SyncToUser, SyncEncounterObservation, RetroactiveDataEntry)
  models/                 ActiveRecord models; reports/ = reporting matview models + Repository
  models/concerns/        Mergeable (sync conflict resolution), Observeable, PatientReportable...
  services/               Plain Ruby service objects (MergePatientService, messaging/, reports/...)
  queries/                Reporting SQL/AR query objects (CODEOWNER: reporting queries need review)
  transformers/api/vN/    Convert API payload <-> DB attributes (e.g. created_at <-> device_created_at)
  validators/api/vN/      Payload validators (JSON-schema based) for sync_from_user
  schema/api/             JSON schema definitions; source for both validation AND swagger docs
  components/             ViewComponents (dashboard/, reports/, progress_tab/)
  jobs/                   Sidekiq jobs/workers
  exporters/              CSV/XLSX report exports
lib/
  tasks/                  Rake tasks (lots of operational/one-off tasks)
  seed/                   Seed data generator (SEED_TYPE=small|medium|large|profiling)
  traceability/, metrics.rb, json_logger.rb, log_friend.rb
config/
  initializers/country_config.rb   Per-country config (time zone, SMS channel, genders, states...)
  data/                   Canonical medications, states, DHIS2 mappings, drug lookup tables
  schedule.rb             Cron (whenever)
  routes.rb
db/
  structure.sql           Authoritative schema
  migrate/                Old migrations get periodically pruned; use db:setup for fresh DBs
  data/                   Data migrations (data_migrate)
  views/                  Scenic view SQL, versioned
doc/
  arch/                   ADRs (001–023). Read the relevant ADR before touching that area
  howto/                  Operational guides (moving patients/regions, OAuth apps, Dr. Rai, PHI...)
  wiki/                   Feature flags list, dedup, sync boundaries, table lists, localization
spec/                     RSpec (~460 files), mirrors app/ layout; spec/api = rswag specs
swagger/                  Generated API docs — regenerate, don't hand-edit
.env.*                    Per-environment / per-country config (.env.IN, .env.BD, .env.ET, .env.LK...)
```

## Common commands

```bash
bin/setup                                  # first-time setup (needs postgres@14, redis, rbenv, yarn)
foreman start -f Procfile.dev              # rails + sidekiq + whenever (trial)
bundle exec rails server                   # or run them individually
bundle exec sidekiq

bin/rspec                                  # full suite (slow; prefer targeted runs)
bin/rspec spec/models/patient_spec.rb      # single file
bin/rspec spec/models/patient_spec.rb:42   # single example
bin/guard                                  # watch mode

bundle exec standardrb                     # lint (CI fails on any offense)
bundle exec standardrb --fix               # autofix

bundle exec rake docs                      # regenerate swagger from spec/api (rswag)

bin/rails db:setup                         # fresh DB from structure.sql (NOT db:migrate)
bin/rails db:migrate                       # also runs/updates structure.sql
bin/rails data:migrate                     # data migrations (data_migrate)
bin/rails db:reset                         # drop, recreate, seed, refresh matviews
SEED_TYPE=medium bin/rails db:reset
bin/rails get_user_credentials             # headers for testing API/webviews locally
bin/rails 'create_admin_user[name,email,password]'
```

The local dev dashboard login after docker setup is `admin@simple.org` / `Resolve2SaveLives`. Seeds create several admins too.

## Core domain concepts

- **Patient** plus clinical records: `BloodPressure`, `BloodSugar`, `PrescriptionDrug`, `MedicalHistory`, `Appointment`, `CvdRisk`, `PatientAttribute`, `PatientScore`, `CallResult`, `Teleconsultation`, `QuestionnaireResponse`. A patient has `PatientPhoneNumber`, `PatientBusinessIdentifier` (e.g. the "BP Passport" card ID, Bangladesh SHR ID), and an `Address`.
- **Encounter / Observation**: BPs and blood sugars are attached to an `Encounter` (patient + facility + day) through polymorphic `Observation`s. See `SyncEncounterObservation`.
- **User** is a single model (ADR 009) for both:
  - **App users** (nurses/healthcare workers): authenticate by phone number + PIN (`PhoneNumberAuthentication`), need `sync_approval_status` = allowed.
  - **Dashboard admins**: authenticate by email via Devise (`EmailAuthentication`), with an `access_level`.
- **Region hierarchy** (ADR 012), stored with Postgres `ltree` paths: `root → organization → state → district → block → facility`. The legacy models `Organization → FacilityGroup → Facility` still exist and are linked to regions via `region.source`. FacilityGroup is effectively a district. Many records still reference `facility_id`. **Both models are live, so keep them consistent** (`RegionsIntegrityCheck`, `doc/howto/move-*`).
- **Protocol / ProtocolDrug**: the treatment protocol (drug steps) assigned to a facility group.
- **Medications** canonical list: `config/data/medications.yml` (CODEOWNER-reviewed).
- **Period** (`app/models/period.rb`): month/quarter value objects that all reporting runs on. `Period::REPORTING_TIME_ZONE` is the country's time zone.
- **Key indicators**: BP controlled / uncontrolled, missed visits, LTFU (lost to follow-up, no visit in 12 months), registrations, follow-ups, overdue patients. The definitions are documented at docs.simple.org. **Changes that affect indicators need product/design sign-off** (see README "Contributing").
- **Dr. Rai**: quarterly indicator targets + action plans per facility. See `doc/howto/dr_rai.md` (source of truth, no ADR).
- **Experimentation**: A/B tests for patient SMS reminders (ADR 017/019, `doc/wiki/running-ab-experiments.md`). Country-specific reminder campaigns are often set up through data migrations in `db/data/`.
- **Questionnaires**: dynamic forms delivered to the app (ADR 020) for monthly screening, supplies, and drug stock reports.

## Critical components

### 1. Mobile sync API (`/api/v3`, `/api/v4`) — highest blast radius

The Android app is **offline-first** and talks to the server almost entirely through **sync endpoints** (ADR 001):

- `POST /api/vN/<resource>/sync` (**sync_from_user**): the app pushes batches of records. Each record is validated (`Api::VN::*PayloadValidator`), transformed (`Api::VN::*Transformer.from_request`), and merged using `Mergeable.merge`. Conflict resolution is **last-write-wins on `device_updated_at`**. Merge statuses are `:new / :updated / :identical / :old / :discarded / :invalid`. Records soft-deleted on the server stay discarded (ADR 006). Validation errors are returned per record in `{errors: [...]}` with HTTP 200, not as a failed request.
- `GET /api/vN/<resource>/sync` (**sync_to_user**): the app pulls records updated since a base64 JSON `process_token`. Records from the current facility are prioritized, then the rest of the user's **sync region** (a block or facility group, ADR 014). A changed `X-RESYNC-TOKEN` or sync region forces a full resync. `Api::V3::SyncToUser` is marked **performance-critical**. Be careful refactoring it.
- Base class: `APIController` → `Api::V3::SyncController`. Sync controllers implement `merge_if_valid`, `transform_to_response`, and strong params. Look at `Api::V3::BloodPressuresController` for a canonical example.
- **IDs are client-generated UUIDs.** Timestamps from the device map to `device_created_at` / `device_updated_at`. Server `created_at`/`updated_at` are separate.
- **Versioning (ADR 003):** apps in the field run old versions for a long time. **Never make breaking changes to an existing endpoint or payload schema.** Adding optional fields or new endpoints is fine. Breaking changes need a new API version. v1/v2 return 410. v4 adds endpoints alongside v3 rather than replacing it. Both are live.
- JSON schemas in `app/schema/api/` drive **both** request validation and the Swagger docs. When you change a payload, update the schema, the validator, the transformer, the strong params, and the rswag spec in `spec/api/`, then regenerate the docs.
- Every sync read/write is audit-logged (`AuditLog.merge_log`, `AuditLog.create_logs_async`).

### 2. Authentication and authorization

| Client | Mechanism | Where |
|---|---|---|
| Mobile app user | `Authorization: Bearer <access_token>` + `X-USER-ID` + `X-FACILITY-ID` headers (optionally `X-SYNC-REGION-ID`, `X-RESYNC-TOKEN`, `X-TIMEZONE-OFFSET`). Token compared with `secure_compare`. Facility must belong to user's facility group; user must be sync-approved | `APIController` |
| Login / OTP | Phone + PIN login, OTP via SMS, PIN reset → requires re-approval | `Api::V3::LoginsController`, `UsersController`, `PhoneNumberAuthentication` |
| Patient, **BP Passport app only** | `POST /api/v4/patient/activate` with the BP Passport ID (a `PatientBusinessIdentifier` of type `simple_bp_passport`) sends an OTP by SMS to the patient's mobile number. `POST /api/v4/patient/login` with the OTP returns an access token (`PassportAuthentication`). Later requests send `Authorization: Bearer <token>` + `X-PATIENT-ID`. This auth is completely separate from healthcare-worker (`User`) auth, so never mix the two | `PatientAPIController`, `Api::V4::PatientController`, `PassportAuthentication` |
| External systems (bulk import API) | Doorkeeper OAuth2 **client_credentials**, 8h tokens, `MachineUser` | `config/initializers/doorkeeper.rb`, ADR 021, `doc/howto/setup_new_oauth_applications.md` |
| Dashboard admin | Devise email/password + invitations | `EmailAuthentications::*`, `AdminController` |

**Dashboard authorization** (`012-simplified-user-permissions.md`, which supersedes 010) is custom and **not Pundit**, even though a `pundit_user` method is left over:

- `UserAccess` with access levels `manager`, `viewer_all`, `viewer_reports_only`, `call_center`, `power_user`. Actions are `:view_reports`, `:view_pii`, `:manage`, `:manage_overdue_list`.
- Access is granted on Organization / FacilityGroup / Facility and flows down to children (`Access`, `RegionAccess`).
- Controllers call `authorize { current_admin.accessible_facilities(:manage).find(...) }`, or something similar. `AdminController` has `after_action :verify_authorization_attempted`, so **every admin action must call `authorize`** or it raises `AuthorizationNotPerformedError`. Power users bypass the checks.
- Scope queries through `current_admin.accessible_*` methods. Never use bare `Model.find(params[:id])` in dashboard controllers.
- `/sidekiq` and `/flipper` are restricted to power users.

Rate limiting: `rack-attack` (`config/initializers/rate_limiter.rb`).

### 3. Reporting pipeline (dashboard + app progress tab)

This is the most complex part of the codebase. See ADRs 004, 008, 011, 013, and 016.

- **Reporting schema**: materialized views (`db/views/reporting_*`) and, more recently, **partitioned tables** (`reporting_patient_follow_ups`, `reporting_prescriptions`; refreshed by month via `RefreshReportingPartitionedTableJob` / `Reports::View.partitioned_refresh`). These are refreshed nightly (weekly on Saturday in India) by `RefreshReportingViews` / `db:refresh_*` rake tasks in `config/schedule.rb`. Refreshes run in `Period::REPORTING_TIME_ZONE`.
- **Model wrappers**: `app/models/reports/*` (e.g. `Reports::PatientState`, `Reports::FacilityState`, `Reports::RegionSummary`).
- **`Reports::Repository`** is the single entry point for region × period metrics (control rates, LTFU, missed visits, etc.), with Redis caching (`fetch_multi`). Callers shouldn't care where the numbers come from. **New dashboard metrics should go through the Repository**, not ad hoc queries.
- **Query objects**: `app/queries/` (CODEOWNER review required for reporting queries).
- **Cache warming**: `Reports::RegionCacheWarmer` runs nightly. `?bust_cache=1` on dashboard URLs bypasses the cache.
- `Scientist` experiments are used to compare old and new query implementations.
- Dashboard numbers must match across every surface (dashboard, downloads, progress tab, DHIS2 export). If you change a definition, change it at the source (view or query), not in a presenter.

### 4. Background jobs and scheduling

- Sidekiq queues are configured in `config/sidekiq.yml` (Heroku: `config/sidekiq-heroku.yml`). Jobs live in `app/jobs`. Both `ApplicationJob` (ActiveJob) and raw `Sidekiq::Worker` classes exist.
- Cron is in `config/schedule.rb`. Times are converted from the country time zone, and many entries are gated by `CountryConfig.current_country?(...)` and `SimpleServer.env.production?`.
- Key jobs: appointment reminders (`AppointmentNotification::*`, `NotificationDispatchService`), audit log creation, matview refresh, DHIS2 export, Exotel whitelisting, CPHC migration, bulk import (`BulkApiImportJob`), patient import.
- **Data migrations / backfills** (ADR 007): split the work into small, idempotent units, one job per record or batch. Never run long-blocking work inline in a migration.

### 5. Messaging (patient reminders and OTPs)

- `app/services/messaging/{twilio,bsnl,alpha_sms,mobitel}` share the `Messaging::Channel` interface. The channel used per country comes from `CountryConfig[:appointment_reminders_channel]`.
- Delivery status is tracked in `*DeliveryDetail` models (polymorphic through `Communication`).
- Messages only go to patients with `reminder_consent: granted`, and only inside the messaging window (unless the `disregard_messaging_window` flag is set).
- Message templates/strings: `config/locales/notifications`, translated through Transifex (`.transifex/`, `doc/wiki/transifex-localization.md`).

### 6. Multi-country configuration

- `DEFAULT_COUNTRY` selects a `CountryConfig::CONFIGS` entry (IN, BD, ET, LK, US, UK). It drives the time zone, SMS country code, supported genders, states list, dashboard locale, SMS channel, and facility sizes.
- `.env.<COUNTRY>` files hold country defaults. A deployment's own env overrides them, not the other way around (a recent change).
- `SimpleServer.env` (`SIMPLE_SERVER_ENV`: development, sandbox, qa, production, demo, ...) is distinct from `Rails.env`. Use it for "is this real production".
- White-labelling: `APPLICATION_BRAND_NAME`, `config/initializers/whitelabel.rb`, `doc/howto/whitelabel.md`.
- **When you write logic, ask: does this behave correctly in every country?** Time zones (Ethiopia also has its own calendar: `EthiopiaCalendarUtilities`), genders, and region levels (not every country uses blocks or zones) all vary.

### 7. Patient data safety

- **Soft deletes everywhere**: `ApplicationRecord` includes `Discard::Model` with `discard_column = :deleted_at` and `default_scope { kept }`. Use `discard`, not `destroy`, for synced data. Use `with_discarded` when you need deleted rows. Remember the default scope when writing raw SQL or views (filter `deleted_at IS NULL`).
- PHI lives in `patients` (name, DOB), `patient_phone_numbers`, `addresses`, `patient_business_identifiers`, and some `users` columns. Never log PHI. `config/initializers/filter_parameter_logging.rb` has a spec (`spec/requests/filter_parameter_logging_spec.rb`), so add new sensitive params there.
- `RequestStore[:readonly]` can make records read-only for a request.
- Patient deduplication / merge: `app/services/patient_deduplication`, `doc/wiki/deduplication.md`.
- Anonymized exports: `data-anonymization`, `Patient::ANONYMIZED_DATA_FIELDS`.

## Code style and quality standards

### Enforced by tooling

- **StandardRB 1.6.0** (`.standard.yml`) is the only linter. **CI fails on any offense.** Run `bundle exec standardrb --fix` before committing. There's no RuboCop config, and nobody uses inline `standard:disable` comments (there are zero in the repo). Keep it that way.
- Notable Standard style: double quotes, no trailing commas in multiline literals, `{ }` vs `do/end` per Standard's rules, hash shorthand not available (Ruby 2.7).
- No JS/CSS linter is configured.

### Enforced by tests ("ratchets", `spec/rachets/`)

- **`let!` is ratcheted down.** Adding a new `let!` fails CI. Prefer local variables or plain helper methods in specs (thoughtbot's "Let's Not"). If you remove one, lower `expected_usages` in `spec/rachets/lets_not_spec.rb`.
- New usages of the deprecated `prior_heart_attack_boolean` / `prior_stroke_boolean` fail CI.
- **Prosopite N+1 detection** wraps every request outside production (`ApplicationController#n_plus_one_detection`). New N+1 queries will surface in dev and test.
- `:focus` specs fail on CI.
- `AdminController` raises if an action doesn't call `authorize`.

### Conventions observed in the code

- **Thin controllers.** Business logic goes in `app/services` (plain Ruby objects, usually `initialize` + `call`, or a verb like `merge`). Query logic goes in `app/queries`. View logic goes in `app/components` (ViewComponent) or `app/presenters`.
- API payload handling is always **validator → transformer → `Model.merge`**. Follow the same pattern for new sync resources.
- Use namespaced constants for API classes (`Api::V3::...`, `Api::V4::...`). Top-level base controllers are spelled `APIController` / `PatientAPIController`. This works because the app uses the **classic autoloader** (`config.load_defaults 5.1`, not Zeitwerk). Don't assume Zeitwerk semantics.
- Enums are string-backed (`enum status: STATUSES.zip(STATUSES).to_h`), usually with `_prefix`.
- Model constants are frozen arrays/hashes (`STATUSES`, `DELETED_REASONS`).
- Emit metrics with `Metrics.increment / gauge / benchmark_and_gauge` (`lib/metrics.rb`) and log structured hashes (`Rails.logger.info(msg: "...", ...)`).
- Gate new user-facing behavior behind Flipper (`Flipper.enabled?(:flag, actor)`) and **add it to the table in `doc/wiki/feature-flags.md`**. In specs, use `FlipperHelpers` (`enable_flag(:name)`).
- I18n: dashboard strings go in `config/locales/*.yml` (per-country `en_IN.yml`, etc.). App-facing API strings go in `config/locales/api`.
- Comments are sparse and explain *why* (e.g. "performance-critical code, be careful while refactoring"). Match that.

### Testing

- **RSpec** with FactoryBot (`spec/factories`), Shoulda matchers, Timecop/`travel_to`, WebMock, `rspec-sidekiq`, Capybara (feature specs, page objects in `spec/pages`), ViewComponent test helpers.
- Specs mirror `app/` (`spec/models`, `spec/services`, `spec/queries`, `spec/controllers`, `spec/requests`, `spec/components`, ...). `spec/api/` holds **rswag** specs that also generate the Swagger docs.
- Transactional fixtures. A root `Region` is created `before(:all)`, and `RefreshReportingViews` runs `before(:suite)`. Reporting specs often call `refresh_views` and `with_reporting_time_zone { ... }` (see `spec/reporting_helpers.rb`, `reporting_spec: true`).
- Shared examples live in `spec/**/shared_examples/` (e.g. `"a record that validates device timestamps"`, `"a record that is deletable"`).
- Every behavior change needs a spec. For sync endpoints, cover the validator, transformer, controller/request, and rswag spec.
- Parallel tests: `parallel_tests` locally, `rspec_booster` on CI. The test DB name is suffixed with `TEST_ENV_NUMBER`.

## Workflow and process

- **Branch from `master`.** The Semaphore promotion chain (`.semaphore/`) works like this:
  - Tests pass → Docker build → **sandbox + QA deploy automatically** on every green `master` build (or `release-*` tag).
  - **India production** and the **Bangladesh / Ethiopia / Sri Lanka demo** deploys auto-promote only for `release/vNN...` branches (e.g. `release/v25.2.1`). Otherwise someone promotes them manually in Semaphore.
  - Each country's **production** deploy auto-promotes from its demo deploy (BD, ET, LK).
  - So a merge to `master` goes to sandbox/QA straight away and to production at the next release promotion. Master should always be releasable.
- Releases: `bin/release` creates a `release-*` tag (the last such tag is from 2021, so release branches seem to be the current practice; confirm with the team). Post the changelog in #releases.
- Issue tracking is **Jira** at https://rtsl.atlassian.net/ (ticket URLs look like `https://rtsl.atlassian.net/browse/SIMPLEBACK-34`). Branches are named after the ticket key (e.g. `SIMPLEBACK-34`, `SIMPLEETH-40`, `SIMPLEBGD-24`, `SIMPLELKA-32`), sometimes prefixed with the author's handle (`<handle>/SIMPLEBACK-33`). Older docs and the PR template still mention Shortcut (`sc-XXXX`, app.shortcut.com) from before the switch to Jira, so link the Jira ticket instead.
- PR template (`PULL_REQUEST_TEMPLATE.md`): **Story card** (link the Jira ticket, `https://rtsl.atlassian.net/browse/<KEY>`), **Because**, **This addresses**, **Test instructions**.
- Commit messages: short imperative sentence, e.g. "Add upazilas to BD Dec 2026 SMS reminders" or "Fix standardrb violation: ...". No conventional-commit prefixes are enforced.
- CODEOWNERS: `app/queries/` (reporting), `config/data/medications.yml`, and `*dr_rai*` files have required reviewers.
- Every PR gets a Heroku review app at `simple-review-pr-<N>.herokuapp.com`. A mobile APK pointing at it can be built through the "Mobile Review App Build" GitHub Action.
- `CHANGELOG.md` is **stale** (last updated 2019). Don't update it.
- Dependabot is enabled.

## How to make common changes

**Add a DB migration**
1. `bin/rails g migration ...`, then `bin/rails db:migrate`. Commit both the migration **and** the regenerated `db/structure.sql`.
2. Large tables (patients, blood_pressures, encounters, observations, audit logs) are big in production. Add indexes `concurrently` (with `disable_ddl_transaction!`) and avoid table-rewriting defaults.
3. Never edit or rely on very old migrations. They are pruned periodically.

**Add or change a reporting view**
1. `bin/rails g scenic:view <name>` (or `--replace`/new version) → edit `db/views/<name>_vNN.sql`.
2. Add or update the `Reports::*` model, the refresh ordering in `RefreshReportingViews`, and the specs that use `refresh_views`.

**Add a data migration (backfill, SMS campaign setup, etc.)**
1. `bin/rails g data_migration <name>` → `db/data/`. Also bump the version in `db/data_schema.rb`. It is easy to forget and has needed follow-up commits before.
2. Make it idempotent and country-guarded (`CountryConfig.current_country?`, `SimpleServer.env.production?`). Hand large work off to Sidekiq (ADR 007).

**Add a new sync resource or field**
1. Migration + model (`include Mergeable`, device timestamps, `deleted_at`).
2. JSON schema in `app/schema/api/vN/`, `PayloadValidator`, `Transformer`, controller (inherit from `Api::VN::SyncController` / `Api::V3::SyncController`), routes.
3. Request + rswag specs in `spec/api/vN/`, then `bundle exec rake docs`.
4. Keep it backwards compatible. New fields must be optional for older app versions.

**Add a feature flag**: use `Flipper.enabled?(:my_flag)`, document it in `doc/wiki/feature-flags.md`, and cover both states in specs.

## Gotchas

- Use `bin/rails db:setup`, **not** `db:migrate`, for a fresh database.
- Tune local Postgres (PGTune). Matview refreshes and seeds are slow otherwise.
- `default_scope { kept }` on every model means joins and `count`s silently exclude soft-deleted rows. Raw SQL and views must handle `deleted_at` explicitly.
- Time zones: reporting uses the country zone, the DB stores UTC, and sync timestamps use the format `%FT%T.%3NZ`. Use `with_reporting_time_zone` / `set_reporting_time_zone` for anything grouped by date.
- There are only `development`, `test`, `profiling`, and `production` Rails envs, so every deployed environment (sandbox, QA, demo, prod) runs with `Rails.env.production?` true. Use `SimpleServer.env.production?` (from `SIMPLE_SERVER_ENV`) for "real" production.
- Some routes and controllers are explicitly temporary (`Admin::FixZoneDataController`, a `csv_maker` route marked "DO I KEEP THIS"). Don't build on them.
- `diffy` exists only for `FixZoneDataController`.
- Don't add `mailcatcher` to the Gemfile (README).
- The `skip_api_validation` flag disables JSON-schema validation in production for performance. Model validations and `Mergeable` still run.
- Ruby 2.7: no hash shorthand (`{x:}`), no endless methods, no `it` block param, and pattern matching is limited.

## Further reading (in repo)

- `README.md`: setup, seeds, review apps, Android local setup (ngrok)
- `doc/arch/`: ADRs. Start with 001 (sync), 003 (API versioning), 007 (data migrations), 009 (single user model), `012-simplified-user-permissions` (permissions; supersedes 010), `012-regions` (regions), 013/016 (reporting), 014 (region-level sync), 021 (OAuth)
- `doc/wiki/feature-flags.md`, `doc/wiki/master-table-list.md`, `doc/wiki/transaction-tables-list.md`
- `doc/howto/`: operational runbooks
- `/api-docs` on a running server
