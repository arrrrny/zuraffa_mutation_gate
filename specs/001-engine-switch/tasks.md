# Tasks: Fast Mutation Engine Switch

**Input**: Design documents from `specs/001-engine-switch/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/engine-options.md, quickstart.md

**Tests**: Mandatory. Every behavior test must be observed failing for the missing behavior before its implementation task.

## Phase 1: Setup

- [x] T001 Create the issue-derived specification, quality checklist, plan, research, data model, contract, quickstart, and verified Dart TDD profile

## Phase 2: User Story 1 - Run every gate sweep with the fast engine (P1)

**Goal**: Resolve and invoke `zuraffa_mutation_test` for gate sweeps.

**Independent Test**: `test/engine_options_test.dart` proves the new executable in default, forwarded-format, and census argv; `dart pub get` proves dependency resolution.

- [x] T002 [US1] [A1] Add a failing engine argv expectation for `zuraffa_mutation_test` in `test/engine_options_test.dart` and record the red output
- [x] T003 [US1] [A1] Replace `mutation_test` with `zuraffa_mutation_test` in `pubspec.yaml`, `pubspec.lock`, and `lib/src/gate_command/process.dart`
- [x] T004 [US1] [A1] Run the engine options tests and dependency resolution until green

## Phase 3: User Story 2 - Accelerate every local measurement shard (P1)

**Goal**: Forward global engine options to every local measurement shard without changing the public runner API.

**Independent Test**: `test/measure_command_test.dart` drives the real CLI and a recording fixture engine, proving ordered argv on every shard and preserving default behavior.

- [x] T005 [US2] [A2] Add a failing real-process measure forwarding test and gate-owned option validation coverage in `test/measure_command_test.dart`; record the red output
- [x] T006 [US2] [A2] Validate global engine options in `lib/src/gate_command/measure.dart` and thread them through `_measurePackage` and `_sweepShard` to `_sweep`
- [x] T007 [US2] [A2] Preserve report discovery and artifact binding for caller-selected JSON format in the measure path, with focused tests
- [x] T008 [US2] [A2] Run measure and engine tests until green; refactor only while green

## Phase 4: User Story 3 - Pass acceleration options through reusable CI (P2)

**Goal**: Add optional engine arguments to both reusable workflow sweep paths and keep grading compatible with the selected report format.

**Independent Test**: `test/reusable_workflow_test.dart` parses the workflow and verifies input declaration, argument forwarding, engine name, report selection, and recommended defaults.

- [x] T009 [US3] [A3] Add failing reusable workflow contract tests in `test/reusable_workflow_test.dart` and record the red output
- [x] T010 [US3] [A3] Add `engine-args` and safe argument forwarding to both sweep steps in `.github/workflows/reusable-mutation.yml`
- [x] T011 [US3] [A3] Select the emitted JSON or xunit report for grading in both jobs and document the recommended fast PR defaults
- [x] T012 [US3] [A3] Run the reusable workflow tests until green

## Phase 5: User Story 4 - Prepare the accumulated gate release (P2)

**Goal**: Prepare release metadata for merged PRs #59–#65 and this feature. Publication occurs only after pool merge.

**Independent Test**: Version and changelog agree; API golden and publish dry run pass. AC-4 remains explicitly post-merge until registry resolution is observed.

- [x] T013 [US4] [A4] Update `CHANGELOG.md` for PRs #59–#65 and this feature, and bump `pubspec.yaml` to 0.18.0
- [x] T014 [US4] [A4] Regenerate `api.txt` only if the checked public surface changed; record the post-merge publish step as pending

## Phase 6: Final verification and pool handoff

- [ ] T015 [A5] Run formatting, fatal-info analysis, API golden, focused tests, and the final full suite; record exact outputs
- [ ] T016 [A5] Run `dart pub publish --dry-run` and inspect the final diff for scope and generated files
- [x] T017 [A5] Run the TDD audit and remediate any findings, or record an explicit evidence-based waiver
- [ ] T018 Push the green branch, open a PR with command evidence and `Closes #66` as the last line, then settle the implementation pool task with the PR URL
- [ ] T019 [A4] After pool merge, run the pristine production release and verify the new version resolves from pub.dev

## Dependencies & Execution Order

- T002 → T003 → T004 (engine switch).
- T005 → T006 → T007 → T008 (measure forwarding; depends on the engine name from T003 for real-process verification).
- T009 → T010 → T011 → T012 (workflow; independent of measure code but uses the same engine contract).
- T013–T014 follow behavior completion.
- T015–T018 follow all implementation and release-prep tasks.
- T019 is post-merge and must not be attempted from the feature branch.

## Implementation Strategy

MVP is T002–T008: the gate resolves the new engine and local measurements forward options. T009–T012 delivers the CI increment, T013–T014 prepares the release, and T015–T018 supplies verification and pool handoff. No task permits weakening an existing test or bypassing a gate.
