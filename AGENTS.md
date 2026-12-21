# AGENTS.md

Guidance for AI agents working on `phoenix_kit_locations`.

## Overview

Physical-location management for PhoenixKit: locations with international
addresses, contact info, translatable name/description/public notes, JSONB
feature flags, user-defined location types assigned many-to-many, a per-location
tree of nested spaces (floors, rooms, zones, sections, aisles, shelves), and
folder-scoped file attachments: a manager-editable photo gallery on locations
(the first photo is the featured cover shown in lists and project Sites) and a
featured image on spaces. It is a library, not an app: no production
`config/`, endpoint or router; the host provides Repo, Endpoint and Settings.

- **Depends on:** `phoenix_kit` `>= 3.13.0 and < 4.0.0` (Hex — floor 3.13.0, the core this release is verified against; both core features used here predate it — `table_default`'s `:toolbar_primary` slot ships since core 3.0.0 and `PhoenixKitWeb.PageHeading.assign_edit/3` since 3.12.0 — so neither alone forces the floor; the compound form keeps the ceiling open across later 3.x minors; core brings `beamlab_countries` 2.x, whose Cities API the address form uses), `phoenix_live_view ~> 1.1`. No sibling `phoenix_kit_*` deps.
- **Consumed by:** `phoenix_kit_projects` discovers `phoenix_kit_project_extensions/0` (the Sites tab) through its extension registry; duck-typed, no dependency in either direction. `PlacePicker` is built for warehouse/manufacturing-style consumers; none is wired yet.
- **Admin surface:** tab `:admin_locations` at `/admin/locations` (`group: :admin_modules`, priority 670, redirects to its first subtab). Visible subtabs (only with `locations.manage_all`; an owner-scoped user gets the bare parent entry, since a lone "Locations" child under "Locations" reads as a duplicate): Locations (`/admin/locations`), Types (`/admin/locations/types`). Hidden subtabs: `/admin/locations/new`, `/admin/locations/:uuid/edit`, `/admin/locations/:uuid/structure`, `/admin/locations/types/new`, `/admin/locations/types/:uuid/edit`. Plus a Sites tab rendered inside a project page by the projects hub.
- **Who sees what:** one set of pages for everyone (core retired the `/dashboard` user dashboard; user and admin pages both live under `/admin`, renameable via `admin_path`). The base `locations` permission scopes every page to the locations owned by the user or by the user's organization; the `locations.manage_all` sub-permission opens every location, ownership, internal notes, attachments and Types (`PhoenixKitLocations.Policy`, the `phoenix_kit_bookings` pattern). `user_dashboard_tabs/0` stays `[]`.
- **Module key** `"locations"`; settings prefix `locations_`.

## What this module does NOT do

- **No PubSub broadcasts or real-time sync.** Locations are reference data edited by admins and by their owners; no LiveView subscribes. Two editors of one record is last-write-wins. Adding broadcasts means a new `pubsub_topic/0`, a mount-time subscribe and a payload-minimal contract; defer until there is a consumer.
- **No soft-delete / restore.** Hard delete only. FK cascades remove type assignments and the whole space subtree; nothing survives into a restore flow.
- **One background job, opt-in:** `Workers.GeocodeWorker` (Oban, `:default` queue) runs only when the host configures a geocoder and `geocode_on_save: true`. No reconciliation or import worker; CSV/XLSX import is out of scope (each location is hand-curated).
- **No external HTTP calls of its own.** No bundled geocoding provider, map tiles or reverse DNS. Geocoding calls the host's `PhoenixKitLocations.Geocoder` implementation (none by default); any HTTP happens there.
- **No PostGIS.** Coordinates are two `numeric(9,6)` columns; distance is haversine (`Distance`, `list_locations(near:)`), not a spatial index.
- **No public API routes.** Every route sits in `live_session :phoenix_kit_admin` behind the `locations` permission, and is owner-scoped without `locations.manage_all`. The context modules are the only public API; no JSON, REST or GraphQL.
- **No roles inside an organization.** A location has at most one owner (`owner_uuid` → `phoenix_kit_users`, a person or an organization account). In core a person belongs to at most one organization (`organization_uuid` on the user row) and there are no org-internal roles, so every member of an organization sees and manages the organization's locations equally (`Policy.owner_uuids/1`). There is no org-admin/member split and no multi-organization membership.
- **No per-page permission beyond `locations`.** Core maps each LiveView to one permission key, and `LocationsLive` serves both the list and Types, so every tab carries `locations`. The list and Types subtabs hide themselves with `visible:` and `LocationsLive` (`:types`) / `LocationTypeFormLive` redirect a scope without `locations.manage_all` themselves.
- **No address validation against a registry.** `find_similar_addresses/5` detects exact-match duplicates in the local DB only.
- **No dependency on `phoenix_kit_projects`.** The Sites extension is a one-way discovery contract; linkage is per-project config (comma-separated location uuids), not a FK.
- **No `route_module/0`.** Every page is a `live_view:` on a tab.
- **`PlacePicker` does not resolve type names.** Callers resolve `location_type_uuid` via `Locations.get_location_type_by_name/1` first, keeping the component's API small.

## Commands

```bash
mix deps.get
createdb phoenix_kit_locations_test          # once; DB-backed tests are tagged :integration and auto-skip without it
mix test
mix precommit                # compile --warnings-as-errors + format + credo --strict + dialyzer; run before every commit
```

`phoenix_kit*` deps resolve from Hex. To run against a local checkout, export
`<APP>_PATH` (the dep's app name upper-cased plus `_PATH`); `pk_dep/3` in
`mix.exs` swaps the Hex pin for a `path:` dep at resolve time. Unset means the
Hex pin, so `mix hex.publish` is unaffected. Run `mix deps.get` with the var
exported before the first `mix test` (a stale lock aborts on the optional
`igniter` dep), and never commit a hand-edited `path:` tuple.

```bash
PHOENIX_KIT_PATH=../phoenix_kit mix deps.get && PHOENIX_KIT_PATH=../phoenix_kit mix test
```

Also: `MIX_ENV=test mix test.setup` (creates the test DB), `MIX_ENV=test mix test.reset` (drop + create;
clears the `schema_migrations` rows `ensure_current/2` accumulates), `mix quality`
(format + credo --strict + dialyzer), `mix quality.ci` (format check instead of
format). `precommit` also runs `deps.unlock --check-unused` and `mix hex.audit`.

## Conventions

- **Module key** `"locations"` everywhere: `module_key/0`, tab `permission:`, settings keys, activity `module:`. Tab ids carry the `:admin_locations_` prefix. URL segments use hyphens, never underscores.
- **Paths** come from `PhoenixKitLocations.Paths` (`index/0`, `location_new/0`, `location_edit/1,2`, `location_structure/1`, `types/0`, `type_new/0`, `type_edit/1`), each through `PhoenixKit.Utils.Routes.path/1` for prefix + locale. Never hardcode a URL in a LiveView or component.
- **Routing:** every page, visible or hidden, is a `live_view:` on a `Tab` in `admin_tabs/0`; `route_module/0` is nil. Static paths (`locations/new`, `locations/types/new`, `locations/types/:uuid/edit`) are listed before the `:uuid` wildcards (`locations/:uuid/edit`, `locations/:uuid/structure`). `:admin_locations_list` matches with a regex (`(?:^|/)locations(?:/new|/[^/]+/edit)?$`) so `/new` and `/:uuid/edit` highlight it without swallowing the `types` subtree (`:prefix` swallows, `:exact` misses). Never hand-register these routes in a host router; core's `guides/custom-admin-pages.md` is the reference. A host that wants the data without the UI sets `config :phoenix_kit, hidden_admin_tabs: [:admin_locations]`. Owner-scoped access is a sub-permission on the same pages, never a parallel `my-…` page family (no module in the ecosystem has one) or `user_dashboard_tabs/0`. `personal: true` wouldn't help either: core admits personal views only from its hardcoded `@personal_admin_views` list, so a module tab without a permission falls back to `locations` through namespace inference.
- **LiveView macro:** `use Phoenix.LiveView` with explicit imports (`PhoenixKitWeb.Components.Core.{Icon, Input, Select, Textarea, Checkbox, Button, Badge, EmptyState, FormSection, FormActions, SearchPicker, FileUpload, Modal, TableDefault, TableRowMenu, NavTabs}`, `PhoenixKitWeb.Components.MultilangForm`), never `use PhoenixKitWeb, :live_view`. Components are `use Phoenix.Component` / `use Phoenix.LiveComponent`. No template wraps in `LayoutWrapper`; the admin live_session supplies the layout. Assigns available in admin pages: `@phoenix_kit_current_scope`, `@phoenix_kit_current_user`, `@current_locale`, `@url_path`.
- **Page headers live in core's admin header, never in the body.** No page renders `<.admin_page_header>`. Each LiveView assigns `page_title`, and where it is nested `page_section` ("Locations" → `Paths.index/0`) and `page_crumbs`; the admin layout renders them as "Project / Locations / New". The create button is **not** in the header: the list and types pages put it in `table_default`'s `:toolbar_primary` (after the view toggle, a slot core has shipped since 3.0.0), on one row with the owner filter in `:toolbar_title`. `assign_header/2` sets `page_action: nil`. An empty list offers "Create your first …"; an owner filter that matches nothing offers "Clear filter" instead. The shapes follow core's admin-header-trail guide: list "Locations" with no section, types "Locations / Types", location form "Locations / New location" or, on edit, "Locations / <name>", Structure "Locations / <name> / Structure", type form "Locations / Types / New type" or, on edit, "Locations / Types / <name>". An edit page is named by its record (core's "Edit pages" rule): no record crumb, `page_title` "Edit <name>" (the browser tab) and `page_heading` the name (the bar; "Untitled" when blank), assigned by core's `PhoenixKitWeb.PageHeading.assign_edit/3` (which trims the name and translates both strings in core's catalogue) from each form's `header_titles/3`. Both forms set the heading in `mount/3`, which holds only because neither has a `handle_params/3` or a `push_patch` (the tabs are events, saves `push_navigate`): core clears `page_heading` on every `handle_params` after the first, so a form that starts patching must assign it there. No `page_heading_path`, and the Structure page's location crumb is text (no `path`): the list is a location's or a type's only page, and the Structure tab is a sibling of Edit, not the record's page. A location is named in the viewing language (`Spaces.translated_name/2` with `Multilang.current_locale/0`), as its list row is, on both the edit heading and the Structure crumb; a type by its column, as the Types list shows it. The title is one page, never a dash-joined trail. `LocationsLive` serves both actions, so `assign_header/2` resets all four keys on every patch. `Test.Layouts.app/1` renders these assigns as `#header-section`, `.header-crumb`, `#header-title` (`page_title`), `#header-heading` (`page_heading`), `#header-action` so tests can assert them.
- **Gettext: the module's own backend only.** Every module file uses `PhoenixKitLocations.Gettext` (`priv/gettext`: en, et, ru, de, es, fr, it, zh), and so do the admin tabs (`gettext_backend: PhoenixKitLocations.Gettext`, `gettext_domain: "default"` on every `Tab`). `Attachments` also relays upload messages from core's `PhoenixKitWeb.Attachments`, and the edit forms' "Edit <name>" / "Untitled" come from core's `PageHeading.assign_edit/3`; both are translated in core's catalogue. `ProjectSitesLive` runs in its own `live_render` process, so it applies the hub's `session["locale"]` to the backend in `mount/3`. `test/gettext_catalog_test.exs` fails on any file using core's backend, on any template msgid a shipped locale leaves empty or fuzzy (every plural form the locale's `Plural-Forms` asks for), and on a catalogue directory missing from its `@locales`. Core hands the module the base language (`RecipientLocale.gettext_locale/1`: `zh-CN` → `zh`), so a catalogue is named by its bare code. Adding a language: `mix gettext.merge priv/gettext --locale <code>`, translate every msgid, add the code to `@locales`. Extract with `mix gettext.extract --merge`. The tab-label msgids (`Locations`, `Types`, `New Location`, `Edit Location`, `New Type`, `Edit Type`, `Structure`) are looked up at runtime by core's `Tab.localized_label/1`, so the extractor never sees that use: they are hand-written in the pot/po **without** the `elixir-autogen` flag, which is what stops `--merge` from pruning them. `Locations`, `Types`, `New Location`, `New Type` and `Structure` also have call sites, so `--merge` re-adds the flag to them; strip it again after every merge (which is also why `mix gettext.extract --check-up-to-date` never passes here). The permission labels (`Locations`, `Manage all locations`) get the same treatment: core's permissions matrix translates them through `permission_metadata/0`'s `gettext_backend`. Clear `--merge`'s `fuzzy` guesses rather than reviewing them: it pairs new msgids with unrelated translations (it matched "Actions" to "Section").
- **JS hooks** ship as a prebuilt bundle, `priv/static/assets/phoenix_kit_locations.js`, declared by `js_sources/0` under the namespaced global `PhoenixKitLocationsHooks`; core's `:phoenix_kit_js_sources` compiler folds it into the host's module bundle, so a host wires nothing. The one hook, `PhoenixKitLocationsUploadScope`, is on the files card's dropzone. Not a colocated hook: a dependency's colocated hooks reach the page only if the host imports `phoenix-colocated/phoenix_kit_locations`, and a host that does not gets `unknown hook found` on every location page. Never register a hook from a plain inline `<script>`: morphdom does not execute inserted script tags, so it vanishes on LiveView navigation.
- **`enabled?/0`** reads `locations_enabled` via `Settings.get_boolean_setting/2`, rescues every error **and catches `:exit`**, returning `false` (the DB may be down at boot; sandbox-owner exits on test teardown otherwise surface as a 1-in-N flake). `enable_system/0` / `disable_system/0` write the setting through `update_boolean_setting_with_module/3` and log the toggle.
- **Activity logging:** every mutating function in `Locations` and `Spaces` accepts `opts \\ []`; LiveViews thread the caller through core's `PhoenixKitWeb.Actor.opts/1` (the scope first, then the bare current user) into `actor_uuid:`. Two helpers per context: `log_activity/5` is a pipe step on a repo result (`{:ok, struct}` logs metadata; `{:error, %Ecto.Changeset{}}` logs a `db_pending: true` row with the invalid field names only; `{:error, atom}` passes through unlogged), and `maybe_log_activity/5` is called directly by operations with no single repo result. Both call core's `PhoenixKit.Activity.log/3`, which never raises (a missing activities table or any other failure is logged there and returned), so logging never crashes the primary operation. Metadata is minimal and PII-aware: `name`, `city`, `status`, `owner_uuid` for locations; `name`, `status` for types; `name`, `kind`, `status`, `location_uuid`, `parent_uuid` for spaces. Never log `email`, `phone` or `notes`. Action format is `resource.verb` (table in Architecture).
- **Hard delete only**, no soft-delete sentinel.
- **Single context per aggregate:** `Locations` (locations, types, assignments, duplicate detection) and `Spaces` (the tree). Schemas are data-only with changesets. Both read the repo through `PhoenixKit.RepoHelper.repo()`.
- **Errors dispatcher:** non-changeset errors are atoms (`:location_not_found`, `:location_type_not_found`, `:location_delete_failed`, `:location_type_delete_failed`, `:type_assignment_failed`, `:owner_update_failed`, `:not_allowed`, `:space_not_found`, `:parent_in_other_location`, `:parent_not_found`, `:cycle`, `:parent_floor_unsaved`, `:unexpected`). LiveViews call `PhoenixKitLocations.Errors.message/1` at the UI boundary; strings pass through, anything else renders as `Unexpected error: <inspect>`. Extend `Errors.message/1` instead of inlining user-facing error strings.
- **Multilang:** translatable fields are `name`, `description`, `public_notes` on Location, `name`, `description` on LocationType and Space. Primary-language values live in the columns; other languages nest in `data` under the language code with `_`-prefixed keys (`"_name"`). Forms use core's `MultilangForm` (`mount_multilang/1`, `handle_switch_language/2`, `get_lang_data/3`; components `multilang_tabs`, `multilang_fields_wrapper`, `translatable_field`), merging through `TranslatedData.merge_form_params/4` (core's `merge_translatable_params/4` with `preserve_fields`, plus the stored `data` when multilingual content is off). `data` is shared with the attachment pointers, so `PhoenixKitLocations.TranslatedData` keeps three rules: every schema changeset mirrors the translatable columns into the main-language entry (in the entry's own key shape, `"_name"` or a bulk/AI translation's bare `"name"`; a blank column drops the key), so a tree rename, a host's `update_location/3` or a save with languages off never leaves it stale; pointer keys inside a language entry are dropped, never hoisted (core's first translation of a flat `data` copies every key into the main entry, and a featured image removed since survives only in that copy); and a form save with languages off keeps the changeset's `data` (never a client-sent one). An update whose attrs carry no `data` builds its changeset on the locked row's `data` (`Locations.with_stored_data/3`), since the mirroring then writes `data` too. Readers resolve a name with `Spaces.translated_name/2` (also `PlacePicker`'s): the column for the main language and for a language with no name of its own, otherwise that language's own entry, never core's merged main ⊕ override map. A form LiveView assigns both `:changeset` (read by `<.translatable_field>`) and `:form = to_form(changeset, as: :location)` (read by core `<.input>` / `<.select>` / `<.textarea>`) and keeps them in sync through one `assign_form/2` helper (`assign_space_form/2` on the Structure tab).
- **Core form primitives** (`<.input field={@form[:x]}>`, `<.select>`, `<.textarea>`) rather than raw HTML; they wire labels, errors and daisyUI styling.
- **Location form:** one `<.form id="location-form">` with `phx-change="validate"` / `phx-submit="save"`. Basics shows the translatable name, country and optional manager-only photo gallery; Details holds description, public notes, address, contact, features, types and manager-only files; Settings holds status and manager-only ownership/internal notes. Keep all fields mounted when switching tabs. The gallery sits outside the form and stages an ordered selection until save. Its first item is the existing top-level `featured_image_uuid`; remaining items are stored in `additional_photo_uuids`. The list and project Sites use a shared thumbnail, translated name and compact address. Save stays hand-rolled rather than core's `form_actions`, which cannot disable its submit button during uploads. `features` is a `%{"key" => boolean}` map (a `"true"` string also counts as on, and is saved back as a boolean); each feature is a core `<.checkbox name="location[features][key]">`, so `validate` / `save` read them from the params through `put_features/2`, which takes only `@feature_keys` and keeps stored keys the form doesn't offer (labels via `feature_label/1` so the literals are extractable); types toggle via `toggle_type` into a `MapSet` and are synced after save. `check_address` runs on `phx-blur` of the address fields and reads the changeset, not the event payload. The page has ONE tab strip (`LocationTabs.location_tabs/1`: Basics, Details, Structure, Settings), never a second level: on the form the three panels are event tabs (`form_tab`, so switching keeps what was typed) and Structure is a link, left out in `:new` (a new location has no uuid); on the Structure page the panels link back to `Paths.location_edit/2` (`?tab=`, read once at mount). Save is disabled while uploads are in flight. What the form offers depends on the scope; `@mode` (`:all` / `:own`) is set at mount for rendering, but every write re-reads the live scope. **`locations.manage_all`** adds the owner card above the form (`OwnerComponents.owner_picker_card/1`). Its search is core's `<.search_picker id="owner-search">` (`search_owner` → `owner_results` push, `pick_owner` → `owner_staged`), kept outside `#location-form` so typing never fires the form's `phx-change`. The search runs on core's `Auth.list_users_paginated/1`, not `Auth.search_users/1` (which answers nothing under two characters and returns neither the account type nor an organization's name); an empty query browses the newest accounts (`search_on_focus`). Every owner is shown through `OwnerComponents.owner_info/1` (list column, picker rows, the card): the organization's or person's name, then username, then email, with a User / Organization marker, and a managed organization's generated `org-<uuid>@organization.invalid` address never shown (its `contact_email` instead, when set); `pick_owner` only accepts a uuid from the rows this socket last pushed, and the owner is pending until save. On `:edit`, an owner change goes through `set_location_owner/3` after `update_location/3`. **Base `locations` only** hides the owner card, the Files card and internal notes. It drops the `notes` param server-side, creates with `owner_uuid:` from `Policy.new_owner_uuid/1` (the user's organization when they belong to one, else the user; refuses to create without a user), resolves edits through `Policy.get_location/2` at mount and again at save, scopes `check_address` to the user's own locations, and ignores the owner events.
- **Address fields:** `country` stores the ISO 3166-1 alpha-2 code, `state` the subdivision id from `BeamLabCountries.Subdivisions` (`"37"`, `"NY"`), `city` the English city name or a user-entered custom name; all three stay plain strings in the same columns (no migration). `PhoenixKitLocations.Geo` is the one place that reads country data (core's `CountryData` for countries and subdivisions, `BeamLabCountries.Cities` for cities, reached through core's dependency rather than declared here), so moving the city lookup into core is a change to that file. Country, subdivision and city names are localized in the module backend's locale, not core's: `ProjectSitesLive` sets only this backend's locale, and names read through core's came out English there. The form leads the address block with a country `<.select>`; state and city follow it: a dropdown where the library has data (US and Canada keep a city list per state, every other country its ten largest places plus the capital), plain text where it has none or until a country is chosen. When a city list is offered, the user can still switch to a custom text input (via the `"Other (enter custom)…"` option or the `"Enter a custom city"` / `"Choose from list"` toggle — the toggle only swaps the control, never the value: an unlisted city stays selectable in the list as an extra option, the same rule a legacy country or state follows), and an existing location whose stored city is outside the list (`not Geo.known_city?/3`) opens directly in custom text mode so it can be edited. The postal-code label ("ZIP Code" in the US) and the state label ("State", "County", "Province / Territory" …) follow the country. `validate` clears state and city (and resets custom city mode) when the country changes, and clears the city (and resets custom city mode) when the US/Canada state changes. `Location.changeset/2` runs `Geo.normalize_changeset/1`, so a typed or legacy country/state name in a *changed* field is stored as its code (an unmatched value is kept); a legacy country name matches in English, the library's alternative names and every language the module ships a catalogue for (`Gettext.known_locales/1`); `Geo.legacy_fixes/1` makes the edit form open on codes for an old row, and a stored value outside the lists stays selectable as an extra option. `find_similar_addresses/5` takes `country:` (matched by code or name; a stored row without a country still counts).
- **Policy:** `PhoenixKitLocations.Policy` is the one place access is decided. `manage_all?/1` is `Scope.can?(scope, "locations.manage_all")`, which also requires the base key held and the module enabled. `owner_uuids/1` is the user's uuid plus their `organization_uuid` when set (accepts a scope or a user, for host code); `new_owner_uuid/1` is the organization when there is one, else the user. `list_locations/2` pins a scope without `manage_all` to `owner_uuid: owner_uuids` (and ignores any `owner_uuid:` it passes); `get_location/2` resolves any location for `manage_all` and otherwise only one owned by `owner_uuids` (malformed uuid → `nil`); `similar_address_opts/1` scopes the duplicate warning. Every LiveView resolves client-supplied uuids through it: the list's deletes, the form's mount and save, and the Structure page's mount. The Structure page additionally accepts a space uuid only when the space belongs to the loaded location (`space_in_location/2`), and drops space `notes` and hides Files without `manage_all`. Hiding is not the gate: both LiveViews route every file event through one `@attachment_events` clause that ignores it without `manage_all` (live scope), and they only call `allow_attachment_upload/1` for `manage_all`, so a forged upload has no channel. `Attachments.inject_attachment_data/3` removes a client-sent `files_folder_uuid` / `featured_image_uuid` when the scope has none, and `create_space` strips all of them (`Attachments.drop_attachment_pointers/1`); a stored forged pointer would aim later file actions at another account's folder. Structure writes (`@location_writes`) re-resolve the location through `Policy` before running, via a `location_rechecked` flag and re-dispatch; `open_add_child` only accepts a parent from the tree.
- **Type sync:** `sync_location_types(location_uuid, type_uuids, opts)` is delete-all + re-insert in a transaction returning `{:ok, :synced}`; when the requested set equals the current set it short-circuits to `{:ok, :unchanged}` with no write and no log entry. `add_location_type/3` is a no-op when already assigned; `remove_location_type/3` returns `{:ok, 0 | 1}`.
- **Ownership:** `owner_uuid` (nullable, FK → `phoenix_kit_users`, `ON DELETE CASCADE`, V2) is **not** in `Location.changeset/2`'s cast list; only `Location.owner_changeset/2` sets it. Callers set it through `create_location(attrs, owner_uuid: uuid | nil)` or change it with `set_location_owner/3`. `set_location_owner/3` logs `location.owner_changed` (`owner_from` / `owner_to`); setting the current owner again returns `{:ok, location}` with no write and no log, and an unknown user comes back as an `:owner_uuid` changeset error. `update_location/3` never changes the owner. The `owner_uuid:` filter on `list_locations/1`, `count_locations/1` and `find_similar_addresses/5` (and `PlacePicker`'s `:owner_uuid` attr) is read with `Keyword.fetch`/`Map.fetch`: omitted means every row, a uuid means that owner's rows, a list means rows owned by any of them (`[]` → none), `nil` means unowned only, and `:any` means every owned row. Tenant-facing single-row lookups use `get_location_for_owner/2` (one owner uuid or a list), which returns `nil` for foreign, unowned or malformed input. Deleting a user cascades their locations with their type assignments and space trees; `before_user_delete/1` logs `location.deleted` for each one first (`mode: "auto"`, `reason: "owner_deleted"`), since the cascade leaves no trace.
- **Edit forms open on the viewing language:** the location and location-type forms pass `open_on: :viewing_language` to `mount_multilang/2` for `:edit` and the main language for `:new`, whose required fields live there.
- **Coordinates & geocoding:** `latitude` / `longitude` (V3, nullable `numeric(9,6)`, cast as `Decimal`, rounded to 6 places in the changeset) are both-or-neither, range-checked in the changeset and by DB CHECKs, and editable on the form's Details tab (`#location-coordinates`). `PhoenixKitLocations.Geocoder` is the host's behaviour (`config :phoenix_kit_locations, geocoder: Mod | {Mod, opts}`, `geocode_on_save: true`); the module ships none. `Geocoding.enqueue/2` / `geocode_now/2` / `enqueue_missing/1` are the entry points; `create_location/2` and `update_location/3` enqueue only when `Geocoder.on_save?/0`, the same save did not type coordinates (typed coordinates win; clearing them is not typing), and either the address changed against the locked row or the row is left without coordinates — unless the geocoder already answered `:not_found` for that address (`geocode_miss`, V4: the address fingerprint; saves don't ask again until the address changes, `geocode_now/2` always asks, a hit clears it, `enqueue_missing/1` skips it). The job is enqueued from the locked row plus the changes, never the caller's struct. A save inside a host's own transaction inserts the job in that transaction (see the `Geocoder` moduledoc). **Stale-write guard:** the job carries the address fingerprint and the coordinates at enqueue time; `Locations.write_geocoded_coordinates/4` writes under the row lock only when both still match, else `{:error, :stale}` (job `{:cancel, :stale}`), so neither an edited address nor hand-typed coordinates are overwritten by a late result. Writes log `location.geocoded` (`mode: "auto"`). `Distance.haversine/3` (km/mi/m, `nil` without coordinates) and `list_locations(near: {lat, lng, km})` (bounding-box prefilter on the `(latitude, longitude)` index, then haversine in SQL, nearest first) share the 6371.0088 km radius.
- **Duplicate detection:** `find_similar_addresses/5` matches on lower-cased, trimmed `address_line_1` + `city` + `postal_code`, limit 5, excludes the record being edited, takes an `owner_uuid:` scope (the form passes `Policy.similar_address_opts/1`, so without `manage_all` the warning never names another account's location), and rescues to `[]` so the form still saves.
- **Spaces:** `kind` is app-narrowed to `floor room zone section aisle shelf` (the DB CHECK also allows `hall suite corner`). The same-Location parent rule and indirect-cycle guard live in the `Spaces` context, not the schema or the DB; the schema catches only a direct self-parent. `create_space/2` appends to the sibling group when no `position` is given. `update_space/3` never moves a space to another location: a `location_uuid` in the attrs is replaced by the space's own (a crafted form field would otherwise strand its subtree). The Structure tab commits immediately (no drafts); deletes cascade the subtree and fire only from the confirmation modal that shows `count_descendants/1`. Details in `dev_docs/guides/spaces.md`.
- **Attachments:** per-scope state in `socket.assigns.attachments_by_scope`, keyed by an opaque scope string (`"location"` on the form; the Space uuid on the Structure tab); modal state is shared at socket level and tracks `:media_selector_scope`. One upload config, `:attachment_files` (any type, 20 entries, 100 MB, auto-upload), stored by core's `PhoenixKitWeb.Attachments.store/4` (base name only, core's type classifier; a byte-identical re-upload is flashed, not added); every event carries `phx-value-scope`; the dropzone sets the active scope on click and on `dragenter` (the hook). Pointers `files_folder_uuid` / `featured_image_uuid` — plus the location gallery's `additional_photo_uuids` — live in the resource's `data` JSONB and are merged into params at save by `inject_attachment_data/3` (`put_photo_selection/2` on the form rewrites the two photo keys from the staged gallery). On the location form the photo gallery (core's `MediaGallery` live component, staged into `@photos` until save) replaces the featured-image picker; the `MediaSelectorModal` picker remains for Space cards on the Structure tab. `file_references/0` tells core's orphan check that a location's cover and every gallery photo are referenced; `Locations.update_location/3`'s `preserve_photos: true` opt keeps the stored selection (read under the row lock) when the saver didn't edit the gallery. Folders are named `location-<uuid>` / `location-space-<uuid>` (`folder_name_for/1`); a `:new` resource uploads into `location-attachment-pending-<uuid>` and `maybe_rename_pending_folder_for/3` renames it after the insert (name only, never a move: core's `Storage.update_folder/3` treats any explicit `parent_uuid`, `nil` included, as a move). A host can set `config :phoenix_kit_locations, :attachments_parent_folder, {Mod, :fun}` (`fun(kind, actor, resource)` or `fun(kind, actor)`) and `:attachments_folder_name` (`fun(resource, actor)`); a hook that fails (raises, throws, exits, answers a non-uuid) degrades to `nil`. The hook contract, folder lookup (live folders only) and the attach/remove rules are core's `PhoenixKit.Modules.Storage.ResourceFolders`; a stored pointer to a folder trashed since is replaced on the next upload. A claim writes the pointer the moment it is made, so a save never changes a stored one (`Locations.keep_folder_pointer/2`, read under the row lock): the form's copy is from when it opened. Host names are not unique across owners, so a folder found by host name is adopted only when no other Location/Space `data` points at it, and a taken host name falls back to the deterministic name. The Space featured-image picker is core's `MediaSelectorModal` (`:image` filter, `:single` mode) replying `{:media_selected, uuids}` / `{:media_selector_closed}`. Uploads need `@phoenix_kit_current_user` (folder and file are owned by that user; without one the upload fails with `:no_user`). Removing a file soft-trashes a single-owner home file and only unlinks a multi-resource one.
- **Sites extension** (`phoenix_kit_project_extensions/0`): a plain map (`key: "locations_sites"`, `module_key: "locations"`, `default_enabled: false`, one tab `sites` → `ProjectSitesLive`, `config_schema` with `location_uuids`, `permission_actions: [:view]`). `ProjectSitesLive` is rendered by the hub via `live_render` with its embed-session contract, reads `session["config"]["location_uuids"]`, has **no `handle_params/3`** (off-router mount is the hub's hard requirement), and degrades a stale uuid or DB error to a missing card rather than crashing the host page.
- **`css_sources/0`** returns `[:phoenix_kit_locations]` (atoms; the core compiler resolves them to `lib/` + `priv/`).

### Landmines

- Never call core's `merge_translatable_params/4` straight from a form: with multilingual content off it leaves `"data"` out of the params, `Attachments.inject_attachment_data/3` then builds one from the pointers alone, and the cast replaces the stored map, wiping every translation. Use `TranslatedData.merge_form_params/4`. Likewise a raw `update_all` / `Ecto.Changeset.change` on a translatable column bypasses the main-entry mirroring.
- Root-sibling queries (`reorder_siblings/4`, `next_position/2`) must match `is_nil(parent_uuid)`; a pinned `^nil` compiles to `= NULL`, never matches, and floor reordering silently updates zero rows.
- `phx-blur` payloads carry only `key`/`value`, never form params. `check_address` reads `socket.assigns.changeset`; a clause matching `%{"location" => params}` crashes the LiveView on every blur and the reconnect wipes the form.
- Never add `elixir-autogen` to the hand-written tab-label msgids in `priv/gettext`: `mix gettext.extract --merge` then finds no call site, drops them, and the sidebar falls back to English with no warning.
- **Omitting `owner_uuid:` returns every location.** A tenant-facing `list_locations/1` or `PlacePicker` without it leaks every account's addresses. Pass it explicitly. A mistaken `nil` fails closed (global rows only).
- `owner_uuid` in `attrs` is silently ignored. That's deliberate (a form forwarding browser params must not reassign ownership), so a caller that "sets the owner" through `create_location(%{owner_uuid: ...})` gets a global location; use the `owner_uuid:` opt.
- Don't put pages in `user_dashboard_tabs/0` or render `PhoenixKitWeb.Layouts.dashboard`: core retired `/dashboard` (`user_dashboard_enabled` defaults to `false`, so those routes don't exist on a default host).
- Don't give the Types tabs `permission: "locations.manage_all"`: core caches ONE permission key per LiveView module (`cache_custom_view_permission/2`, last write wins), and `LocationsLive` also serves the list, so a base-only user could lose the list. Gate Types in the LiveViews instead.
- `Scope.can?/2` resolves `locations.manage_all` through core's `ModuleRegistry` (base key + module-enabled check). The test helper starts `ModuleRegistry` and `LiveCase` enables the module; without either, every scope looks base-only.
- Organization membership changes don't refresh an open LiveView's scope: core's `Auth.set_organization` / `remove_from_organization` broadcast nothing, so `scope.user.organization_uuid` stays stale. A removed member keeps access to the organization's locations until their next page load or reconnect.
- `Auth.register_user/1` in a test needs core's Hammer rate-limiter process, which this suite doesn't start (the ETS table is missing). `fixture_user/1` inserts through the `User` schema instead.

## Architecture

```
lib/phoenix_kit_locations.ex                 # PhoenixKit.Module: admin + user tabs, permission, css_sources, project extension, before_user_delete, expected_schema, file_references
lib/phoenix_kit_locations/
├── locations.ex                             # Locations context: types, locations, assignments, duplicates, logging
├── spaces.ex                                # Spaces context: tree reads, CRUD, reorder, parent/cycle guards, logging
├── migrations.ex                            # Module-owned versioned chain (V1 adopts core V135's four tables; V2 owner_uuid; V3 latitude/longitude; V4 geocode_miss)
├── geocoder.ex                              # Geocoder behaviour + config (none by default)
├── geocoding.ex                             # address/fingerprint, enqueue, geocode_now, stale guard
├── distance.ex                              # haversine helpers
├── workers/geocode_worker.ex                # opt-in Oban job (:default queue)
├── policy.ex                                # Access: base `locations` = own locations, `locations.manage_all` = all
├── attachments.ex                           # Multi-scope files + featured image (Location and each Space)
├── errors.ex                                # Error atom -> translated message
├── geo.ex                                   # Country / subdivision / city lookups behind the address form; normalizes legacy text to codes
├── media_reorganizer.ex                     # Storage.Reorganizer source: plans legacy folder moves via the attachment hooks
├── gettext.ex                               # PhoenixKitLocations.Gettext backend
├── paths.ex                                 # URL helpers
├── translated_data.ex                       # One `data` for translations + attachment pointers: main entry mirrors the columns, pointers top-level only
├── schemas/
│   ├── location.ex                          # phoenix_kit_locations
│   ├── location_type.ex                     # phoenix_kit_location_types
│   ├── location_type_assignment.ex          # phoenix_kit_location_type_assignments
│   └── space.ex                             # phoenix_kit_location_spaces (+ kinds, kind_label/1, kind_icon/1)
└── web/
    ├── locations_live.ex                    # :index (locations) and :types lists, delete confirm modals
    ├── location_form_live.ex                # :new / :edit location (Details tab), scoped via Policy
    ├── location_structure_live.ex           # :edit Structure tab (space tree CRUD + detail panel)
    ├── location_type_form_live.ex           # :new / :edit location type
    ├── project_sites_live.ex                # Sites tab inside the projects hub
    └── components/
        ├── files_card.ex                    # files_card_body/1 (its dropzone hook is in priv/static/assets)
        ├── location_summary.ex              # cover_urls/2 + location_summary/1: shared thumbnail/name/address row (list + project Sites)
        ├── location_tabs.ex                 # the one Basics / Details / Structure / Settings strip via core <.nav_tabs variant={:border}>
        ├── owner_components.ex              # admin owner filter, owner display (name + person/organization), owner picker card
        ├── place_picker.ex                  # LiveComponent: location search (core search_picker) + space tree picker
        └── space_tree.ex                    # space_tree/1, pure presentation, picker mode
```

### Data model (UUIDv7 PKs, `use PhoenixKit.SchemaPrefix`, `timestamps(type: :utc_datetime)`)

| Schema | Table | Notes |
|---|---|---|
| `LocationType` | `phoenix_kit_location_types` | `name`, `description`, `status` (`active`/`inactive`), `data` JSONB |
| `Location` | `phoenix_kit_locations` | `name`, `description`, `public_notes`, `address_line_1/2`, `city`, `state`, `postal_code`, `country`, `phone`, `email`, `website`, `notes`, `status`, `features` JSONB, `data` JSONB, `latitude` / `longitude` (nullable `numeric(9,6)`, V3), `geocode_miss` (nullable `varchar(32)`, V4; written by `Geocoding` only), `owner_uuid` (nullable FK → `phoenix_kit_users` CASCADE, indexed; set only via `owner_changeset/2`); `has_many :location_types, through:` the join |
| `LocationTypeAssignment` | `phoenix_kit_location_type_assignments` | `location_uuid`, `location_type_uuid` (both FK CASCADE, `assoc_constraint` so FK failures come back as changesets); unique on the pair |
| `Space` | `phoenix_kit_location_spaces` | `location_uuid` (required, FK CASCADE), `parent_uuid` (self FK CASCADE), `kind` (CHECK), `name`, `description`, `notes`, `status`, `position`, `data` JSONB; indexes on `(location_uuid)`, `(parent_uuid)`, `(location_uuid, parent_uuid, position)` |

Changeset rules: `name` required (1–255); `email` must contain `@`; `website` must start with `http://` or `https://`; `status` in `active`/`inactive`; length caps on every text column.

### Activity log actions (`module: "locations"`, `mode` defaults to `"manual"`)

| Action | Resource | When |
|---|---|---|
| `location.created` / `updated` / `deleted` | `location` | Location CRUD; also `deleted` with `mode: "auto"`, `reason: "owner_deleted"` from `before_user_delete/1` |
| `location.geocoded` | `location` | geocode result written (`mode: "auto"`) |
| `location.owner_changed` | `location` | `set_location_owner/3`, only when the owner changed (`owner_from` / `owner_to`) |
| `location.types_synced` | `location` | `sync_location_types/3`, only when the set changed (`types_from` / `types_to`) |
| `location.type_added` / `type_removed` | `location` | single assignment add/remove (`type_uuid`) |
| `location_type.created` / `updated` / `deleted` | `location_type` | LocationType CRUD |
| `space.created` / `updated` / `deleted` | `location_space` | Space CRUD (children of a cascade are not logged) |
| `space.reordered` | `location_space` (resource = parent uuid) | `reorder_siblings/4` (`location_uuid`, `count`) |
| `locations_module.enabled` / `disabled` | `module` | `enable_system/0` / `disable_system/0` |

- **Settings keys:** `locations_enabled`.
- **Permissions:** base `locations` (`permission_metadata/0`; every tab carries `permission: module_key()`): the Locations pages scoped to the user's own locations. Sub-permission `locations.manage_all` (declared in `permission_metadata/0` `sub_permissions`, `Policy.manage_all_key/0`): every location, ownership, internal notes, attachments, Types. Core auto-grants sub-permissions to Admin at boot; Owner holds all keys. ⚠️ A custom role holding `locations` from before this split now sees only its own locations until it is granted `locations.manage_all`. The Sites extension declares `permission_actions: [:view]` for the hub.
- **PubSub topics:** none.

## Database & migrations

Owns a versioned chain: `PhoenixKitLocations.Migrations` via
`migration_module/0`, marker `pkloc_schema:<N>` as a `COMMENT ON TABLE` on
`phoenix_kit_locations` (a marker-less or foreign comment reads as 0). The SQL
is exposed as data (`up_statements/2`, `down_statements/2`); `up/1` / `down/1`
`execute/1` it, so they only work inside an `Ecto.Migration` run. Hosts never
hand-write a migration: `mix phoenix_kit.update` runs core's chain, then
generates a wrapper calling `up(prefix:, version:)`.

- **V1 is adoption, not creation.** Core's V135 baseline still creates
  `phoenix_kit_locations`, `phoenix_kit_location_types`,
  `phoenix_kit_location_type_assignments` and `phoenix_kit_location_spaces`
  (no later core version reshapes them). V1 re-states that DDL verbatim
  (`CREATE TABLE IF NOT EXISTS`, guarded `DO $$` PK/FK/CHECK blocks, `IF NOT
  EXISTS` indexes, core's exact object names) and stamps the marker. On
  existing installs only the marker is new; on a future core whose baseline no
  longer creates the tables, the same statements create them.
- **V2 adds ownership:** `ALTER TABLE ... ADD COLUMN IF NOT EXISTS owner_uuid uuid`, the guarded
  `phoenix_kit_locations_owner_uuid_fkey` (→ `phoenix_kit_users(uuid)` `ON DELETE CASCADE`) and
  `phoenix_kit_locations_owner_uuid_index`. It only adds objects the manifest never names, so
  no core step was needed.
- **V3 adds coordinates:** nullable `latitude` / `longitude` `numeric(9,6)`, guarded CHECKs
  `phoenix_kit_locations_latitude_range` / `_longitude_range`, and
  `phoenix_kit_locations_latitude_longitude_index`. Additive objects core's manifest never names;
  the module's own `ExpectedSchema` is regenerated with them.
- **V4 adds `geocode_miss`:** nullable `character varying(32)`, the address fingerprint a provider `:not_found` was last recorded for.
- **`down/1` never drops a table** — it only rewrites or clears the marker (rolling back to V1
  leaves the `owner_uuid` column, FK and index in place).
  `migrations_test.exs` asserts no emitted statement matches
  `DROP|TRUNCATE|DELETE`.
- **Never edit a shipped version's statements.** A change is a new version
  appended behind `target >= N` in `up_statements/2` plus a bumped
  `@current_version`.
- **A V2+ that changes shape needs core first.** Core's `ExpectedSchema`
  manifest still audits these tables (`owner: :locations`); before release add
  the altered objects to core's manifest generator `@excluded_exact`
  (`dev_docs/squash/generate_baseline.exs`), regenerate the manifest, and raise
  the `:phoenix_kit` floor to that release, or `mix phoenix_kit.repair` restores
  the V135 shape. Additive objects the manifest never names (a new table,
  index, or column) are outside its reach and need no core step. Reference:
  `phoenix_kit_legal`'s `dev_docs/reports/2026-08-10-consent-logs-extraction.md`.
- **Never write a conditional core migration** ("module absent → drop table").

The `kind` CHECK constraint (`phoenix_kit_location_spaces_kind_check`) allows
`floor room hall suite section zone aisle shelf corner`; the app list is
narrower. All five FKs (four from V135, the owner FK from V2) are `ON DELETE CASCADE`. UUIDv7 PKs and
`use PhoenixKit.SchemaPrefix` on every table-backed schema (a conformance test
enforces the latter).

## Testing

- **DB:** `phoenix_kit_locations_test` (+ `MIX_TEST_PARTITION` suffix), overridable with `PGDATABASE` (which replaces the whole name, so `MIX_TEST_PARTITION` no longer applies; `PGDATABASE` is also libpq's standard variable, so one exported for `psql` points `mix test` at that database, and `mix test.reset` would drop it: unset it, or export it only for the run). Blank or whitespace-only `PGDATABASE` / `PGPOOL` values use their defaults. `config/test.exs` honours `PGUSER` (default `postgres`), `PGPASSWORD`, `PGHOST`, `PGPOOL` (pool size; default `schedulers_online * 2`). It also sets `config :phoenix_kit, repo: PhoenixKitLocations.Test.Repo`; without it every `RepoHelper` call fails with "No repository configured".
- **`test/test_helper.exs`:** `Code.require_file`s the support modules first (Elixir 1.19 no longer auto-loads `test/support` at helper time), checks the DB with core's `PostgresPreflight` (one classified connection attempt with the repo's own credentials; skipped on a core without it, where the repo start is the check), then starts the repo, runs `PhoenixKit.Migration.ensure_current/2` (core's chain), replays `Migrations.up_statements/1` through the repo when `migrated_version_runtime/1` is behind, starts `PhoenixKit.PubSub.Manager` + `PhoenixKit.ModuleRegistry` (sub-permission resolution), sets the sandbox to `:manual`, pins `:persistent_term.put({PhoenixKit.Config, :url_prefix}, "/")`, and starts `Test.Endpoint` (`server: false`) only when the DB is available. Without a DB, `ExUnit.start(exclude: [:integration])`. Once connected, migration and sandbox errors fail startup instead of silently excluding integration tests; `test/test_bootstrap_test.exs` verifies this in an isolated VM.
- **Runs without Postgres:** the behaviour test, `errors_test`, `attachments_test`, `space_tree_test`, `core_pin_conformance_test`, `schema_prefix_conformance_test`, `migrations_test` (pins V1 and V2's table/index/constraint names, guards, cascades, prefix threading, version targeting and no-destruction; its drift lock checks every `owner: :locations` object core's `ExpectedSchema` requires is emitted, skipping when the manifest is not generated).
- **Support modules:** `Test.Repo`; `DataCase` (sandbox owner, tags `:integration`, imports `ActivityLogAssertions`, `errors_on/1`); `LiveCase` (same plus `Phoenix.LiveViewTest`, `fake_scope/1` returning a real `PhoenixKit.Users.Auth.Scope` with `cached_roles` as role-name strings, `put_test_scope/2`, `fixture_location/1`, `fixture_location_type/1`); `fixture_user/1` in both cases (a real `phoenix_kit_users` row for owner FKs); `LiveCase` also enables the module (`enable_locations/0`) and starts every conn with a `fake_scope/1` holding `locations` + `locations.manage_all` (pass `permissions: ["locations"]` for an owner-scoped user, as `scoped_locations_live_test.exs` does); `Test.Endpoint` + `Test.Router` (base `/admin/locations`, mirroring `Paths`: the test environment is single-language, so core emits no locale segment) + `Test.Layouts`; `Test.Hooks` (`:assign_scope` on_mount reads `"phoenix_kit_test_scope"` from the session into `:phoenix_kit_current_scope` / `:phoenix_kit_current_user`); `ActivityLogAssertions.assert_activity_logged/2` (`resource_uuid:`, `actor_uuid:`, `metadata_has:`); `PlacePickerHarnessLive` at `/admin/locations/__test__/place-picker` (test-only host for the LiveComponent).
- **Conformance tests:** the `:phoenix_kit` requirement keeps the compound `>= 3.13.0 and < 4.0.0` form — patch-precise floor, open ceiling (a three-segment `~> 3.13.x` excludes every later core minor and breaks hosts' `deps.get`). The committed dependency is evaluated without `PHOENIX_KIT_PATH` in a separate VM and must use Hex; every table-backed schema uses `SchemaPrefix` (checked as Elixir syntax, so comments do not count).
- **`destructive_rescue_test.exs`** DROPs tables inside the sandbox transaction to reach the `Postgrex.Error` rescue branches; it must stay `async: false` or it deadlocks against async tests holding row locks.
- **Creating the DB:** `mix test.setup` / `mix test.reset` only work under `MIX_ENV=test` (`Test.Repo` lives in `test/support`, compiled in test only). The database needs a UTF-8 ctype: under a `C`-ctype database Postgres `LOWER()` leaves non-ASCII untouched and the unicode duplicate-address test fails (`createdb -T template0 -E UTF8 --lc-ctype=en_US.UTF-8 --lc-collate=en_US.UTF-8 phoenix_kit_locations_test` when the cluster default is `C`).
- **Known noise:** `[error] Failed to assign type … / Failed to sync location types` (the FK-failure paths under test), `undefined_table` errors and warnings from `destructive_rescue_test`, and a compile-time "form with phx-change but missing id" warning from the inline rename form in `SpaceTree`.
- **Stability:** `for i in $(seq 1 10); do mix test; done` catches sandbox/activity-log flakes. Form tests target `#location-form` / `#location-type-form` / `#new-space-form` by id.

## Feature notes

| Feature | Constraint that must hold | Where |
|---|---|---|
| Spaces tree + Structure tab | A parent must be in the same Location (context guard, not DB); deletes cascade the subtree and fire only from the confirm modal | `dev_docs/guides/spaces.md` |
| Multi-scope attachments | All per-resource state lives in `attachments_by_scope`; every event carries its scope; pending folders are renamed after a `:new` insert | `PhoenixKitLocations.Attachments` moduledoc |
| Photo gallery + orphan references | `additional_photo_uuids` is a location-only pointer (dropped from space params, top-level in `data`, never mirrored into a language entry); `file_references/0` counts cover + gallery photos so core's orphan cleanup never deletes them; an update that didn't touch the gallery keeps the stored selection (`preserve_photos: true`) | `LocationFormLive`, `Locations.update_location/3`, `PhoenixKitLocations.file_references/0` |
| Media reorganizer source | `media_reorganizer/0` → `MediaReorganizer.plan/2`: a declaration of the two kinds (prefix, pointer, pending prefix, spaces parents-first) planned by core's `Reorganizer.ResourceSource`, which applies the `Reorganizer.Source` contract — change a rule there, not here. Without a configured `:attachments_parent_folder` hook it only reports; a failing hook is `:hook_error`, never root; it never creates folders | `PhoenixKitLocations.MediaReorganizer` moduledoc, core `Reorganizer.Source` / `ResourceSource` moduledocs |
| Sites project extension | One-way duck-typed contract; `ProjectSitesLive` has no `handle_params/3` and never crashes the host project page | `PhoenixKitLocations.Web.ProjectSitesLive` moduledoc |
| PlacePicker | Sends `{:place_picker_select, id, %{location_uuid, space_uuid}}`; `selected_space_uuid` is seed-once; `select_location` re-applies every search filter (active, `:location_type_uuid`, a given `:owner_uuid`) to the client-sent uuid | `PhoenixKitLocations.Web.Components.PlacePicker` moduledoc |
| Ownership + scoped access | No client-supplied value reaches another account's location: owner never cast from attrs; without `locations.manage_all` every page resolves through `Policy` (mount and save) and spaces must belong to the loaded location; owner filter omitted = all rows | `PhoenixKitLocations.Policy`, `Locations` docs, `LocationFormLive` moduledoc |

## Versioning & releases

SemVer. The version is single-sourced in `mix.exs` (`@version`); `version/0`
reads it at compile time and the behaviour test asserts against
`Mix.Project.config()[:version]`, so nothing else needs bumping.

Release procedure (the steps the maintainer runs):

1. Bump `@version` in `mix.exs`; add a `CHANGELOG.md` entry headed `## x.y.z - YYYY-MM-DD`.
2. `mix precommit` clean.
3. Commit (`"Bump version to x.y.z"`) and push; verify the push landed.
4. `mix hex.publish`.
5. Tag, matching the form of the newest existing tag (`git tag --sort=-creatordate | head -1` shows it), and push the tag.
6. GitHub release via `gh release create` if the repo does those (`gh release list` shows whether it does).

Tags are immutable pointers: never tag before the commit is pushed and the
publish has succeeded.

## Pull requests & commits

- Commit messages start with an action verb (`Add`, `Update`, `Fix`, `Remove`, `Merge`).
- Version bumps and CHANGELOG entries land with the release commit on upstream, not in feature PRs.
- Severities in every review: `BUG - CRITICAL/HIGH/MEDIUM`, `IMPROVEMENT - HIGH/MEDIUM`, `NITPICK`. Where the file goes: "Review files" below.

### Review files

The layout is core's (`dev_docs/README.md` in `phoenix_kit`):

| What | Where |
|---|---|
| A review of one pull request | `dev_docs/pull_requests/{year}/{pr_number}-{slug}/{AGENT}_REVIEW.md` |
| A release review (everything since the last release, before the next) | `dev_docs/release_reviews/{version}/{AGENT}_REVIEW.md` |
| Any other review (direct commits, a batch of merges, a topic) | `dev_docs/reviews/{YYYY-MM-DD}-{topic}/{AGENT}_REVIEW.md` |

- **`pull_requests/` holds pull requests only.** Every folder in it starts with a real PR number, and it is the only one with a `{year}/` level. A review of several PRs at once writes one file per PR there and its summary in `reviews/`.
- **A release review is filed under the version it is for**, not the previous release and not a date: a review of everything since 0.11.0 is `release_reviews/0.12.0/`. Every agent reviewing that release shares the folder.
- **Each agent writes its own file** (`CLAUDE_REVIEW.md`, `CODEX_REVIEW.md`, `GROK_REVIEW.md`, …) and never edits another agent's. A second review of the same thing by the same agent is a new section in its own file, or a file with the date in its name (`CODEX_REVIEW_2026-11-21.md`).
- **A review is written to its file, not only said in the chat.** A review that fixed things names the commits.
- `FOLLOW_UP.md` (this repo's addition), next to the reviews, records how each finding was resolved.
- **Moving a review:** `git mv` it, then fix the links to it and inside it (`git grep` the old path). A link fix is the one edit allowed in another agent's file.

## TODOs

- `PlacePicker` has no production consumer; `:selected_location_uuid` is accepted but unused and Space names inside its tree are untranslated. Trigger: the first warehouse/manufacturing integration.
- `hall`, `suite`, `corner` are allowed by the DB CHECK but not by `Space.kinds/0`; enabling one is a schema-only change (`@kinds`, `kind_label/1`, `kind_icon/1`). Trigger: a product request for that kind.
- Without `locations.manage_all` the form and Structure page hide Files (and space internal notes). `MediaSelectorModal` confines browsing to `scope_folder_id` only once the resource has a folder; with none it browses the whole library. Scoping it (e.g. its `user_uuid` attr) would let owners attach files. Trigger: an owner who needs floor plans or photos on their own locations.
- `ProjectSitesLive` is not owner-scoped: it shows every location the project's config names to anyone who can view the project. Scoping needs the viewer's scope in the hub's embed session. Trigger: projects shared across tenants.
- Core's V135 baseline still creates the four location tables (Phase 2 of the extraction). They leave core's baseline at its next squash, after which `Migrations` V1 is the only creator; nothing changes here. Trigger: the core squash PR, which should list these tables as module-owned.
