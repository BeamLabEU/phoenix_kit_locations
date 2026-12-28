# PR #23 Review — Lookups, space saves, uploads, form hints, Sites tab checks

- **PR:** [#23](https://github.com/BeamLabEU/phoenix_kit_locations/pull/23)
- **Author:** mdon
- **State:** OPEN at review time (`c492a83`, branched from `efdc659`)
- **Reviewer:** Claude (Opus 5.6)
- **Date:** 2026-12-28
- **Skills applied first:** `elixir:phoenix-thinking`, `elixir:ecto-thinking`
- **Verdict:** Approve with fixes. The PR merges cleanly onto `d4c13cd` and its
  756 tests pass there, on core 3.14.1. One of its own fixes (the space
  featured image) still loses data on a second save; that should land fixed.

## Findings

### BUG - HIGH: another session's featured image is erased on the second save

`LocationStructureLive.featured_unsaved?/1` compares the staged pointer in the
attachments state with `selected_space.data["featured_image_uuid"]`. After a
save with `preserve_featured: true`, `selected_space` becomes the saved row,
which holds the other session's image, but `Attachments.put_resource/3` leaves
the staged pointer as it was. The two now differ, so an untouched panel shows
"Featured image changed", and the next save sends `preserve_featured: false`
and erases the image. This is the loss the PR sets out to prevent, one save
later. Reproduced with a test.

**Fix:** a save re-mounts the panel from the saved row, and the comparison uses
the value the panel opened with (`loaded_featured_uuid`).

### BUG - MEDIUM: a pointer to a missing file reads as a staged change

`Attachments.mount/2` resolves the pointer to `nil` when its file is gone, while
`featured_unsaved?/1` compared with the raw pointer. Selecting such a space
showed the unsaved hint at once, and its save could erase an image picked
elsewhere since. Reproduced with a test. **Fix:** the same baseline.

### BUG - MEDIUM: renaming the open space drops the staged image

The new hint says only selecting another space discards the change, but an
inline rename of the open space re-mounted its Files card and dropped it
silently. The re-mount is older than this PR; the promise is new. **Fix:** a
rename refreshes the space and the form and leaves the Files card alone.

### IMPROVEMENT - MEDIUM: `select_space` reads fresh rows without a fresh access check

It used to show the tree loaded at mount. It now reads the row, so a user whose
location was reassigned while the page was open could keep reading its current
content. **Fix:** `select_space` goes through the same `Policy` recheck as the
Structure writes.

### NITPICK: selecting a space deleted elsewhere did nothing

The click was ignored and the dead node stayed in the tree. **Fix:** it reports
"Space not found." and reloads the tree, as rename and delete report it.

### NITPICK: `AGENTS.md` missed two of the changes

The Sites tab's warnings and viewer scope, and the geocode job's timeout and
unique states, were not described. **Fix:** added.

## Not fixed, on record

- **NITPICK** With `:executing` in the unique states, a job orphaned by a node
  crash blocks the same location and address from being queued again until
  Oban's Lifeline rescues it. Core's installer configures Lifeline, so only a
  host that removed it is affected. Now noted in `AGENTS.md`.
- **NITPICK** The unconfirmed-coordinates warning also shows for a pin placed by
  hand after a miss, and stays until the address changes or a look-up succeeds.
  The PR's decision L1 accepts this: hand-typed and geocoded coordinates are
  not distinguishable without a schema change.
- **NITPICK** That warning is computed at mount, so it does not react while the
  address is being edited. It is correct again after the save.

## Checked and holds

- **Retry hint.** "Clear both fields and save" does trigger a look-up despite the
  remembered miss: `address_needs_geocode?/3` honours a clear in the same save.
- **Owner.** A form mounted without the owner card never applies its empty owner,
  on edit or on new, even if the role gains `manage_all` before the save.
- **Uploads.** A finished entry is checked against the live scope before storing.
- **Unique index name.** `..._location_uuid_location_ty` matches the truncated
  name in `Migrations`, so a raced assignment is a changeset error.
- **Sites tab.** The hub's sessions do carry `current_user_uuid`; "Open location"
  applies the rule of `Policy.get_location/2` without a query per card.
- **Copy button.** `CopyToClipboard` ships in core's bundle with these attributes.
- **Catalogues.** The hand-written tab labels are still free of `elixir-autogen`.
