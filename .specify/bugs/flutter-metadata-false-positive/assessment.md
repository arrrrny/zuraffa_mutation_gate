# Bug Assessment: Flutter detection counts pub metadata as a dependency

- **Slug**: flutter-metadata-false-positive
- **Created**: 2026-12-16
- **Source**: https://github.com/arrrrny/zuraffa_mutation_gate/issues/36
- **Verdict**: valid
- **Severity**: medium

## Report (verbatim or summarized)

`zmutation_gate init` / `--auto-scope` synthesize `flutter test --concurrency=2`
for a pure-Dart package, so a mutation sweep of that package runs the wrong
runner.

Measured evidence (2026-12-16, zuraffa_mutation_gate 0.12.0):
`WorkspacePackage.dependsOnFlutter` (lib/src/workspace.dart) matches any
`^\s*flutter\s*:` line anywhere in the pubspec. Reproduced with
`zmutation_gate --root <dir> init --no-workflow` on three minimal pubspecs (one
`lib/demo.dart` each):

| pubspec | emitted test command |
|---|---|
| `environment: { sdk: ^3.14.0, flutter: ">=3.47.0" }` only | `flutter test --concurrency=2` |
| top-level `flutter: { plugin: { platforms: ... } }` only | `flutter test --concurrency=2` |
| neither | `dart test -j 2` |

Real consumer: the root `arrrrny/zuraffa_agent` pubspec is pure Dart
(`sdk: ^3.14.0`, no Flutter dependency) yet declares both keys, so auto-scope
infers the Flutter runner for it.

## Symptom

A pure-Dart package whose pubspec carries `environment.flutter` (pub metadata
required by `pub publish` when the endorsed `flutter.plugin.platforms` key is
present) and/or the top-level `flutter.plugin` registration block is routed to
`flutter test --concurrency=2` instead of `dart test -j 2`.

## Reproduction

1. Create a directory with `lib/demo.dart` and a `pubspec.yaml` carrying only
   `environment: { sdk: ^3.14.0, flutter: ">=3.47.0" }` (and/or a top-level
   `flutter: plugin:` section).
2. Run `zmutation_gate --root <dir> init --no-workflow`.
3. Read the `<command group="test">` line of the emitted `mutation-scope.xml`:
   it says `flutter test --concurrency=2`.

Local reproduction at test level (before the fix):

```
$ dart test -j 2 test/workspace_test.dart
  Expected: 'dart test -j 2'
    Actual: 'flutter test --concurrency=2'
  test/workspace_test.dart: WorkspacePackage environment.flutter alone is metadata, not a dependency
  test/workspace_test.dart: WorkspacePackage a flutter.plugin section alone is registration metadata
  Expected: false
    Actual: <true>
  test/workspace_test.dart: WorkspacePackage sdk: flutter counts only inside a dependency section
```

## Suspected Code Paths

- `lib/src/workspace.dart:45` `WorkspacePackage.dependsOnFlutter` — the regex
  matches `flutter:`/`sdk: flutter` on any indented line, regardless of which
  YAML section it belongs to.
- `lib/src/workspace.dart:37` `WorkspacePackage.commandFor` — maps that boolean
  to the test command.
- `lib/src/gate_command/auto_scope.dart:_rootTestCommand` and
  `Workspace.discover` (`lib/src/workspace.dart:104`) — both consume
  `commandFor`, so both paths inherit the wrong runner.

## Root Cause Hypothesis

High confidence. `dependsOnFlutter` is section-blind: it treats every
`flutter:` key (including the top-level plugin block) and every `sdk: flutter`
line (including under `environment:`) as a dependency declaration. Only
dependency sections (`dependencies`, `dev_dependencies`,
`dependency_overrides`) can make a package depend on the Flutter SDK.

## Proposed Remediation

**Preferred**: scan the pubspec line by line, tracking the current top-level
section; within a dependency section only, return true for a `flutter`,
`flutter_test`, `flutter_driver`, `flutter_localizations` or
`flutter_web_plugins` key, or an `sdk: flutter` entry. Ignore `environment:`
and the top-level `flutter:` metadata block.

**Files likely to change**:
- `lib/src/workspace.dart`
- `test/workspace_test.dart`

**Tests to add or update**:
- `environment.flutter` alone resolves `dart test -j 2`.
- A `flutter.plugin` section alone resolves `dart test -j 2`.
- `sdk: flutter` counts only inside a dependency section.
- Every Flutter SDK package name still counts inside `dependencies:`, and
  `dependency_overrides:` still selects the Flutter command.

## Risks & Considerations

- A pubspec with no dependency section header but an indented `flutter:` line
  (`dependsOnFlutter('  flutter:\n')`) is now false; the existing test is
  updated to wrap the names in a `dependencies:` header.
- Inline flow-style dependency maps (`dependencies: {flutter: any}`) are not
  parsed; the previous regex did not detect those either, so this is not a
  regression.

## Open Questions

None: the issue body names the root cause, the remediation and the acceptance
criteria, and the bug is reproduced and fixed locally.
