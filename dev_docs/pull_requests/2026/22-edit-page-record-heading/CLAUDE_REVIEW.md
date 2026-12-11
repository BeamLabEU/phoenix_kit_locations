# PR #22 Review — Name the location and location type edit pages by their record

- **PR:** [#22](https://github.com/BeamLabEU/phoenix_kit_locations/pull/22)
- **Author:** mdon
- **State:** OPEN at review time (`5a6d8a6`, branched from `54e2729`)
- **Reviewer:** Claude (Fable 5.2)
- **Date:** 2026-12-11
- **Skills applied first:** `elixir:phoenix-thinking`
- **Verdict:** Approve. The change is correct; it needs a conflict resolution to
  land, and three small things are worth fixing with it. Resolutions are in
  [FOLLOW_UP.md](FOLLOW_UP.md) once the PR is integrated.

## Scope

The two edit forms drop the record crumb and set `page_title` to "Edit <name>"
(the browser tab) and `page_heading` to the name (the admin bar), following
core's "Edit pages" rule (`dev_docs/guides/2026-09-25-admin-header-trail.md`,
core PR #1105). `Test.Layouts` gains `#header-heading`, three tests follow, and
the catalogues gain `Edit %{name}` and `Untitled` in all eight locales.

## What was checked and holds

- **Setting the heading in `mount/3` is safe here.** Core clears `page_heading`
  on every `handle_params` after the first, so a heading set in `mount/3` lasts
  only until the first patch. Neither `LocationFormLive` nor
  `LocationTypeFormLive` defines `handle_params/3` or calls `push_patch`: the
  form tabs are events, `?tab=` is read once at mount, the Structure tab is
  another LiveView, and every save or failure `push_navigate`s away. The heading
  cannot go stale after a rename either, since a save leaves the page.
- **Published core does not crash on the new assign.** `phoenix_kit` 3.11.0
  (the locked release) has no `page_heading`. It is a socket assign the layout
  reads with `assigns[:page_heading]`, not an undeclared slot or attr, so an
  older core ignores it and the bar reads "Locations / Edit <name>", which
  core's guide accepts. This is not the `:toolbar_primary` failure of PR #19.
- **No `page_heading_path`.** A location and a type have no page of their own,
  so the name is plain text, as the guide asks.
- **New pages** assign no `page_heading`; their titles are unchanged.
- **Catalogues.** Against the PR's own base the only message changes are the
  two new msgids, translated in every locale (the wording matches core's
  catalogue). The hand-written tab-label msgids keep their flags, and `Edit`
  still has call sites (the row menus), so nothing was pruned.
- **No version bump or CHANGELOG entry**, as the repo asks of feature PRs.

## Findings

### IMPROVEMENT - MEDIUM — the PR no longer merges into `main`

`e76d40b` re-extracted the catalogues after the PR branched, so all nine files
under `priv/gettext` conflict (source-reference lines only). Resolution: take
`main`'s catalogues, run `mix gettext.extract --merge` on the merged tree, port
the PR's sixteen translations of the two new msgids, and strip the
`elixir-autogen` flag `--merge` re-adds to the five hand-written labels. The
result differs from `main` by the two msgids and nothing else.

### IMPROVEMENT - MEDIUM — the heading names a location in the main language

`header_titles(:edit, location)` passes `location.name`, the main-language
column. The list row that leads to the page shows
`Spaces.translated_name(location, Multilang.current_locale())`, and the form
opens its name field on the viewing language (`open_on: :viewing_language`).
On a multilingual site viewed in French, the row "Bureau" opens a page headed
"Main Office" with a tab titled "Edit Main Office", above a name field that
reads "Bureau".

The old record crumb had the same source, so this predates the PR, but the PR
turns that name into the page's title and its tab. Fix: resolve the heading
with `Spaces.translated_name/2`, and the Structure page's location crumb with
it, so the two sibling tabs agree. Types are left on the column: the Types list
shows `t.name` untranslated, so the heading already matches its row.

### IMPROVEMENT - MEDIUM — `AGENTS.md` still documents the old shapes

The "Page headers" convention still gives "Locations / <name> / Edit" and
"Locations / Types / <name> / Edit", says the record crumb is text, and lists
`Test.Layouts`' ids without `#header-heading`. It also needs the one rule that
keeps this change correct: the heading is set in `mount/3` only because neither
form patches, and a form that starts patching must assign it in
`handle_params/3`. Fix: rewrite the paragraph.

### NITPICK — the "Untitled" fallback has no test

`edit_titles/1` falls back to "Untitled" for a `nil` or blank name. The
changeset requires a name, so only a row written outside it reaches the branch,
and nothing exercises it. Fix: one test per form that blanks the column
directly and asserts "Untitled" / "Edit Untitled".

### NITPICK — `edit_titles/1` is written twice

The same four lines and comment sit in both forms. Core's
`PhoenixKitWeb.PageHeading.assign_edit/3` does the same job (and trims the
name, which this copy does not) but is unreleased, and its guide tells a module
to assign the keys itself until its core floor has the helper. A shared module
for two call sites that core will replace is not worth adding. Not fixed;
recorded as a TODO in `AGENTS.md` with the trigger (a core release that ships
`PageHeading`).

### NITPICK — Russian uses two verbs for "Edit"

`Edit` is "Редактировать" and `Edit %{name}` is "Изменить %{name}". Core's
Russian catalogue translates `Edit %{name}` the same way, so the header agrees
with core's own edit pages. Left as is.

## Verification

On `main` (`e76d40b`) merged with `5a6d8a6`, with the fixes above:

- `mix test`: 719 tests, 0 failures (716 plus three new).
- `mix precommit` (compile `--warnings-as-errors`, format, credo `--strict`,
  dialyzer, deps and hex audit): passed.

Not run: the suite against unreleased core with `page_heading`. `Test.Layouts`
mirrors the two assigns, and the author checked the pages in a browser on core
from #1105.
