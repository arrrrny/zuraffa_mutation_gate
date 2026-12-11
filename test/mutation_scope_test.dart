import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

void main() {
  group('MutationScope', () {
    test('reads the explicit file list, globs and every exclusion proof', () {
      final scope = MutationScope.parse('''
<?xml version="1.0" encoding="UTF-8"?>
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/src/b.dart</file>
  </files>
  <exclude>
    <regex pattern="return identical\\(a, b\\);"/>
    <regex pattern="rawMap = rawMap;" dotAll="true"/>
  </exclude>
</mutations>
''');

      expect(scope.explicitFiles, <String>['lib/a.dart', 'lib/src/b.dart']);
      expect(scope.exclusions, hasLength(2));
      expect(scope.exclusions.last.dotAll, isTrue);
    });

    test('an explicit list wins over includes, and drops an excluded file', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <include>lib/**/*.dart</include>
  <files><file>lib/a.dart</file><file>lib/b.dart</file></files>
  <exclude><regex pattern="^lib/b.dart\$"/></exclude>
</mutations>
''');

      expect(
        scope.resolve(<String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart']),
        <String>['lib/a.dart'],
      );
    });

    test('globs span directories only for **/', () {
      final scope = MutationScope.parse(
        '<mutations><include>lib/**/*.dart</include></mutations>',
      );

      expect(
        scope.resolve(<String>[
          'lib/a.dart',
          'lib/src/deep/b.dart',
          'test/c.dart',
        ]),
        <String>['lib/a.dart', 'lib/src/deep/b.dart'],
      );
    });

    test('names the manifest entries that no longer exist', () {
      final scope = MutationScope.parse(
        '<mutations><files><file>lib/a.dart</file><file>lib/gone.dart</file></files></mutations>',
      );

      expect(scope.ghostEntries(<String>['lib/a.dart']), <String>[
        'lib/gone.dart',
      ]);
    });

    test('flags an exclusion whose proof no longer matches any source', () {
      final scope = MutationScope.parse('''
<mutations><exclude>
  <regex pattern="builtin.op.leq"/>
  <regex pattern="the code this proved"/>
</exclude></mutations>
''');

      final inert = scope.inertExclusions(<String, String>{
        'lib/a.dart': 'final x = builtin.op.leq;',
      });
      expect(inert.map((ScopeExclusion e) => e.pattern), <String>[
        'the code this proved',
      ]);
    });

    test('refuses a manifest that is not XML', () {
      expect(
        () => MutationScope.parse('not xml at all'),
        throwsA(isA<FormatException>()),
      );
    });

    test('emitSubset keeps comments well-formed XML', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <!-- pass --strict to fail on survivors -->
  <files><file>lib/a.dart</file><file>lib/b.dart</file></files>
</mutations>
''');

      final subset = scope.emitSubset(<String>['lib/a.dart']);

      expect(subset, contains('<file>lib/a.dart</file>'));
      expect(subset, isNot(contains('<file>lib/b.dart</file>')));
      final comments = RegExp(r'<!--([\s\S]*?)-->').allMatches(subset);
      expect(comments, isNotEmpty, reason: 'the scope comment is carried');
      for (final comment in comments) {
        expect(
          comment.group(1)!,
          isNot(contains('--')),
          reason: 'a -- inside a comment body is not well-formed XML',
        );
      }
    });

    test('emitSubset leaves CDATA byte-identical', () {
      const command = "<![CDATA[grep -- '<!--' x]]>";
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <commands><command group="t">$command</command></commands>
  <!-- a later comment with --strict -->
  <files><file>lib/a.dart</file></files>
</mutations>
''');

      final subset = scope.emitSubset(<String>['lib/a.dart']);

      expect(subset, contains(command));
      expect(subset, contains('<!-- a later comment with - -strict -->'));
      expect(subset, isNot(contains('<!- -')), reason: 'no comment was split');
    });
  });
}
