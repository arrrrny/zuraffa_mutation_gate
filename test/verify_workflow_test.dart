import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

/// The package root, resolved from the package URI rather than the process
/// working directory.
///
/// `dart test` runs suites concurrently and `Directory.current` is process-wide:
/// `gate_command_test.dart` points it at a throwaway project, which is lethal
/// for a sibling that reads its fixture by relative path. Resolving the root
/// here makes these tests immune to it.
late String root;

Future<String> _packageRoot() async {
  final resolved = await Isolate.resolvePackageUri(
    Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
  );
  // .../lib/zuraffa_mutation_gate.dart -> .../lib -> the package root.
  return Directory(resolved!.toFilePath()).parent.parent.path;
}

Map<Object?, Object?> _document(String file) =>
    loadYaml(File(file).readAsStringSync()) as Map<Object?, Object?>;

Iterable<Map<Object?, Object?>> _steps(String file) sync* {
  final jobs = _document(file)['jobs'] as Map<Object?, Object?>;
  for (final job in jobs.values.cast<Map<Object?, Object?>>()) {
    final steps = (job['steps'] ?? const <Object?>[]) as List<Object?>;
    for (final step in steps.cast<Map<Object?, Object?>>()) {
      yield step;
    }
  }
}

void main() {
  setUpAll(() async => root = await _packageRoot());

  test('the emit step grades only exit 3 as an empty shard (E2)', () {
    final emit = _steps('$root/.github/workflows/verify.yml').firstWhere(
      (step) => (step['run'] as String? ?? '').contains('--emit-shard-config'),
    );
    final run = emit['run'] as String;
    expect(
      run,
      contains('status=0'),
      reason: 'the exit status is captured instead of if-tested',
    );
    expect(
      run,
      contains('elif [ "\$status" -eq 3 ]'),
      reason: 'only exit 3 means the shard owns no file',
    );
    expect(
      run,
      contains('exit "\$status"'),
      reason: 'any other non-zero exit fails the shard instead of skipping it',
    );
  });

  test('every grading invocation passes --require-cover (E1)', () {
    for (final file in [
        '$root/.github/workflows/verify.yml',
        '$root/.github/workflows/reusable-mutation.yml',
      ]) {
      final grading = _steps(file)
          .where(
            (step) =>
                (step['run'] as String? ?? '').contains('--require-report'),
          )
          .toList();
      expect(grading, isNotEmpty, reason: '$file must grade a report');
      for (final step in grading) {
        expect(
          (step['run'] as String).contains('--require-cover'),
          isTrue,
          reason: '$file: a dropped scoped file must not grade green',
        );
      }
    }
  });

  test('branch refs cross into steps as env values, never inline (A1)', () {
    for (final step in _steps('$root/.github/workflows/verify.yml')) {
      final run = step['run'] as String?;
      if (run == null) continue;
      expect(
        run.contains(r'${{ github.base_ref }}') ||
            run.contains(r'${{ github.event.repository.default_branch }}'),
        isFalse,
        reason:
            'verify.yml step "${step['name']}": bind branch refs through env:',
      );
    }
  });
}
