# Review: everything since the 0.10.0 Hex release

Range `0.10.0..d91c4dc`: 28 commits. The bulk is PR #21, location coordinates
and opt-in geocoding (chain V3/V4, `Distance`, `Geocoder`, `Geocoding`,
`GeocodeWorker`, `list_locations(near:)`, form fields), merged with the fixes from
[Codex's review](../../pull_requests/2026/21-location-coordinates/CODEX_REVIEW.md). The rest is
`d9cc904`, which merged the tab strips into one, rebuilt the owner picker and
display, added files-folder orphan references and the Structure card action,
plus dependency bumps.

Baseline before any fix: `mix test` 704 tests, 0 failures. `mix precommit` was clean.

## What was checked and holds

- **Stale-write guard.** The job carries the fingerprint and coordinates from
  enqueue time. `write_geocoded_coordinates/4` and `record_geocode_miss/2`
  re-check them under `FOR UPDATE`. `update_location/3` computes the enqueue
  target as the locked row plus changes, never `apply_changes/1`. The
  coordinate-pair check uses the locked row for an untouched coordinate.
- **Enqueue placement.** The job is inserted after the update transaction
  commits, so a rollback never leaves a job behind. When the host wraps the
  call in its own transaction, the `Geocoder` moduledoc covers that case.
  `record_geocode_miss/2` never calls `rollback/1`, so a stale miss inside a
  host transaction cannot doom it.
- **Uniqueness.** The unique keys include the expected coordinates, so a job
  for the same address but different coordinates is not swallowed.
  `enqueue_missing/1` counts only `conflict?: false` inserts.
- **`near:` SQL.** The bounding box covers the widest meridian span
  (`asin(sin d / cos φ)`), the pole and full-span cases, and antimeridian
  wrapping on numeric `mod`. `LEAST(1, …)` keeps ASIN in its domain. Adding a
  `type_uuid` join adds no `DISTINCT`, so ordering by the fragment is valid.
- **Migrations.** V3/V4 are additive and guarded, never edit V1/V2, and
  `down` drops nothing.
- **Core floor 3.5.0.** Everything new from core already exists at 3.5.0:
  `search_picker`'s `row_layout` / `search_on_focus` / `close_on_pick`,
  `Auth.list_users_paginated/1`, `Storage.FolderLink`, and the user columns
  `managed_by_members` / `contact_email` (core 3.3.0). I checked them against
  the `v3.5.0` tag. Optional user fields are read with `Map.get`.
- **Owner picker.** `pick_owner` only accepts uuids from the rows this socket
  last pushed. The client-sent `limit` is clamped to 1..50. A managed
  organization's `@organization.invalid` login address is never shown.
- **`file_references/0`.** The files-folder subqueries filter out null
  pointers, and `NOT IN` over link rows fails safe (a NULL keeps the file).
  `FolderLink` uses `SchemaPrefix`.

## Findings

| Severity | Finding | Resolution |
| --- | --- | --- |
| BUG - MEDIUM | `GeocodeWorker` retried a contract-breaking geocoder reply (`:ok`, `nil`, a bare map) five times. `call_geocoder/3` returned `{:error, {:invalid_result, other}}`, but the worker cancels only on the bare `:invalid_result` atom. No retry can fix a host bug, so each such save burned five provider calls with backoff. | `call_geocoder/3` now logs the reply and returns `{:error, :invalid_result}`, which matches the documented `error()` type. The job cancels. Test: `a reply outside the callback contract cancels instead of retrying`. |
| BUG - MEDIUM | `list_locations(near: {lat, lng, radius})` raised `Decimal.Error` for a Decimal radius outside float range (`1e400`), and also for one below the smallest float (`1e-400`, effectively zero). Every other malformed `near:` value raises `ArgumentError`, so a caller rescuing that missed these. | The radius conversion now refuses NaN/infinite/huge values (→ `ArgumentError`) and reads a sub-float radius as `0.0`. Test: `near: a radius Decimal can't make a float is refused or zero, never a Decimal.Error`. |
| IMPROVEMENT - MEDIUM | `enqueue_missing/1` loaded every location with its types preloaded through `list_locations/1`, then filtered `latitude IS NULL` in Elixir. | Added the internal `Locations.list_locations_without_coordinates/1`. It runs the null filter in SQL with no preload, keeps the same `:owner_uuid` / `:status` semantics, and is reused through `filter_owner/2`. The test now also covers the filters. |
| IMPROVEMENT - MEDIUM | `geocode_on_save?/3` hashed the old and new address (two SHA-256s) on every create/update, even with geocoding off, which is the default. | It now checks `Geocoder.on_save?()` before computing any fingerprint (`address_needs_geocode?/3`). Behaviour is unchanged; the existing on/off save tests cover it. |
| NITPICK | Job args serialized the struct's Decimal as-is. A host-built struct holding `1.5` and the row's `1.500000` produced different unique keys for the same state, and a plain float/integer coordinate raised `FunctionClauseError` in `coordinate_arg/1`. | Job args are now rounded to the column's 6 places, and plain numbers are accepted. Test: `job args carry coordinates at the column's 6 places…`. |

## Deliberately not changed

- **An address change re-geocodes over hand-typed coordinates** that the same
  save left alone. AGENTS.md documents this ("either the address changed …")
  and the stale guard covers it. Changing it would need a "typed by hand" flag
  per row, which is a product decision.
- **`count_locations/1` ignores `near:`.** No caller needs it. Adding it means
  duplicating the bounding-box query, so it waits for a consumer.
- **`geocode_now/2` with a host-supplied `expect:` that has no `:fingerprint`**
  fails with a `FunctionClauseError`. The shape is documented, and the job and
  the default always supply it.
- **`search_on_focus` etc. on cores below 3.5.0** are not an issue: the floor
  is 3.5.0.

## Verification

`mix precommit` (compile with warnings as errors, format, credo --strict,
dialyzer, unused-deps check, hex.audit) is clean. `mix test`: 707 tests,
0 failures.
