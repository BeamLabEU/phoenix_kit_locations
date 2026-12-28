# Review: everything since the 0.12.0 Hex release (release 0.13.0) — second review

Reviewer: Mistral Vibe · Date: 2026-12-28 · Verdict: **ready for the
maintainer's release steps** — gate green after one fix below. Not published,
not tagged.

Range: `0.12.0..deb22ed` plus the uncommitted prepared tree (the 0.13.0
version bump, CHANGELOG, README/AGENTS.md doc updates, and the first
reviewer's fixes). [CLAUDE_REVIEW.md](CLAUDE_REVIEW.md) was read first; every
claim I rely on was then verified against the code and against `phoenix_kit`
3.14.1 from Hex in `deps/`.

## Baseline (run in this environment)

- `mix test` — **767 tests, 0 failures**, run twice (before and after the fix
  below), integration tests against the live Postgres
  (`phoenix_kit_locations_test`; the `destructive_rescue_test` noise confirms
  the DB-backed tests ran). Matches the first review's count.
- `mix precommit` — **failed on the first run, green after the fix**:
  compile `--force --warnings-as-errors` clean, `deps.unlock --check-unused`
  clean, `hex.audit` clean, `format --check-formatted` clean, credo --strict
  "found no issues", dialyzer passed (7 warnings, all 7 covered by the single
  committed `.dialyzer_ignore.exs` entry — the documented Gettext/Expo false
  positive — 0 unnecessary skips).
- Note: another Vibe session on this shared box was running its own long
  `mix test` concurrently (different session, not mine). Both runs passed;
  mentioned only so a future flake is not misattributed.

## Finding, fixed

### BUG - MEDIUM (release gate): `hex.audit` red on mint 1.12.1 — fixed in `mix.lock`

The prepared tree could not pass the project gate: `mix precommit` stopped at
`cmd mix hex.audit` with a MEDIUM advisory against **mint 1.12.1**
(EEF-CVE-2026-155482 / GHSA-342q-p7p7-qqcm, unbounded content-length values
cost CPU on every HTTP/1 body fragment and HTTP/2 response). `mix.lock` is not
part of the prepared diff, so this is an advisory **published today
(2026-12-28)**, after the first review's green run — not a regression the
prepared changes introduced. But the release procedure requires precommit
green, so it blocks 0.13.0 as prepared.

**Fix:** `mix deps.update mint` → **1.12.2**, released today with the fix;
`phoenix_kit`'s `~> 1.11` constraint (and finch's `~> 1.8`) allow it. One
line in `mix.lock`, the same pattern as `72ba728` ("Update plug in mix.lock
to clear hex.audit"). Full suite re-run green after the bump; the whole
`mix precommit` then passed end to end.

No code changes were needed: the prepared diff itself held up under review
(below).

## The first review's fixes, verified against core 3.14.1

- **Deactivated viewer counts as nobody.**
  `PhoenixKitWeb.Users.Auth.assign_embedded_current_user/2` exists in core
  3.14.1 (`deps/phoenix_kit/lib/phoenix_kit_web/users/auth.ex:1889`): it
  assigns `:phoenix_kit_current_user` / `:phoenix_kit_current_scope`, no-ops
  when a scope is already assigned (so the router-mounted test path through
  `Test.Hooks` still works), runs `Auth.ensure_active_user/1`, requires a
  managed organization's own session token, and rescues DB errors to
  anonymous itself — the tab's own `rescue`/`catch` is a second net, not the
  only one. The security property the fix rests on also holds downstream:
  `Storage.authorized_url/4` accepts a nil scope and returns nil unless
  `Libraries.can?(scope, file, :read)`, so an anonymous viewer gets no
  private cover URL.
- **The 36-byte id rule loses nothing.** In the locked ecto, `Ecto.UUID.cast/1`
  accepts exactly two shapes: the 36-byte hyphenated text (downcased through
  `c/1`, which is why the upcased-duplicate regression test is valid) and any
  16-byte raw binary. It never accepted 32-byte hyphen-less hex, so
  `cast_id/1` rejects no config value the old code accepted — it only stops
  the 16-byte text ("main-warehouse-1") being read as a raw uuid.
- **Dedup and counts.** `split_ids/1` dedups canonical (downcased) ids after
  restoring config order; `missing_count` is computed on the deduped ids, so
  an id configured twice is shown and counted once. Malformed values are
  still counted per occurrence — the wording ("%{count} configured values are
  not location ids") stays accurate either way; noted, not changed.
- **`@location_writes` placement is right.** `start_rename_space` reads the
  row fresh for the name and `delete_space` for the name plus
  `Spaces.count_descendants/1`, both through `space_in_location/2`; both now
  re-resolve the location through `Policy` first. `confirm_delete_space` was
  already in the list, so the modal→confirm path re-checks at both ends. The
  wrapper's re-dispatch pattern-matches `{:noreply, socket}`; every clause
  reachable from the list returns that shape.
- **`reload_tree/1`** is behavior-preserving for `submit_delete` and adds the
  selection-clearing to `select_space`'s not-found branch; the new test
  (child selected, parent deleted elsewhere, re-select the parent) exercises
  the cascade case, and the scoped test covers both new events redirecting
  after a reassignment.
- **Gettext.** The new msgid ("None of the configured locations can be
  shown.") is translated in all seven non-en catalogues; no fuzzy flag was
  introduced anywhere in the diff; `en` keeps its empty-msgstr convention
  (the msgid is the English text; the catalog test checks only non-en). The
  hand-written tab-label and permission-label msgids keep their
  no-`elixir-autogen` flags in pot and po — the catalog test asserts exactly
  this and passed.
- **CHANGELOG claims spot-checked against the code:** the floor is
  `>= 3.14.1 and < 4.0.0` (`mix.exs`, was `>= 3.13.0` per `01ff361`);
  `Locations.get_location/1` returns nil for a malformed uuid
  (`locations.ex:243`); `get_location_by/2` and `get_location_type_by_name/1`
  take the first created match (`order_by inserted_at, uuid, limit 1`); the
  geocode-timeout upgrade note matches the worker (`@default_timeout 30_000`,
  `geocode_timeout` config, a killed attempt retried like any other error);
  the entry date 2026-12-28 is today. The regression tests are real: e.g. the
  "16 characters" test fails on the old `split_with`/`Ecto.UUID.cast` path,
  which counted that text as a missing location rather than a malformed value.

## On record (not fixed, deliberately)

- The three "Not fixed, on record" items of the PR #23 review are unchanged
  and still accurately described there.
- Pre-existing, outside this diff: the empty state's "Find them in Locations"
  button renders for any project viewer, including one without the base
  `locations` permission (they would hit the permission gate on the target
  page). The "Open location" links are correctly gated. Worth a decision
  only if a host cares; not changed here to keep this review's diff minimal.

## Verification

On the final tree (prepared diff + the mint 1.12.2 lock bump), `phoenix_kit`
3.14.1 from Hex: `mix test` 767 tests, 0 failures; `mix precommit` green end
to end (compile `--warnings-as-errors`, `deps.unlock --check-unused`,
`hex.audit`, `format --check-formatted`, credo --strict, dialyzer).

Nothing was published to Hex, no tag was created, and no release commit was
made — those steps remain the maintainer's.
