# Data Model: Fast Mutation Engine Switch

## Engine options

- **Value**: ordered list of caller-supplied option tokens.
- **Validation**: every token is nonempty and starts with `-`; gate-owned dry-run and output options are rejected.
- **Ownership**: the caller owns acceleration and format options; the gate owns scope path, output directory, and census selection.
- **Format rule**: a supplied format option replaces the default format option for that invocation.
- **Propagation**: global CLI options are validated once and copied unchanged to every measurement shard.

## Measurement shard

- **Identity**: zero-based shard index within one package measurement.
- **Inputs**: package worktree, emitted scope manifest, artifact directory, measured head, and the measurement's engine options.
- **Outputs**: engine exit code, report when produced, shard log, swept-file list, and head marker.
- **Invariant**: every pending shard receives the same ordered engine options; a shard with no scoped files performs no engine invocation.
- **Compatibility**: with no engine options, the existing injected sweep runner and artifact behavior remain in force.

## Reusable workflow input

- **Name**: `engine-args`.
- **Type/default**: string, empty by default.
- **Consumers**: diff and shards sweep steps.
- **Behavior**: empty input preserves the default invocation; supplied options are distinct engine arguments placed before the scope manifest.
- **Documentation**: recommended fast PR options are visible to callers.

## Gate release

- **Version**: next minor version after 0.17.0, proposed as 0.18.0.
- **Contents**: merged changes from PRs #59–#65 plus the engine switch and forwarding feature.
- **Verification**: pristine checkout, dependency resolution, formatting, analysis, API golden, tests, and publish dry run.
- **Publication state**: prepared before merge; published only from the merged default-branch commit; resolvable afterward.
