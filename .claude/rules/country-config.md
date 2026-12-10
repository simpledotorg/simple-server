---
paths:
  - "config/initializers/country_config.rb"
  - "config/initializers/whitelabel.rb"
  - "config/env_defaults.rb"
  - "config/data/**"
  - "config/locales/**"
  - ".env*"
  - "db/data/**"
  - "config/schedule.rb"
  - "app/services/ethiopia_calendar_utilities.rb"
  - "app/controllers/api/manifests_controller.rb"
  - "app/views/api/manifests/**"
---

# Multi-country configuration

Each country is a separate deployment with its own database. The same code must behave correctly in all of them.

- `DEFAULT_COUNTRY` selects a `CountryConfig::CONFIGS` entry: IN, BD, ET, LK (plus US and UK for testing). It drives the time zone, SMS country code, supported genders, states list (`config/data/canonical_states.yml`), dashboard locale, SMS provider, and facility sizes.
- `.env.<COUNTRY>` files (`.env.IN`, `.env.BD`, `.env.ET`, `.env.LK`) hold country defaults. They're loaded with `Dotenv.load` at the bottom of `country_config.rb`, so a deployment that sets a key itself keeps its own value. Separately, `config/env_defaults.rb` supplies defaults only for the prebuilt Docker image (`DOCKERIZED=true`).
- `SimpleServer.env` (from `SIMPLE_SERVER_ENV`: development, sandbox, qa, demo, production, ...) is separate from `Rails.env`. Every deployed environment runs `Rails.env == "production"`, so use `SimpleServer.env.production?` for "real production".
- `Period::REPORTING_TIME_ZONE` and cron times come from the country's time zone.
- The app reads `/api/manifest.json` to discover which country endpoints exist.
- White-labelling: `APPLICATION_BRAND_NAME`, `config/initializers/whitelabel.rb`, `doc/howto/whitelabel.md`.

## Things that vary by country (check all of them)

- **Time zone**, and Ethiopia's own calendar (`EthiopiaCalendarUtilities`).
- **Genders** (`supported_genders`): Ethiopia has no `transgender`.
- **Region levels**: not every country uses blocks or zones. `patient_line_list_show_zone` differs.
- **SMS provider and sender**, and whether reminders run at all.
- **Feature flags**: Flipper state is per deployment.
- **Locale files**: `config/locales/en_IN.yml`, `en_BD.yml`, `en_ET.yml`, `en_LK.yml`.

Data migrations and cron entries run in every deployment, so they are guarded with `CountryConfig.current_country?("...")` and `SimpleServer.env.production?` as needed.

## Country-specific code is debt

Simple should be one product, with each deployment configured separately. A lot of behavior is still hardcoded per country instead: `current_country?` checks, values in `en_XX.yml` locale files, and per-country branches in jobs and views. Don't copy that pattern.

- **New behavior that only some countries want goes behind a Flipper flag or a config value**, not a country check. The flag is then usable by any deployment.
- **Untangle as you go.** When you touch country-specific code, move it to a flag or config if the change stays small. For example, #5817 replaced Sri Lanka-only diabetes chart wording in `en_LK.yml` with default wording shown to any deployment that enables `diabetes_who_standard_indicator`.
- One-off data migrations and cron entries for a single deployment are the exception (see above).
