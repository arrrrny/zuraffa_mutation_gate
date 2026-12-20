# Feature Specification: Fast Mutation Engine Switch

**Feature Branch**: `feat/issue-66-engine-switch`

**Created**: 2026-12-20

**Status**: Ready for planning

**Input**: User description: "Implement arrrrny/zuraffa_mutation_gate#66: switch the gate to zuraffa_mutation_test, forward engine arguments through measure and the reusable workflow, and prepare the accumulated release."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Run every gate sweep with the fast engine (Priority: P1)

A maintainer runs the shared mutation gate locally or in a consumer repository. Every graded sweep and census uses the published Zuraffa mutation engine, so the gate and its consumers resolve the same engine capabilities rather than silently falling back to the upstream package.

**Why this priority**: Without the engine switch, none of the fast capabilities requested by the other stories can be relied upon across local and CI sweeps.

**Independent Test**: Resolve the gate's dependencies and inspect a generated sweep invocation; it names the Zuraffa engine and the declared dependency resolves successfully.

**Acceptance Scenarios**:

1. **Given** a consumer resolving the gate, **When** dependencies are resolved, **Then** the Zuraffa mutation engine is available and the legacy upstream engine is not required.
2. **Given** a sweep with no additional engine options, **When** its invocation is constructed, **Then** it invokes the Zuraffa engine with the existing output and report behavior preserved.

---

### User Story 2 - Accelerate every local measurement shard (Priority: P1)

A maintainer supplies engine options to a local sharded measurement. Every shard receives those options in their original order, including test selection, fail-fast, cache, schema, concurrency, and report-format options.

**Why this priority**: Local sharded measurements are a primary fleet workflow; dropping options there makes the advertised acceleration unavailable precisely where long sweeps occur.

**Independent Test**: Run a measurement with repeated engine options against an observable sweep and verify that every shard receives the same ordered options and that no shard uses the legacy invocation.

**Acceptance Scenarios**:

1. **Given** a measurement with several shards and repeated engine options, **When** the measurement runs, **Then** every shard sweep receives every option in the supplied order.
2. **Given** an engine option selecting a report format, **When** a shard invocation is constructed, **Then** the caller's format replaces the default instead of producing two competing format options.
3. **Given** an engine option attempting to override a gate-owned census or output option, **When** the measurement is validated, **Then** it fails with a configuration error before starting a sweep.
4. **Given** a measurement without engine options, **When** it runs, **Then** the existing injected sweep behavior and reports remain unchanged.

---

### User Story 3 - Pass acceleration options through reusable CI (Priority: P2)

A repository calling the reusable mutation workflow supplies optional engine arguments. Both changed-scope and sharded CI sweeps receive them, and the workflow documents a recommended fast configuration.

**Why this priority**: PR and shard workflows otherwise continue to run the slow default even after local measurement supports acceleration.

**Independent Test**: Parse the reusable workflow and verify its optional input, both sweep invocations, and recommended-default documentation.

**Acceptance Scenarios**:

1. **Given** a reusable workflow caller with no engine arguments, **When** either sweep job runs, **Then** the Zuraffa engine runs with the existing default report behavior.
2. **Given** a caller supplying engine arguments, **When** the diff or shards job runs, **Then** those arguments are passed to that job's engine invocation before the scope manifest.

---

### User Story 4 - Publish the accumulated gate improvements (Priority: P2)

A maintainer releases the gate after the engine changes. The release notes account for the previously merged but unpublished fixes as well as this feature, and the published version can be resolved from the package registry.

**Why this priority**: Consumers cannot receive the merged fixes or the new engine integration until they are included in a published release.

**Independent Test**: Compare the release version and notes with the merged changes, then resolve the released package version from the configured registry.

**Acceptance Scenarios**:

1. **Given** merged changes since the last published version, **When** release notes are prepared, **Then** they cover those changes and the engine-switch feature.
2. **Given** a completed release, **When** a consumer requests the new version, **Then** the registry serves that exact version.

### Edge Cases

- An empty engine-argument input preserves the existing sweep command.
- A caller-provided report format replaces the default format rather than being duplicated.
- Gate-owned dry-run and output options are rejected before any shard starts.
- Existing artifact freshness, report grading, and injected test runners retain their behavior when no engine arguments are supplied.
- A failed release verification leaves the version unpublished rather than reporting success.

## Issue Acceptance Criteria *(mandatory)*

- **AC-1**: `zuraffa_mutation_gate` depends on `zuraffa_mutation_test` (not `mutation_test 1.8.1`).
- **AC-2**: `zmutation_gate measure --engine-arg=--select-tests=imports --engine-arg=--fail-fast-tests ...` forwards the flags to every shard sweep.
- **AC-3**: `reusable-mutation.yml` accepts `engine-args` and passes it in both `diff` and `shards` jobs.
- **AC-4**: The new release is published and resolvable from the registry after the implementation merges.
- **AC-5**: Existing tests and the `api.txt` golden remain green.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The gate MUST use the Zuraffa mutation engine for dependency resolution and all sweep invocations.
- **FR-002**: The gate MUST preserve existing sweep output, report-format default, and census behavior when no additional engine options are supplied.
- **FR-003**: Local measurement MUST forward repeated engine options to every shard in the order supplied.
- **FR-004**: A caller-supplied report format MUST replace the default format for that sweep.
- **FR-005**: Attempts to override gate-owned census or output options MUST produce a configuration error before sweeping.
- **FR-006**: The reusable workflow MUST expose an optional engine-arguments input and apply it to both diff and sharded sweeps.
- **FR-007**: The reusable workflow MUST document recommended fast PR defaults for test selection, fail-fast, caching, and JSON reporting.
- **FR-008**: Existing public API signatures and golden API coverage MUST remain valid unless a required change is explicitly reviewed.
- **FR-009**: Release metadata MUST cover the accumulated merged changes and the new engine integration.
- **FR-010**: The release MUST be published only after the repository's required verification succeeds and MUST be resolvable afterward.

### Key Entities

- **Engine options**: Ordered caller-supplied arguments applied to a sweep without changing gate-owned scope or output ownership.
- **Measurement shard**: One independently swept unit that must receive the same engine options as every other shard in its measurement.
- **Reusable workflow input**: An optional caller setting shared by changed-scope and sharded CI paths.
- **Gate release**: A verified package version containing the accumulated merged changes and serving consumers from the registry.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 100% of local measurement shard invocations in the acceptance test receive all supplied engine options in their original order.
- **SC-002**: Both reusable CI sweep paths pass the optional engine arguments; 0 sweep paths retain the legacy engine name.
- **SC-003**: All existing and new tests pass, static analysis reports no issues, formatting is clean, and the API golden check passes.
- **SC-004**: The release registry returns the exact newly published gate version for dependency resolution.
- **SC-005**: Gate-owned output and census option overrides are rejected in 100% of tested cases before a sweep starts.

## Assumptions

- The Zuraffa mutation engine version 2.0.0 is published and provides the required command-line options.
- The existing public sweep-runner contract remains unchanged; engine forwarding is an internal orchestration concern.
- The issue's request to publish is completed after the code PR merges, because the repository release flow requires the release commit on the default branch.
- The next minor release is appropriate because this adds forwarded workflow and measurement capabilities while preserving existing public signatures.
- Publication uses the repository's documented pub.dev release flow; a second registry is used only if that flow explicitly supports it.
