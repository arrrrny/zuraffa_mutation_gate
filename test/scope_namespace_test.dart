import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/src/mutation_grade.dart';
import 'package:zuraffa_mutation_gate/src/scope_namespace.dart';

void main() {
  late Directory container;

  setUp(() {
    container = Directory.systemTemp.createTempSync('scope_namespace_');
  });

  tearDown(() {
    container.deleteSync(recursive: true);
  });

  /// Creates `<container>/<path>` and returns its absolute, resolved path.
  String dir(String path) {
    final directory = Directory('${container.path}/$path')
      ..createSync(recursive: true);
    return directory.resolveSymbolicLinksSync();
  }

  /// `<container>/<path>` as the filesystem spells it (macOS `/var` is a link).
  String abs(String path) =>
      Directory('${container.path}/$path').resolveSymbolicLinksSync();

  String repoRoot() => abs('.');

  test('a package-only manifest keeps its spelling', () {
    final root = dir('pkg');

    final namespace = ScopeNamespace.of(root, <String>['lib/a.dart']);

    expect(namespace.translated, isFalse);
    expect(namespace.sweepRoot, root);
    expect(namespace.toSweep('lib/a.dart'), 'lib/a.dart');
    expect(namespace.toManifest('lib/a.dart'), 'lib/a.dart');
  });

  test('a sibling entry re-roots at the repository root', () {
    final root = dir('pkg');
    dir('sibling/lib');
    Process.runSync('git', <String>[
      'init',
      '-q',
    ], workingDirectory: container.path);

    final namespace = ScopeNamespace.of(root, <String>[
      'lib/a.dart',
      '../sibling/lib/b.dart',
    ]);

    expect(namespace.translated, isTrue);
    expect(namespace.sweepRoot, repoRoot());
    expect(namespace.toSweep('lib/a.dart'), 'pkg/lib/a.dart');
    expect(namespace.toSweep('../sibling/lib/b.dart'), 'sibling/lib/b.dart');
    expect(namespace.toManifest('pkg/lib/a.dart'), 'lib/a.dart');
    expect(namespace.toManifest('sibling/lib/b.dart'), '../sibling/lib/b.dart');
  });

  test('without git the closest common ancestor is the base', () {
    final root = dir('a/pkg');
    dir('a/sibling');

    final namespace = ScopeNamespace.of(root, <String>[
      '../sibling/lib/b.dart',
    ]);

    expect(namespace.sweepRoot, abs('a'));
    expect(namespace.toSweep('../sibling/lib/b.dart'), 'sibling/lib/b.dart');
  });

  test('with git the work-tree root wins over the common ancestor', () {
    final root = dir('a/pkg');
    dir('a/sibling');
    Process.runSync('git', <String>[
      'init',
      '-q',
    ], workingDirectory: container.path);

    final namespace = ScopeNamespace.of(root, <String>[
      '../sibling/lib/b.dart',
    ]);

    // The two packages share `a/`, but an emitted config is read from the
    // repository root, so that is the namespace it is spelled in.
    expect(namespace.sweepRoot, repoRoot());
    expect(namespace.toSweep('../sibling/lib/b.dart'), 'a/sibling/lib/b.dart');
    expect(
      namespace.toManifest('a/sibling/lib/b.dart'),
      '../sibling/lib/b.dart',
    );
  });

  test('an escape two levels up still yields a parent-free path', () {
    final root = dir('a/b/pkg');
    dir('a/sibling');

    final namespace = ScopeNamespace.of(root, <String>[
      '../../sibling/lib/b.dart',
    ]);

    expect(namespace.sweepRoot, abs('a'));
    expect(namespace.toSweep('../../sibling/lib/b.dart'), 'sibling/lib/b.dart');
  });

  test('a symlinked root still names the work-tree root', () {
    // git answers with the physical path while the caller may stand in a
    // symlinked spelling of it: on macOS `/var` is `/private/var`, and a
    // plain temp checkout hits exactly that. A link makes it reproducible
    // anywhere, and the root is expected in the caller's own spelling.
    final real = dir('real');
    Directory('$real/pkg').createSync(recursive: true);
    Directory('$real/sibling').createSync(recursive: true);
    final link = Link('${container.path}/link')..createSync(real);
    Process.runSync('git', <String>['init', '-q'], workingDirectory: real);

    final namespace = ScopeNamespace.of('${link.path}/pkg', <String>[
      '../sibling/lib/b.dart',
    ]);

    expect(namespace.sweepRoot, link.path);
    expect(namespace.toSweep('../sibling/lib/b.dart'), 'sibling/lib/b.dart');
  }, skip: Platform.isWindows ? 'symlinks need a privilege on Windows' : null);

  test('a symlink whose target is deeper than the link names no root', () {
    // `--show-prefix` is the root's path to the caller, so folding it back is
    // only valid while the caller's spelling ends with it. A link whose target
    // sits two levels below the root breaks that: the fold names an unrelated
    // ancestor, and any ancestor -- `/` included -- contains every entry, so
    // nothing else rejects it. The common ancestor is the honest answer.
    final real = dir('real');
    Directory('$real/a/b').createSync(recursive: true);
    Directory('$real/sibling').createSync(recursive: true);
    final link = Link('${container.path}/eq-link')..createSync('$real/a/b');
    Process.runSync('git', <String>['init', '-q'], workingDirectory: real);

    final namespace = ScopeNamespace.of(link.path, <String>[
      '../sibling/lib/b.dart',
    ]);

    expect(namespace.sweepRoot, container.path);
  }, skip: Platform.isWindows ? 'symlinks need a privilege on Windows' : null);

  test('a root that does not exist keeps its spelling', () {
    // git cannot run here at all, so the namespace is the common ancestor of
    // the spellings as given.
    final namespace = ScopeNamespace.of(
      '${container.path}/missing/pkg',
      <String>['../sibling/lib/b.dart'],
    );

    expect(namespace.sweepRoot, '${container.path}/missing');
  });

  test(
    'an emitted manifest carries no parent segment and moves the command',
    () {
      final root = dir('pkg');
      dir('sibling/lib');
      Process.runSync('git', <String>[
        'init',
        '-q',
      ], workingDirectory: container.path);
      final namespace = ScopeNamespace.of(root, <String>[
        'lib/a.dart',
        '../sibling/lib/b.dart',
      ]);
      const xml =
          '<mutations version="1.2">\n'
          '  <files>\n'
          '    <file>lib/a.dart</file>\n'
          '    <file>../sibling/lib/b.dart<lines begin="3" end="4"/></file>\n'
          '  </files>\n'
          '  <commands>\n'
          '    <command group="test" expected-return="0" '
          'working-directory=".">dart test</command>\n'
          '  </commands>\n'
          '</mutations>\n';

      final translated = namespace.translateManifest(xml);

      expect(translated, contains('<file>pkg/lib/a.dart</file>'));
      expect(
        translated,
        contains('<file>sibling/lib/b.dart<lines begin="3" end="4"/></file>'),
      );
      expect(translated, isNot(contains('<file>..')));
      expect(translated, contains('working-directory="pkg"'));
    },
  );

  test('an emitted manifest re-roots its include and exclude globs', () {
    final root = dir('pkg');
    dir('sibling/lib');
    Process.runSync('git', <String>[
      'init',
      '-q',
    ], workingDirectory: container.path);
    final namespace = ScopeNamespace.of(root, <String>[
      'lib/a.dart',
      '../sibling/lib/b.dart',
    ]);
    const xml =
        '<mutations version="1.2">\n'
        '  <files>\n'
        '    <file>lib/a.dart</file>\n'
        '    <include>lib/**/*.dart</include>\n'
        '    <include>../sibling/lib/**/*.dart</include>\n'
        '  </files>\n'
        '  <exclude>\n'
        '    <file>lib/generated/**</file>\n'
        '    <directory>../sibling/build</directory>\n'
        '    <regex pattern="^lib/gen/.*\\.dart\$"/>\n'
        '  </exclude>\n'
        '</mutations>\n';

    final translated = namespace.translateManifest(xml);

    expect(translated, contains('<include>pkg/lib/**/*.dart</include>'));
    expect(translated, contains('<include>sibling/lib/**/*.dart</include>'));
    expect(translated, contains('<file>pkg/lib/generated/**</file>'));
    expect(translated, contains('<directory>sibling/build</directory>'));
    // An anchored user regex cannot be re-rooted generically, so it is left
    // as written; the contract is documented on translateManifest.
    expect(translated, contains('pattern="^lib/gen/.*\\.dart\$"'));
  });

  test('an unknown report row is read in whichever spelling exists', () {
    final root = dir('pkg');
    dir('sibling/lib');
    Process.runSync('git', <String>[
      'init',
      '-q',
    ], workingDirectory: container.path);
    final namespace = ScopeNamespace.of(root, <String>[
      'lib/a.dart',
      '../sibling/lib/b.dart',
    ]);
    // A report written from the package directory already carries the
    // manifest spelling: folding it against the sweep root would name a path
    // the scope never had.
    File('$root/lib/existing.dart')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('// existing\n');
    expect(namespace.toManifest('lib/existing.dart'), 'lib/existing.dart');
    // A row only the sweep root has keeps the sweep spelling.
    Directory('${container.path}/swept/lib').createSync(recursive: true);
    File('${container.path}/swept/lib/s.dart').writeAsStringSync('// s\n');
    expect(namespace.toManifest('swept/lib/s.dart'), '../swept/lib/s.dart');
    // Neither on disk: the sweep spelling, which is what a translated sweep
    // wrote.
    expect(namespace.toManifest('gone/lib/g.dart'), '../gone/lib/g.dart');
  });

  test('a report row maps back to its manifest entry for grading', () {
    final root = dir('pkg');
    dir('sibling/lib');
    Process.runSync('git', <String>[
      'init',
      '-q',
    ], workingDirectory: container.path);
    final namespace = ScopeNamespace.of(root, <String>[
      'lib/a.dart',
      '../sibling/lib/b.dart',
    ]);
    final grade = MutationGrade.parse(
      '<testsuites><testsuite>'
      '<testcase classname="sibling/lib/b.dart:3" name="Line3_builtin.op.leq">'
      '<failure type="undetected">all tests passed</failure></testcase>'
      '</testsuite></testsuites>',
    );

    final mapped = namespace.mapGrade(grade);

    expect(mapped.mutants.single.file, '../sibling/lib/b.dart');
    expect(mapped.survivors.single.line, 3);
  });

  test('translateManifest leaves a commented <command> untouched and decodes working-directory', () {
    final root = dir('pkg');
    dir('sibling/lib');
    Process.runSync('git', <String>[
      'init',
      '-q',
    ], workingDirectory: container.path);
    final namespace = ScopeNamespace.of(root, <String>[
      'lib/a.dart',
      '../sibling/lib/b.dart',
    ]);

    const xml =
        '<mutations version="1.2">\n'
        '  <files>\n'
        '    <file>lib/a.dart</file>\n'
        '  </files>\n'
        '  <commands>\n'
        '    <command group="test" working-directory=".">dart test</command>\n'
        '    <command group="dec" working-directory="lib/&#65;x">run</command>\n'
        '    <!-- <command working-directory="ghost">kept</command> -->\n'
        '  </commands>\n'
        '</mutations>\n';

    final out = namespace.translateManifest(xml);

    // The real commands re-root; `&#65;` is XML-decoded to `A` before toSweep
    // and the decoded path is re-rooted (an un-decoded raw attribute would map
    // the literal `&#65;` and re-emit it unchanged).
    expect(out, contains('working-directory="pkg"'));
    expect(out, contains('working-directory="pkg/lib/Ax"'));
    // The commented command is byte-identical (never rewritten).
    expect(
      out,
      contains('<!-- <command working-directory="ghost">kept</command> -->'),
      reason: 'the commented <command> must be untouched',
    );
  });
}
