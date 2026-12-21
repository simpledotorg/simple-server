# Dashboard performance instrumentation plan

Jira: [SIMPLE-345](https://rtsl.atlassian.net/browse/SIMPLE-345)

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

| What | Status | Notes |
|---|---|---|
| **Per-request timing** (`SimplePrometheusMiddleware`, `lib/prometheus_middleware/`) | ✅ Exists, ⚠️ two problems | The `prometheus_exporter` 2.1.0 middleware already records `http_request_duration_seconds`, **`http_request_sql_duration_seconds`**, **`http_request_redis_duration_seconds`** and `http_requests_total`, labelled by `controller`/`action`. That covers most of "time in DB" already. |
| ↳ Problem 1: metric type | ❌ | The default aggregation is a **Summary**. Its quantiles are computed separately in each exporter process and can't be combined across pods, so a p95 across a country isn't possible. The aggregation type is chosen by the **collector process**, not the app: start the `prometheus_exporter` collector with `--histogram`. That's a deployment change (`container-deployment`, plus Ethiopia's Ansible setup), not a change in this repo. Any Grafana panel that reads `quantile` labels off these metrics has to switch to `histogram_quantile()`. Custom metrics sent through `Metrics.histogram` are already histograms, whatever the flag. |
| ↳ Problem 2: `path` label | ❌ | `custom_labels` adds the raw `PATH_INFO`, which includes region slugs, IDs and so on. That creates a new time series for every URL (a cardinality blow-up), and URLs can carry identifiers. `controller`/`action` already exist as labels, so drop `path` and group by `controller#action`. A route-pattern label (`/reports/regions/:report_scope/:id`) needs `request.route_uri_pattern`, which only exists from Rails 7.1, so revisit it after the Rails upgrade. |
| **Queue time** (waiting before Rails starts the request) | ❌ Probably never populated | It needs an `X-Request-Start` header. `.docker/config/nginx/webapp.conf` doesn't set one, though the ingress might. Add `passenger_set_header X-Request-Start "t=${msec}";`. |
| **Process/GC/memory for web** | ✅ Probably works | `config.ru` starts it in Passenger's forked workers, and production uses Passenger. The "workers commented out" concern about `config/puma.rb` doesn't apply to production. Check `passenger_max_pool_size` instead. |
| **DB connection pool** | ⚠️ Sidekiq only | `ActiveRecord.start` is only called in `config/initializers/sidekiq.rb`. Web processes don't report pool usage or waits. |
| **Cache hit/miss** (`config/initializers/cache_stats.rb`) | ⚠️ Logs only | Counted per request and written to logs through lograge (`cache_stats`). Nothing goes to Prometheus. |
| **Request logs** (lograge) | ✅ Useful now | Each `msg: "request"` line has `duration`, `view` and `db`. With Loki live, per-page server/view/DB breakdowns are available today without code changes. |
| **Duration metrics in `Metrics`** | ⚠️ Wrong type | `refresh_reporting_views`, sync and DHIS2 all use `benchmark_and_gauge`. A gauge only keeps the most recent value, so you can't see distributions or totals. Use `benchmark_and_histogram`. |
| **N+1 detection** | ❌ Dev/test only | Prosopite is turned off in production. rack-mini-profiler needs an env flag. |
| **Slow queries** | ❓ | Nothing in the app. `pg_stat_statements` and `log_min_duration_statement` are Postgres settings not visible from this repo. |
| **Sentry performance tracing** | ❌ Off | Only `sample_rate` (errors) is set. There's no `traces_sample_rate`. |
| **Browser timing** | ❌ None | |
| **Datadog leftovers** | 🧹 | `dogstatsd-ruby`, `sidekiq-statsd`, `SIDEKIQ_STATS_PREFIX`, and the `benchmark_and_statsd` name in `refresh_reporting_views.rb`. |

Not verifiable from this repo: whether the `prometheus_exporter` collector process runs in every country (including Ethiopia's Ansible setup), and what Grafana's dashboards actually query. Those need to be checked in `container-deployment` and Grafana.

## Approach

### 1. Page load times

- **Server:** fix the two middleware problems (Histogram, drop `path`) and the target is measurable in Grafana: p95 of `http_request_duration_seconds` by `controller,action`. Until that ships, get a baseline from Loki's lograge `duration` field.
- **Browser:** a small JS snippet that sends `PerformanceNavigationTiming` (TTFB, DOMContentLoaded, load) to a tiny endpoint that records a histogram, tagged with the page. Or turn on Sentry browser tracing at a low sample rate if we'd rather not build anything.

### 2. Where the time goes (DB, cache, waiting, Ruby)

- **DB and Redis:** already collected per request, as above.
- **Waiting:** queue time needs the header fix. Connection-pool waits need `ActiveRecord.start` for web.
- **Time spent in Ruby and views:** total minus SQL minus Redis gives it from metrics we'll already have. Lograge's `view` value gives rendering time directly.

### 3. Slow queries, N+1s, cache misses

- **Slow queries:** turn on `pg_stat_statements` plus `log_min_duration_statement = 500ms` in Postgres, and send those logs to Loki. That's the most useful single change for the "which query" question.
- **N+1s:** use rack-mini-profiler behind the existing `RACK_MINI_PROFILER` flag on demo or QA. Prosopite stays dev/test only for now. In production it would need `prosopite` and the native `pg_query` gem in the production bundle, it would capture a stack trace for every query, and it logs the SQL of each N+1 it finds, so any literal values (search terms, for example) would end up in Loki. Revisit with a logger that records only the query fingerprint.
- **Cache misses:** push the existing `cache_stats` counters to Prometheus as counters labelled by controller/action, instead of only logging them.

### 4. Cheap metrics that cover everything

- **Time every reporting query.** One `ActiveSupport::Notifications`-style wrapper, or `Metrics.benchmark_and_histogram`, around:
  - the query-object methods in `app/queries` that run SQL. They don't share one interface, and the `PatientStates::*` queries return lazy relations, which would time as ~0ms, so each class names its eager methods.
  - every `memoize def` in `Reports::Repository`, and in `Reports::RegionSummarySchema`, which the Repository delegates most indicators to

  Label by class/method only, with no region IDs, to keep cardinality bounded. This answers "which indicator is slow" directly.
- **Lag and duration of reporting view refreshes**, as histograms, so slow-dashboard periods can be lined up with refresh windows.
- **Sentry tracing, opt-in per deployment** with `SENTRY_TRACES_SAMPLE_RATE` (e.g. 0.05). It gives per-request traces with spans, a useful backup while the Grafana side is built. Leave it unset rather than `0` when it's off: sentry-ruby 5.4 treats `0.0` as tracing enabled.

## Suggested order

1. **No code:** Loki queries on lograge lines → baseline p95 per page, per country → propose the target.
2. **Small PR:** drop `path`, queue-time header, `ActiveRecord.start` for web, Sentry tracing (opt-in), cache stats to Prometheus. Separately, in `container-deployment`: start the collector with `--histogram` and update the Grafana panels that read quantiles.
3. **Ask the DB owners:** `pg_stat_statements` + slow-query log.
4. **Second PR:** a timing wrapper on the eager query-object methods, and on the memoized methods of `Reports::Repository` and `Reports::RegionSummarySchema`, where most indicators are computed. Prosopite is deferred (see above).
5. **Then** root-cause the 3 slowest pages with real data, per the SIMPLE-345 acceptance criteria.

## Implementation notes

From a first pass at steps 2 and 4, which was later rolled back:

- **Dropping `path` breaks any Grafana panel that filters on it.** Check the dashboards before shipping, and move them to `controller`/`action`.
- **Timing memoized methods:** Memery prepends its memoizing wrapper, so `instance_method(name)` returns the wrapper, and wrapping that recurses forever. Walk `super_method` until `owner == klass`, then redefine the method in the class itself. Memery's wrapper then calls into the timing wrapper, so memoized hits aren't timed.
- **Ruby 2.7 keyword arguments:** a `define_method(name) { |*args, &block| ... }` wrapper needs `ruby2_keywords(name)` for methods like `controlled_rates(with_ltfu: true)`. It also needs to keep the original method's visibility (some schema methods are private).
- **Size:** `RegionSummarySchema` has 125 memoized methods (6 private), `Repository` has 10, and about 12 query methods run SQL. That's around 147 label sets, roughly 2,000 histogram series per collector.
- **Nested timings:** a rate's first call includes the counts it computes, so per-method durations overlap and shouldn't be summed.
- **Cache counters:** `RequestStore[:cache_stats]` is still populated when `process_action.action_controller` fires, and `payload[:params]["controller"]` matches the middleware's `controller` label format (`reports/regions`). `Metrics` needs a counter helper that increments by more than 1.
- **`X-Request-Start`:** use `passenger_set_header X-Request-Start "t=${msec}";`. `prometheus_exporter` parses that format. It can't be validated without nginx/Passenger, so verify on QA by checking that `http_request_queue_duration_seconds` appears.
- **`app/queries` is CODEOWNED,** so timing changes there need that review even though no indicator changes.
