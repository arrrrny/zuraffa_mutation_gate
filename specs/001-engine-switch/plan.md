# Implementation Plan: Fast Mutation Engine Switch

**Branch**: `feat/issue-66-engine-switch` | **Date**: 2026-12-20 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `specs/001-engine-switch/spec.md`

## Summary

Replace the gate's legacy engine dependency and executable name with `zuraffa_mutation_test`, carry the existing global engine options through every local measurement shard, and expose the same options to both reusable CI sweep paths. Preserve the current public `GateCommand` and `SweepRunner` contracts, default report behavior, artifact binding, and validation rules. Prepare the next minor release with notes for the already merged changes and this feature; publish only after the pool merges the implementation and the repository's pristine release gate passes.

## Technical Context

**Language/Version**: Dart SDK `^3.13.0`; verified with Dart 3.14.0

**Primary Dependencies**: `args`, `xml`, `test`, `yaml`, `api_summary`, and `zuraffa_mutation_test ^2.0.0` as the engine dev-dependency

**Storage**: Git worktrees, XML scope manifests, mutation reports, shard evidence files, and package metadata; no database

**Testing**: `package:test`, focused `dart test -j 2 <files>`, final `dart test -j 2`, `dart analyze --fatal-infos`, formatting, and `api_summary`

**Target Platform**: Dart CLI on macOS and Linux; reusable GitHub Actions workflow on Ubuntu

**Project Type**: Published Dart CLI/library plus shipped reusable workflow

**Performance Goals**: Forward acceleration options without adding a sweep or changing deterministic shard behavior

**Constraints**: Fail closed; no public API drift; no new `lib/src` source without mutation manifest and weight inventory updates; analyze/format/tests green; pool owns review and merge

**Scale/Scope**: Four existing implementation areas (`pubspec.yaml`, process arguments, measure orchestration, reusable workflow), their existing test suites, release metadata, and API golden verification

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

The repository constitution file is an unfilled template, so it supplies no additional gate. The binding repository rules in `AGENTS.md` are applied directly:

- One shared model: change the common gate rather than consumer-specific copies.
- Deterministic behavior: preserve option order and shard partitioning.
- Fail closed: retain exit 2 for invalid engine options and missing evidence.
- No hidden survivors: preserve report generation and artifact binding.
- Analyze, format, and tests must be green.
- No new source file is planned, so the mutation source inventory remains complete; any deviation requires updating both mutation manifest files.
- Fleet TDD rules require a recorded red before each behavior implementation and a TDD verification or explicit waiver.

Post-design result: no violation or unjustified complexity is introduced.

## Project Structure

### Documentation (this feature)

```text
specs/001-engine-switch/
├── spec.md
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/engine-options.md
├── tasks.md
├── checklists/requirements.md
└── tdd/
    ├── test-list.md
    ├── cycle-log.md
    └── verification.md
```

### Source Code (repository root)

```text
lib/src/gate_command/
├── process.dart          # engine executable and argv construction
├── measure.dart          # global options threaded through each shard
├── parser.dart           # existing global --engine-arg validation
└── run_command.dart      # existing forwarding pattern to match

test/
├── engine_options_test.dart
├── measure_command_test.dart
└── reusable_workflow_test.dart

.github/workflows/reusable-mutation.yml
pubspec.yaml
pubspec.lock
CHANGELOG.md
api.txt
```

**Structure Decision**: retain the existing single-package layout and `part of` gate-command modules. No new production source file or public type is needed.

## Phase 0: Research

See [research.md](research.md). The existing run-command forwarding pattern, process boundary, package executable resolution, and release contract resolve all design unknowns; no external research or clarification is required.

## Phase 1: Design & Contracts

- [data-model.md](data-model.md) defines engine options, measurement shards, workflow input, and release state.
- [contracts/engine-options.md](contracts/engine-options.md) pins the CLI and reusable-workflow contracts without changing Dart exports.
- [quickstart.md](quickstart.md) gives runnable validation scenarios.

## Complexity Tracking

No violations. The implementation reuses the existing `_sweep` and `_engineArguments` functions and leaves `SweepRunner` unchanged, avoiding a parallel forwarding abstraction.
