import 'dart:io';

import 'package:test/test.dart';
import 'package:xml/xml.dart';
import 'package:zuraffa_mutation_gate/src/xml_mask.dart';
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

    test('reads scoped files only from <files>, never <exclude><file>', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
  </files>
  <exclude>
    <file>lib/skip.dart</file>
    <directory>lib/generated</directory>
    <regex pattern="proof"/>
  </exclude>
  <rules>
    <regex pattern="custom-rule"/>
  </rules>
</mutations>
''');

      expect(scope.explicitFiles, <String>['lib/a.dart']);
      expect(
        scope.exclusions.map((ScopeExclusion e) => e.pattern).toList(),
        <String>[r'^lib/skip\.dart$', r'^lib/generated(?:/.*)?$', 'proof'],
        reason: '<rules><regex> is a custom mutation rule, not a proof',
      );
      expect(scope.isExcluded('lib/skip.dart'), isTrue);
      expect(scope.isExcluded('lib/generated/x.dart'), isTrue);
      expect(scope.isExcluded('lib/a.dart'), isFalse);
    });

    test('<exclude><file> and <directory> entries are globs', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <exclude>
    <file>lib/generated/**</file>
    <directory>lib/vendor/**/third_party</directory>
  </exclude>
</mutations>
''');

      expect(scope.isExcluded('lib/generated/x.g.dart'), isTrue);
      expect(scope.isExcluded('lib/generated/deep/x.g.dart'), isTrue);
      expect(scope.isExcluded('lib/vendor/a/b/third_party'), isTrue);
      expect(
        scope.isExcluded('lib/vendor/a/b/third_party/package.dart'),
        isTrue,
      );
      expect(scope.isExcluded('lib/generated_other/x.dart'), isFalse);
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

    test('emitSubset keeps a file entry carrying <lines> children', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart<lines begin="1" end="10"/></file>
    <file>lib/b.dart</file>
  </files>
</mutations>
''');

      final subset = scope.emitSubset(<String>['lib/a.dart']);

      expect(
        subset,
        contains('<file>lib/a.dart<lines begin="1" end="10"/></file>'),
      );
      expect(subset, isNot(contains('lib/b.dart')));
      expect(() => XmlDocument.parse(subset), returnsNormally);
    });

    test('emitSubset never strips a <file> inside a comment', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <!-- <file>lib/old.dart</file> -->
  </files>
</mutations>
''');

      final subset = scope.emitSubset(<String>['lib/a.dart']);

      expect(subset, contains('<!-- <file>lib/old.dart</file> -->'));
      expect(subset, contains('<file>lib/a.dart</file>'));
    });

    test('a rewrite keeps a trailing comment from the original text', () {
      const raw =
          '<mutations><files>\n'
          '  <file>lib/a.dart</file> <!-- keep a -->\n'
          '  <file>lib/b.dart</file> <!-- keep b -->\n'
          '</files></mutations>';

      final rewritten = MutationScope.rewriteFileEntries(
        raw,
        (String path, String entry) => path == 'lib/a.dart'
            ? entry.replaceFirst('</file>', '<lines begin="1"/></file>')
            : null,
      );

      expect(
        rewritten,
        contains('<file>lib/a.dart<lines begin="1"/></file> <!-- keep a -->'),
      );
      expect(rewritten, contains('  <!-- keep b -->'));
      expect(rewritten, isNot(contains('lib/b.dart')));
      expect(() => XmlDocument.parse(rewritten), returnsNormally);
    });

    test('emitSubset rewrites every <files> block, not only the first', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
  <files><file>lib/b.dart</file></files>
</mutations>
''');

      final subset = scope.emitSubset(<String>['lib/a.dart']);

      expect(subset, contains('<file>lib/a.dart</file>'));
      expect(subset, isNot(contains('lib/b.dart')));
      expect(() => XmlDocument.parse(subset), returnsNormally);
    });

    test('emitSubset is byte-deterministic and keeps the XML well-formed', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart<lines begin="1" end="10"/></file>
    <file>lib/b.dart</file>
    <!-- <file>lib/old.dart</file> -->
  </files>
</mutations>
''');

      final first = scope.emitSubset(<String>['lib/a.dart']);

      expect(scope.emitSubset(<String>['lib/a.dart']), first);
      expect(wellFormedComments(first), first);
      expect(() => XmlDocument.parse(first), returnsNormally);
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

    test('reads <package> routing blocks and routes to the nearest root', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/b.dart</file>
  </files>
  <package root="." test-command="dart test -j 2"/>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');

      expect(scope.packages.map((WorkspacePackage p) => p.root), <String>[
        '.',
        'packages/foo',
      ]);
      expect(
        scope.packageFor('packages/foo/lib/b.dart')?.testCommand,
        'flutter test --concurrency=2',
      );
      expect(scope.packageFor('lib/a.dart')?.root, '.');
      expect(scope.packageFor('elsewhere/x.dart')?.root, '.');
    });

    test('ignores a <package> with no root and trims its attributes', () {
      final scope = MutationScope.parse('''
<mutations>
  <package test-command="orphan"/>
  <package root=" packages/foo " test-command=" dart test -j 2 "/>
</mutations>
''');

      expect(scope.packages.single.root, 'packages/foo');
      expect(scope.packages.single.testCommand, 'dart test -j 2');
    });

    test('a manifest without <package> blocks has no routing', () {
      final scope = MutationScope.parse(
        '<mutations><files><file>lib/a.dart</file></files></mutations>',
      );

      expect(scope.packages, isEmpty);
      expect(scope.packageFor('lib/a.dart'), isNull);
    });

    test('emitSubset carries only the routing of the kept files', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/b.dart</file>
  </files>
  <package root="." test-command="dart test -j 2"/>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');

      final subset = scope.emitSubset(<String>['packages/foo/lib/b.dart']);

      expect(
        subset,
        contains(
          '<package root="packages/foo" '
          'test-command="flutter test --concurrency=2"/>',
        ),
      );
      expect(subset, isNot(contains('<package root="."')));
      expect(subset, isNot(contains('<file>lib/a.dart</file>')));
    });

    test('emitSubset drops a non-self-closing routing block too', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files><file>packages/foo/lib/a.dart</file></files>
  <package root="packages/foo" test-command="dart test -j 2"></package>
</mutations>
''');

      final subset = scope.emitSubset(<String>['packages/foo/lib/a.dart']);

      expect(
        RegExp('root="packages/foo"').allMatches(subset).length,
        1,
        reason: 'the paired declaration is removed, not duplicated',
      );
    });

    test('emitSubset escapes a command that carries XML specials', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
  <package root="." test-command="dart test &amp;&amp; echo &quot;x&quot; &lt; y"/>
</mutations>
''');

      final subset = scope.emitSubset(<String>['lib/a.dart']);

      expect(
        subset,
        contains(
          'test-command="dart test &amp;&amp; echo &quot;x&quot; &lt; y"',
        ),
      );
    });

    test('emitSubset synthesizes routing when there is no raw source', () {
      final scope = MutationScope(
        explicitFiles: const <String>['lib/a.dart'],
        includePatterns: const <String>[],
        exclusions: const <ScopeExclusion>[],
        packages: const <WorkspacePackage>[
          WorkspacePackage(root: '.', testCommand: 'dart test -j 2'),
        ],
      );

      final subset = scope.emitSubset(<String>['lib/a.dart']);

      expect(
        subset,
        contains('<package root="." test-command="dart test -j 2"/>'),
      );
      expect(subset, contains('<file>lib/a.dart</file>'));
    });

    test('emitSubset escapes a file that carries XML specials', () {
      const scope = MutationScope(
        explicitFiles: <String>['lib/a&b.dart'],
        includePatterns: <String>[],
        exclusions: <ScopeExclusion>[],
      );

      expect(
        scope.emitSubset(<String>['lib/a&b.dart']),
        contains('<file>lib/a&amp;b.dart</file>'),
      );
    });

    test('emitSubset keeps a raw file entry that is XML-escaped', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a&amp;b.dart</file>
    <file>lib/drop.dart</file>
  </files>
</mutations>
''');

      final subset = scope.emitSubset(<String>['lib/a&b.dart']);

      expect(subset, contains('<file>lib/a&amp;b.dart</file>'));
      expect(subset, isNot(contains('lib/drop.dart')));
    });

    test('emitSubset synthesizes a complete manifest when there is no raw '
        'source', () {
      const scope = MutationScope(
        explicitFiles: <String>['lib/a.dart'],
        includePatterns: <String>[],
        exclusions: <ScopeExclusion>[],
        packages: <WorkspacePackage>[
          WorkspacePackage(root: '.', testCommand: 'dart test -j 2'),
        ],
      );

      expect(
        scope.emitSubset(<String>['lib/a.dart']),
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<mutations version="1.2">\n'
        '  <files>\n'
        '    <file>lib/a.dart</file>\n'
        '  </files>\n'
        '  <package root="." test-command="dart test -j 2"/>\n'
        '</mutations>\n',
      );
    });

    test('normalizes a windows path to forward slashes', () {
      expect(MutationScope.normalizePath(r'a\b\c.dart'), 'a/b/c.dart');
    });

    test('recognizes every generated suffix', () {
      for (final suffix in <String>['.zorphy.dart', '.g.dart', '.zfa.dart']) {
        expect(
          MutationScope.isGenerated('lib/x$suffix'),
          isTrue,
          reason: suffix,
        );
      }
      expect(MutationScope.isGenerated('lib/x.dart'), isFalse);
    });

    test('a bare ** spans every segment after it', () {
      expect(MutationScope.globToRegExp('a/**').hasMatch('a/b/c/d'), isTrue);
    });

    test('a ** followed by a literal still advances', () {
      expect(MutationScope.globToRegExp('ab**c').hasMatch('abXYZc'), isTrue);
    });

    test('a glob is anchored at both ends', () {
      expect(MutationScope.globToRegExp('a').hasMatch('a'), isTrue);
      expect(MutationScope.globToRegExp('a').hasMatch('ab'), isFalse);
    });

    test('? is exactly one character and never a slash', () {
      expect(MutationScope.globToRegExp('a/?').hasMatch('a/x'), isTrue);
      expect(MutationScope.globToRegExp('a/?').hasMatch('a//'), isFalse);
      expect(MutationScope.globToRegExp('a/?').hasMatch('a/x/y'), isFalse);
    });

    test('* stays inside one path segment', () {
      expect(MutationScope.globToRegExp('a/*').hasMatch('a/b'), isTrue);
      expect(MutationScope.globToRegExp('a/*').hasMatch('a/b/c'), isFalse);
    });

    test('names the manifest it refused', () {
      expect(
        () => MutationScope.parse('<mutations>'),
        throwsA(
          isA<FormatException>().having(
            (FormatException e) => e.message,
            'message',
            contains('mutation-scope.xml'),
          ),
        ),
      );
    });

    test('emitSubset pins a versioned manifest exactly once', () {
      final scope = MutationScope.parse(
        '<mutations version="1.2">\n'
        '<files><file>lib/a.dart</file></files>\n'
        '</mutations>\n',
      );

      final subset = scope.emitSubset(<String>['lib/a.dart']);

      expect(RegExp(r'version=').allMatches(subset).length, 1);
    });

    test('a nested package opener does not end the routing block early', () {
      final scope = MutationScope.parse(
        '<mutations version="1.2">\n'
        '<files><file>lib/a.dart</file></files>\n'
        '<package root="p">inner<package root="q"/> package> tail</package>\n'
        '</mutations>\n',
      );

      final subset = scope.emitSubset(<String>['lib/a.dart']);

      expect(subset.contains('package'), isFalse);
    });

    test('emitSubset appends the routing table before the closing tag', () {
      final scope = MutationScope.parse(
        '<mutations version="1.2">\n'
        '<files><file>pkg/lib/a.dart</file></files>\n'
        '<package root="pkg" test-command="dart test"/>\n'
        '</mutations>\n',
      );

      final subset = scope.emitSubset(<String>['pkg/lib/a.dart']);

      expect(subset.trimRight(), endsWith('</mutations>'));
      expect(
        subset,
        contains('<package root="pkg" test-command="dart test"/>'),
      );
    });

    test('emitSubset orders the routing table by root', () {
      final scope = MutationScope.parse(
        '<mutations version="1.2">\n'
        '<files><file>z/lib/a.dart</file><file>a/lib/b.dart</file></files>\n'
        '<package root="z" test-command="z test"/>\n'
        '<package root="a" test-command="a test"/>\n'
        '</mutations>\n',
      );

      final subset = scope.emitSubset(<String>['z/lib/a.dart', 'a/lib/b.dart']);

      final a = subset.indexOf('<package root="a"');
      final z = subset.indexOf('<package root="z"');
      expect(a, isNonNegative);
      expect(z, greaterThan(a));
    });

    test(
      'a comment body ending in - gets a space so the close stays legal',
      () {
        final scope = MutationScope.parse(
          '<mutations version="1.2">\n'
          '<!-- x--->\n'
          '<files><file>lib/a.dart</file></files>\n'
          '</mutations>\n',
        );
        final plan = ShardPlan.partition(
          files: <String>['lib/a.dart'],
          count: 1,
        );

        expect(
          plan.emitConfig(scope: scope, shardIndex: 0),
          contains('<!-- x- -->'),
        );
      },
    );

    test('recognizes .freezed.dart as generated', () {
      expect(MutationScope.isGenerated('lib/a.freezed.dart'), isTrue);
      expect(MutationScope.isGenerated('lib/deep/a.freezed.dart'), isTrue);
      expect(MutationScope.isGenerated('lib/a.dart'), isFalse);
    });

    test('resolveOnDisk honors includeGenerated', () {
      final root = Directory.systemTemp.createTempSync('mutation_scope_');
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });
      final previous = Directory.current;
      addTearDown(() => Directory.current = previous);
      Directory.current = root.path;
      Directory('lib/generated').createSync(recursive: true);
      File('lib/generated/a.g.dart').writeAsStringSync('// generated');
      File('lib/hand.dart').writeAsStringSync('// hand');

      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/generated/a.g.dart</file>
    <file>lib/hand.dart</file>
  </files>
</mutations>
''');

      expect(scope.resolveOnDisk(), <String>['lib/hand.dart']);

      expect(scope.withGenerated(include: true).resolveOnDisk(), <String>[
        'lib/generated/a.g.dart',
        'lib/hand.dart',
      ]);
    });

    test('resolveOnDisk collapses duplicate spellings of one file', () {
      final root = Directory.systemTemp.createTempSync('mutation_scope_');
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });
      final previous = Directory.current;
      addTearDown(() => Directory.current = previous);
      Directory.current = root.path;
      Directory('lib').createSync(recursive: true);
      File('lib/hand.dart').writeAsStringSync('// hand');

      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/hand.dart</file>
    <file>./lib/hand.dart</file>
  </files>
</mutations>
''');

      expect(scope.resolveOnDisk(), <String>['lib/hand.dart']);
    });

    test('parse reads <directories><directory> entries as include globs', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <directories>
    <directory>lib/src</directory>
    <directory>lib/generated/</directory>
  </directories>
</mutations>
''');

      expect(scope.includePatterns, <String>['lib/src/**', 'lib/generated/**']);
      expect(
        scope.resolve(<String>[
          'lib/src/foo.dart',
          'lib/src/deep/bar.dart',
          'lib/generated/x.dart',
          'test/a.dart',
        ]),
        <String>[
          'lib/generated/x.dart',
          'lib/src/deep/bar.dart',
          'lib/src/foo.dart',
        ],
      );
    });

    test('emitSubset materializes an <include> manifest as a concrete <files> block', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <include>lib/**/*.dart</include>
</mutations>
''');

      final subset = scope.emitSubset(<String>[
        'lib/src/b.dart',
        'lib/src/a.dart',
      ]);

      expect(subset, contains('<files>'));
      expect(subset, contains('<file>lib/src/a.dart</file>'));
      expect(subset, contains('<file>lib/src/b.dart</file>'));
      expect(subset, isNot(contains('<include')));
      final a = subset.indexOf('<file>lib/src/a.dart</file>');
      final b = subset.indexOf('<file>lib/src/b.dart</file>');
      expect(a, lessThan(b), reason: 'the kept files are sorted');
      expect(() => XmlDocument.parse(subset), returnsNormally);
    });

    test('emitSubset materializes a <directories> manifest as a concrete <files> block', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <directories>
    <directory>lib/src</directory>
  </directories>
</mutations>
''');

      final subset = scope.emitSubset(<String>['lib/src/a.dart']);

      expect(subset, contains('<files>'));
      expect(subset, contains('<file>lib/src/a.dart</file>'));
      expect(subset, isNot(contains('<directories')));
      expect(() => XmlDocument.parse(subset), returnsNormally);
    });
  });

  group('ScopeExclusion', () {
    test('toString carries the pattern and every attribute', () {
      // The proof reads back in the inert-exclusions listing: a lost reason or
      // owner leaves an equivalent-mutant argument nobody can re-derive.
      expect(
        const ScopeExclusion(
          pattern: 'a.*',
          dotAll: true,
          reason: 'unobservable',
          owner: 'gate',
        ).toString(),
        'a.* (dotAll) — reason: unobservable — owner: gate',
      );
      expect(const ScopeExclusion(pattern: 'b').toString(), 'b');
    });
  });

  group('XML masking (issue #115)', () {
    // A comment or CDATA that MENTIONS a tag the rewrites target must survive
    // byte-identical: the rewrites splice the original at non-markup offsets,
    // never inside a comment or CDATA section.

    test(
      'emitSubset leaves a comment mentioning <package>/<mutations> intact',
      () {
        final scope = MutationScope.parse('''
<mutations>
  <files>
    <file>pkg/lib/a.dart</file>
  </files>
  <!-- ghost <package root="ghost"/> <mutations> </mutations> -->
  <package root="pkg" test-command="dart test"/>
</mutations>
''');
        const comment =
            '<!-- ghost <package root="ghost"/> <mutations> </mutations> -->';

        final subset = scope.emitSubset(<String>['pkg/lib/a.dart']);

        expect(
          subset,
          contains(comment),
          reason: 'the commented <package>/<mutations> must be byte-identical',
        );
        expect(
          subset,
          contains('<package root="pkg" test-command="dart test"/>'),
        );
        expect(RegExp(r'version=').allMatches(subset).length, 1);
      },
    );

    test(
      'emitSubset leaves a CDATA mentioning <mutations>/</mutations> intact',
      () {
        final scope = MutationScope.parse('''
<mutations>
  <files>
    <file>pkg/lib/a.dart</file>
    <![CDATA[ <mutations> </mutations> <package root="x"/> ]]>
  </files>
  <package root="pkg" test-command="dart test"/>
</mutations>
''');
        const cdata =
            '<![CDATA[ <mutations> </mutations> <package root="x"/> ]]>';

        final subset = scope.emitSubset(<String>['pkg/lib/a.dart']);

        expect(
          subset,
          contains(cdata),
          reason: 'the CDATA must be byte-identical',
        );
        expect(
          subset,
          contains('<package root="pkg" test-command="dart test"/>'),
        );
        expect(() => XmlDocument.parse(subset), returnsNormally);
      },
    );

    test('wellFormedComments rewrites a comment holding a CDATA-looking opener '
        'and keeps the following real CDATA', () {
      const input = '<!-- note <![CDATA[ a--b --><real/><![CDATA[ y ]]></root>';
      final output = wellFormedComments(input);
      // The comment body's `--` run is rewritten (`a--b` -> `a- -b`); the
      // real CDATA and <real/> survive untouched (the old regex let the
      // fake opener swallow them and left `a--b` un-rewritten).
      expect(output, contains('<!-- note <![CDATA[ a- -b -->'));
      expect(output, contains('<real/><![CDATA[ y ]]></root>'));
      expect(output, isNot(contains('a--b')));
    });
  });

  group('maskedNonMarkup', () {
    test('an unclosed comment is masked to the end of the document', () {
      // A truncated comment never closes, so a closing-delimiter regex lets
      // every tag after the opener through: the masked copy must still hide
      // them, or a match maps into the comment body.
      const input = '<!-- unclosed <file>x</file>';

      final masked = maskedNonMarkup(input);

      expect(masked.length, input.length);
      expect(masked, isNot(contains('<file>')));
      expect(masked.endsWith('                   '), isTrue);
    });

    test('a CDATA holding a comment delimiter does not mask past it', () {
      // `<!--` inside a CDATA is data: the CDATA section is blanked whole and
      // the real markup after it survives.
      const input = '<![CDATA[<!--]]><a>';

      final masked = maskedNonMarkup(input);

      expect(masked.length, input.length);
      expect(masked, '                <a>');
    });

    test('newlines inside a masked section are preserved', () {
      const input = '<!-- one\ntwo --><real/>';

      final masked = maskedNonMarkup(input);

      expect(masked, '        \n       <real/>');
    });
  });
}
