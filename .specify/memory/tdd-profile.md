---
detected_at: dc053b0
ecosystems: [dart]
default: dart
stacks:
  dart:
    cwd: .
    runner: package:test
    single: 'dart test -j 2 {file} --plain-name "{name}"'
    file: dart test -j 2 {file}
    suite: dart test -j 2
    watch: null
    coverage: null
    mutation: null
    acceptance: dart test -j 2 {file}
    property: null
    approval: dart run api_summary --check
    contract: null
    test_glob: "test/**/*_test.dart"
    exemplar:
      unit: test/engine_options_test.dart
      acceptance: test/measure_command_test.dart
      workflow: test/reusable_workflow_test.dart
    helpers:
      - test/measure_command_test.dart
verified: [single, file, suite, acceptance, approval]
suite_baseline: green
suite_seconds: 44
---

# TDD Stack Profile

## Conventions to match

- Tests use `package:test/test.dart` and live under `test/` with `_test.dart` suffixes.
- `test/engine_options_test.dart` exemplifies public argument-construction and validation tests.
- `test/measure_command_test.dart` exemplifies CLI-level acceptance tests. Reuse its `_package`, `_measure`, `_sweep`, `_report`, `_write`, and `_git` fixtures; its temporary Git package and worktree lifecycle are the established measurement harness.
- `test/reusable_workflow_test.dart` parses the shipped YAML with `package:yaml`; workflow changes belong there rather than in string-only assertions elsewhere.
- `GateCommand` accepts injected sweep, pub-get, logging, and invocation-directory seams. Preserve those signatures and use them where they can observe the behavior.
- Static analysis is `dart analyze --fatal-infos`; formatting is `dart format --set-exit-if-changed lib bin test`; the public API golden is `dart run api_summary --check`.

## Notes and constraints

- Verified on commit `dc053b0`: the full `dart test -j 2` suite passed 644 tests with 1 skipped in 43.58 seconds. The focused engine/reusable/measure slice passed 41 tests.
- Verified single-test selection with `dart test -j 2 test/engine_options_test.dart --plain-name "the default argv is unchanged"`: exactly one test passed. A nonexistent name printed `No tests ran.` and exited 79, so a zero-match run cannot masquerade as green.
- Verified `dart run api_summary --check` exited 0 at baseline.
- Coverage was not run and is recorded as `null`; no coverage claim may be inferred from this profile.
- Mutation testing was not run during setup and is recorded as `null`. The repository's six-shard self-sweep is a CI/release gate, not a per-cycle command. The feature audit must use focused deliberate mutants or the repository's authorized mutation gate, with evidence actually produced.
- Watch mode and property-based testing are absent (`null`).
- The full suite is fast enough for final verification, while the work-order requires focused slices during implementation and reserves the whole-suite ownership for the merge gate.
- `.specify/memory/constitution.md` is an unfilled template. No constitution edit was made because the setup workflow requires explicit approval. The repository's `AGENTS.md` and the installed mandatory TDD hook already require red-before-green evidence for this feature.
