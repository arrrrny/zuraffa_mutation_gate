# Bug Assessment: Federated manifests drop exclude proofs, and malformed evidence grades as 0

- **Slug**: federated-manifest-strict-evidence
- **Created**: 2026-12-19
- **Source**: https://github.com/arrrrny/zuraffa_mutation_gate/issues/56
- **Verdict**: valid
- **Severity**: critical

## Report (verbatim or summarized)

Issue #56, `[P0] Federated _packageManifest drops <exclude> proofs &
--command-timeout, and EvidenceGrade.parse coerces malformed attributes to 0`:
two fail-closed/fidelity bugs in federated sweeps and evidence grading.

## Symptom

A federated sweep synthesizes each package's `scope.xml` with only `<files>`
and `<commands>`: every `<exclude><regex>` equivalent-mutant proof is lost
(proved-equivalent mutants become false survivors) and `<command timeout>`
is always `900` even when the caller passed `--command-timeout`. Per-package
artifact directories are named `root.replaceAll('/', '_')`, so `a/b_c` and
`a_b/c` share one directory and overwrite each other. Separately,
`EvidenceGrade.parse` reads `tests`/`failures`/`errors` with
`int.tryParse(...) ?? 0`, so a corrupt report (`tests="NaN"`,
`failures="?"`, a negative count) grades as zero instead of failing closed.

## Reproduction

1. A manifest with `<package root=…>` blocks, an `<exclude><regex …/>`, and a
   federated `--run … --command-timeout 42`: the written
   `<out>/<package>/scope.xml` contains no `<exclude>` and `timeout="900"`.
2. `EvidenceGrade.parse('<testsuites><testsuite tests="NaN"/></testsuites>')`
   returns `tests: 0` instead of throwing `FormatException`.
3. Roots `a/b_c` and `a_b/c` both resolve to `$out/a_b_c`.

## Suspected Code Paths

- `lib/src/gate_command/packages.dart:83` — artifact dir slug
  (`root.replaceAll('/', '_')`).
- `lib/src/gate_command/packages.dart:86,172-194` — `_packageManifest` emits
  only `<files>`/`<commands>`, hardcodes `timeout="900"`.
- `lib/src/evidence_grade.dart:44-53` — lenient attribute parsing.
- `lib/src/gate_command/run_command.dart:296-301` — catches the
  `FormatException` and falls back to row grading, which is the path that can
  still turn a corrupt report green.

## Root Cause Hypothesis

High confidence: the federated manifest builder predates the exclusion and
command-timeout features and was never taught them, and the slug was chosen
for readability without an injectivity requirement. The evidence grader
treats unparseable numbers as zero, which violates AGENTS.md rule 3
(malformed report = configuration error, exit 2).

## Proposed Remediation

**Preferred**: pass `scope.exclusions` and the caller's `commandTimeout` into
`_packageManifest`; emit `<exclude><regex pattern=… dotAll=…/></exclude>` with
attribute escaping and `timeout="${commandTimeout ?? 900}"`. Use an injective
artifact slug (`_` doubled before `/` maps to `_`, with a `pkg-` prefix for
non-root packages so the root package's `root` name cannot alias one). Parse
suite counts strictly: trim, require a non-negative integer, and reject
`failures + errors > tests`. In the grading command, keep the row fallback only
for reports that declare no suite totals; a report with totals that cannot be
read exits 2.

**Files likely to change**:
- `lib/src/gate_command/packages.dart`
- `lib/src/evidence_grade.dart`
- `lib/src/gate_command/run_command.dart`
- `test/gate_command_test.dart`
- `test/evidence_grade_test.dart`

**Tests to add or update**:
- Federated manifest carries `<exclude><regex>` (escaped, `dotAll`) and a
  custom `--command-timeout`.
- Distinct roots `a/b_c` and `a_b/c` write to distinct artifact dirs.
- Malformed/negative suite attributes and `failures + errors > tests` throw
  `FormatException`; the CLI exits 2 for a totals-bearing malformed report.

## Risks & Considerations

- The artifact directory rename changes a path operators may read; the one
  existing test expectation is updated with it.
- Strict parsing must trim whitespace so a legitimately formatted report is
  not rejected; a suite without a `tests` attribute keeps the existing skip.

## Open Questions

- None: the issue names the files, the behavior and the acceptance criteria.
