---
paths:
  - "app/jobs/**"
  - "app/services/messaging/**"
  - "app/models/messaging/**"
  - "app/models/*delivery_detail.rb"
  - "app/models/communication.rb"
  - "app/models/notification.rb"
  - "app/services/notification_dispatch_service.rb"
  - "app/services/missed_visit_reminder_service.rb"
  - "app/services/experimentation/**"
  - "app/models/experimentation/**"
  - "config/schedule.rb"
  - "config/sidekiq*.yml"
  - "config/locales/notifications/**"
  - "lib/tasks/**"
---

# Background jobs, cron, and messaging

## Sidekiq

- Queues are configured in `config/sidekiq.yml` (`config/sidekiq-heroku.yml` for Heroku). Jobs live in `app/jobs`. Both `ApplicationJob` (ActiveJob) and raw `Sidekiq::Worker` classes exist. Match the neighbors.
- Key jobs: appointment reminders (`AppointmentNotification::*`, `NotificationDispatchService`), audit log creation, view refreshes, DHIS2 export, Exotel whitelisting, CPHC migration, bulk import (`BulkApiImportJob`), patient import.
- Keep jobs small, idempotent, and retry-safe (ADR 007). `sidekiq-unique-jobs` and `sidekiq-throttled` are available.
- In specs, use `rspec-sidekiq` matchers and `Sidekiq::Testing`.

## Cron (`config/schedule.rb`, `whenever`)

- Times are written in the country's local time and converted with `local(...)`.
- Many entries are gated by `CountryConfig.current_country?(...)` and `SimpleServer.env.production?`. India refreshes reports weekly, other countries nightly.
- Entries are assigned to server roles (`:cron`, `:sidekiq`, `:whitelist_phone_numbers`).

## Messaging (patient reminders and OTPs)

- `app/services/messaging/{twilio,bsnl,alpha_sms,mobitel}` share the `Messaging::Channel` interface. The provider per country comes from `CountryConfig[:appointment_reminders_channel]`: BSNL in India, AlphaSMS in Bangladesh, Twilio in Ethiopia, Mobitel in Sri Lanka. Exotel handles phone masking and whitelisting in India.
- Delivery status is tracked in `*DeliveryDetail` models (polymorphic through `Communication`).
- Messages only go to patients with `reminder_consent: granted`, and only inside the messaging window (unless the `disregard_messaging_window` flag is on).
- Templates and strings live in `config/locales/notifications`, translated through Transifex (`doc/wiki/transifex-localization.md`).
- Flags that matter: `notifications` and `experiment` (don't enable both), `whatsapp_appointment_reminders`, `fixed_otp` (test environments only).

## Experiments (A/B-tested reminders)

ADR 017/019, `doc/wiki/running-ab-experiments.md`, `doc/howto/sms_reminder_experiments.md`. Country-specific reminder campaigns are usually set up through data migrations in `db/data/` (see `.claude/rules/database.md`).
