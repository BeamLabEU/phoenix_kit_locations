# Follow-up Items for PR #22 — Edit pages named by their record

Resolution of [CLAUDE_REVIEW.md](CLAUDE_REVIEW.md) findings, applied in the
commit that merges the PR. Triaged 2026-12-11.

## Fixed

- ~~**IMPROVEMENT - MEDIUM** the PR no longer merged into `main`~~ — the nine
  catalogue conflicts are resolved from `main`'s catalogues: re-extracted on the
  merged tree, the PR's translations of `Edit %{name}` and `Untitled` ported to
  all eight locales, and the `elixir-autogen` flag stripped again from the five
  hand-written labels. Against `main` the catalogues gain the two msgids and
  nothing else.
- ~~**IMPROVEMENT - MEDIUM** the heading named a location in the main
  language~~ — `LocationFormLive` resolves the edit heading, and
  `LocationStructureLive` its location crumb, with
  `Spaces.translated_name(location, Multilang.current_locale())`, as the list
  row does. Locked by a French-locale test in `multilang_data_test.exs`.
- ~~**IMPROVEMENT - MEDIUM** `AGENTS.md` documented the old shapes~~ — the
  "Page headers" convention gives the new shapes, the older-core fallback, the
  no-patch condition that lets the forms set the heading in `mount/3`, the
  viewing-language rule and `#header-heading`.
- ~~**NITPICK** the "Untitled" fallback had no test~~ — one test per form
  blanks the column outside the changeset and asserts "Untitled" /
  "Edit Untitled".

## Open

- **NITPICK** `edit_titles/1` is duplicated in the two forms. Replace both with
  core's `PhoenixKitWeb.PageHeading.assign_edit/3` once a core release ships it
  and the `:phoenix_kit` floor is raised to that release (TODO in `AGENTS.md`).
- **NITPICK** Russian translates `Edit` and `Edit %{name}` with different
  verbs. It matches core's catalogue; left as is.

## Files touched

`lib/phoenix_kit_locations/web/location_form_live.ex`,
`lib/phoenix_kit_locations/web/location_structure_live.ex`,
`test/phoenix_kit_locations/web/location_form_live_test.exs`,
`test/phoenix_kit_locations/web/location_type_form_live_test.exs`,
`test/phoenix_kit_locations/web/multilang_data_test.exs`, `priv/gettext`,
`AGENTS.md`, this folder.

## Verification

`mix test`: 719 tests, 0 failures against `phoenix_kit` 3.11.0 from Hex (716
plus three new). `mix precommit` (compile `--warnings-as-errors`, format, credo
`--strict`, dialyzer, deps and hex audit) passed.
