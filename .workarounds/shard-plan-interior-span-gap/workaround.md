# Workaround: `shard-plan-interior-span-gap`

## Why (Misfire & Root Cause)

- **Tracking issue:** https://github.com/arrrrny/zuraffa_mutation_gate/issues/97
- **Discovered while running:** `EXAMPLE_PLAN.md` (`REQ-03: Deterministic Sharding & Budget Splitting`) on `zuraffa_mutation_gate@0.20.0` (`5a76e76`).
- **Misfire:** `ShardPlan.partition` throws `FormatException: lib/big.dart cannot be divided under the shard budget 10 without cutting a multi-line mutant: raise --shard-budget or the shard count` for `lineWeights: {5: 6, 10: 4, 12: 4, 18: 6}`, `lineSpans: {5: 5, 10: 15, 12: 12, 18: 18}`, `budget: 10`.
- **Root cause:** In `lib/src/shard_plan.dart` (`ShardPlan._divide`, lines 255-263 and 322-342), `safe[j]` is computed as `reach <= lines[j]`, which forbids cutting after `lines[j]` whenever a multi-line span extends past `lines[j]` — even when `reach < lines[j + 1]` and no mutant starts in `(lines[j] + 1)..reach`. Lines 331-342 already handle the same overhang for the final range (`tail`), but interior ranges always stop at `lines[j - 1]`.

## What (Exact Changes)

- `example/bin/zuraffa_mutation_gate_example.dart` (`_req03`): Added a zero-mass census anchor (`# mutant-line lib/big.dart 15 0` and `# mutant-span lib/big.dart 15 15`) so `ShardPlan._divide` sees line `15` as a safe cut boundary while preserving total mass `20` and span `10..15`. Added an explicit probe asserting the unanchored case still throws `FormatException` until issue `#97` is fixed.
- No package source under `lib/` was modified.

## Proper Implementation Plan

1. In `lib/src/shard_plan.dart` (`ShardPlan._divide`), allow cutting after `lines[j]` when `reach < lines[j + 1]` and emit `end: max(lines[j], reach)` for interior ranges.
2. Add regression tests in `test/shard_plan_test.dart` for both a span ending strictly before `lines[j + 1]` (allowed with `end == reach`) and a span reaching into or past `lines[j + 1]` (still rejected).
3. Remove the zero-mass anchor workaround from `example/bin/zuraffa_mutation_gate_example.dart` and flip the unanchored probe to assert the split succeeds directly.

## Exit Criteria

- [ ] https://github.com/arrrrny/zuraffa_mutation_gate/issues/97 is resolved and merged.
- [ ] `example/bin/zuraffa_mutation_gate_example.dart` passes `REQ-03` without the zero-mass line-15 anchor.
- [ ] `.workarounds/shard-plan-interior-span-gap/` is removed via `/skill:workaround-whole shard-plan-interior-span-gap`.
