# Research: Fast Mutation Engine Switch

## Decision: use the published Zuraffa engine by package name

**Rationale**: `dart run` resolves the package name supplied to it. Issue #66 requires consumers to resolve `zuraffa_mutation_test`, so both the dependency and the executable argument must change together. The published 2.0.0 package was verified before this feature began.

**Alternatives considered**: retaining the legacy executable alias would leave consumer resolution ambiguous and would not prove the dependency swap; activating a global binary would bypass the consumer's declared dependency. Both are rejected.

## Decision: reuse the existing process-level forwarding pattern

**Rationale**: `run_command.dart` already chooses the injected runner when no options exist and the real `_sweep` when options are present. `measure.dart` can apply the same choice after validating global options once. This preserves existing test doubles for default measurements and sends forwarded options through the real process boundary.

**Alternatives considered**: widening `SweepRunner` with an options parameter would change the public API and require every consumer test double to change; adding a second runner abstraction would duplicate process ownership. Both are rejected.

## Decision: test measure forwarding through a fixture engine package

**Rationale**: the behavior under test is the actual child-process argv received by every shard. A temporary fixture package named `zuraffa_mutation_test` with a recording executable lets the real `dart run` resolution and `_sweep` path run without performing mutation. The fixture records argv and writes the expected report shape so normal measure completion can be asserted.

**Alternatives considered**: asserting only that an injected fake is bypassed would not prove option order or delivery to every shard; calling the real published engine would make the unit test slow and dependent on external package resolution. Both are weaker or less hermetic.

## Decision: parse workflow engine arguments as a shell word list

**Rationale**: the reusable workflow already uses Bash arrays for gate options. The new input should use the same mechanism so empty input adds no argument and each supplied option remains a distinct argv element rather than being reinterpreted by the gate.

**Alternatives considered**: interpolating one unquoted string would split on whitespace but also perform shell expansion; passing the entire string as one quoted argument would give the engine one invalid option. The array approach matches the workflow's existing conventions; the implementation must avoid evaluating caller input as shell code.

## Decision: prepare, but do not publish before merge

**Rationale**: `PUBLISH.md` requires the release-prep commit to equal the default branch head and production to gate a pristine clone of that exact commit. The implementation PR can prepare version and notes, but the actual publish belongs after the pool merge.

**Alternatives considered**: publishing the feature branch would violate the repository release contract and could publish unreviewed code. Publishing to an additional registry without an explicit repository flow would be unverified scope.
