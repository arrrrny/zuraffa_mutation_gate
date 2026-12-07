## [0.1.0] - 2026-12-07

First release: the shared gate extracted from the three repos' forked
implementations.

### Added

- `MutationScope` — reads `mutation-scope.xml` (explicit `<file>` lists and
  `<include>` globs plus `<exclude><regex>` proofs), resolves the sweep set,
  and exposes `ghostEntries` / `inertExclusions` for the two ways a manifest
  rots.
- `ShardPlan` — deterministic partition of the scope into N slices, LPT
  mass-weighted when weights are known, round-robin otherwise; emits the
  per-shard manifest that keeps every exclusion proof.
- `MutationWeights` — the mutant-mass manifest (`<path> <count>` lines).
- `MutationGrade` — grades a `mutation_test` xunit report: killed, excluded by
  proof, survived, and the scoped files that produced no mutant at all.
- `GateCommand` — one CLI: `--config`, `--shard k/n`, `--emit-shard-config k/n`,
  `--report`, `--weights`, `--out`, `--strict`, `--json`. Exit codes `0` pass,
  `1` survivor, `2` configuration error.

### Notes

- Extracted from `zorphy`'s and `zuraffa_core`'s `scripts/mutation_gate.sh` and
  `zuraffa_codegen`'s `tool/mutation_gate.dart`, which were three forked
  implementations with three shard counts and, in one repo, a second mutation
  engine.
