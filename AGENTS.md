# AGENTS.md — zuraffa_mutation_gate

The shared 100% mutation gate for the Zuraffa v8 repos.

## Non-negotiables

1. **One model.** `zorphy`, `zuraffa_core` and `zuraffa_codegen` run this gate; a
   repo-specific behaviour is a flag or a manifest entry, never a forked copy of
   the gate.
2. **Deterministic.** Same manifest, same shard count and same weights must
   produce byte-identical shard manifests and identical reports. No timestamps,
   no map-order iteration in output, no absolute paths.
3. **Fails closed.** An unreadable manifest, an unreadable report, an empty scope
   or a malformed shard spec is a configuration error (exit 2). Only a surviving
   mutant is a gate failure (exit 1). Nothing is ever a silent pass.
4. **No hidden survivors.** A scoped file with zero mutants is reported; under
   `--strict` it fails. `inertExclusions` lists proofs that no longer cover
   anything.
5. `dart analyze --fatal-infos` clean, `dart format --set-exit-if-changed`
   clean, `dart test` green on every commit.

## Layout

```
lib/src/mutation_scope.dart     mutation-scope.xml parsing, globs, exclusions
lib/src/shard_plan.dart         deterministic partition + per-shard manifest
lib/src/mutation_weights.dart   mutant-mass manifest
lib/src/mutation_grade.dart     xunit report → verdict
lib/src/mutation_survey.dart    one-off probe → named survivors
lib/src/gate_command.dart       the CLI surface
bin/zmutation_gate.dart         executable entry point
```
