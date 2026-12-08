---
paths:
  - "app/queries/**"
  - "app/models/reports/**"
  - "app/models/reports.rb"
  - "app/models/period.rb"
  - "app/models/dr_rai/**"
  - "app/services/reports/**"
  - "app/services/dr_rai/**"
  - "app/services/refresh_reporting_views.rb"
  - "app/controllers/reports/**"
  - "app/components/reports/**"
  - "app/components/dashboard/**"
  - "app/components/progress_tab/**"
  - "app/exporters/**"
  - "app/presenters/**"
  - "app/jobs/reports/**"
  - "app/jobs/dhis2/**"
  - "app/jobs/refresh_reporting_partitioned_table_job.rb"
  - "app/jobs/refresh_base_materialized_views_job.rb"
  - "lib/tasks/reporting.rake"
  - "config/initializers/structure_dump.rb"
  - "db/views/**"
  - "spec/queries/**"
  - "spec/models/reports/**"
  - "spec/reporting_helpers.rb"
---

# Reporting pipeline (dashboard, app progress tab, exports)

This is the most complex part of the codebase. See ADRs 004, 008, 011 (superseded), 013, and 016.

## Indicators

- Key indicators: BP controlled / uncontrolled, missed visits, LTFU (lost to follow-up: no visit in 12 months), registrations, follow-ups, overdue patients, and diabetes equivalents. The definitions are documented at docs.simple.org.
- **Changes that affect how an indicator is calculated need product/design sign-off** (README "Contributing").
- Numbers must match on every surface: dashboard, downloads, app progress tab, DHIS2 export. If you change a definition, change it at the source (view or query), not in a presenter or component.
- `app/queries/` has a CODEOWNER, so reporting query changes need that review.
- **`htn_treatment_outcome_in_last_3_months`** (on `reporting_patient_states`) is the field that decides whether a patient is `controlled`, `uncontrolled`, `missed_visit`, or `visited_no_bp`. Use it for control and missed-visit numbers. **Don't use `last_bp_state`**: it only looks at the latest BP, however old, and knows nothing about missed visits.

## Country-specific exclusions

These are for **Metabase** queries only. The dashboard code doesn't apply them, so don't add them to `app/queries`, `Reports::Repository`, or the reporting views.

| Country | Rule | Filter |
|---|---|---|
| Bangladesh | Include only patients from the NHF organization | `assigned_organization_slug = 'nhf'` |
| Ethiopia | Exclude the "Other Non RTSL Facility" facilities | `assigned_facility_slug NOT LIKE '%non-rtsl%'`, or by facility name: `name NOT LIKE '%Non RTSL%'` |
| Sri Lanka | No filtering required | |

`reporting_patient_states` has `assigned_organization_slug` and `assigned_facility_slug` but no facility name column, so the name filter needs a join to `facilities`.

## How the pipeline works

- **Reporting schema:** a mix of scenic materialized views (`db/views/reporting_*`) and **month-partitioned tables** in the `simple_reporting` schema. We're partway through moving from materialized views to partitioned tables (see below).
- **Refresh:** nightly (Saturday-only in India) through `RefreshReportingViews` (`db:refresh_reporting_views`, scheduled in `config/schedule.rb`). It walks `V1_REPORTING_VIEWS` + `V2_REPORTING_VIEWS` **in order**, because later views read earlier ones. For each class it runs `refresh` (a full `REFRESH MATERIALIZED VIEW` if `materialized?`), then, if `partitioned?`, `partitioned_refresh` for each month in `get_refresh_months`. Materialized view refreshes run in `Period::REPORTING_TIME_ZONE`.
- **Model wrappers:** `app/models/reports/*` (e.g. `Reports::PatientState`, `Reports::FacilityState`, `Reports::RegionSummary`).
- **`Reports::Repository`** is the single entry point for region × period metrics (control rates, LTFU, missed visits, etc.), with Redis caching (`fetch_multi`). **New dashboard metrics go through the Repository**, not ad hoc queries. It supports month periods only.
- **Query objects:** `app/queries/`.
- **Cache warming:** `Reports::RegionCacheWarmer` runs nightly. `?bust_cache=1` bypasses the cache.
- `Scientist` experiments compare old and new query implementations.
- Time zones: anything grouped by date must run in the reporting zone (`set_reporting_time_zone` in controllers, `with_reporting_time_zone` in specs).

## Moving from materialized views to partitioned tables (in progress)

A materialized view refresh rebuilds every patient × every month from scratch, so it gets slower every month as history grows. On India's database some refreshes take most of a day, which leaves the dashboard stale or slow. Each partitioned table instead has one partition per `month_date`, built by a SQL function for a single month, and the nightly refresh rebuilds only a few recent months.

### How a partitioned table works

- `simple_reporting.<table>`: the parent table, `PARTITION BY LIST (month_date)`, with indexes on the parent. A unique index must include `month_date`.
- `simple_reporting.<table>_table_function(date)`: the old view's SQL, with `cal.month_date = $1` added where patients are joined to `reporting_months`. That filter is what makes it fast. It returns `SETOF simple_reporting.<table>`.
- `public.<table>`: a plain view, `SELECT * FROM simple_reporting.<table>`. It keeps the same name the materialized view had, so `Reports::*` models, other table functions, and Metabase queries don't change.
- `CALL simple_reporting.add_shard_to_table('<month>', '<table>')` (through `Reports::View.partitioned_refresh` or `RefreshReportingPartitionedTableJob`) runs `generate_and_attach_shard_to_table`, which drops `<table>_YYYYMMDD`, rebuilds it from the function (`CREATE TABLE … AS`), adds a `month_date` check constraint, and attaches it. Every step is logged through `simple_reporting.monitored_execute`.
- The model sets `materialized? false` and `partitioned? true`.

### Refresh strategy

- **This month** is rebuilt every night.
- **Last month** is rebuilt every other night, since that's where late-synced data from offline devices mostly lands.
- **2 to 16 months ago:** each month gets one rebuild a month, taking turns.
- **Older than ~16 months:** frozen. Only a manual refresh changes them.

The logic is in `Reports::View.get_refresh_months` / `fetch_refresh_month_for_date`.

### Status

Already partitioned (the `simple_reporting` table, the function, and the `public` wrapper view all exist; the materialized view is gone):

| Table | Model | PRs (create / drop materialized view) |
|---|---|---|
| `reporting_patient_states` | `Reports::PatientState` | #5614, #5700 / #5703 |
| `reporting_facility_monthly_follow_ups_and_registrations` | `Reports::FacilityMonthlyFollowUpAndRegistration` | #5746 / #5758 |
| `reporting_facility_states` | `Reports::FacilityState` | #5772, #5804 / #5807 |
| `reporting_overdue_patients` | `Reports::OverduePatient` | #5808 / #5811 |
| `reporting_facility_appointment_scheduled_days` | `Reports::FacilityAppointmentScheduledDays` | #5813 / #5816 |
| `reporting_patient_follow_ups` | `Reports::PatientFollowUp` | #5871 / #5874 |
| `reporting_prescriptions` | `Reports::Prescription` and `Reports::Prescriptions` (both point at the same table) | #5875 / #5878 |
| `reporting_patient_prescriptions` | none (used from Metabase) | #5769. Partitioned from the start. It isn't in `RefreshReportingViews`; a monthly cron refreshes its last 3 months |

Still materialized views:

- **`reporting_patient_visits`** (`Reports::PatientVisit`): **next to migrate**. It's the slowest refresh, and the `patient_states` and `facility_states` table functions read it.
- `reporting_patient_blood_pressures`, `reporting_patient_blood_sugars`, `reporting_overdue_calls`, `reporting_quarterly_facility_states`, `reporting_facility_daily_follow_ups_and_registrations` (the last one is also refreshed several times a day by `db:refresh_daily_follow_ups_and_registrations`).
- V1 views: `latest_blood_pressures_per_patient_per_months`, `latest_blood_pressures_per_patients`, `blood_pressures_per_facility_per_days`, `materialized_patient_summaries`.
- `latest_blood_pressures_per_patient_per_quarters` and `patient_registrations_per_day_per_facilities` are not in `RefreshReportingViews`, and no scheduled refresh for them was found.

`reporting_months` and `reporting_facilities` are plain views and don't need refreshing.

### Recipe: migrate a materialized view (two PRs, as in #5875 → #5878)

1. **PR 1, add the partitioned table alongside the materialized view.**
   - Write a migration that creates the parent table (copy the column types from `\d public.<view>`), the indexes, and `<table>_table_function(date)` with the `$1` month filter. `down` drops the function and the table.
   - Add `partitioned? true` to the model. Leave `materialized? true`, so both versions refresh while you compare them. That makes the nightly refresh *longer* for a while, so keep this phase short.
   - Add a `#partitioned?` spec and regenerate `structure.sql`.
2. **Between the PRs, in each country:**
   - Fill in history with `rake reporting:full_partitioned_refresh[<table>]`. It schedules one job per month, 45 minutes apart, so a full backfill takes days.
   - Check that each month matches the materialized view: `EXCEPT` both ways, plus row counts.
3. **PR 2, drop the materialized view.**
   - Migration: `drop_view :<view>, materialized: true`, then `CREATE VIEW public.<view> AS SELECT * FROM simple_reporting.<view>`. `down` recreates the materialized view `WITH NO DATA` plus its indexes.
   - Set `materialized? false`, and delete `db/views/<view>_vNN.sql`.
   - Change specs from `described_class.refresh` to refreshing partitions month by month.
   - Remove the view from `initial_materialized_view_refresh` in `lib/tasks/reporting.rake`.
   - Don't deploy PR 2 to a country until its backfill has finished. Ethiopia deploys separately, through Ansible.
4. Also add the table to the hardcoded list in `lib/tasks/scripts/move_region.rb` (`refresh_partitioned_tables_historically`), placed after the tables it reads from. That list is currently missing `reporting_patient_follow_ups` and `reporting_prescriptions`.

### How partitioned tables behave differently (check these when you touch them)

- **Old months are frozen** (see "Refresh strategy"). Late-synced data for months older than about 16 months doesn't show up until someone runs `reporting:refresh_partitioned_table[<table>,N]` or `full_partitioned_refresh`. Indicators for those months are therefore fixed at the last refresh, so check with product before changing this.
- **Refresh order still matters.** Table functions read upstream tables through `public.*` for the same `month_date`, so a month has to be refreshed upstream before it's refreshed downstream. `RefreshReportingViews` keeps that order, but ad hoc backfills and `move_region.rb` have to follow it too.
- **Time zone.** Table functions group dates into months with `current_setting('TIMEZONE')`. Materialized view refreshes ran `SET LOCAL TIME ZONE` (`Refreshable#refresh_view`), but `partitioned_refresh` doesn't, so specs set it themselves (see `refresh_partitions_between` in `spec/models/reports/prescription_spec.rb`).
- **A month is missing while it rebuilds.** The refresh drops the month's partition, rebuilds it, then attaches it, so queries for that month return nothing until it's attached again.
- **Partition tables are excluded from `structure.sql`** by `config/initializers/structure_dump.rb` (names ending in a date suffix). Only the parent table, function, and wrapper view should appear in a diff.
- **Don't `UPDATE` a partitioned table in a migration.** It can run past the 1-hour Semaphore deploy timeout (#5749). Change the table function, then run `full_partitioned_refresh`.
- **Specs:** call `described_class.partitioned_refresh(month)` for each month the spec needs (`ReportingHelpers.get_refresh_months_between_dates`), refreshing upstream tables first, or stub `get_refresh_months`. `RefreshReportingViews.call` only fills recent months.

## Dr. Rai

Quarterly indicator targets and action plans per facility. `doc/howto/dr_rai.md` is the source of truth (there's no ADR). Indicators are STI subclasses of `DrRai::Indicator`, targets are STI subclasses of `DrRai::Target`, and periods are quarters (`Q2-2024`). `*dr_rai*` files have a CODEOWNER.

## Recipe: add or change a reporting view

New reporting tables that hold one row per patient (or facility) per month should be partitioned from the start (like `reporting_patient_prescriptions`), not added as new materialized views. To change an already-partitioned table, write a migration that replaces its `_table_function`, then backfill with `full_partitioned_refresh`. The steps below apply to the materialized views that remain.

1. `bin/rails g scenic:view <name>` (or a new version of an existing view) → edit `db/views/<name>_vNN.sql`. Filter `deleted_at IS NULL` explicitly, because views don't get the default scope.
2. Add or update the `Reports::*` model, and the refresh ordering in `RefreshReportingViews`.
3. Write specs that call `refresh_views` (see `.claude/rules/testing.md`).
4. Commit the migration and the regenerated `db/structure.sql`.
