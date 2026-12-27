---
schema_version: 1
repo: arrrrny/zuraffa_mutation_gate
layout: cli-dart
primary_package: zuraffa_mutation_gate@0.20.0
generated_from_commit: eca771f
existing_example_status: missing
packages:
  - name: zuraffa_mutation_gate
    path: .
    kind: cli
    example_dir: example
    entrypoint: example/bin/zuraffa_mutation_gate_example.dart
total_requirements: 12
---

# Example Plan — zuraffa_mutation_gate

## 1. Package Mission, Ecosystem Role & Repo Rules

- **Mission**: Provide the single shared 100% mutation gate for the Zuraffa v8 repositories (`zorphy`, `zuraffa_core`, `zuraffa_codegen`, and self-gated tooling repos): one deterministic scope model, one mass-weighted sharding and line-range splitting model, one grader over `zuraffa_mutation_test` reports, plus `init`, `sync`, `ratchet`, `exclusions`, `issues`, `certify`, `delta`, `measure`, and `tree-guard` workflows.
- **Ecosystem role**: Shared QA/mutation-gate CLI and library consumed as a dev dependency across `arrrrny/zuraffa*` and `arrrrny/zorphy*`. Depends only on `args` (`^2.7.0`) and `xml` (`^7.0.0`) at runtime; self-gated using `zuraffa_ci` and `zuraffa_mutation_test` in `dev_dependencies`. Also ships reusable workflows `.github/workflows/reusable-mutation.yml` and `.github/workflows/reusable-certification.yml`.
- **Package & barrel inventory**:
  - Package name: `zuraffa_mutation_gate` (`0.20.0`, Dart SDK `^3.13.0`, publishable)
  - Public barrel: `lib/zuraffa_mutation_gate.dart` (`38` primary symbols, `0` Zorphy companions)
  - CLI executable (`executables:` / `bin/`): `zmutation_gate` (`bin/zmutation_gate.dart`)
- **Mandatory repo rules** (from `AGENTS.md` and `~/.agents/AGENTS.md`):
  - **One model**: Repo-specific behavior is expressed through flags or manifests, never forked gates.
  - **Deterministic**: Same manifest, shard count, and weights must emit byte-identical shard manifests and reports (no timestamps, no map-order iteration, no absolute paths).
  - **Fails closed**: Unreadable manifest, unreadable report, empty scope, or malformed shard spec exits `2`; only surviving mutants exit `1`. Never a silent pass.
  - **No hidden survivors**: Scoped files producing zero mutants are reported and fail under `--strict`.
  - **Local scope policy**: Local full-scope sweeps (whole scope, shard, `measure`, whole-scope `--survey`) are refused before mutating unless `--allow-local-full` is passed; `--changed-since <ref>` proves a changed slice. Injected fake `SweepRunner` callbacks in programmatic tests do not mutate real sources.
  - **Self-gated**: Hand-written `lib/src/` sources are listed in `mutation-scope.xml` and verified cleanly.
  - **Clean checks**: `dart analyze --fatal-infos`, `dart format --set-exit-if-changed`, and `dart test` green.
  - Spelling rule: GitHub owner is `arrrrny` (exactly four `r`s).

## 2. Current Example Audit & Pub.dev Compliance Gap

No `example/` directory exists anywhere in the repository today (`0 / 38` primary symbols covered).

| Check | Current State | Required Target | Gap? |
| ----- | ------------- | --------------- | ---- |
| Example directory location | Missing (`example/` does not exist) | Pub.dev-discoverable `example/` at repo root | Yes |
| `example/pubspec.yaml` | Missing | `publish_to: none` + `path: ../` dependency on `zuraffa_mutation_gate` | Yes |
| `example/README.md` | Missing | Full feature × surface × assertion table + offline run commands | Yes |
| Entrypoint (`example/bin/zuraffa_mutation_gate_example.dart`) | Missing (0 lines) | Self-verifying runnable demo exiting non-zero on failure | Yes |
| Headless verification test | Not applicable (pure Dart CLI; optional companion `dart test` allowed) | Clean `dart run` verification covering all 12 REQs | Yes |
| Primary API coverage | `0 / 38` primary symbols covered | `38 / 38` primary symbols + `zmutation_gate` CLI executable | Yes |

## 3. Execution & Verification Harness

Exact commands `package-example-build` must run to resolve, format, analyze, and verify the example offline and deterministically:

```bash
cd example
# 1. Resolve local path dependencies
dart pub get

# 2. Format & static analysis
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos

# 3. Run self-verifying example (fake runners + temp git repos + CLI subprocess)
dart run bin/zuraffa_mutation_gate_example.dart
```

- **Exit-code & output contract**: Prints `[PASS] REQ-XX: <title>` for each requirement, `[WORKAROUND arrrrny/zuraffa_mutation_gate#N]` or `[BLOCKED arrrrny/zuraffa_mutation_gate#N]` if an issue was filed, and ends with `ALL CHECKS PASSED` (exit `0`). Any unexpected assertion failure exits non-zero.
- **Offline determinism strategy**:
  - **Injected fake runners**: Instantiate `GateCommand` with fake `SweepRunner`, dry `SweepRunner`, `PubGetRunner`, `ProbeRunner`, custom `log` sink, custom `invocationDirectory`, and `SurvivorIssueBackend` / `GhSurvivorIssueBackend(runner: fakeGhRunner)` (`GhRunner`) so zero real `mutation_test`, `pub get`, or `gh` subprocesses run and zero network traffic occurs.
  - **Temp git repositories**: All scope, workspace, `init`, `sync`, `ratchet`, `delta`, `tree-guard`, and `zmutation_gate` CLI subprocess tests run inside isolated `Directory.systemTemp.createTempSync(...)` directories (with local `git init` commits) and clean up in `finally` blocks.
  - **Canned XML/JSON reports**: Synthetic `mutation-test.xunit.xml`, `mutation-test-report.json`, and GitHub commit-status JSON documents drive grading, aggregation, evidence grading, survivor issue filing, and `certify` decisions deterministically.

## 4. Exhaustive Requirements Matrix

| ID | Package / Barrel | Feature Area | Public Surface | Core Assertions | Status |
| -- | ---------------- | ------------ | -------------- | --------------- | ------ |
| REQ-01 | `zuraffa_mutation_gate` / `zuraffa_mutation_gate.dart` | Scope Parsing & Comment Validation | `MutationScope`, `ScopeExclusion`, `wellFormedComments` | Parses globs, line ranges, exclusions, and commands; rejects malformed XML comments | PASS |
| REQ-02 | `zuraffa_mutation_gate` / `zuraffa_mutation_gate.dart` | Mutant Mass Weights & Line/Span Census | `MutationWeights` | Parses file totals, `# mutant-line`, and `# mutant-span` rows; detects mismatched totals | PASS |
| REQ-03 | `zuraffa_mutation_gate` / `zuraffa_mutation_gate.dart` | Deterministic Sharding & Budget Splitting | `ShardUnit`, `ShardPlan` | Round-robin & LPT mass-weighted partitioning; byte-identical output; budget splits avoid crossing spans | WORKAROUND(#97) |
| REQ-04 | `zuraffa_mutation_gate` / `zuraffa_mutation_gate.dart` | Report Grading & Survivor Inspection | `MutantResult`, `MutationGrade`, `MutationSurvey` | Grades xunit & JSON reports, flags zero-mutant scoped files under `--strict`, formats `MutationSurvey` survivors | PASS |
| REQ-05 | `zuraffa_mutation_gate` / `zuraffa_mutation_gate.dart` | Shard Aggregation & Certification Evidence | `ShardEvidence`, `ShardAggregate`, `EvidenceGrade` | Rejects partial/stale-head/changed-slice evidence; accepts only fresh complete full-scope 100% HEAD status | PASS |
| REQ-06 | `zuraffa_mutation_gate` / `zuraffa_mutation_gate.dart` | Workspace Discovery & Routing | `WorkspacePackage`, `Workspace` | Auto-discovers root `workspace:` and `packages/*` members; explicit `<package>` overrides auto defaults | PASS |
| REQ-07 | `zuraffa_mutation_gate` / `zuraffa_mutation_gate.dart` | Measurement Plan & Progress | `MeasureShard`, `MeasurePlan`, `MeasureProgress` | Builds deterministic census shards and tracks completed/remaining measurement progress accurately | PASS |
| REQ-08 | `zuraffa_mutation_gate` / `zuraffa_mutation_gate.dart` | Exclusion Registry & Probes | `MutationExclusion`, `ExclusionVerdict`, `ExclusionProbe`, `ExclusionViolation`, `Exclusions`, `parseExclusions`, `parseExclusionProbes`, `renderProbe` | Rejects reasonless rows, parses/renders probe ledger lines, enforces `--strict`/budget violations | PASS |
| REQ-09 | `zuraffa_mutation_gate` / `zuraffa_mutation_gate.dart` | Survivor Issue Deduplication & `gh` Backend | `SurvivorIssue`, `survivorIssueLabel`, `mutatorLabel`, `mutantKey`, `survivorMarker`, `survivorIssues`, `SurvivorIssueBackend`, `GhRunner`, `GhSurvivorIssueBackend` | Stable 16-hex markers deduplicate survivors; fake `GhRunner` asserts `gh` argv for create vs comment | PASS |
| REQ-10 | `zuraffa_mutation_gate` / `zuraffa_mutation_gate.dart` | `GateCommand` Sweep, Dry Census & Probe Runners | `GateCommand`, `SweepRunner`, `PubGetRunner`, `ProbeRunner` | Drives `--run`, `--shard`, `--emit-shard-config`, `--changed-only`, `--survey`, `exclusions --probe`, and `issues` via fake runners | PASS |
| REQ-11 | `zuraffa_mutation_gate` / `zuraffa_mutation_gate.dart` | `GateCommand` Lifecycle Subcommands (`init`, `sync`, `ratchet`, `certify`, `tree-guard`, `delta`) | `GateCommand` | Exercises scaffolding, manifest drift sync, ratchet promotion/ledger, exact-HEAD certify, tree-guard exit codes `0/3/4`, and delta | PASS |
| REQ-12 | `zuraffa_mutation_gate` / `bin/zmutation_gate.dart` | `zmutation_gate` CLI Subprocess | `bin/zmutation_gate.dart` (`zmutation_gate`) | Runs offline subprocess in temp git repo for `--list-scope`, `--emit-shard-plan`, `--json`, `--report`, `certify`, `tree-guard`, local full-sweep refusal | PASS |

### REQ-01: Scope Parsing & Comment Validation

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart`
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `MutationScope`, `ScopeExclusion`, `wellFormedComments`
- **Scenario to Implement**: Parse a realistic `mutation-scope.xml` containing `<files>` (including `../sibling/lib/a.dart` cross-package spelling), `<exclude><regex reason="..." owner="..."/>`, and `<commands>`. Resolve against candidate files (including an inert exclusion proof that matches nothing) and validate XML comment integrity with `wellFormedComments`.
- **Assertions Required**:
  - `MutationScope.parse` extracts included files, `<commands>`, and `ScopeExclusion` entries with `reason`/`owner` metadata.
  - `resolve` returns exact scoped files and surfaces both ghost entries and inert exclusions.
  - `wellFormedComments` returns true for valid XML comments and rejects `--` inside comments / unclosed comment sequences.
  - An empty scope or malformed XML fails closed (throws format/config exception rather than returning empty success).
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe a cross-package entry (`../other_pkg/lib/a.dart`) to confirm re-rooting preserves round-trip identity.
  - Probe duplicate `<file>` entries and wildcard globs (`**`) for deterministic sorted output.

### REQ-02: Mutant Mass Weights & Line/Span Census

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart`
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `MutationWeights`
- **Scenario to Implement**: Parse a synthetic `mutation-weights.txt` table containing file totals, `# mutant-line <path> <line> <count>` rows, and `# mutant-span <path> <start> <end>` rows (for a heavy multi-line mutant file). Also parse malformed tables: a table whose per-line sum disagrees with the file total, and a table with negative or duplicate entries.
- **Assertions Required**:
  - `MutationWeights` accurately returns per-file mass, per-line counts, and multi-line mutant spans.
  - A per-line sum disagreeing with the file total fails closed with a configuration error.
  - Output serialization preserves deterministic sorted ordering with zero timestamps.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe a heavy file lacking `# mutant-line` or `# mutant-span` rows to confirm it is rejected under `--shard-budget` rather than silently producing an overweight shard.

### REQ-03: Deterministic Sharding & Budget Splitting

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart`
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `ShardUnit`, `ShardPlan`
- **Scenario to Implement**: Partition a multi-file scope with `ShardPlan.partition`: (a) unweighted deterministic round-robin, (b) LPT mass-weighted partitioning using `MutationWeights`, and (c) budget-capped splitting producing `ShardUnit` line-range slices where a multi-line mutant spans lines 10–15 (verifying no boundary cuts inside lines 10–15). Partition twice and assert byte-identical manifests.
- **Assertions Required**:
  - Repeated calls produce byte-identical shard manifests and identical `ShardUnit` allocations.
  - LPT partitioning places the heaviest file onto the lightest shard and balances total mutant mass.
  - Every range boundary respects `# mutant-span` boundaries so no multi-line mutant is straddled by adjacent shards.
  - Union of files across all shards equals the exact scope.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe a `--shard-budget` smaller than a single indivisible multi-line mutant span to verify a configuration error instead of an infinite loop or overweight shard.
  - Probe out-of-range shard index (`0/4`, `5/4`) to confirm fail-closed error handling.

### REQ-04: Report Grading & Survivor Inspection

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart`
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `MutantResult`, `MutationGrade`, `MutationSurvey`
- **Scenario to Implement**: Parse synthetic xunit XML reports (one 100% killed, one with a surviving mutant including `was:`/`now:` details, one missing a scoped file that produced zero mutants, and one empty report) into `MutationGrade` and `MutantResult` lists. Also render/inspect survivors using `MutationSurvey` and lower `minKillRate` for a Tier 3 ratchet check.
- **Assertions Required**:
  - 100% killed report passes; surviving mutant report fails with exact survivor count, line, and mutator details.
  - Empty report never passes solely on kill-rate percentage.
  - Under strict scope checking, a scoped file absent from the report fails grading.
  - `MutationSurvey` formats `file:line`, mutator, and original/mutated texts cleanly.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe a malformed/truncated xunit XML report to verify it throws a typed error instead of returning `0` survivors.
  - Probe a file whose mutant was killed by timeout vs assertion failure to confirm classification consistency.

### REQ-05: Shard Aggregation & Certification Evidence

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart`
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `ShardEvidence`, `ShardAggregate`, `EvidenceGrade`
- **Scenario to Implement**: Combine synthetic `ShardEvidence` reports across 3 shards into `ShardAggregate`: (a) complete, matching HEAD, 100% killed (pass), (b) missing shard 2 (incomplete fail), (c) stale HEAD SHA mismatch (fail), and (d) duplicate shard index or surviving mutant (fail). Exercise `EvidenceGrade` on commit-status documents for `certify` skip decisions: fresh full-scope HEAD grade skips (`run=false`), while expired (`> 24h`), changed-slice, partial (`2/3`), failed, or canceled statuses force `run=true`.
- **Assertions Required**:
  - `ShardAggregate` enforces exact shard completeness (`n/n`), matching expected HEAD, and scope union equality.
  - `EvidenceGrade` never lets a newer changed-slice status shadow or substitute for a full-scope grade.
  - Expired grades (`>= maxAgeHours`) and non-success states always require re-running.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe a commit-status list where the newest status is a passing `diff` run and an older status is a passing `full` run (both within and outside 24h) to verify kind-scoped selection.
  - Probe a status with `complete=false` or `kill=99` to confirm it is rejected.

### REQ-06: Workspace Discovery & Routing

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart`
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `WorkspacePackage`, `Workspace`
- **Scenario to Implement**: Build a temp monorepo containing a root `pubspec.yaml` with `workspace:` entries, one pure-Dart package (`packages/core_pkg`), and one Flutter package (`packages/ui_pkg` declaring `flutter:`), plus an explicit `<package root="packages/core_pkg" test-command="dart test -j 1"/>` block. Run `Workspace` discovery and inspect each `WorkspacePackage`.
- **Assertions Required**:
  - Pure-Dart package defaults to `dart test -j 2`; Flutter package defaults to `flutter test --concurrency=2`.
  - Explicit `<package>` override wins over auto-discovered defaults for that root.
  - Each scoped file maps deterministically to its owning `WorkspacePackage`.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe a `packages/` directory containing a subfolder without `pubspec.yaml` to ensure it is ignored cleanly.
  - Probe a nested package with `environment: flutter:` (not only `dependencies: flutter:`) to verify Flutter detection.

### REQ-07: Measurement Plan & Progress

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart`
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `MeasureShard`, `MeasurePlan`, `MeasureProgress`
- **Scenario to Implement**: Construct a `MeasurePlan` with multiple `MeasureShard` entries for a temp package's scoped files, advance `MeasureProgress` as shards complete (including checkpoint serialization/reload if supported), and verify remaining work counts and deterministic ordering.
- **Assertions Required**:
  - Every scoped file appears in exactly one `MeasureShard`.
  - `MeasureProgress` accurately tracks completed vs remaining shards and persists resumable state cleanly.
  - Regenerating `MeasurePlan` over the same input yields identical shard assignment.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe resuming when an already-recorded shard finishes again to verify idempotency.

### REQ-08: Exclusion Registry & Probes

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart`
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `MutationExclusion`, `ExclusionVerdict`, `ExclusionProbe`, `ExclusionViolation`, `Exclusions`, `parseExclusions`, `parseExclusionProbes`, `renderProbe`
- **Scenario to Implement**: Parse a valid `mutation-exclusions.txt` (`<path><TAB><reason>`) via `parseExclusions` into `MutationExclusion` records, plus a reasonless row (must fail closed). Parse and round-trip a `mutation-exclusion-probes.txt` ledger covering all `ExclusionVerdict` values (`timeout`, `excluded`, `no-report`, `promotable`) via `parseExclusionProbes` and `renderProbe` (`ExclusionProbe`). Evaluate `Exclusions` against the ledger under `--strict` and budget limits to verify `ExclusionViolation` reporting.
- **Assertions Required**:
  - `parseExclusions` rejects any row missing a tab-separated reason.
  - `renderProbe` → `parseExclusionProbes` round-trips `path`, `verdict`, `mutants`, `survivors`, and `seconds` losslessly.
  - `Exclusions` flags unprobed rows and budget overruns as `ExclusionViolation` entries.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe duplicate exclusion rows for the same path to confirm rejection or deterministic conflict reporting.
  - Probe blank lines and `#` comment lines in both registry and ledger files.

### REQ-09: Survivor Issue Deduplication & `gh` Backend

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart`
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `SurvivorIssue`, `survivorIssueLabel`, `mutatorLabel`, `mutantKey`, `survivorMarker`, `survivorIssues`, `SurvivorIssueBackend`, `GhRunner`, `GhSurvivorIssueBackend`
- **Scenario to Implement**: Convert surviving `MutantResult` entries into `SurvivorIssue` objects via `survivorIssues`, inspecting `survivorIssueLabel`, `mutatorLabel`, `mutantKey`, and the 16-hex `survivorMarker`. Test a custom in-memory `SurvivorIssueBackend` AND a `GhSurvivorIssueBackend` wired with a fake `GhRunner` returning canned `ProcessResult` responses for `gh issue list`, `gh issue create` (new survivor), and `gh issue comment` (already-open marker).
- **Assertions Required**:
  - `mutantKey` and `survivorMarker` are deterministic across runs; `survivorMarker` yields a stable 16-hex identifier independent of surrounding timestamps.
  - `GhSurvivorIssueBackend` builds expected `gh` argv for listing, creating, and commenting without spawning any real `gh` binary.
  - An already-open marker triggers `comment`, never a duplicate `create`.
  - Non-zero `ProcessResult` from `GhRunner` fails cleanly instead of claiming success.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify `mutatorLabel` handles empty or custom regex mutator descriptions gracefully without throwing.
  - Verify `survivorIssues` deduplicates identical survivors appearing twice in one report.

### REQ-10: `GateCommand` Sweep, Dry Census & Probe Runners

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart`
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `GateCommand`, `SweepRunner`, `PubGetRunner`, `ProbeRunner`
- **Scenario to Implement**: Inside a temp git repository with `mutation-scope.xml`, `mutation-weights.txt`, `mutation-exclusions.txt`, and two small Dart files, construct `GateCommand` injecting fake `SweepRunner`, dry `SweepRunner`, `PubGetRunner`, `ProbeRunner`, `SurvivorIssueBackend`, `log` collector, and `invocationDirectory`. Exercise:
  1. `--run` (writing a clean xunit report → exit `0`, and a surviving report → exit `1` + `<out>/mutation-survivors.json`).
  2. `--shard 1/2 --weights mutation-weights.txt` and `--emit-shard-config 1/2`.
  3. `--survey --file <f> --json` and `--inert-exclusions --strict`.
  4. `exclusions --probe <path> --probe-timeout 30` (both `promotable` promotion into `mutation-scope.xml` and `timeout` recorded in ledger).
  5. `issues --report <xml> --dry-run` and live filing through fake backend.
  6. `--command-timeout 120` manifest rewriting without mutating the source `mutation-scope.xml`.
- **Assertions Required**:
  - Fake runners receive exact expected config path, output dir, package dir, SDK (`dart`/`flutter`), and `Duration` timeout.
  - Source `mutation-scope.xml` stays untouched when `--command-timeout` is passed.
  - `--json` emits exactly one parseable JSON document on stdout/log.
  - `exclusions --probe` promotes a clean (`0` survivors) file out of `mutation-exclusions.txt` into `mutation-scope.xml`.
  - Hosted-CI local-scope refusal triggers when `hostedCi: false` and `sweepRunner` is the real guard (tested via CLI in REQ-12).
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe `GateCommand.sweepArguments` with `dry: true` and custom `engineArgs` to confirm `-d` and engine args are preserved.
  - Probe `--command-timeout 0` / non-numeric string to confirm exit `2`.

### REQ-11: `GateCommand` Lifecycle Subcommands (`init`, `sync`, `ratchet`, `certify`, `tree-guard`, `delta`)

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart`
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `GateCommand`
- **Scenario to Implement**: Inside an isolated temp git repository (with real initial commit), run `GateCommand` for:
  1. `init --no-workflow` (auto-scope excluding `*.g.dart` / export-only barrels), verifying refusal without `--force` and idempotent byte equality with `--force`.
  2. `sync --dry-run` and `sync` after adding a new `lib/new_file.dart` and deleting an old scoped file.
  3. `ratchet --swept mutation-swept.txt --budget-constant mutationUngradedBudget --budget 10 --max-files 1` (using fake `SweepRunner`) verifying clean batch appends to ledger and lowers budget constant in inventory test, while surviving batch reverts and appends nothing.
  4. `certify --head <sha> --statuses <file> --max-age-hours 24`.
  5. `tree-guard` on clean repo (exit `0`), dirty repo (exit `3`), and `--restore` (exit `0` after restoring tracked file).
  6. `delta` comparing two commits touching vs not touching scoped files.
- **Assertions Required**:
  - `init` excludes generated files and export-only barrels by default.
  - `sync` adds new files, prunes deleted ghosts, and leaves a synced manifest byte-identical.
  - `ratchet` lowers the budget constant only on a 0-survivor batch.
  - `tree-guard` returns exact contract exit codes (`0` clean, `3` dirty, `2` usage).
- **Battle-Test Probes (Likely Real Gaps)**:
  - Probe `init --force` twice in a row to assert exact byte-for-byte idempotency.
  - Probe `tree-guard --exec -- <cmd>` to confirm the child command's exit code is forwarded after restoring the tree.

### REQ-12: `zmutation_gate` CLI Subprocess

- **Package & Barrel(s)**: `zuraffa_mutation_gate` — `bin/zmutation_gate.dart` (`zmutation_gate`)
- **Target Example File(s)**: `example/bin/zuraffa_mutation_gate_example.dart`
- **Public Surface Covered**: `bin/zmutation_gate.dart` (`zmutation_gate`)
- **Scenario to Implement**: Spawn `dart ../bin/zmutation_gate.dart` as a subprocess inside a temp git fixture repository (clearing `GITHUB_ACTIONS` in the child environment so local-scope policy is actively tested) for:
  1. `--list-scope --json`
  2. `--emit-shard-plan 3 --weights mutation-weights.txt --json`
  3. `--report <clean.xunit.xml>` (exit `0`) and `--report <surviving.xunit.xml>` (exit `1`)
  4. `certify --head <sha> --statuses <statuses.json> --max-age-hours 24`
  5. `tree-guard --path lib` (exit `0` clean, exit `3` dirty)
  6. `--run` without `--changed-since` or `--allow-local-full` (verify refused before mutating, naming both ways out)
  7. Malformed manifest / invalid `--shard 9/2` (exit `2`)
- **Assertions Required**:
  - Every `--json` invocation prints exactly one valid JSON document on stdout.
  - Clean report exits `0`; surviving mutant report exits `1`; bad config/shard exits `2`; dirty `tree-guard` exits `3`.
  - Local full sweep without `--allow-local-full` / `--changed-since` is refused prior to modifying any file in the temp repo.
- **Battle-Test Probes (Likely Real Gaps)**:
  - Verify `GITHUB_ACTIONS` unset truly triggers local refusal even when invoked from a developer host or CI wrapper.
  - Verify CLI never writes absolute temp paths into emitted shard manifests.

## 5. Public API Coverage Accounting

Per-package, per-barrel accounting proving 100% coverage of the public surface (`38 / 38` primary symbols + `zmutation_gate` CLI executable).

| Package | Barrel / Entrypoint | Total Symbols | Primary Symbols | Zorphy Companions (Parents) | Covered by REQs | Unaccounted |
| ------- | ------------------- | ------------- | --------------- | --------------------------- | --------------- | ----------- |
| `zuraffa_mutation_gate` | `zuraffa_mutation_gate.dart` | 38 | 38 | 0 (0) | `REQ-01..REQ-11` | `0` |
| `zuraffa_mutation_gate` | `bin/zmutation_gate.dart` (`zmutation_gate`) | 1 CLI | 1 CLI | 0 (0) | `REQ-12` | `0` |

## 6. Gap & Workaround Log

Appended in real time by `package-example-build` whenever a real package or ecosystem misfire is discovered and filed via `/oracle-create-issue`.

| Req ID | Owning Repo | Misfire Summary | Issue (`/oracle-create-issue`) | Workaround / Status |
| ------ | ----------- | --------------- | ------------------------------ | ------------------- |
| REQ-03 | `arrrrny/zuraffa_mutation_gate` | `ShardPlan._divide` refuses interior cuts when a multi-line mutant span ends strictly before the next census line (`reach < lines[j + 1]`) | https://github.com/arrrrny/zuraffa_mutation_gate/issues/97 | `WORKAROUND(#97)` — zero-mass line-15 anchor in `example/bin/zuraffa_mutation_gate_example.dart`; tracked in `.workarounds/shard-plan-interior-span-gap/workaround.md` |
