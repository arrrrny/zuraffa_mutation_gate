---
feature: 001-engine-switch
loop: outside-in
profile: .specify/memory/tdd-profile.md
spec_criteria: 5
planned_at: dc053b0
updated_at: ea28272
suite_baseline: green
---

# Test List: Fast Mutation Engine Switch

## Outer loop: acceptance behaviors

| id | behavior | traces | kind | state | test |
| --- | --- | --- | --- | --- | --- |
| A1 | Dependency resolution and every constructed sweep argv use `zuraffa_mutation_test`, not legacy `mutation_test` | AC-1, FR-001 | example | DONE - cycle 1 red/green | `test/engine_options_test.dart` |
| A2 | A real `measure` CLI invocation delivers repeated engine options in order to every shard and rejects gate-owned overrides before sweeping | AC-2, FR-003, FR-005 | example | DONE - cycles 2-3 red/green | `test/measure_command_test.dart` |
| A3 | The reusable workflow accepts optional engine args, forwards them in diff and shards jobs, and grades the report format actually emitted | AC-3, FR-006, FR-007 | contract | DONE - cycle 4 red/green | `test/reusable_workflow_test.dart` |
| A4 | After pool merge, the prepared release is published and the exact new version resolves from pub.dev | AC-4, FR-009, FR-010 | example | BLOCKED - post-merge release step | `scripts/release.sh production` |
| A5 | Existing tests, formatting, fatal-info analysis, and the API golden remain green | AC-5, FR-008 | example | DONE at ea28272; final committed documentation head pending | repository verification commands |

## Inner loop: unit behaviors

### `lib/src/gate_command/process.dart`

| id | behavior | traces | kind | state | test |
| --- | --- | --- | --- | --- | --- |
| U1 | Default sweep argv names `zuraffa_mutation_test` and preserves `-f all -o <out> <config>` | AC-1, FR-002 | example | DONE - cycle 1 | `test/engine_options_test.dart::the default argv uses the Zuraffa engine` |
| U2 | Forwarded options retain their order before the config and use the new engine name | AC-1, FR-003 | example | DONE - cycle 1 | `test/engine_options_test.dart::forwards engine args in the order given, before the config` |
| U3 | A forwarded short or long format replaces `-f all` | AC-2, FR-004 | example | DONE - existing coverage; expected engine name updated with A1 | `test/engine_options_test.dart::a forwarded format owns the format instead of -f all` |
| U4 | Census argv retains `-d` and uses the new engine name | AC-1, FR-002 | example | DONE - cycle 1 | `test/engine_options_test.dart::the census argv keeps -d and its own report format` |
| U5 | Invalid values and gate-owned `-d`/`-o` options are refused with exit 2 | AC-2, FR-005 | example | DONE - existing coverage | `test/engine_options_test.dart::gate-owned flags are refused, never forwarded` |

### `lib/src/gate_command/measure.dart`

| id | behavior | traces | kind | state | test |
| --- | --- | --- | --- | --- | --- |
| U6 | Every shard's real engine process receives all global engine options in their original order | AC-2, FR-003 | example | DONE - recorded evidence | `test/measure_command_test.dart::measure forwards engine args to every shard sweep` |
| U7 | Measure without engine options continues through the injected runner and binds xunit evidence | AC-2, FR-002 | characterization | BASELINE | existing `test/measure_command_test.dart` cases |
| U8 | Measure rejects a gate-owned engine option before any worktree or engine process starts | AC-2, FR-005 | example | DONE - recorded evidence | `test/measure_command_test.dart::measure refuses gate-owned engine args before sweeping` |
| U9 | A JSON-format measurement discovers and binds the JSON report instead of requiring an xunit sibling | AC-2, FR-004 | example | DONE - recorded evidence | `test/measure_command_test.dart::measure binds a JSON report when JSON format is forwarded` |
| U10 | A forwarded format removes the default format from the real shard argv | AC-2, FR-004 | example | DONE - recorded evidence | asserted with U6 using `--format=json` |

### `.github/workflows/reusable-mutation.yml`

| id | behavior | traces | kind | state | test |
| --- | --- | --- | --- | --- | --- |
| U11 | `engine-args` is an optional string input defaulting to empty | AC-3, FR-006 | contract | DONE - recorded evidence | `test/reusable_workflow_test.dart` |
| U12 | Diff and shards sweeps invoke `zuraffa_mutation_test` and pass engine args before the scope | AC-1, AC-3 | contract | DONE - recorded evidence | `test/reusable_workflow_test.dart` |
| U13 | Empty engine args add no empty argv element | AC-3, FR-002 | contract | DONE - recorded evidence | `test/reusable_workflow_test.dart` |
| U14 | Each job grades JSON when JSON format is requested and xunit otherwise | AC-3, FR-004 | contract | DONE - recorded evidence | `test/reusable_workflow_test.dart` |
| U15 | Recommended fast PR defaults are documented, including import selection, fail-fast, cache, and JSON | AC-3, FR-007 | contract | DONE - recorded evidence | `test/reusable_workflow_test.dart` |

### Release metadata

| id | behavior | traces | kind | state | test |
| --- | --- | --- | --- | --- | --- |
| U16 | Version 0.18.0 has a matching changelog section covering PRs #59–#65 and this feature | AC-4, FR-009 | example | DONE - recorded evidence | release metadata inspection |
| U17 | Public API golden remains unchanged or is regenerated for a reviewed intentional change | AC-5, FR-008 | approval | DONE - recorded evidence | `dart run api_summary --check` |
| U18 | The exact release version resolves after the post-merge production script completes | AC-4, FR-010 | example | BLOCKED - post-merge | registry resolution command |

## Invariants and edge cases still to place

- No engine invocation occurs for an empty shard; existing measure behavior covers this and must remain green.
- Shell metacharacters in workflow input must remain data, not become shell syntax; U12/U13 include a focused safety assertion.

## Out of scope

- Changing public `GateCommand` or `SweepRunner` signatures: compatibility is required by AC-5.
- Publishing from the feature branch: `PUBLISH.md` requires the merged default-branch head.
- Adding a second registry without a verified repository release flow.
- Unrelated refactoring or consumer repository migrations; those are later chained goals.

## Verification commands

- Single test: `dart test -j 2 {file} --plain-name "{name}"`
- File: `dart test -j 2 {file}`
- Full suite: `dart test -j 2`
- Format: `dart format --set-exit-if-changed lib bin test`
- Analyze: `dart analyze --fatal-infos`
- API golden: `dart run api_summary --check`
- Publish rehearsal: `dart pub publish --dry-run`
- Coverage: not verified / null
- Mutation: not run per cycle; CI self-sweep or focused deliberate mutant required
