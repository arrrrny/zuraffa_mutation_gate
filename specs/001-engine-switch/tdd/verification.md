---
feature: 001-engine-switch
verdict: PASS_WITH_GAPS
standard: .specify/extensions/tdd/templates/tdd-test-quality-rubric.md
verified_at: ea28272
behaviors: 23
proven: 18
likely: 0
test_after: 2 # zfa tdd verify: SAME_COMMIT (measure_plan.dart), EXISTING_TEST (mutation_grade.dart)
no_test: 4 # zfa tdd verify: aggregate.dart, measure.dart, process.dart, tree_guard.dart
waiver: "test-after waiver dated 2026-12-20, recorded in the PR body (zfa tdd verify 0/6 test-first)"
high_smells: 0
criteria_total: 5
criteria_covered: 4
mutation_score: null
mutants_survived: 0
suite: 657 passed, 1 skipped at ea28272; final committed documentation head requires rerun
---

# TDD Verification: Fast Mutation Engine Switch

**Verdict: PASS_WITH_GAPS.** The implementation has recorded red/green evidence and five focused deliberate mutants tied to the shipped implementation were caught and restored. AC-4 is intentionally post-merge, and a full repository mutation score was not measured locally. This audit was performed by the implementation session, not an independent reviewer.

## Test-first evidence

| Behavior | Class | Evidence |
| --- | --- | --- |
| A1, U1–U4 | PROVEN | Cycle 1 red shows old argv and published JSON graded as zero/pass; `14a5da3` adds the test and implementation together |
| A2, U6, U8 | PROVEN | Cycle 2 red shows full mutation instead of forwarded-option rejection and gate-owned exit 0; `14a5da3` adds the forwarding implementation |
| U7 | NOT_APPLICABLE | Existing characterization cases stayed green throughout |
| U9 | PROVEN | Cycle 3 red shows missing JSON head binding and `carries no xunit report`; `0ab9886` adds format-neutral evidence handling |
| A3, U11–U15 | PROVEN | Cycle 4 red shows missing input, old engine, xunit-only grading and missing defaults; `ea28272` adds the workflow and executable tests |
| U16 | PROVEN | Release metadata inspected at `ea28272`: pubspec 0.18.0 and matching top changelog section |
| U17/A5 | PROVEN | `api_summary --check`, format, analyze, full suite and clean publish dry run all pass at `ea28272` |
| A4/U18 | NOT_APPLICABLE at this stage | Explicitly blocked until pool merge; no publication claim is made |

A proposed direct status-count correction and blocked-only regression were rejected before the PR: the new regression also passed against isolated `HEAD`, so it did not demonstrate a defect. The shipped implementation remains `ea28272`; an experiment that counted blocked statuses as undetected was caught by the existing mixed-status regression but is not counted as a shipped-code mutant.

## Findings

| # | Severity | Finding | Evidence |
| --- | --- | --- | --- |
| 1 | MED | Initial test harness attempts were refined after invalid fixture failures; final evidence uses the real engine in process and actual workflow Bash scripts | `tdd/cycle-log.md` cycles 2–4 |
| 2 | MED | Workflow format logic is duplicated in diff and shard steps and must remain synchronized | `.github/workflows/reusable-mutation.yml` sweep steps |
| 3 | LOW | Real-engine tests use offline pub resolution and take about 7–17 seconds each | `test/measure_command_test.dart` forwarding and JSON cases |
| 4 | LOW | `JsonMutationReport` is internal to the package, so its parsing changes are verified through `GateCommand` and the public API golden remains unchanged | `lib/src/mutation_grade.dart`, `lib/zuraffa_mutation_gate.dart` |

No HIGH smells were found in the final tests. Existing assertions were changed only to require the new engine name or the generalized missing-report diagnostic; no test was skipped, removed, or had its coverage threshold lowered.

## Mutation results

No full mutation score was measured locally; the profile records mutation as `null`. Five focused deliberate mutants tied to the shipped implementation were run, all caught, and every restoration was verified green:

| Mutant | Behavior | Survived | Judgment |
| --- | --- | --- | --- |
| Restore legacy engine name | A1/U1 | No | Exact argv assertion caught it |
| Force measure engine args empty | A2/U6 | No | Real-engine forwarding test caught it |
| Disable published top-level `mutants` reader | JSON schema | No | Survivor was incorrectly graded as zero/pass before restoration |
| Narrow workflow `-f?*` to `-f?` | A3/U14 | No | `-fjson` expected json/actual all |
| Bypass gate-owned validation | A2/U8 | No | Expected exit 2/actual 1 |

## Traceability

| Criterion | Tests | End to end |
| --- | --- | --- |
| AC-1 | A1, U1–U4, workflow engine-name contract, `dart pub get` | Yes |
| AC-2 | A2, U6–U10, real two-shard engine probe and real JSON measure | Yes |
| AC-3 | A3, U11–U15, actual diff/shard Bash execution | Yes |
| AC-4 | U16 preparation only; A4/U18 post-merge | Not yet; intentionally pending pool merge and production release |
| AC-5 | A5/U17, full suite, format, analyze, API golden, publish dry run | Yes at `ea28272`; rerun required at final head |

Untested criteria: AC-4 remains intentionally post-merge, not forgotten. Tests tracing to nothing: none.

## What was not audited

- No independent fresh-context reviewer was available; this is a self-audit with files reread from disk.
- No full-repository mutation score or coverage percentage was measured. Five high-risk deliberate mutants tied to the shipped implementation were used instead.
- The final committed PR head needs a full-suite and clean publish-dry-run run; those results are recorded in the PR body.
- Production publication and registry resolution were not attempted from the feature branch.
- GitHub Actions hosted runners were not exercised locally; workflow behavior was tested by executing the actual Bash steps with a fake `dart`.
- Performance/load behavior was not assessed; no criterion requires it.
