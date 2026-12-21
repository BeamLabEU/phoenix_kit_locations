# Review: everything since the 0.11.0 Hex release (release 0.12.0) — recheck

Reviewer: Mistral Vibe · Date: 2026-12-21 · Verdict: **ready to publish** (after the two fix commits below, both pushed to `main`)

Range: `0.11.0..e4e97d5` (8 commits), rechecked independently before reading
[CLAUDE_REVIEW.md](CLAUDE_REVIEW.md); its claims were then verified against
the code and against the published Hex packages. This review found two real
problems the earlier review missed or mis-stated; both are fixed on `main`:

- `a0f0756` — Fix the custom-city toggle silently clearing an unlisted city
- `72620d0` — Correct the core-floor wording (neither adopted feature first shipped in 3.13.0)

Nothing was published to Hex and no tag was created.

## Baseline (run in this environment)

- `mix deps.get` — clean, `phoenix_kit` 3.13.0 from Hex.
- `mix precommit` — passed: compile `--warnings-as-errors` clean, format
  clean, credo --strict "found no issues", dialyzer passed (7 errors, all 7
  covered by the committed `.dialyzer_ignore.exs`, 0 unnecessary skips — the
  documented Gettext/Expo false positive), `hex.audit` clean.
- `mix test` — **720 tests, 0 failures** (719 at `e4e97d5` + 1 new regression
  test). No `Excluding tags: [:integration]` line: the DB-backed tests ran
  against the live Postgres (`phoenix_kit_locations_test`), confirmed by the
  `destructive_rescue_test` `undefined_table` noise, which only occurs with a
  live DB.
- Caveat on the first run: it failed 1 test (`version/0` returned "0.11.0"
  vs mix.exs "0.12.0") because this environment's `_build` was compiled
  before the version bump and Mix did not invalidate it. `MIX_ENV=test mix
  compile --force` clears it and the full suite then passes 719/0 at
  `e4e97d5` — an environment artifact, not a release defect. The earlier
  review's "719 tests, 0 failures" baseline is confirmed.

## 1. Custom-city flow — one real bug, found by test, now fixed

I traced every transition in `update_address_params/3`, the sentinel, the
toggle, mount-time mode detection and save, and then tried to break them with
LiveView tests rather than only reading.

**BUG - MEDIUM — the "Choose from list" toggle silently destroyed the city**
(fixed in `a0f0756`). `exit_custom_city/1` ran `clear_city_field/1`, which
hand-edited the changeset (`params`, `errors`, `valid?` plus
`put_change(:city, nil)`) to blank any city not on the list. Consequence: a
location whose **stored** city is outside the country's list opens the edit
form in text mode; clicking "Choose from list" (e.g. just to see the list)
and then Save wiped the stored city — the user never edited it. I reproduced
it with a test before fixing: stored `city: "Kärdla"` (EE), open edit, click
the toggle, submit → the select rendered with nothing selected and the save
cleared the column. This contradicts the module's own rule for country and
state ("a value that matches nothing is kept, and the form offers it as an
extra option instead of dropping it" — `Geo.city_options/3` already
implements exactly that via `with_current/2"), and the earlier review listed
the clearing as correct behavior while its only test covered a value typed in
the current session on `:new`.

The fix deletes `clear_city_field/1` and `exit_custom_city/1` entirely: the
toggle now only swaps the control (`assign(socket, :custom_city, not ...)`)
and never the value. An unlisted city stays selectable in the list as an
extra option (same pattern as a legacy country/state), so toggling and saving
without picking preserves it; picking a listed city replaces it; the sentinel
still re-enters text mode. The existing test that asserted the clearing was
rewritten to assert preservation, and a new regression test covers the
stored-city loss (edit → toggle → save). The earlier review's NITPICK about
`clear_city_field/1` editing changeset internals is moot — the function is
gone, which also removes the hand-edit risk it worried about.

What I tried to break and could not (holds):

- The sentinel `"__custom__"` never reaches the DB: `validate` converts it to
  an empty city + text mode, and `save` re-strips it
  (`sanitize_custom_city_param/1`); a direct forged submit saves `city: nil`
  (tested).
- Country change clears state + city and leaves text mode; US/CA state change
  clears the city and leaves text mode; a state change in a country with
  country-wide cities (EE) keeps both mode and typed value (all tested).
- Mount-time `custom_city?/1` normalizes the country first, so a legacy
  country name still opens the right mode; a stored unlisted city opens in
  text mode so it can be edited (tested).
- `check_address` stays bound to `postal_code` only and reads the changeset,
  so the swapped city control does not affect it (verified in the template).
- Only one city control is rendered at a time (`:if` swap), and the toggle is
  `type="button"`, so nothing extra posts.
- `Geo.known_city?/3` compares the stored English name exactly; a legacy
  differently-cased city (e.g. "tallinn") opens in text mode rather than
  list mode — harmless, the value is preserved and editable either way.

NITPICK (pre-existing, not introduced in this range, not changed): `save`
does not re-run `update_address_params/3`, so a Save clicked inside the
`validate` round-trip after a country/state change can serialize the previous
render's state/city alongside the new country. This race existed in 0.11.0
with `reset_dependent_address_fields/2` and needs a sub-round-trip click to
hit.

## 2. The `phoenix_kit` floor claim — wrong on both counts, wording fixed

**BUG - MEDIUM — "3.13.0 is the first core with `:toolbar_primary` and
`assign_edit/3`" is false** (wording fixed in `72620d0`; the floor itself is
unchanged, per the maintainer's instruction). I downloaded the Hex packages
and checked, instead of only confirming 3.13.0 has the features:

- `table_default`'s `:toolbar_primary` slot is declared in **every core 3.x
  back to 3.0.0** (checked 3.0.0, 3.4.0, 3.5.0, 3.6.0, 3.7.0, 3.8.0, 3.9.0,
  3.10.0, 3.11.0, 3.12.0, 3.13.0), with the same documented semantics
  ("rendered last in the toolbar, AFTER the view toggle"). The earlier
  review's claim that "on a core below 3.13.0 an undeclared slot crashes the
  render" is incorrect — the slot was declared at the previous floor (3.5.0)
  already.
- `PhoenixKitWeb.PageHeading.assign_edit/3` first ships in **3.12.0**:
  `page_heading.ex` does not exist in 3.11.0 (no `PageHeading` module at
  all), and the file is **byte-identical** between 3.12.0 and 3.13.0
  (`assign_edit(socket, name, opts \\ [])`, same `display_name/1` trimming and
  "Untitled"). No 3.11.x or 3.12.x patch releases exist on Hex, so 3.12.0 is
  unambiguously the first.
- `table_default.ex` is likewise byte-identical between 3.12.0 and 3.13.0.

The wrong justification appeared in five places, all corrected in `72620d0`:
`mix.exs` (deps comment), `AGENTS.md` (Depends-on line and the
":toolbar_primary (after the view toggle, core >= 3.13.0)" parenthetical),
`CHANGELOG.md` 0.12.0 upgrade notes (user-facing, shipped with the package),
and `test/core_pin_conformance_test.exs` (moduledoc). The requirement
`>= 3.13.0 and < 4.0.0` and the conformance test's admit/reject lists are
untouched — the floor stays as requested; only the justification now states
the truth: it is the core this release is verified against, and neither
adopted feature alone forces it. (A future maintainer reading the old wording
could have wrongly concluded the slot or `assign_edit` requires 3.13.0 when
deciding a floor.)

## 3. Edit-page headings — holds

- Both forms set the heading in `mount/3` via core's
  `PageHeading.assign_edit/3`; neither has `handle_params/3` or `push_patch`,
  so core's per-patch clearing of `page_heading` does not apply.
- Blank names: core's `display_name/1` trims and falls back to "Untitled" in
  both `page_title` ("Edit Untitled") and `page_heading`; tested in both forms
  (a row written outside the changeset with a blank/whitespace name).
- Non-English: the location form passes
  `Spaces.translated_name(location, Multilang.current_locale())`, and
  `multilang_data_test.exs` proves the edit heading, tab title and Structure
  crumb all read the viewing-language name ("Bureau" under fr-FR) while the
  main language keeps the column. Core's catalogue carries "Edit %{name}" and
  "Untitled" in all seven non-en locales this module ships (spot-checked de,
  es, et, fr, it, ru, zh in `deps/phoenix_kit/priv/gettext`).
- The type form names by its column (`location_type.name`), which matches how
  the Types list renders (`t.name`) — consistent and documented in AGENTS.md.
  Note (not a finding): a type whose column is blank but which has a
  translation shows "Untitled", where a location would fall back to its main
  column via `translated_name/2`; the list shows the column too, so heading
  and list agree.

## 4. priv/gettext in the release commit (01ff361) — clean

- The commit removes exactly `Edit %{name}` and `Untitled` (with their
  `elixir-autogen` flags) from all 9 catalogue files (pot + 8 locales); the
  only other diff lines are `#:` reference renumbering. No other msgid was
  added, removed or re-flagged.
- A scripted check over the pot and all 8 po files confirms **no hand-written
  tab-label or permission msgid** (`Locations`, `Types`, `New Location`,
  `Edit Location`, `New Type`, `Edit Type`, `Structure`,
  `Manage all locations`) carries the `elixir-autogen` flag — the known
  `--merge` landmine was properly cleaned up.
- No leftover `msgid "Edit %{name}"` / `msgid "Untitled"` anywhere in
  `priv/gettext`, and no `gettext("Untitled")` / `gettext("Edit %{name}")`
  call left in `lib/`.

## 5. CHANGELOG.md 0.12.0 — accurate and complete except the floor note

Every user-facing change in `0.11.0..e4e97d5` is covered: the custom-city
escape hatch (Added), edit pages named by their record incl. the viewing
language on the edit heading and Structure crumb (Changed), the create
buttons moving to `:toolbar_primary` (Changed), the floor raise and the
`assign_edit/3` adoption with the two msgids moving to core's catalogue
(Upgrade notes / Changed), and the dependency updates. The docs-only commit
`e4e97d5` (review-folder move) is reasonably omitted. Two corrections lands
with this review: the "first core with" justification (fixed in `72620d0`),
and — as a consequence of `a0f0756` — the toggle now literally only
"switches between the list and a text field" as the entry says; previously it
also cleared unlisted values, which the entry did not mention.

## Claims of the earlier review, checked

| Claim | Verdict |
| --- | --- |
| 719 tests, 0 failures, integration ran, precommit clean | Confirmed (on a fresh build; see the stale-`_build` caveat above) |
| "3.13.0 is the first core with `:toolbar_primary` and `assign_edit/3`"; below 3.13.0 the slot crashes the render | **Wrong** — slot since 3.0.0, `assign_edit/3` since 3.12.0; fixed in `72620d0` |
| Leaving custom mode "clears one that is not [on the list]" — listed as correct | **Wrong** — silent data loss of a stored city; fixed in `a0f0756` |
| `clear_city_field/1` hand-edit is "correct today" (NITPICK) | Moot — function removed in `a0f0756` |
| Gettext: only the two msgids removed, autogen flags stripped | Confirmed (scripted check) |
| Headings: mount-time assign holds, trimming, core catalogue translates both strings | Confirmed |
| `check_address` bound to postal_code only, reads the changeset | Confirmed |
| CHANGELOG accurate | Confirmed except the floor justification |

## Findings

| Severity | Finding | Resolution |
| --- | --- | --- |
| BUG - MEDIUM | The "Choose from list" toggle ran `clear_city_field/1` and silently blanked any city not on the list — including a **stored** city the user never edited; toggle + Save wiped the column. Contradicts the module's keep-unmatched-values rule that `Geo.city_options/3` already implements. | Fixed in `a0f0756`: toggle only swaps the control; `clear_city_field/1`/`exit_custom_city/1` removed; existing test rewritten, new regression test added (720 tests, 0 failures). |
| BUG - MEDIUM | "3.13.0 is the first core with `:toolbar_primary` and `assign_edit/3`" was false on both counts (slot since 3.0.0; `assign_edit/3` since 3.12.0, byte-identical file), stated in mix.exs, AGENTS.md (×2), CHANGELOG.md and the conformance-test moduledoc; the earlier review's "undeclared slot crashes below 3.13.0" was also wrong. | Wording corrected in `72620d0`; floor `>= 3.13.0 and < 4.0.0` and the conformance admit/reject lists unchanged, per the maintainer's instruction. |
| NITPICK | Pre-existing (not in this range): `save` does not re-run the address-reset logic, so a Save clicked inside the validate round-trip after a country/state change can persist a stale state/city pair. Existed in 0.11.0; needs a sub-round-trip click. | Not changed; recorded for a future hardening pass. |
| NITPICK | `Geo.known_city?/3` is an exact, case-sensitive match on the English name; a legacy differently-cased stored city opens in text mode instead of list mode. Value preserved and editable either way. | Not changed. |

## Verdict

**Ready to publish.** The range is sound: the gate is green (720 tests,
0 failures with the `:integration` tests running against the live DB;
`mix precommit` clean), the gettext hygiene holds, the headings behave
correctly in blank and non-English cases, and the CHANGELOG is complete. The
two problems found in this recheck — the custom-city toggle's silent data
loss and the incorrect core-floor justification — are fixed and pushed on
`main` (`a0f0756`, `72620d0`); publish from a build that includes them.
Per instructions, nothing was published to Hex and no tag was created; the
release steps (push already done, `mix hex.publish`, tag `0.12.0`, GitHub
release) remain for the maintainer.
