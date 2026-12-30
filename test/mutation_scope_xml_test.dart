import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:xml/xml.dart';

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

void main() {
  setUpAll(() async => root = await _packageRoot());

  test(
    'mutation-scope.xml is well-formed XML 1.0 — no `--` in comments (E3)',
    () {
      final text = File('$root/mutation-scope.xml').readAsStringSync();
      // The Dart xml parser is lenient about `--` inside comment bodies, but
      // strict XML 1.0 consumers (python xml.etree, IDEs, standard tooling)
      // reject the file outright: "not well-formed (invalid token)". The
      // audit found 7 such lines. Enforce the rule the standard actually has.
      final commentPattern = RegExp(r'<!--(.*?)-->', dotAll: true);
      final violations = <String>[];
      for (final match in commentPattern.allMatches(text)) {
        if (match.group(1)!.contains('--')) {
          final line = text.substring(0, match.start).split('\n').length;
          violations.add('comment body at line $line');
        }
      }
      expect(
        violations,
        isEmpty,
        reason:
            'XML 1.0 forbids -- inside comment bodies: '
            '${violations.join(', ')}',
      );

      // The lenient parse still proves the file loads and has a root.
      final document = XmlDocument.parse(text);
      expect(document.rootElement.name.local, isNotEmpty);
    },
  );
}
