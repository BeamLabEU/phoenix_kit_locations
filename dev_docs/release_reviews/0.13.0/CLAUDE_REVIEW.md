# Review: everything since the 0.12.0 Hex release (release 0.13.0)

Reviewer: Claude (Opus 5.6) · Date: 2026-12-28 · Verdict: ready for the second
reviewer; not published

Range: `0.12.0..deb22ed` (10 commits after the tag), plus the uncommitted fixes this report ships
with. Contents: the `efdc659` address fix, PR #23 (its own review and follow-up
are in [23-general-review-fixes](../../pull_requests/2026/23-general-review-fixes/)),
the core floor 3.14.1, and lock updates.

Baseline at `deb22ed`: `mix test` 761 tests, 0 failures.

## Findings, all fixed

### BUG - MEDIUM: the Sites tab trusted a deactivated viewer

`ProjectSitesLive` built the viewer's scope with `Auth.get_user/1` and
`Scope.for_user/1`. A deactivated account kept its permissions there: it got the
"Open location" links and its scope was used to authorize private cover images.
A managed organization's uuid was likewise accepted without its session token.
**Fix:** core's `assign_embedded_current_user/2`, the helper the projects hub
itself uses, with the tab's never-crash guard around it. Tested.

### BUG - MEDIUM: two Structure events read a space after access was lost

PR #23 put `select_space` behind the `Policy` recheck because it reads the row
fresh. `start_rename_space` (the name) and `delete_space` (the name and the
descendant count) read it fresh too and were left out. **Fix:** both are in
`@location_writes`. Tested.

### NITPICK: the panel of a space deleted elsewhere stayed open

`select_space` on a missing space reloaded the tree but kept an open panel whose
space had gone, itself or through its parent. **Fix:** it shares the delete
path's `reload_tree/1`, which clears such a selection. Tested.

### NITPICK: Sites tab configured values

- Any 16-character text ("main-warehouse-1") counted as a deleted location,
  because `Ecto.UUID.cast/1` reads 16 bytes as a raw uuid.
- An id configured twice was shown, or counted missing, twice.
- With nothing to show, the tab said the locations "no longer exist" even when
  the values were only malformed or the read had failed. It now says none of
  them can be shown, in all eight catalogues.

All tested.

### NITPICK: docs

The install snippets named `~> 0.10`, the README's route table had no Structure
page, and `geocode_timeout` was documented only on the worker. **Fix:** updated.

## Checked and holds

- **Address params.** The country and state comparison uses what the submitted
  controls were rendered for. That also keeps state and city through LiveView's
  form recovery after a reconnect, where the changeset starts from the stored row.
- **Featured image baseline** across save, rename, removal and a pointer to a
  missing file.
- **Type sync** inserts the set, and the declared constraint name is the
  63-byte truncated index name.
- **Copy button.** The hook and its attributes exist in core 3.14.1.
- **Dependencies.** `mix hex.outdated` lists nothing newer for the direct ones.

## Open, on record

The three items under "Not fixed, on record" in the PR #23 review are unchanged.

## Verification

On the final tree, `phoenix_kit` 3.14.1 from Hex: 767 tests, 0 failures (the
761 plus six), run as two partitions on fresh databases. Every step of
`mix precommit` passed, run in parallel rather than through the alias. The new
regression tests were run against the old code and fail there.
