---
paths:
  - "app/controllers/admin/**"
  - "app/controllers/admin_controller.rb"
  - "app/controllers/admins_controller.rb"
  - "app/controllers/appointments_controller.rb"
  - "app/controllers/my_facilities_controller.rb"
  - "app/controllers/my_facilities/**"
  - "app/controllers/reports/**"
  - "app/controllers/regions_search_controller.rb"
  - "app/controllers/resources_controller.rb"
  - "app/controllers/dr_rai/**"
  - "app/controllers/email_authentications/**"
  - "app/controllers/concerns/**"
  - "app/models/user_access.rb"
  - "app/models/access.rb"
  - "app/models/region_access.rb"
  - "app/models/email_authentication.rb"
  - "spec/controllers/**"
  - "spec/features/**"
---

# Dashboard authentication and authorization

## Authentication

Dashboard admins sign in with **Devise** email/password (`EmailAuthentication`) and are invited with devise_invitable (`EmailAuthentications::*` controllers). Everything under the dashboard inherits from `AdminController`, which requires a signed-in admin.

## Authorization (ADR `012-simplified-user-permissions`, which supersedes 010)

Authorization is **custom, not Pundit**. The `pundit_user` methods in `AdminController` and `EmailAuthentications::InvitationsController` are leftovers. Ignore them.

- `UserAccess` defines the access levels `manager`, `viewer_all`, `viewer_reports_only`, `call_center`, and `power_user`. The actions are `:view_reports`, `:view_pii`, `:manage`, and `:manage_overdue_list`.
- Access is granted on an Organization / FacilityGroup / Facility and flows down to children (`Access`, `RegionAccess`).
- Controllers wrap lookups in `authorize { current_admin.accessible_facilities(:manage).find(...) }`, or something similar.
- `AdminController` has `after_action :verify_authorization_attempted`, so **every action must call `authorize`** or it raises `AuthorizationNotPerformedError`. A falsy block result, or `RecordNotFound` inside the block, becomes `NotAuthorizedError`.
- Power users bypass the checks.
- **Scope queries through `current_admin.accessible_*` methods.** Never use a bare `Model.find(params[:id])` in dashboard controllers.
- `/sidekiq` and `/flipper` are mounted only for power users (`config/routes.rb`).
- `view_pii` controls access to patient-identifying data (line lists, downloads). Check it before showing names, phone numbers, or addresses.

## Other dashboard notes

- `?bust_cache=1` on a dashboard URL bypasses report caches (`BustCache`).
- The dashboard locale comes from `CountryConfig[:dashboard_locale]`.
