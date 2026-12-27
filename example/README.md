# zuraffa_mutation_gate Example

A standalone, offline, self-verifying runnable example covering all 38 public symbols of `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart` plus the `zmutation_gate` CLI executable (`bin/zmutation_gate.dart`).

No network calls, GitHub credentials, or live `mutation_test` sweeps are required. All `GateCommand` sweeps, dry censuses, probes, `pub get` calls, and `gh` invocations use injected fakes inside temporary Git repositories that clean up automatically.

## Setup & Run

```bash
cd example
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart run bin/zuraffa_mutation_gate_example.dart
```

The runner prints `[PASS] REQ-XX: <title>` for each passing requirement, `[WORKAROUND arrrrny/zuraffa_mutation_gate#N]` for tracked package gaps, exits non-zero on any unexpected failure, and finishes with `ALL CHECKS PASSED`.

> Expect roughly 2–4 minutes on a cold run because `REQ-12` spawns the real `bin/zmutation_gate.dart` CLI subprocess multiple times in an isolated temporary Git repository.

## Feature × Public Surface × Assertion Matrix

| ID | Feature Area | Public Surface Covered | Core Assertions | Status |
| -- | ------------ | ---------------------- | --------------- | ------ |
| REQ-01 | Scope Parsing & Comment Validation | `MutationScope`, `ScopeExclusion`, `wellFormedComments` | Parses `<files>`, `<include>`, `<exclude>` (`regex`/`file`/`directory`), cross-package `../` paths, XML escaping/decoding, `resolve`, `ghostEntries`, `inertExclusions`, `emitSubset`, `rewriteFileEntries`, `wellFormedComments` (rewrites `--`/trailing `-` while keeping CDATA intact), malformed XML `FormatException` | PASS |
| REQ-02 | Mutant Mass Weights & Line/Span Census | `MutationWeights` | Parses totals, `# mutant-line`, and `# mutant-span` rows; deterministic sorted `encode()`; `merged()`; rejects malformed/negative/reversed rows; rejects mismatched per-line sums and missing spans under `--shard-budget` | PASS |
| REQ-03 | Deterministic Sharding & Budget Splitting | `ShardUnit`, `ShardPlan` | Round-robin & LPT mass-weighted partitioning; byte-identical emitted configs; budget splitting honors multi-line spans; rejects indivisible spans, all-zero weights under budget, and out-of-range shard indices | WORKAROUND(#97) |
| REQ-04 | Report Grading & Survivor Inspection | `MutantResult`, `MutationGrade`, `MutationSurvey` | Grades clean, surviving, excluded, timeout, and uncovered xunit reports; surfaces `zeroMutantFiles` under strict mode; `MutationSurvey` formats `was:`/`now:` and escapes XML; truncated XML throws `FormatException` | PASS |
| REQ-05 | Shard Aggregation & Certification Evidence | `ShardEvidence`, `ShardAggregate`, `EvidenceGrade` | Enforces shard completeness, expected HEAD, and scope union equality; sums `EvidenceGrade` across all `<testsuite>` elements; exercises `certify` skip/run rules (fresh full skips even after changed-slice status; expired, incomplete, `kill=99`, failed, or wrong-head forces run) | PASS |
| REQ-06 | Workspace Discovery & Routing | `WorkspacePackage`, `Workspace` | Discovers `workspace:` and `packages/*`, skips missing/non-package folders, ignores `environment.flutter` metadata for Dart runner selection, detects `flutter`/`flutter_test` dependencies, handles prefix collisions, and honors explicit `<package>` overrides | PASS |
| REQ-07 | Measurement Plan & Progress | `MeasureShard`, `MeasurePlan`, `MeasureProgress` | Deterministic shard paths, `parallel` clamping, `pending(exists:, force:)`, idempotent resume tracking, `ArgumentError` on invalid counts, and `MeasureProgress.parse` ignoring `/0` | PASS |
| REQ-08 | Exclusion Registry & Probes | `MutationExclusion`, `ExclusionVerdict`, `ExclusionProbe`, `ExclusionViolation`, `Exclusions`, `parseExclusions`, `parseExclusionProbes`, `renderProbe` | Lossless `renderProbe` ↔ `parseExclusionProbes` round-trip across all 4 verdicts; rejects reasonless, duplicate, and malformed rows; `GateCommand exclusions --strict --budget` enforces unprobed budget and exits `2` on violations | PASS |
| REQ-09 | Survivor Issue Deduplication & `gh` Backend | `SurvivorIssue`, `survivorIssueLabel`, `mutatorLabel`, `mutantKey`, `survivorMarker`, `survivorIssues`, `SurvivorIssueBackend`, `GhRunner`, `GhSurvivorIssueBackend` | Strips `Line<N>_` while keeping ordinals, emits stable 16-hex markers, deduplicates identical survivors, verifies `gh` argv via fake `GhRunner` (label create, issue create, issue comment), and fails closed with `StateError` on non-zero `gh` exit | PASS |
| REQ-10 | `GateCommand` Sweep, Dry Census & Probe Runners | `GateCommand`, `SweepRunner`, `PubGetRunner`, `ProbeRunner` | Drives `--run` (clean/surviving + `mutation-survivors.json`), `--command-timeout` without mutating source manifest, `--shard`, `--emit-shard-config`, `--survey --json`, `--inert-exclusions --strict`, `issues`, and `exclusions --probe` (`timeout` + `promotable` promotion + re-measure); verifies `sweepArguments` and `runChildProcess` | PASS |
| REQ-11 | `GateCommand` Lifecycle Subcommands | `GateCommand` | Exercises `init --no-workflow` (auto-scope exclusions, refusal without `--force`, byte-identical `--force`), `sync --dry-run`/`sync`, `ratchet` (clean batch lowers budget; surviving batch reverts), `certify --github-output`, `tree-guard` (`0`/`3`/`--restore`/`--exec`), and `delta` | PASS |
| REQ-12 | `zmutation_gate` CLI Subprocess | `bin/zmutation_gate.dart` (`zmutation_gate`) | Spawns the real CLI in a temp Git repo with `GITHUB_ACTIONS` cleared: `--list-scope --json`, `--emit-shard-plan 0/3 --json`, `--emit-shard-config 0/3` (no absolute temp path), `--report` (`0`/`1`), `certify`, `tree-guard` (`0`/`3`), local full-sweep refusal (`2`), invalid `--shard 9/2` (`2`), and malformed manifest (`2`) | PASS |

> Note: `CertificationEvidence`, `CertificationDecision`, `certificationContext`, and `decideCertification` live in `lib/src/shard_aggregate.dart` and are not re-exported from `lib/zuraffa_mutation_gate.dart`; `REQ-05`, `REQ-11`, and `REQ-12` exercise them through `GateCommand` / `zmutation_gate certify`.

## Known Gaps & Workarounds

- **[`arrrrny/zuraffa_mutation_gate#97`](https://github.com/arrrrny/zuraffa_mutation_gate/issues/97)** (`REQ-03`): `ShardPlan._divide` refuses an interior cut when a multi-line mutant span ends strictly before the next census line (`reach < lines[j + 1]`), even though the final-range `tail` overhang is handled.
  - Workaround in `example/bin/zuraffa_mutation_gate_example.dart` (`_req03`): adds a zero-mass census anchor at line `15` (`# mutant-line lib/big.dart 15 0`, `# mutant-span lib/big.dart 15 15`) while preserving total mass `20` and span `10..15`, and asserts the unanchored case still reproduces `FormatException`.
  - Tracked in [`.workarounds/shard-plan-interior-span-gap/workaround.md`](../.workarounds/shard-plan-interior-span-gap/workaround.md).
