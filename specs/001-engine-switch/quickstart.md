# Quickstart Validation: Fast Mutation Engine Switch

## Prerequisites

- Dart SDK satisfying `^3.13.0`.
- Access to pub.dev for `zuraffa_mutation_test ^2.0.0`.
- A clean checkout on `feat/issue-66-engine-switch`.

## Focused behavior verification

```bash
dart pub get
dart test -j 2 test/engine_options_test.dart
dart test -j 2 test/measure_command_test.dart
dart test -j 2 test/reusable_workflow_test.dart
```

Expected: all selected tests pass. The measure acceptance test records two real fixture-engine invocations and verifies identical ordered options on both shards. The workflow test verifies the optional input and both sweep paths.

## Repository gates

```bash
dart format --set-exit-if-changed lib bin test
dart analyze --fatal-infos
dart run api_summary --check
dart test -j 2
dart pub publish --dry-run
```

Expected: formatting makes no changes, analysis reports no issues, the API golden matches, all tests pass, and pub accepts the package for publication.

## Manual CLI smoke test

Use a disposable Git package with a scope manifest and a fixture or real `zuraffa_mutation_test` dependency:

```bash
dart run bin/zmutation_gate.dart --root /path/to/package \
  --engine-arg=--select-tests=imports \
  --engine-arg=--fail-fast-tests \
  measure --worktree-root /path/to/sweeps --shards 2 --parallel 2
```

Expected: both shard logs show the supplied options, each report is bound to the measured head, and no gate-owned option is duplicated.

## Release verification

After the pool merges the PR and the release commit is on `master`:

```bash
./scripts/release.sh production --dry-run
./scripts/release.sh production
```

Expected: the script gates a pristine clone of the exact default-branch head, publishes the prepared version, tags it, and verifies that the registry serves it. Do not run production from the unmerged feature branch.
