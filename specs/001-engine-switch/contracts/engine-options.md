# Contract: Engine Options

## Local CLI

The existing global `--engine-arg` option is repeatable. Its values retain their order and are validated before measurement starts.

```text
zmutation_gate --root <package> \
  --engine-arg=--select-tests=imports \
  --engine-arg=--fail-fast-tests \
  measure --worktree-root <dir> --shards <n>
```

Every shard engine invocation receives those options before its scope manifest. `-d`/`--dry` and `-o`/`--output` remain gate-owned and produce exit 2. A supplied `-f`/`--format` replaces the default `-f all`.

The Dart exports in `lib/zuraffa_mutation_gate.dart`, including `GateCommand` and `SweepRunner`, do not change.

## Engine process

The gate invokes the current Dart executable with `run zuraffa_mutation_test`, followed by gate-owned options, forwarded options, and the scope path. With no forwarded format, `-f all` remains present. Output and working-directory behavior are unchanged.

## Reusable workflow

`workflow_call.inputs.engine-args` is an optional string with default `''`.

- `jobs.diff` passes the supplied options to its changed-scope sweep.
- `jobs.shards` passes the same supplied options to each shard sweep.
- Both invoke `zuraffa_mutation_test` and preserve their existing output directories and grading steps.
- Empty input adds no engine option.

Recommended caller value:

```text
--select-tests=imports --fail-fast-tests --cache .dart_tool/mutation_cache -f json
```

When JSON is selected, the corresponding grading path must read the JSON report; the implementation and tests must not claim that changing only the engine format leaves xunit grading compatible.
