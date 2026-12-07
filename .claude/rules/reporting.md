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

## How the pipeline works

- **Reporting schema:** materialized views (`db/views/reporting_*`, scenic) and, more recently, **partitioned tables** (`reporting_patient_follow_ups`, `reporting_prescriptions`, refreshed by month via `RefreshReportingPartitionedTableJob` / `Reports::View.partitioned_refresh`).
- **Refresh:** nightly (Saturday-only in India) through `RefreshReportingViews` / `db:refresh_*` rake tasks scheduled in `config/schedule.rb`. Refreshes run in `Period::REPORTING_TIME_ZONE`.
- **Model wrappers:** `app/models/reports/*` (e.g. `Reports::PatientState`, `Reports::FacilityState`, `Reports::RegionSummary`).
- **`Reports::Repository`** is the single entry point for region × period metrics (control rates, LTFU, missed visits, etc.), with Redis caching (`fetch_multi`). **New dashboard metrics go through the Repository**, not ad hoc queries. It supports month periods only.
- **Query objects:** `app/queries/`.
- **Cache warming:** `Reports::RegionCacheWarmer` runs nightly. `?bust_cache=1` bypasses the cache.
- `Scientist` experiments compare old and new query implementations.
- Time zones: anything grouped by date must run in the reporting zone (`set_reporting_time_zone` in controllers, `with_reporting_time_zone` in specs).

## Dr. Rai

Quarterly indicator targets and action plans per facility. `doc/howto/dr_rai.md` is the source of truth (there's no ADR). Indicators are STI subclasses of `DrRai::Indicator`, targets are STI subclasses of `DrRai::Target`, and periods are quarters (`Q2-2024`). `*dr_rai*` files have a CODEOWNER.

## Recipe: add or change a reporting view

1. `bin/rails g scenic:view <name>` (or a new version of an existing view) → edit `db/views/<name>_vNN.sql`. Filter `deleted_at IS NULL` explicitly, because views don't get the default scope.
2. Add or update the `Reports::*` model, and the refresh ordering in `RefreshReportingViews`.
3. Write specs that call `refresh_views` (see `.claude/rules/testing.md`).
4. Commit the migration and the regenerated `db/structure.sql`.
