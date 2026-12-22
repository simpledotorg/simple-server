# Dashboard performance instrumentation plan

Jira: [SIMPLE-345](https://rtsl.atlassian.net/browse/SIMPLE-345)

## TL;DR

### Goals

- Target: p95 server time ≤ 1s per `controller#action`, per country, weekly.
- Measure baseline now with no code: just Loki queries on lograge

### Fix problems

- Drop the `path` label: one series per URL, and URLs carry identifiers.
  - Fix any broken Grafana elements.
- Start the `prometheus_exporter` collector with `--histogram` (`container-deployment` + Ethiopia Ansible). Today's Summary can't be combined across pods and has no p95. Rewrite Grafana panels to `histogram_quantile()`.
- Histogram buckets top out at 10s. Use Loki for very slow pages.
- `benchmark_and_gauge` → `benchmark_and_histogram`. A gauge keeps only the last value.

### Measure

- Wrap and time reporting query calls
- DB owners: `pg_stat_statements` + slow-query log.
- Measure for 1–2 weeks before committing to the target. Set interim steps (e.g. 10s → 3s → 1s) for pages far over it.
- Grafana dashboards based on Prometheus metrics
  - P95 duration per controller#action over the last 14 days
  - P95 duration and db per controller#action for a slow action, daily over the last 14 days

### Improve

- Root-cause the 3 slowest pages.
  - Identify the slowest pages
  - Identify if DB is the problem
  - Check PG stat statements to confirm
  - Fix

### Next steps

- Delete dead Datadog leftovers
- Set `X-Request-Start` at ingress so queue time is recorded.
- Cache hit/miss counters to Prometheus, not just logs.
- Sentry tracing, opt-in per deployment.
- Browser timing: separate target, separate work.
- Sync API: separate target, separate investigation.

## The target

Make it about server time, per page, at a percentile:

> **p95 server response time ≤ 1s for every dashboard page (`controller#action`), measured weekly per country.**

- Use **p95, not the average.** The slow tail is what people complain about.
- Measure **per `controller#action`**, so you can tell which pages are slow rather than "the dashboard is slow".
- Track **browser time separately**: JS, Chart.js and assets. Something like full load ≤ 3s. It's a separate problem with separate fixes.
- Measure for 1–2 weeks before committing to the number. If p95 is 20s today, set interim steps (5s → 2s → 1s) so the team can see progress.
- Sync API requests get their own target and investigation.

## What the current instrumentation actually does

A lot is already collected, but some of it is wrong or missing in ways that matter here:

| What                                                                                | Status                      | Notes                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| ----------------------------------------------------------------------------------- | --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **Per-request timing** (`SimplePrometheusMiddleware`, `lib/prometheus_middleware/`) | ✅ Exists, ⚠️ two problems  | The `prometheus_exporter` 2.1.0 middleware already records `http_request_duration_seconds`, **`http_request_sql_duration_seconds`**, **`http_request_redis_duration_seconds`** and `http_requests_total`, labelled by `controller`/`action`. That covers most of "time in DB" already.                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| ↳ Problem 1: metric type                                                            | ❌                          | The default aggregation is a **Summary**. Its quantiles are computed separately in each exporter process and can't be combined across pods, so a p95 across a country isn't possible. The aggregation type is chosen by the **collector process**, not the app: start the `prometheus_exporter` collector with `--histogram`. That's a deployment change (`container-deployment`, plus Ethiopia's Ansible setup), not a change in this repo. Any Grafana panel that reads `quantile` labels off these metrics has to switch to `histogram_quantile()`. Custom metrics sent through `Metrics.histogram` are already histograms, whatever the flag. The Summary's quantiles are `0.99, 0.9, 0.5, 0.1, 0.01`, so there's no p95 even within a single pod. |
| ↳ Problem 2: `path` label                                                           | ❌                          | `custom_labels` adds the raw `PATH_INFO`, which includes region slugs, IDs and so on. That creates a new time series for every URL (a cardinality blow-up), and URLs can carry identifiers. `controller`/`action` already exist as labels, so drop `path` and group by `controller#action`. A route-pattern label (`/reports/regions/:report_scope/:id`) needs `request.route_uri_pattern`, which only exists from Rails 7.1, so revisit it after the Rails upgrade.                                                                                                                                                                                                                                                                                   |
| **Queue time** (waiting before Rails starts the request)                            | ❌ Probably never populated | It needs an `X-Request-Start` header. `.docker/config/nginx/webapp.conf` doesn't set one, though the ingress might. Set it at the ingress (covers ingress → Passenger queue → Rails), or in `webapp.conf` with `passenger_set_header X-Request-Start "t=${msec}";` (Passenger queue → Rails only).                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| **Process/GC/memory for web**                                                       | ✅ Probably works           | `config.ru` starts it in Passenger's forked workers, and production uses Passenger. The "workers commented out" concern about `config/puma.rb` doesn't apply to production. Check `passenger_max_pool_size` instead.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| **Cache hit/miss** (`config/initializers/cache_stats.rb`)                           | ⚠️ Logs only                | Counted per request and written to logs through lograge (`cache_stats`). Nothing goes to Prometheus.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| **Request logs** (lograge)                                                          | ✅ Confirmed in Loki        | Each `msg: "request"` line has `duration`, `view` and `db` (ms), plus `controller`, `action`, `status`, `path`, `usr_id` and flattened `params_*`. Per-page server/view/DB breakdowns work today without code changes. See "Baseline from Loki".                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| **Duration metrics in `Metrics`**                                                   | ⚠️ Wrong type               | `refresh_reporting_views`, sync and DHIS2 all use `benchmark_and_gauge`. A gauge only keeps the most recent value, so you can't see distributions or totals. Use `benchmark_and_histogram`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| **Slow queries**                                                                    | ❓                          | Nothing in the app. `pg_stat_statements` and `log_min_duration_statement` are Postgres settings not visible from this repo.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| **Sentry performance tracing**                                                      | ❌ Off                      | Only `sample_rate` (errors) is set. There's no `traces_sample_rate`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| **Browser timing**                                                                  | ❌ None                     |                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        |
| **Datadog leftovers**                                                               | 🧹 Dead, safe to delete     | `dogstatsd-ruby` and `sidekiq-statsd` gems (nothing calls them), `SIDEKIQ_STATS_KEY`/`SIDEKIQ_STATS_PREFIX` (never read), `DD_AGENT_HOST` in `.env.development`, the `benchmark_and_statsd` name in `refresh_reporting_views.rb` (already calls `Metrics`), "statsd" in three spec descriptions, and "Datadog" in `CLAUDE.md`. Any `DD_*` env vars or agent in `container-deployment`/Ansible are separate cleanup.                                                                                                                                                                                                                                                                                                                                  |

Not verifiable from this repo: whether the `prometheus_exporter` collector process runs in every country (including Ethiopia's Ansible setup), and what Grafana's dashboards actually query. Those need to be checked in `container-deployment` and Grafana.

## Baseline from Loki

Request logs reach Loki from a `log-tailer` sidecar in each simple-server pod. One line seen on an `ap-south-1` node had these stream labels. `simple-v1` is the only namespace and isn't tied to a country:

```
namespace="simple-v1"  job="simple-v1/simple-server"  app="simple-server"  container="log-tailer"
```

Each Grafana data source is one country, so pick the country in the data source dropdown and keep the same queries. Loki runs for Bangladesh and Sri Lanka, which is enough to work on these production issues.

**p95 per dashboard page** (Explore, query type **Instant**, visualization **Table**):

```logql
quantile_over_time(0.95,
  {namespace="simple-v1", container="log-tailer"} |= `"msg":"request"` | json
    | controller !~ "Api::.*"
    | __error__=""
    | unwrap duration
  [1d]
) by (controller, action)
```

- `duration`, `db` and `view` are in **milliseconds**.
- `controller` is the class name (`Reports::RegionsController`), not the middleware's `reports/regions`.
- `controller !~ "Api::.*"` drops the sync API, which is most of the traffic and has its own target.
- **One day is the practical limit.** Longer windows time out on India's volume, so a weekly baseline means running it once per day. For a single page, a plain-text filter before `| json` (`|= "MyFacilitiesController"`) makes it much cheaper.

Alongside it:

| For                                                             | Change                                                                      |
| --------------------------------------------------------------- | --------------------------------------------------------------------------- |
| Request count per page (ignore p95s over a handful of requests) | `sum by (controller, action) (count_over_time(... [1d]))`, without `unwrap` |
| DB share                                                        | `unwrap db`                                                                 |
| View share                                                      | `unwrap view`                                                               |
| Median                                                          | `0.5` instead of `0.95`                                                     |
| Real DB fraction for a page                                     | `sum(sum_over_time(... unwrap db [1h])) / sum(sum_over_time(... unwrap duration [1h]))` |

- To see `duration`/`db`/`view` side by side, run one query per field in a dashboard panel and add a **Merge** transformation. Each column is its own p95, so they don't add up. Use `avg_over_time` for a breakdown that does.
- `view` is template rendering time with SQL subtracted. Ruby called from a template (Repository methods, helpers) counts as `view`.
- Ruby/other time is roughly `duration - db - view`. Redis time isn't in the log line.

## Early findings

From one day of one country's data source on 2026-12-22. Request counts weren't checked yet, so treat these as a first look, not a baseline.

| Page | p95 |
|---|---|
| `MyFacilitiesController#index` (`/my_facilities`) | 73.4 s |
| `Reports::RegionsController#show` | 12.7 s |
| `Admin::FacilitiesController#index` | 2.3 s |
| `Admin::FacilitiesController#show` | 1.3 s |
| `Admin::UsersController#index` | 1.15 s |
| Everything else | < 1 s |

`/my_facilities` spends over 95% of its time in the DB. Suspects from reading the code, most likely first (not yet confirmed with `EXPLAIN`):

1. `OverviewQuery#inactive_facilities` (`app/queries/overview_query.rb`) scans `blood_pressures_per_facility_per_days` (all history) with a text `(year, day) IN (…30 tuples…)` filter that probably can't use the `(facility_id, day, year)` index, plus a nested `UNION` facility filter. Power users get every facility. It then plucks the active facility IDs into Ruby and sends them back as a large `NOT IN` list.
2. `@inactive_facilities` is a lazy relation run 4 times (controller `group.count`, then `.count`, `.any?` and `sort_by` in the partials). `sort_by(&:name).first(100)` loads every inactive facility.
3. `UserAccess#accessible_facilities` rebuilds its nested `UNION` three times per request (authorize, `index`, `accessible_users`).
4. With Flipper `:inactive_crumbs` on, `facility.region.parent.parent` is an N+1 of up to ~300 queries.
5. If any deployment sets `REFRESH_MATVIEWS_CONCURRENTLY=false`, view refreshes block this page.

Next: split the Loki p95 by `usr_access_level`, line slow hours up with refresh times in `config/schedule.rb`, and run `EXPLAIN (ANALYZE, BUFFERS)` for suspect 1 on a replica.

## Approach

### 1. Page load times

- **Server:** fix the two middleware problems (Histogram, drop `path`) and the target is measurable in Grafana: p95 of `http_request_duration_seconds` by `controller,action`. Until that ships, get a baseline from Loki's lograge `duration` field.
- **Browser:** a small JS snippet that sends `PerformanceNavigationTiming` (TTFB, DOMContentLoaded, load) to a tiny endpoint that records a histogram, tagged with the page. Or turn on Sentry browser tracing at a low sample rate if we'd rather not build anything.

### 2. Where the time goes (DB, cache, waiting, Ruby)

- **DB and Redis:** already collected per request, as above.
- **Waiting:** queue time needs the header fix.
- **Time spent in Ruby and views:** total minus SQL minus Redis gives it from metrics we'll already have. Lograge's `view` value gives rendering time directly.

### 3. Slow queries, cache misses

- **Slow queries:** turn on `pg_stat_statements` plus `log_min_duration_statement = 500ms` in Postgres, and send those logs to Loki. That's the most useful single change for the "which query" question.
- **Cache misses:** push the existing `cache_stats` counters to Prometheus as counters labelled by controller/action, instead of only logging them.

### 4. Cheap metrics that cover everything

- **Time every reporting query.** One `ActiveSupport::Notifications`-style wrapper, or `Metrics.benchmark_and_histogram`, around:
  - the query-object methods in `app/queries` that run SQL. They don't share one interface, and the `PatientStates::*` queries return lazy relations, which would time as ~0ms, so each class names its eager methods.
  - every `memoize def` in `Reports::Repository`, and in `Reports::RegionSummarySchema`, which the Repository delegates most indicators to

  Label by class/method only, with no region IDs, to keep cardinality bounded. This answers "which indicator is slow" directly.

- **Lag and duration of reporting view refreshes**, as histograms, so slow-dashboard periods can be lined up with refresh windows.
- **Sentry tracing, opt-in per deployment** with `SENTRY_TRACES_SAMPLE_RATE` (e.g. 0.05). It gives per-request traces with spans, a useful backup while the Grafana side is built. Leave it unset rather than `0` when it's off: sentry-ruby 5.4 treats `0.0` as tracing enabled.

### 5. Grafana dashboards

Built on Prometheus once the collector runs with `--histogram`, because Loki can't query 14 days on India's volume.

- **p95 duration per `controller#action`, last 14 days:**
  ```promql
  histogram_quantile(0.95,
    sum by (le, controller, action) (rate(http_request_duration_seconds_bucket{controller!~"api/.*"}[1d])))
  ```
  The middleware's `controller` label is the route form (`reports/regions`, `api/v3/appointments`), not the class name Loki shows.
- **One slow action, daily, last 14 days:** p95 of `http_request_duration_seconds`, `http_request_sql_duration_seconds` and `http_request_redis_duration_seconds` (and `http_request_queue_duration_seconds` once the header is set).
- **Per country:** each data source is one country. Use a dashboard variable of type **Data source** so one dashboard serves every country, with **Repeat by variable** for one panel per country side by side. Or use the **Mixed** data source to put several countries' queries in one panel.

## Suggested order

Follows the TL;DR's sections.

1. **Goals (no code):** Loki queries on lograge lines (see "Baseline from Loki") → baseline p95 per page, per country, one day at a time.
2. **Fix problems:**
   - *This repo, small PR:* drop `path`; `benchmark_and_gauge` → `benchmark_and_histogram` (refresh views, sync, DHIS2, notification experiments).
   - *`container-deployment` + Ethiopia Ansible:* start the collector with `--histogram`, then update the Grafana panels that read `quantile` or filter on `path`.
3. **Measure:**
   - Ask the DB owners for `pg_stat_statements` and the slow-query log.
   - *Second PR:* a timing wrapper on the eager query-object methods, and on the memoized methods of `Reports::Repository` and `Reports::RegionSummarySchema`, where most indicators are computed.
   - Build the Grafana dashboards (Approach §5).
   - Measure for 1–2 weeks, then commit to the target and interim steps.
4. **Improve:** root-cause the 3 slowest pages with real data, per the SIMPLE-345 acceptance criteria. Pick them from the baseline, check the DB share in Loki, confirm with `pg_stat_statements`/`EXPLAIN`, then fix. `/my_facilities` already has suspects (see "Early findings").
5. **Next steps, any time:** delete the Datadog leftovers (no-op cleanup, its own commit), `X-Request-Start` at the ingress, cache counters to Prometheus, opt-in Sentry tracing, browser timing, and a separate target for the sync API.

## Implementation notes

From a first pass at the small PR and the timing wrapper, which was later rolled back:

- **Dropping `path` breaks any Grafana panel that filters on it.** Check the dashboards before shipping, and move them to `controller`/`action`.
- **Timing memoized methods:** Memery prepends its memoizing wrapper, so `instance_method(name)` returns the wrapper, and wrapping that recurses forever. Walk `super_method` until `owner == klass`, then redefine the method in the class itself. Memery's wrapper then calls into the timing wrapper, so memoized hits aren't timed.
- **Ruby 2.7 keyword arguments:** a `define_method(name) { |*args, &block| ... }` wrapper needs `ruby2_keywords(name)` for methods like `controlled_rates(with_ltfu: true)`. It also needs to keep the original method's visibility (some schema methods are private).
- **Size:** `RegionSummarySchema` has 125 memoized methods (6 private), `Repository` has 10, and about 12 query methods run SQL. That's around 147 label sets, roughly 2,000 histogram series per collector.
- **Nested timings:** a rate's first call includes the counts it computes, so per-method durations overlap and shouldn't be summed.
- **Cache counters:** `RequestStore[:cache_stats]` is still populated when `process_action.action_controller` fires, and `payload[:params]["controller"]` matches the middleware's `controller` label format (`reports/regions`). `Metrics` needs a counter helper that increments by more than 1.
- **`X-Request-Start`:** the value must be `t=${msec}` (ingress-nginx: `proxy_set_header X-Request-Start "t=${msec}";`; Passenger: `passenger_set_header X-Request-Start "t=${msec}";`). `prometheus_exporter` parses that format. It can't be validated without nginx/Passenger, so verify on QA by checking that `http_request_queue_duration_seconds` appears.
- **Histogram buckets stop at 10s.** The defaults are `0.005 … 1, 2.5, 5, 10`, so anything slower lands in `+Inf`, and `histogram_quantile` reports a 20s page as 10s. That's fine for tracking toward ≤ 1s, but use Loki for the baseline on very slow pages. The collector has no bucket flag: changing them means loading a Ruby file through its `-a`/`-c` option that sets `PrometheusExporter::Metric::Histogram.default_buckets`, which is a deployment change too.
- **`app/queries` is CODEOWNED,** so timing changes there need that review even though no indicator changes.
