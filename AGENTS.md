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
6. **This package is mutation-gated by itself.** `mutation-scope.xml` names
   every hand-written source under `lib/src/`, `.github/workflows/verify.yml`
   sweeps it in six mass-weighted shards, and the gate grades the xunit
   report it produced. A survivor here is not a defect in a downstream
   project: it is a defect in the instrument every downstream verdict rests
   on — a `ShardPlan.partition` mutant that drops the heaviest file, or a
   `MutationScope` mutant that re-roots a path wrongly, mis-sweeps zorphy,
   zuraffa_core and zuraffa_codegen at once. Adding a source under `lib/src/`
   without adding it to the manifest is the violation; the inventory test
   (`test/mutation_weights_inventory_test.dart`) and the manifest check both
   fail on it.

## Layout

```
mutation-scope.xml              the package's own scope (rule 6)
mutation-weights.txt            committed mutant mass, the partition table
PUBLISH.md                      the release contract: gate, publish, tag
scripts/release.sh              the one release entrypoint (PUBLISH.md)
scripts/mutation_scope_delta.sh does this diff change what the sweep judges?
                                (byte-identical in zorphy, zuraffa_core,
                                zuraffa_codegen and here)
lib/src/mutation_scope.dart     mutation-scope.xml parsing, globs, exclusions
lib/src/shard_plan.dart         deterministic partition + per-shard manifest
lib/src/shard_aggregate.dart    N shard reports -> one verdict (fresh, complete, killed)
lib/src/mutation_weights.dart   mutant-mass manifest
lib/src/mutation_grade.dart     xunit report → verdict
lib/src/mutation_survey.dart    one-off probe → named survivors
lib/src/gate_command.dart       the CLI surface: parser, dispatch, process runner
lib/src/gate_command/           one part module per subcommand handler
    run_command.dart            the sweep + report-grading path
    shard_plan.dart             partition, shard manifests, diff scoping
    aggregate.dart              N shard reports → one verdict
    survey.dart                 one-off probe → named survivors
    measure_weights.dart        census → mutant-mass table
    measure_worktree.dart       measure's worktree lifecycle + pub resolution
    packages.dart               federated per-package sweeps
    parser.dart                 the argument surface
    working_tree_guard.dart     the tree a sweep mutates
    delta.dart                  zmutation_gate delta (the scope-delta answer)
    tree_guard.dart             zmutation_gate tree-guard (check / restore)
    ratchet.dart                zmutation_gate ratchet (backlog -> scope)
bin/zmutation_gate.dart         executable entry point
```
