# Cycle Log: Fast Mutation Engine Switch

Append only. Newest last. Every behavior entry records real red and green command output. Log files are under `/tmp/zmtg-issue-66-*.log` and `/tmp/zmtg-*.log` on the implementation host.

## Baseline

- suite: `dart test -j 2` -> 644 passed, 1 skipped, 0 failed; 43.58 seconds (`zmtg-issue-66-profile-suite.log`)
- focused: `dart test -j 2 test/engine_options_test.dart test/reusable_workflow_test.dart test/measure_command_test.dart` -> 41 passed (`zmtg-issue-66-tdd-baseline.log`)
- API: `dart run api_summary --check` -> exit 0 (`zmtg-issue-66-api-baseline.log`)
- single-test positive: `dart test -j 2 test/engine_options_test.dart --plain-name "the default argv is unchanged"` -> 1 passed (`zmtg-issue-66-single-match.log`)
- single-test zero-match: nonexistent name -> `No tests ran.`, exit 79 (`zmtg-issue-66-single-zero.log`)
- commit: `dc053b0`
- recorded: cycle 0, before any implementation change

## Cycle 1: A1/U1–U4 engine dependency and argv; published JSON schema

- test: `test/engine_options_test.dart` default/forwarded/census argv expectations and `published engine JSON report grades the schema emitted by zuraffa_mutation_test 2.0.0` (new)
- red: `dart test -j 2 test/engine_options_test.dart` -> 5 failed. Four argv cases expected `zuraffa_mutation_test` but actual was `mutation_test`; the published JSON case expected survivor `lib/a.dart:4 builtin.op.eq` but actual was `mutants: 0 … mutation_gate: pass` (`zmtg-issue-66-cycle-1-red.log`)
- green: replaced the dependency and argv package name and added the published top-level `mutants`/`ruleId` reader. `dart pub get` -> `+ zuraffa_mutation_test 2.0.0`, `- mutation_test 1.8.1` (`zmtg-issue-66-pub-get.log`). Same test command -> 16 passed (`zmtg-issue-66-cycle-1-green.log`); focused analyze -> no issues (`zmtg-issue-66-cycle-1-analyze.log`)
- refactor: none; public API golden remained unchanged
- commit: `14a5da3` (with the measure cycle below)

## Cycle 2: A2/U6/U8 measure forwarding and gate-owned validation

- test: `test/measure_command_test.dart::measure forwards engine args to every shard sweep` and `::measure refuses gate-owned engine args before sweeping` (new)
- red: the real-engine forwarding test ran full mutations instead of rejecting the unknown forwarded option (`zmtg-issue-66-cycle-2-red.log`); gate-owned validation expected exit 2 but actual was 0 (`zmtg-issue-66-cycle-2-validation-red.log`)
- green: `_measure` validates `_engineArguments(global)` and threads the values through `_measurePackage` and `_sweepShard` to `_sweep`, matching the existing run-command pattern. Forwarding test -> pass (`zmtg-issue-66-real-test-isolated.log`); validation -> pass (`zmtg-issue-66-cycle-2-validation-green.log`); complete measure file -> 19 passed (`zmtg-issue-66-measure-green.log`)
- test refinement: initial fake-PATH/package-config recorders did not intercept `dart run`; they were removed. The final test calls `GateCommand.run` in process with explicit working directories and observes the real 2.0.0 engine rejecting a unique option in both shards. A subprocess variant raced another suite's process-wide cwd and was not retained.
- commit: `14a5da3`

## Cycle 3: U9 JSON measure evidence and aggregation

- test: `test/measure_command_test.dart::measure binds a JSON report when JSON format is forwarded` and `test/gate_command_test.dart::passes with published JSON evidence and no xunit sibling` (new)
- red: real `-f json` measure produced JSON but no `mutation-run.head` binding (`zmtg-issue-66-json-measure-red-2.log`); aggregation expected success but actual was `mutation-shard-0 carries no xunit report` (`zmtg-issue-66-json-aggregate-red.log`)
- green: measure cleanup/resume/binding recognizes either report format and summary parses the format present; aggregation reads published JSON and preserves blocked versus undetected totals. Real JSON measure -> pass (`zmtg-issue-66-json-measure-green-3.log`); JSON aggregation and missing-report diagnostic -> pass (`zmtg-json-aggregate-green-2.log`, `zmtg-missing-report-green.log`); status split -> `4 mutants, 1 undetected, 2 blocked` (`zmtg-json-status-test.log`)
- test refinement: the first fixture used an expression the engine does not mutate and was corrected to the known mutable `if` statement before its green was accepted. Public API additions tried during design were reverted; final `api.txt` is unchanged.
- commit: `0ab9886`

## Cycle 4: A3/U11–U15 reusable workflow engine args and report selection

- test: `test/reusable_workflow_test.dart` engine-argument contract and executable Bash matrix (new)
- red: missing `engine-args` input (`Expected: not null Actual: <null>`), old `dart run mutation_test`, xunit-only grading, and missing fast defaults (`zmtg-workflow-red-2.log`)
- green: both jobs use `zuraffa_mutation_test`, forward a shell array, record the selected format, and grade JSON or xunit accordingly. Contract tests -> 13 passed (`zmtg-workflow-green.log`); executable matrix and safety cases -> 15 passed (`zmtg-workflow-safety-tests-2.log`)
- defects caught by execution: format marker initially written before the output directory existed (`mutation-out/engine-format: No such file or directory`, `zmtg-workflow-exec-tests-2.log`); `-fjson` parsed as `all` because Bash `-f?` matches one character, not an attached value (`zmtg-workflow-exec-tests-3.log`). Both fixed and re-proven.
- commit: `ea28272`

## Cycle 5: A5 final verification and deliberate mutants

- full suite: `dart test -j 2` -> 657 passed, 1 skipped (`zmtg-final-suite.log`) at `ea28272`
- format: `dart format --set-exit-if-changed lib bin test` -> 0 changed (`zmtg-final-format.log`)
- analyze: `dart analyze --fatal-infos` -> no issues (`zmtg-final-analyze.log`)
- API: `dart run api_summary --check` -> exit 0 (`zmtg-final-api.log`)
- publish: `dart pub publish --dry-run` from clean committed head -> 0 warnings (`zmtg-final-publish-dry-run-clean.log`)
- deliberate mutant: engine name restored to `mutation_test` -> default argv test failed; restored -> pass (`zmtg-deliberate-engine-name.log`, `zmtg-deliberate-engine-restored.log`)
- deliberate mutant: measure engine args forced empty -> forwarding test failed with expected 2/actual 0; restored -> pass (`zmtg-deliberate-measure.log`, `zmtg-deliberate-measure-restored.log`)
- deliberate mutant: published `mutants` reader disabled -> JSON survivor graded as zero/pass; restored -> pass (`zmtg-deliberate-json-schema.log`, `zmtg-deliberate-json-restored.log`)
- deliberate mutant: workflow `-f?*` narrowed to `-f?` -> `-fjson` format expected json/actual all; restored -> pass (`zmtg-deliberate-workflow.log`, `zmtg-deliberate-workflow-restored.log`)
- deliberate mutant: gate-owned validation bypassed -> expected 2/actual 1; restored -> pass (`zmtg-deliberate-validation.log`, `zmtg-deliberate-validation-restored.log`)


## Notes and deviations

- Several initial red runs were invalid fixture errors (shell interpolation, duplicate variable, wrong package root, missing git commit). These were corrected and rerun until the failure named the missing behavior; only those later reds are used as behavior evidence above.
- The full suite was run at the end of each pushed increment despite the work order's preference for slices because this repository's own `AGENTS.md` requires green on every commit. The final committed documentation head still requires its full verification run.
- A4/AC-4 publication is intentionally not claimed in this log. It remains post-merge work under `scripts/release.sh production`.
