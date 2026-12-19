---
paths:
  - "app/controllers/api/**"
  - "app/controllers/api_controller.rb"
  - "app/controllers/patient_api_controller.rb"
  - "app/controllers/concerns/api/**"
  - "app/controllers/concerns/sync_traceable.rb"
  - "app/transformers/**"
  - "app/validators/api/**"
  - "app/schema/**"
  - "app/views/api/**"
  - "app/models/concerns/mergeable.rb"
  - "app/services/merge_*.rb"
  - "app/services/bulk_api_import/**"
  - "spec/api/**"
  - "spec/controllers/api/**"
  - "spec/requests/api/**"
  - "swagger/**"
---

# Mobile and patient API

This is the highest-blast-radius area of the codebase. The Simple app (healthcare workers) and the BP Passport app (patients) depend on it, and old app versions stay in the field for a long time.

## Sync protocol (ADR 001)

The Simple app is **offline-first** and talks to the server almost entirely through sync endpoints:

- **`POST /api/vN/<resource>/sync` (sync_from_user):** the app pushes batches of records.
  - Each record is validated (`Api::VN::*PayloadValidator`), transformed (`Api::VN::*Transformer.from_request`), and merged with `Mergeable.merge`.
  - Conflicts are resolved **last-write-wins on `device_updated_at`**. Merge statuses are `:new / :updated / :identical / :old / :discarded / :invalid`.
  - Records soft-deleted on the server stay discarded (ADR 006).
  - Validation errors come back per record in `{errors: [...]}` with **HTTP 200**, not as a failed request.
- **`GET /api/vN/<resource>/sync` (sync_to_user):** the app pulls records updated since a base64 JSON `process_token`.
  - Records from the current facility come first, then the rest of the user's **sync region** (a block or facility group, ADR 014).
  - A changed `X-RESYNC-TOKEN` or sync region forces a full resync.
  - `Api::V3::SyncToUser` is marked **performance-critical**. Be careful refactoring it.
- Base classes: `APIController` → `Api::V3::SyncController`. Sync controllers implement `merge_if_valid`, `transform_to_response`, and permitted params. `Api::V3::BloodPressuresController` is the canonical example.
- **IDs are client-generated UUIDs.** Device timestamps map to `device_created_at` / `device_updated_at`. Server `created_at` / `updated_at` are separate.
- Every sync read and write is audit-logged (`AuditLog.merge_log`, `AuditLog.create_logs_async`).
- The `skip_api_validation` Flipper flag turns off JSON-schema validation in production for performance. Model validations and `Mergeable` still run.

## Versioning (ADR 003)

- **Never make breaking changes to an existing endpoint or payload schema.** Adding optional fields or new endpoints is fine. Breaking changes need a new API version.
- v1 and v2 return 410. v4 adds endpoints alongside v3 rather than replacing it, and both are live.
- JSON schemas in `app/schema/api/` drive **both** request validation and the Swagger docs.

## Authentication

| Client | Mechanism | Where |
|---|---|---|
| Simple app user | `Authorization: Bearer <access_token>` + `X-USER-ID` + `X-FACILITY-ID` (optionally `X-SYNC-REGION-ID`, `X-RESYNC-TOKEN`, `X-TIMEZONE-OFFSET`). The token is checked with `secure_compare`. The facility must belong to the user's facility group, and the user must be sync-approved | `APIController` |
| Simple app login / OTP | Phone + PIN login, OTP by SMS. A PIN reset requires re-approval | `Api::V3::LoginsController`, `Api::V3::UsersController`, `PhoneNumberAuthentication` |
| Patient, **BP Passport app only** | `POST /api/v4/patient/activate` with the BP Passport ID (a `PatientBusinessIdentifier` of type `simple_bp_passport`) sends an OTP by SMS to the patient's mobile number. `POST /api/v4/patient/login` with the OTP returns an access token (`PassportAuthentication`). Later requests send `Authorization: Bearer <token>` + `X-PATIENT-ID`. This is completely separate from healthcare-worker (`User`) auth, so never mix the two | `PatientAPIController`, `Api::V4::PatientController`, `PassportAuthentication` |
| External systems (bulk import API) | Doorkeeper OAuth2 **client_credentials**, 8-hour tokens, `MachineUser` | `config/initializers/doorkeeper.rb`, ADR 021, `doc/howto/setup_new_oauth_applications.md` |

Rate limiting uses `rack-attack` (`config/initializers/rate_limiter.rb`).

## Recipe: add a sync resource or field

1. Migration + model (`include Mergeable`, device timestamps, `deleted_at`). See `.claude/rules/database.md`.
2. JSON schema in `app/schema/api/vN/`, `PayloadValidator`, `Transformer`, controller (inherit from `Api::VN::SyncController` / `Api::V3::SyncController`), permitted params, routes.
3. Request + rswag specs in `spec/api/vN/`, then `bundle exec rake docs` to regenerate `swagger/`. Don't hand-edit `swagger/`.
4. Keep it backwards compatible. New fields must be optional for older app versions.
5. Cover the validator, transformer, controller/request, and rswag spec in tests.
