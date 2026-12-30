import 'dart:io';

import 'package:test/test.dart';
import 'package:xml/xml.dart';

void main() {
  test(
    'mutation-scope.xml is well-formed XML 1.0 — no `--` in comments (E3)',
    () {
      final text = File('mutation-scope.xml').readAsStringSync();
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
