import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/src/gate_command.dart' as gate;

/// The version the CLI must print: the `version:` declared in pubspec.yaml.
/// Resolved from the package URI, never the process cwd (`dart test` suites
/// share one process-wide cwd).
Future<String> _declaredVersion() async {
  final resolved = await Isolate.resolvePackageUri(
    Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
  );
  final root = Directory(resolved!.toFilePath()).parent.parent.path;
  final pubspec = File('$root/pubspec.yaml').readAsStringSync();
  return RegExp(
    r'^version:\s*(\S+)',
    multiLine: true,
  ).firstMatch(pubspec)!.group(1)!;
}

void main() {
  group('zmutation_gate --version', () {
    test('prints the pubspec version and exits 0', () async {
      final lines = <String>[];
      final code = await gate.GateCommand(log: lines.add).run(['--version']);
      expect(code, 0);
      expect(lines, [await _declaredVersion()]);
    });

    test(
      'answers before root validation, the same slot --help takes',
      () async {
        final lines = <String>[];
        final code = await gate.GateCommand(log: lines.add)
            .run(['--version', '--root', '/definitely/not/a/real/path']);
        expect(code, 0);
        expect(lines, [await _declaredVersion()]);
      },
    );

    test('gateVersion stays in lockstep with pubspec.yaml', () async {
      expect(gate.gateVersion, await _declaredVersion());
    });
  });
}
