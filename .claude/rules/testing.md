---
paths:
  - "spec/**"
  - ".rspec*"
  - "Guardfile"
---

# Testing

## Setup

- **RSpec** with FactoryBot (`spec/factories`), Shoulda matchers, Timecop / `travel_to`, WebMock, `rspec-sidekiq`, Capybara (feature specs, page objects in `spec/pages`), and ViewComponent test helpers.
- Specs mirror `app/` (`spec/models`, `spec/services`, `spec/queries`, `spec/controllers`, `spec/requests`, `spec/components`, ...). `spec/api/` holds **rswag** specs that also generate the Swagger docs (`bundle exec rake docs`).
- Transactional fixtures. A root `Region` is created `before(:all)`, and `RefreshReportingViews` runs `before(:suite)`. Use `common_org` for a shared organization.
- Shared examples live in `spec/**/shared_examples/` (e.g. `"a record that validates device timestamps"`, `"a record that is deletable"`).
- Reporting specs: tag with `reporting_spec: true`, call `refresh_views` after creating data, and wrap date-sensitive code in `with_reporting_time_zone { ... }` (`spec/reporting_helpers.rb`).
- Feature flags: `enable_flag(:name)` / `disable_flag(:name)` (`spec/flipper_helper.rb`). Test both states.
- Parallel: `parallel_tests` locally, `rspec_booster` with 32 jobs on CI. The test DB name is suffixed with `TEST_ENV_NUMBER`.

## Enforced rules (CI fails otherwise)

- **No new `let!`.** `spec/rachets/lets_not_spec.rb` counts them. Use local variables or plain helper methods instead (thoughtbot's "Let's Not"). If you remove one, lower `expected_usages` in that file, because the ratchet fails in both directions.
- No new usages of the deprecated `prior_heart_attack_boolean` / `prior_stroke_boolean` (`spec/rachets/medical_history_boolean_fields_spec.rb`).
- No committed `:focus`.
- `StandardRB` applies to specs too.

## Expectations

- Every behavior change needs a spec. Sync endpoints need coverage of the validator, transformer, controller/request, and rswag spec.
- Prosopite scans every request outside production and **logs** N+1 queries (it doesn't fail the build). Check `log/test.log` for Prosopite warnings after request and controller specs, and fix any you introduce.
- Run targeted specs (`bin/rspec spec/path/to_spec.rb:42`). The full suite is slow.
