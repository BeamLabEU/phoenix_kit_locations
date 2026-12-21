# Review: everything since the 0.11.0 Hex release (release 0.12.0)

Reviewer: Claude (Opus 5.5) · Date: 2026-12-21 · Verdict: ready to publish

Range: `0.11.0..84ea88f` (6 commits), plus the release commit that this
report ships in. Contents of the range:

- `5a6d8a6`, `0a433dc`, `5afb5a2`: PR #22. Edit pages are named by their
  record (`page_heading` = name, `page_title` = "Edit <name>", no record
  crumb), and a location is named in the viewing language on the edit page
  and in the Structure crumb. Its own review and follow-up are in
  [22-edit-page-record-heading](../../pull_requests/2026/22-edit-page-record-heading/).
- `e76d40b`: the **custom-city escape hatch** (`Geo.known_city?/3`, the
  "Other (enter custom)…" sentinel, the "Enter a custom city" / "Choose from
  list" toggle, an unknown stored city opening in text mode), with tests.
- `54e2729`, `84ea88f`: `mix.lock` bumps. `phoenix_kit` was already locked
  at 3.13.0 from Hex.

Baseline: `mix test` 719 tests, 0 failures, with the DB-backed
`:integration` tests run against a live Postgres. `mix precommit` was clean.

## The release commit

1. **Core floor `>= 3.5.0` → `>= 3.13.0 and < 4.0.0`** (`mix.exs`). The
   compound form, a patch-precise floor and an open ceiling, is kept.
   `test/core_pin_conformance_test.exs` now admits 3.13.0, 3.13.1, 3.14.0
   and 3.99.9, and rejects 3.5.0, 3.12.0, 3.12.9 and 4.0.0 (plus older
   versions). Nothing in the lock changes.
2. **Adopted the two core features that 3.13.0 ships.** AGENTS.md said to
   wait for a core release that ships them:
   - `table_default`'s `:toolbar_primary` slot. "New Location" and "New
     Type" moved there from `:toolbar_actions`. On a core below 3.13.0 an
     undeclared slot crashes the render, so this change *requires* the new
     floor.
   - `PhoenixKitWeb.PageHeading.assign_edit/3` replaces the duplicated
     `edit_titles/1` in `LocationFormLive` and `LocationTypeFormLive`. Both
     now have a pipeable `header_titles/3`. The two module msgids `Edit
     %{name}` and `Untitled` were dropped from all 8 catalogues (via
     `gettext.extract --merge`). Core's catalogue translates both in every
     language this module ships (checked in `deps/phoenix_kit/priv/gettext`
     for de, es, et, fr, it, ru, zh).
3. **Catalogue hygiene.** `--merge` re-flagged the hand-written tab-label
   msgids `elixir-autogen`, the known landmine. The flag was stripped again,
   so `git diff priv/` contains only the two removed msgids and `#:`
   reference renumbering.
4. Docs: AGENTS.md (floor, `:toolbar_primary`, `assign_edit/3`, the
   core-catalogue exception in the Gettext rule, and the removed
   `edit_titles` TODO), CHANGELOG `0.12.0`, `@version` 0.12.0.

## What was checked and holds

- **Custom city flow (`e76d40b`).** Transitions in
  `update_address_params/3`: a country change clears state and city and
  leaves custom mode. A US/CA state change clears the city and leaves custom
  mode. A state change elsewhere keeps the mode, because the city list does
  not depend on it there. The sentinel switches to custom mode with an empty
  city. Otherwise the current mode is carried. `save` strips a stray
  sentinel (`sanitize_custom_city_param/1`), so `"__custom__"` never
  reaches the DB. `toggle_custom_city` is a no-op when the country has no
  list. Leaving custom mode keeps a city that is on the list and clears one
  that is not, along with its error and the address warning. At mount,
  `custom_city?/1` normalizes the country first, so a legacy country name
  still opens the right mode. The toggle and the hidden input are
  `type="button"` / swapped with `:if`, so nothing extra posts.
  `check_address` is still bound to `postal_code` only, and it reads the
  changeset, so the swapped city control does not matter to it.
- **Headings.** Both forms still set the heading in `mount/3`, and neither
  has `handle_params/3` or a `push_patch`, so core's per-patch clearing of
  `page_heading` does not apply. `assign_edit/3` also assigns
  `page_heading_path: nil`, which matches the documented "no heading path".
  It trims the name ("  Copper " → "Copper"), which the old helper did not:
  a harmless improvement.
- **Gettext rule.** `test/gettext_catalog_test.exs` forbids module files
  that *use* core's backend. Calling core's `PageHeading` is not that, and
  the test passes. The relay through core's catalogue is now documented
  next to the `Attachments` exception.
- **Policy / scoping.** Nothing in the range touches `Policy`, the contexts,
  migrations or attachments. The custom-city events take no uuid and write
  nothing.

## Findings

| Severity | Finding | Resolution |
| --- | --- | --- |
| IMPROVEMENT - MEDIUM | `edit_titles/1` was duplicated in both forms with its own two msgids, pending a core release. 3.13.0 is that release. | Replaced by `PageHeading.assign_edit/3`; msgids dropped; TODO removed from AGENTS.md. |
| IMPROVEMENT - MEDIUM | The create buttons sat in `:toolbar_actions`, before the view toggle, because the `:toolbar_primary` slot was unreleased. On phones the toggle hides, so the button shifted. | Moved to `:toolbar_primary`. The floor is raised so that no host can resolve a core without the slot. |
| NITPICK | "Untitled" now uses core's wording in two languages: et "Nimetu" → "Pealkirjata", zh "未命名" → "无标题". | Accepted: one wording across the admin. |
| NITPICK | `clear_city_field/1` edits changeset internals by hand (`params`, `errors`, `valid?`) instead of re-casting. It is correct today: `Location.changeset/2` has no cross-field validation on `city` beyond its length cap. | Not changed. Revisit if `city` gains a validation that depends on another field. |

## How to recheck

```bash
git show --stat HEAD                 # the release commit
git diff 0.11.0..HEAD -- lib test mix.exs
mix deps.get && mix precommit        # compile -Werror, format, credo --strict, dialyzer, hex.audit
mix test                             # expect 719 tests, 0 failures (needs the test DB)
grep -c 'elixir-format, elixir-autogen' priv/gettext/default.pot   # expect 0
grep -rn 'msgid "Edit %{name}"\|msgid "Untitled"\|gettext("Untitled")' lib priv/gettext   # expect nothing
```

Publishing is not done here. Per AGENTS.md: push, `mix hex.publish`, then
tag `0.12.0` (bare, like `0.11.0`), then `gh release create 0.12.0` (the
repo has GitHub releases).
