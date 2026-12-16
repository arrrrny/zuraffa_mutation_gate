import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

void main() {
  group('WorkspacePackage', () {
    test('the root package contains every path', () {
      const root = WorkspacePackage(root: '.', testCommand: 'dart test -j 2');

      expect(root.contains('lib/a.dart'), isTrue);
      expect(root.contains('packages/foo/lib/a.dart'), isTrue);
    });

    test('a federated package contains its own tree only', () {
      const package = WorkspacePackage(
        root: 'packages/foo',
        testCommand: 'flutter test --concurrency=2',
      );

      expect(package.contains('packages/foo'), isTrue);
      expect(package.contains('packages/foo/lib/a.dart'), isTrue);
      expect(package.contains('packages/foo_extra/lib/a.dart'), isFalse);
      expect(package.contains('lib/a.dart'), isFalse);
    });

    test('contains normalizes separators, a leading ./ and a trailing /', () {
      const package = WorkspacePackage(root: 'packages/foo', testCommand: 't');

      expect(package.contains(r'packages\foo\lib\a.dart'), isTrue);
      expect(package.contains('./packages/foo/lib/a.dart'), isTrue);
      expect(package.contains('packages/foo/'), isTrue);
    });

    test('a Flutter dependency selects the capped flutter command', () {
      expect(
        WorkspacePackage.commandFor(
          'dependencies:\n  flutter:\n    sdk: flutter\n',
        ),
        'flutter test --concurrency=2',
      );
      expect(
        WorkspacePackage.commandFor(
          'dev_dependencies:\n  flutter_test:\n    sdk: flutter\n',
        ),
        'flutter test --concurrency=2',
      );
      expect(
        WorkspacePackage.commandFor(
          'dependency_overrides:\n  flutter:\n    sdk: flutter\n',
        ),
        'flutter test --concurrency=2',
      );
    });

    test('a plain Dart package selects the capped dart command', () {
      expect(
        WorkspacePackage.commandFor('dependencies:\n  args: ^2.7.0\n'),
        'dart test -j 2',
      );
    });

    test('environment.flutter alone is metadata, not a dependency', () {
      expect(
        WorkspacePackage.commandFor(
          'name: pure_dart\n'
          'environment:\n'
          '  sdk: ^3.14.0\n'
          '  flutter: ">=3.47.0"\n',
        ),
        'dart test -j 2',
      );
    });

    test('a flutter.plugin section alone is registration metadata', () {
      expect(
        WorkspacePackage.commandFor(
          'name: pure_dart\n'
          'environment:\n'
          '  sdk: ^3.14.0\n'
          '  flutter: ">=3.47.0"\n'
          'flutter:\n'
          '  plugin:\n'
          '    platforms:\n'
          '      android:\n'
          '        package: com.example.demo\n',
        ),
        'dart test -j 2',
      );
    });

    test('sdk: flutter counts only inside a dependency section', () {
      expect(
        WorkspacePackage.dependsOnFlutter('environment:\n  sdk: flutter\n'),
        isFalse,
      );
      expect(
        WorkspacePackage.dependsOnFlutter(
          'dependencies:\n  demo:\n    sdk: flutter\n',
        ),
        isTrue,
      );
    });

    test('dependsOnFlutter names every Flutter SDK dependency', () {
      for (final name in <String>[
        'flutter',
        'flutter_test',
        'flutter_driver',
        'flutter_localizations',
        'flutter_web_plugins',
      ]) {
        expect(
          WorkspacePackage.dependsOnFlutter('dependencies:\n  $name:\n'),
          isTrue,
          reason: name,
        );
      }
      expect(
        WorkspacePackage.dependsOnFlutter('dependencies:\n  args:\n'),
        isFalse,
      );
    });

    test('normalize strips ./ and trailing slashes and folds backslashes', () {
      expect(WorkspacePackage.normalize(r'./a\b/'), 'a/b');
      expect(WorkspacePackage.normalize('a/b'), 'a/b');
    });
  });

  group('Workspace.workspaceEntries', () {
    test('reads the block list, ignoring comments and blank lines', () {
      final entries = Workspace.workspaceEntries('''
name: root
workspace:
  - packages/foo
  # a comment
  - "packages/bar"

  - packages/baz
dependencies:
  args: ^2.7.0
''');

      expect(entries, <String>['packages/foo', 'packages/bar', 'packages/baz']);
    });

    test('an item at the key indent is still a block entry', () {
      expect(
        Workspace.workspaceEntries('workspace:\n- packages/foo\n'),
        <String>['packages/foo'],
      );
    });

    test('a dedented item ends the block', () {
      expect(
        Workspace.workspaceEntries('''
something:
  workspace:
    - packages/foo
- packages/outside
'''),
        <String>['packages/foo'],
      );
    });

    test('an indented key measures its own indent, not its length', () {
      expect(
        Workspace.workspaceEntries('''
something:
  workspace:
    - packages/foo
'''),
        <String>['packages/foo'],
      );
    });

    test('a deeper non-item line ends the block', () {
      expect(
        Workspace.workspaceEntries('''
workspace:
  - packages/foo
    not: an item
  - packages/bar
'''),
        <String>['packages/foo'],
      );
    });

    test('a nested workspace: line does not reopen the block', () {
      expect(
        Workspace.workspaceEntries('''
workspace:
  - packages/foo
  workspace:
    - packages/bar
'''),
        <String>['packages/foo'],
      );
    });

    test('an inline workspace list is not a block entry', () {
      expect(
        Workspace.workspaceEntries('workspace: [packages/foo]\n'),
        isEmpty,
      );
    });

    test('an empty quoted entry is skipped', () {
      expect(
        Workspace.workspaceEntries("workspace:\n  - ''\n  - packages/foo\n"),
        <String>['packages/foo'],
      );
    });

    test('strips a trailing comment from an entry', () {
      expect(
        Workspace.workspaceEntries('workspace:\n  - packages/foo # foo\n'),
        <String>['packages/foo'],
      );
    });
  });

  group('Workspace.discover', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('zmg_ws_');
    });

    tearDown(() {
      root.deleteSync(recursive: true);
    });

    void write(String path, String content) {
      File('${root.path}/$path')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);
    }

    test('unions workspace entries and packages/* pubspecs, sorted', () {
      write('pubspec.yaml', 'workspace:\n  - modules/declared\n');
      write('modules/declared/pubspec.yaml', 'dependencies:\n  args: ^2.7.0\n');
      write(
        'packages/discovered/pubspec.yaml',
        'dependencies:\n  flutter:\n    sdk: flutter\n',
      );
      write('packages/not_a_package/README.md', 'no pubspec');
      File('${root.path}/packages/a_file').writeAsStringSync('not a dir');

      final workspace = Workspace.discover(root: root.path);

      expect(workspace.packages.map((WorkspacePackage p) => p.root), <String>[
        '.',
        'modules/declared',
        'packages/discovered',
      ]);
      expect(workspace.packages.first.testCommand, 'dart test -j 2');
      expect(workspace.packages[1].testCommand, 'dart test -j 2');
      expect(workspace.packages[2].testCommand, 'flutter test --concurrency=2');
    });

    test('sorts by root even when discovery inserts them out of order', () {
      write('pubspec.yaml', 'workspace:\n  - packages/zeta\n');
      write('packages/zeta/pubspec.yaml', 'name: zeta\n');
      write('packages/alpha/pubspec.yaml', 'name: alpha\n');

      expect(
        Workspace.discover(root: root.path).packages
            .map((WorkspacePackage p) => p.root),
        <String>['.', 'packages/alpha', 'packages/zeta'],
      );
    });

    test('a tree with no root pubspec discovers only packages/*', () {
      write('packages/only/pubspec.yaml', 'name: only\n');

      final workspace = Workspace.discover(root: root.path);

      expect(workspace.packages.map((WorkspacePackage p) => p.root), <String>[
        'packages/only',
      ]);
    });

    test('a tree with nothing to discover is empty', () {
      expect(Workspace.discover(root: root.path).packages, isEmpty);
    });

    test('a package listed twice is one package', () {
      write('pubspec.yaml', 'workspace:\n  - packages/foo\n');
      write('packages/foo/pubspec.yaml', 'name: foo\n');

      expect(
        Workspace.discover(root: root.path).packages
            .map((WorkspacePackage p) => p.root),
        <String>['.', 'packages/foo'],
      );
    });

    test('skips a declared entry whose pubspec is missing', () {
      write('pubspec.yaml', 'workspace:\n  - modules/gone\n  - modules/here\n');
      write('modules/here/pubspec.yaml', 'name: here\n');

      expect(
        Workspace.discover(root: root.path).packages
            .map((WorkspacePackage p) => p.root),
        <String>['.', 'modules/here'],
      );
    });
  });

  group('Workspace routing', () {
    const root = WorkspacePackage(root: '.', testCommand: 'dart test -j 2');
    const foo = WorkspacePackage(
      root: 'packages/foo',
      testCommand: 'flutter test --concurrency=2',
    );
    const workspace = Workspace(<WorkspacePackage>[root, foo]);

    test('ownerOf returns the nearest enclosing package', () {
      expect(
        workspace.ownerOf('packages/foo/lib/a.dart')?.root,
        'packages/foo',
      );
      expect(workspace.ownerOf('lib/a.dart')?.root, '.');
      expect(
        const Workspace(<WorkspacePackage>[]).ownerOf('lib/a.dart'),
        isNull,
      );
    });

    test('group routes every file to its owner', () {
      final groups = workspace.group(<String>[
        'lib/a.dart',
        'packages/foo/lib/b.dart',
        'packages/foo/lib/c.dart',
      ]);

      expect(groups[foo], <String>[
        'packages/foo/lib/b.dart',
        'packages/foo/lib/c.dart',
      ]);
      expect(groups[root], <String>['lib/a.dart']);
    });

    test('group falls back to the root package for an unowned file', () {
      const sub = WorkspacePackage(root: 'packages/foo', testCommand: 't');
      final groups = const Workspace(<WorkspacePackage>[root, sub])
          .group(<String>['elsewhere/lib/a.dart']);

      expect(groups.keys.single.root, '.');
    });

    test('group drops a file when no package owns it and there is no root', () {
      const sub = WorkspacePackage(root: 'packages/foo', testCommand: 't');
      final groups = const Workspace(<WorkspacePackage>[sub])
          .group(<String>['elsewhere/lib/a.dart']);

      expect(groups, isEmpty);
    });
  });
}
