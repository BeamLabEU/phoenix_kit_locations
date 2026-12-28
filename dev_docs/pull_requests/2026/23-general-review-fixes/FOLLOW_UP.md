# Follow-up Items for PR #23

Resolution of [CLAUDE_REVIEW.md](CLAUDE_REVIEW.md) findings, applied in the
commit that merges the PR. Triaged 2026-12-28.

## Fixed

- ~~**BUG - HIGH** another session's featured image erased on the second save~~
  and ~~**BUG - MEDIUM** a pointer to a missing file reads as staged~~: the
  Structure page keeps `loaded_featured_uuid`, what the panel opened with, and
  a save re-mounts the panel from the saved row. Two tests in
  `multilang_data_test.exs`.
- ~~**BUG - MEDIUM** renaming the open space drops the staged image~~: a rename
  no longer re-mounts the Files card. Tested in the same file.
- ~~**IMPROVEMENT - MEDIUM** `select_space` without an access recheck~~: it goes
  through the `Policy` recheck. Tested in `scoped_locations_live_test.exs`.
- ~~**NITPICK** selecting a space deleted elsewhere~~: reported, and the tree
  reloads. Tested in `location_structure_live_test.exs`.
- ~~**NITPICK** `AGENTS.md` gaps~~: described.

## Open

The three items under "Not fixed, on record" in the review.

## Verification

On the merged tree with `phoenix_kit` 3.14.1 from Hex: `mix test` 761 tests,
0 failures (the PR's 756 plus five); `mix precommit` passed.
