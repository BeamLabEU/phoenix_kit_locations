# PR #24 Review — Read the migration version through core's ModuleChain

- **PR:** [#24](https://github.com/BeamLabEU/phoenix_kit_locations/pull/24)
- **Author:** mdon
- **State:** OPEN at review time (`613f904`, branched from `6d2258b`)
- **Reviewer:** Claude (Opus 5.6)
- **Date:** 2027-01-01
- **Skills applied first:** `elixir:ecto-thinking`, `elixir:phoenix-thinking`
- **Verdict:** Approve with fixes. The code is right and the condition it was
  waiting for is met: core 3.15.0 is on Hex and ships `ModuleChain`. What was
  left is what the PR itself deferred to that release.

## Findings

### BUG - HIGH: the core floor admits a core without `ModuleChain`

The PR leaves `mix.exs` at `>= 3.14.1`. `ModuleChain` first ships in 3.15.0, so
a host on 3.14.1 would resolve this version and then fail with an undefined
module in every `mix phoenix_kit.update` and `mix phoenix_kit.status` read of
this chain. The PR says to raise the floor with the release.

**Fix:** the requirement is `>= 3.15.0 and < 4.0.0`. The conformance test now
rejects 3.14.1 and 3.14.9, and admits 3.15.0, 3.15.1 and 3.16.0.

### IMPROVEMENT - HIGH: the behaviour the PR is about had no test

The new tests cover the answers that stay the same. The one intended change, a
failed read that raises instead of answering 0, was only described.

**Fix:** two tests read through a repo that returns an error and one whose pool
is dead; both must raise `ModuleChain.UnreadableError`.

### IMPROVEMENT - MEDIUM: the version tests never ran by default

They were excluded as `:needs_unreleased_core`. **Fix:** the tag and its
exclusion in `test_helper.exs` are gone, and the ten tests run on every
`mix test`.

### IMPROVEMENT - MEDIUM: the marker was still written by hand

Core parsed the marker while this module built the `COMMENT` text itself, so
the two formats could drift apart. **Fix:** the statement comes from
`ModuleChain.version_comment/3`. The SQL is byte-for-byte what it was (pinned in
`migrations_test.exs`), so no shipped version changes. A new test writes each
version's marker and reads it back.

### IMPROVEMENT - MEDIUM: the manifest's `chain_hash` came from a faulty generator

`expected_schema.ex` was generated before core fixed the hash, which missed
changes past the first 50 items (core `d71f597a9`), and it carried its own copy
of the code core 3.15.0 now shares as `ExpectedSchema.Object.materialize/2`.

**Fix:** regenerated with core 3.15.0's generator. The objects are the same;
only the hash, the shared helper and the order of one key differ.
The new output names core's module in full on purpose, so `.credo.exs` exempts
this one generated file from the alias check, as `phoenix_kit_automation` does.

### NITPICK: loosened assertions and stale wording

`migrations_test.exs` accepted both `DO $$` and `DO $pk_guard$`; only the second
is emitted now, so only it is accepted. The `Migrations` moduledoc and
`AGENTS.md` still described the old guard and did not mention the raise.

### NITPICK: an unused `comeonin` in `mix.lock`

Not from the PR: the "Lib upgrades" commit (`2425967`) left it behind, and
`mix precommit` stops on it. **Fix:** unlocked.

## Checked and holds

- **Same version on installed sites.** Marker prefix and the unmarked answer (0)
  are unchanged, and the old and new parsers agree on every form in the tests.
- **Core handles the raise.** `Migrations.Modules` reports a raising coordinator
  as an error and writes no migration for it; `Migrations.Repair` answers
  `:unknown`.
- **Stricter prefixes** (lower case, length cap) refuse only what core's own
  install already refuses.
- **Rollback.** The PR text says a chain replayed from V1 drops the tables on
  rollback. That is true of other modules; this one's `down/1` only rewrites the
  marker. Reading 0 by mistake is still wrong here, just not destructive.

## The merged PRs on core 3.15.0

PRs #21, #22 and #23 were already reviewed (#21 in its Codex review and the
0.11.0 release review). This pass checked them against what changed in core
between 3.14.1 and 3.15.0, and found nothing to fix:

- **#21, geocode job.** Core now names the unique `states:` on every worker and
  leaves out `:suspended`, for hosts on an older Oban schema. `GeocodeWorker`
  already does.
- **#22, names.** `Spaces.translated_name/2` reads through
  `Multilang.get_raw_language_data/2`, whose dialect fallback is unchanged; it
  only moved into the new public `language_entry/3`.
- **#23, space images and uploads.** `MediaSelectorModal` still answers
  `{:media_selected, uuids}` and `{:media_selector_closed}`, and
  `PhoenixKitWeb.Attachments` did not change.
- **Activity logging.** Core's `Activity.log` now sends nothing inside a
  transaction that has rolled back, instead of closing the connection. This
  module gets that without a change.

## Validation

On the merged tree with the fixes, `phoenix_kit` 3.15.0 from Hex: 780 tests,
0 failures (run as four partitions, database tests included). Every
`mix precommit` step is clean, run separately: compile with warnings as errors,
unused lock entries, `hex.audit`, format, `credo --strict` and dialyzer.
