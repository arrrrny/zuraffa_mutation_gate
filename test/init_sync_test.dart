import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// A `Stdout` that only records, so a test can read what the CLI wrote.
class _CapturedStdout implements Stdout {
  final StringBuffer buffer = StringBuffer();

  @override
  void write(Object? object) => buffer.write(object);

  @override
  void writeln([Object? object = '']) => buffer.writeln(object);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory project;
  late List<String> lines;

  setUp(() {
    project = Directory.systemTemp.createTempSync('init_sync_');
    lines = <String>[];
  });

  tearDown(() {
    project.deleteSync(recursive: true);
  });

  void write(String path, String content) {
    File('${project.path}/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  String read(String path) => File('${project.path}/$path').readAsStringSync();

  Future<(int, List<String>, String)> run(
    List<String> args, {
    GateCommand? command,
  }) async {
    final captured = _CapturedStdout();
    final code = await IOOverrides.runZoned(
      () => (command ?? GateCommand(log: lines.add)).run(<String>[
        '--root',
        project.path,
        ...args,
      ]),
      stderr: () => captured,
    );
    final err = captured.buffer.toString();
    await captured.close();
    return (code, lines, err);
  }

  group('zmutation_gate init', () {
    test('scaffolds the manifest and the ten-line caller', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');
      write('lib/src/a.g.dart', '// generated\n');
      write('lib/src/barrel.dart', "export 'src/a.dart';\n");

      final (code, _, _) = await run(<String>['init']);

      expect(code, 0);
      final manifest = read('mutation-scope.xml');
      expect(manifest, contains('<file>lib/src/a.dart</file>'));
      expect(manifest, isNot(contains('a.g.dart')));
      expect(manifest, isNot(contains('barrel.dart')));
      expect(manifest, contains('<commands>'));
      expect(manifest, contains('dart test -j 2'));

      final workflow = read('.github/workflows/mutation.yml');
      expect(
        workflow,
        contains(
          'uses: arrrrny/zuraffa_mutation_gate/.github/workflows/'
          'reusable-mutation.yml@master',
        ),
      );
      expect(workflow, contains('auto-scope: true'));
      expect(
        workflow.split('\n').where((String l) => l.trim().isNotEmpty).length,
        10,
      );
    });

    test('refuses to overwrite, and --force is idempotent', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');
      await run(<String>['init', '--no-workflow']);
      final before = read('mutation-scope.xml');

      final (refused, _, err) = await run(<String>['init', '--no-workflow']);
      expect(refused, 2);
      expect(err, contains('already exists'));

      final (forced, _, _) = await run(<String>[
        'init',
        '--no-workflow',
        '--force',
      ]);
      expect(forced, 0);
      expect(read('mutation-scope.xml'), before);
    });

    test('--workspace discovers federated packages and routes them', () async {
      write('pubspec.yaml', 'name: root\nworkspace:\n  - packages/foo\n');
      write('packages/foo/pubspec.yaml', 'name: foo\n');
      write('lib/src/root.dart', 'int root() => 1;\n');
      write('packages/foo/lib/src/foo.dart', 'int foo() => 1;\n');

      final (code, _, _) = await run(<String>[
        'init',
        '--workspace',
        '--no-workflow',
      ]);

      expect(code, 0);
      final manifest = read('mutation-scope.xml');
      expect(manifest, contains('<file>lib/src/root.dart</file>'));
      expect(manifest, contains('<file>packages/foo/lib/src/foo.dart</file>'));
      expect(
        manifest,
        contains(
          '<package root="packages/foo" test-command="dart test -j 2"/>',
        ),
      );
    });

    test('--weights measures the new scope', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');
      write('lib/src/b.dart', 'int b() => 1;\n');
      final command = GateCommand(
        log: lines.add,
        drySweepRunner: (String config, String out, String package) async {
          final source = File(config).readAsStringSync();
          final files = RegExp(r'<file>([^<]*)</file>')
              .allMatches(source)
              .map((RegExpMatch m) => m.group(1)!)
              .toList();
          Directory(out).createSync(recursive: true);
          final rows = StringBuffer('<testsuites><testsuite>');
          for (final file in files) {
            rows.write(
              '<testcase classname="$file:1" name="builtin.op.leq">'
              '<failure type="undetected">Original line: int x = 1;'
              '\nMutation: int x = 2;</failure></testcase>',
            );
          }
          rows.write('</testsuite></testsuites>');
          File('$out/mutation-test.xunit.xml')
              .writeAsStringSync(rows.toString());
          return 0;
        },
      );

      final (code, _, _) = await run(<String>[
        'init',
        '--weights',
        '--no-workflow',
      ], command: command);

      expect(code, 0);
      final weights = read('mutation-weights.txt');
      expect(weights, contains('lib/src/a.dart 1'));
      expect(weights, contains('lib/src/b.dart 1'));
    });

    test('a refused workflow target writes nothing', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');
      write('.github/workflows/mutation.yml', 'name: existing\n');

      final (code, _, err) = await run(<String>['init']);

      expect(code, 2);
      expect(err, contains('.github/workflows/mutation.yml already exists'));
      expect(
        File('${project.path}/mutation-scope.xml').existsSync(),
        isFalse,
        reason: 'a refused run leaves no partial scaffold',
      );
    });

    test('no hand-written source is a usage error', () async {
      final (code, _, err) = await run(<String>['init', '--no-workflow']);

      expect(code, 2);
      expect(err, contains('no hand-written Dart sources'));
    });

    test('the empty-tree message names the lib/ tree exactly', () async {
      final (code, _, err) = await run(<String>['init', '--no-workflow']);

      expect(code, 2);
      expect(
        err,
        contains('no hand-written Dart sources discovered under lib/'),
      );
    });

    test('a nested --config creates the manifest directory', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');

      final (code, _, err) = await run(<String>[
        '--config',
        'nested/dir/scope.xml',
        'init',
        '--no-workflow',
      ]);

      expect(code, 0, reason: err);
      expect(
        File('${project.path}/nested/dir/scope.xml').existsSync(),
        isTrue,
        reason: 'the parent directory is part of the write',
      );
    });

    test('init logs the manifest it wrote and its source count', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');

      final (code, _, _) = await run(<String>['init', '--no-workflow']);

      expect(code, 0);
      expect(
        lines,
        contains('mutation_gate: init wrote mutation-scope.xml (1 source(s))'),
      );
    });

    test('init logs the caller workflow it wrote', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');

      final (code, _, _) = await run(<String>['init']);

      expect(code, 0);
      expect(
        lines,
        contains('mutation_gate: init wrote .github/workflows/mutation.yml'),
      );
    });

    test('--workspace caller turns auto-workspace on, exactly', () async {
      write('pubspec.yaml', 'name: root\nworkspace:\n  - packages/foo\n');
      write('packages/foo/pubspec.yaml', 'name: foo\n');
      write('lib/src/root.dart', 'int root() => 1;\n');
      write('packages/foo/lib/src/foo.dart', 'int foo() => 1;\n');

      final (code, _, _) = await run(<String>['init', '--workspace']);

      expect(code, 0);
      expect(
        read('.github/workflows/mutation.yml'),
        contains('      auto-workspace: true\n'),
      );
    });

    test(
      '--workspace certification caller turns auto-workspace on, exactly',
      () async {
        write('pubspec.yaml', 'name: root\nworkspace:\n  - packages/foo\n');
        write('packages/foo/pubspec.yaml', 'name: foo\n');
        write('lib/src/root.dart', 'int root() => 1;\n');
        write('packages/foo/lib/src/foo.dart', 'int foo() => 1;\n');

        final (code, _, _) = await run(<String>['init', '--workspace']);

        expect(code, 0);
        expect(
          read('.github/workflows/mutation-certification.yml'),
          contains('      auto-workspace: true\n'),
          reason:
              'the certification caller must carry the workspace toggle too',
        );
      },
    );

    test('a failed weights census fails init, not only the census', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');
      final command = GateCommand(
        log: lines.add,
        drySweepRunner: (String config, String out, String package) async => 7,
      );

      final (code, _, err) = await run(<String>[
        'init',
        '--weights',
        '--no-workflow',
      ], command: command);

      expect(code, 2, reason: 'the census exit code is init\'s exit code');
      expect(err, contains('wrote no report'));
    });

    test('--weights deletes its scratch directory', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');
      final command = GateCommand(
        log: lines.add,
        drySweepRunner: (String config, String out, String package) async {
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite>'
            '<testcase classname="lib/src/a.dart:1" name="builtin.op.leq">'
            '<failure type="undetected">Original line: int a() =&gt; 1;'
            '\nMutation: int a() =&gt; 2;</failure></testcase>'
            '</testsuite></testsuites>',
          );
          return 0;
        },
      );
      Set<String> scratchDirs() => Directory.systemTemp
          .listSync()
          .map((FileSystemEntity entity) => entity.path.split('/').last)
          .where((String name) => name.startsWith('mutation_init_'))
          .toSet();
      final before = scratchDirs();

      final (code, _, _) = await run(<String>[
        'init',
        '--weights',
        '--no-workflow',
      ], command: command);

      expect(code, 0);
      expect(
        scratchDirs().difference(before),
        isEmpty,
        reason: 'the census scratch directory is removed in a finally',
      );
    });

    test('init --ref pins both callers to the given tag', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');

      final (code, _, _) = await run(<String>['init', '--ref', 'v0.20.1']);

      expect(code, 0);
      expect(
        read('.github/workflows/mutation.yml'),
        contains('reusable-mutation.yml@v0.20.1'),
      );
      expect(
        read('.github/workflows/mutation-certification.yml'),
        contains('reusable-certification.yml@v0.20.1'),
      );
      expect(
        read('.github/workflows/mutation-certification.yml'),
        contains('reusable-certification.yml@v0.20.1\n    with:'),
        reason: 'the pinned ref sits on its own line above with: (never glued)',
      );
    });

    test('init --ref "" is a usage error and writes nothing', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');

      final (code, _, err) = await run(<String>['init', '--ref', '']);

      expect(code, 2);
      expect(
        err,
        contains(
          '--ref needs a non-empty tag or commit SHA without whitespace',
        ),
      );
      expect(
        File('${project.path}/mutation-scope.xml').existsSync(),
        isFalse,
        reason: 'a refused run leaves no partial scaffold',
      );
    });

    test('init --ref with internal whitespace is a usage error', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');

      final (code, _, err) = await run(<String>[
        'init',
        '--ref',
        'v0.20.1 beta',
      ]);

      expect(code, 2);
      expect(
        err,
        contains(
          '--ref needs a non-empty tag or commit SHA without whitespace',
        ),
      );
    });
  });

  group('zmutation_gate sync', () {
    test('adds new files and prunes ghosts, keeping the document', () async {
      write('lib/src/kept.dart', 'int kept() => 1;\n');
      write('lib/src/new.dart', 'int fresh() => 1;\n');
      write(
        'mutation-scope.xml',
        '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<!-- keep this comment -->\n'
            '<mutations version="1.2">\n'
            '  <files>\n'
            '    <file>lib/src/kept.dart</file>\n'
            '    <file>lib/src/ghost.dart</file>\n'
            '  </files>\n'
            '  <commands>\n'
            '    <command group="test" expected-return="0">dart test</command>\n'
            '  </commands>\n'
            '</mutations>\n',
      );

      final (code, _, _) = await run(<String>['sync']);

      expect(code, 0);
      final synced = read('mutation-scope.xml');
      expect(synced, contains('<file>lib/src/kept.dart</file>'));
      expect(synced, contains('<file>lib/src/new.dart</file>'));
      expect(synced, isNot(contains('ghost.dart')));
      expect(synced, contains('<!-- keep this comment -->'));
      expect(
        lines.join('\n'),
        contains('1 added, 1 pruned -> mutation-scope.xml'),
      );
      expect(
        synced,
        contains(
          '<command group="test" expected-return="0">dart test</command>',
        ),
      );
    });

    test('is idempotent: a synced manifest is not rewritten', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');
      write(
        'mutation-scope.xml',
        '<mutations version="1.2"><files>'
            '<file>lib/src/a.dart</file></files></mutations>',
      );
      final before = read('mutation-scope.xml');
      lines = <String>[];

      final (code, _, _) = await run(<String>['sync']);

      expect(code, 0);
      expect(read('mutation-scope.xml'), before);
      expect(lines.join('\n'), contains('is in sync'));
    });

    test('--dry-run reports the entries and writes nothing', () async {
      write('lib/src/new.dart', 'int fresh() => 1;\n');
      write(
        'mutation-scope.xml',
        '<mutations version="1.2"><files>'
            '<file>lib/src/ghost.dart</file></files></mutations>',
      );
      final before = read('mutation-scope.xml');
      lines = <String>[];

      final (code, _, _) = await run(<String>['sync', '--dry-run']);

      expect(code, 0);
      expect(read('mutation-scope.xml'), before);
      expect(
        lines.join('\n'),
        contains('would add 1 and prune 1 entr(y/ies) in mutation-scope.xml'),
      );
      expect(lines.join('\n'), contains('+ lib/src/new.dart'));
      expect(lines.join('\n'), contains('- lib/src/ghost.dart'));
    });

    test('a weights table is called out for re-measuring', () async {
      write('lib/src/new.dart', 'int fresh() => 1;\n');
      write('mutation-weights.txt', 'lib/src/new.dart 1\n');
      write(
        'mutation-scope.xml',
        '<mutations version="1.2"><files></files></mutations>',
      );
      lines = <String>[];

      final (code, _, _) = await run(<String>['sync']);

      expect(code, 0);
      expect(
        lines.join('\n'),
        contains(
          'mutation-weights.txt exists -- re-measure it so the table '
          'describes the new scope',
        ),
      );
    });

    test('rewrites the files block byte for byte, keeping its text', () async {
      write('lib/src/kept.dart', 'int kept() => 1;\n');
      write('lib/src/new.dart', 'int fresh() => 1;\n');
      write(
        'mutation-scope.xml',
        '<mutations version="1.2">\n'
            '  <files>\n'
            '    <!-- inside the block -->\n'
            '    <file>lib/src/kept.dart</file>\n'
            '    <file>lib/src/ghost.dart</file>\n'
            '  </files>\n'
            '  <commands>\n'
            '    <command group="test" expected-return="0">dart test</command>\n'
            '  </commands>\n'
            '</mutations>\n',
      );

      final (code, _, _) = await run(<String>['sync']);

      expect(code, 0);
      expect(
        read('mutation-scope.xml'),
        '<mutations version="1.2">\n'
        '  <files>\n'
        '    <!-- inside the block -->\n'
        '    <file>lib/src/kept.dart</file>\n'
        '    <file>lib/src/new.dart</file>\n'
        '  </files>\n'
        '  <commands>\n'
        '    <command group="test" expected-return="0">dart test</command>\n'
        '  </commands>\n'
        '</mutations>\n',
      );
    });

    test('a CDATA section is masked, not scanned as markup', () async {
      write('lib/src/new.dart', 'int fresh() => 1;\n');
      write(
        'mutation-scope.xml',
        '<mutations version="1.2">'
            '<files><file>lib/src/ghost.dart</file></files>'
            '<![CDATA[first <files>not a block</files>]]>'
            '<commands/></mutations>',
      );

      final (code, _, _) = await run(<String>['sync']);

      expect(code, 0);
      expect(
        read('mutation-scope.xml'),
        '<mutations version="1.2"><files>\n'
        '    <file>lib/src/new.dart</file>\n'
        '  </files><![CDATA[first <files>not a block</files>]]>'
        '<commands/></mutations>',
      );
    });

    test('a > in an entry is text, not the block delimiter', () async {
      // `>` is legal in XML text and in a Unix file name: a matcher that reads
      // it as the end of `files>` rewrites the document from inside an entry.
      write('lib/src/files>one.dart', 'int one() => 1;\n');
      write('lib/src/new.dart', 'int fresh() => 1;\n');
      write(
        'mutation-scope.xml',
        '<mutations version="1.2">\n'
            '  <files>\n'
            '    <file>lib/src/files>one.dart</file>\n'
            '  </files>\n'
            '</mutations>\n',
      );

      final (code, _, _) = await run(<String>['sync']);

      expect(code, 0);
      expect(
        read('mutation-scope.xml'),
        '<mutations version="1.2">\n'
        '  <files>\n'
        '    <file>lib/src/files&gt;one.dart</file>\n'
        '    <file>lib/src/new.dart</file>\n'
        '  </files>\n'
        '</mutations>\n',
      );
    }, skip: Platform.isWindows);

    test(
      'sync keeps <lines/> and trailing comments, prunes ghosts in every block',
      () async {
        write('lib/src/a.dart', 'int a() => 1;\n');
        write('lib/src/b.dart', 'int b() => 1;\n');
        write(
          'mutation-scope.xml',
          '<mutations version="1.2">\n'
              '  <files>\n'
              '    <file>lib/src/a.dart<lines begin="1" end="5"/></file>\n'
              '    <file>lib/src/b.dart</file> <!-- keep -->\n'
              '    <file>lib/src/gone.dart</file> <!-- old -->\n'
              '  </files>\n'
              '  <files>\n'
              '    <file>lib/src/gone2.dart</file>\n'
              '  </files>\n'
              '</mutations>\n',
        );

        final (code, _, _) = await run(<String>['sync']);

        expect(code, 0);
        final synced = read('mutation-scope.xml');
        // the <lines/> entry is preserved verbatim, exactly once
        expect(
          RegExp(r'<file>lib/src/a\.dart<lines begin="1" end="5"/></file>')
              .allMatches(synced)
              .length,
          1,
          reason: 'an entry carrying <lines/> is an entry, not a non-file line',
        );
        // the trailing-comment entry is preserved verbatim, exactly once
        expect(
          RegExp(r'<file>lib/src/b\.dart</file> <!-- keep -->')
              .allMatches(synced)
              .length,
          1,
          reason:
              'a trailing comment rides on its kept entry, never duplicated',
        );
        // ghosts are gone from BOTH blocks, but the removed entry's comment survives
        expect(synced, isNot(contains('gone.dart')));
        expect(synced, isNot(contains('gone2.dart')));
        expect(synced, contains('<!-- old -->'));
        expect(synced, contains('<!-- keep -->'));
      },
    );

    test(
      'sync inserts new entries into the last <files> block, never duplicating',
      () async {
        write('lib/src/a.dart', 'int a() => 1;\n');
        write('lib/src/b.dart', 'int b() => 1;\n');
        write('lib/src/c.dart', 'int c() => 1;\n');
        write(
          'mutation-scope.xml',
          '<mutations version="1.2">\n'
              '  <files>\n'
              '    <file>lib/src/a.dart</file>\n'
              '  </files>\n'
              '  <files>\n'
              '    <file>lib/src/b.dart</file>\n'
              '  </files>\n'
              '</mutations>\n',
        );

        final (code, _, _) = await run(<String>['sync']);

        expect(code, 0);
        final synced = read('mutation-scope.xml');
        expect(
          RegExp(r'<file>lib/src/a\.dart</file>').allMatches(synced).length,
          1,
          reason: 'an entry the manifest already carries is never duplicated',
        );
        expect(
          RegExp(r'<file>lib/src/b\.dart</file>').allMatches(synced).length,
          1,
        );
        expect(
          RegExp(r'<file>lib/src/c\.dart</file>').allMatches(synced).length,
          1,
        );
        // the new entry lands at the end of the LAST <files> block
        final lastBlock = synced.substring(synced.lastIndexOf('<files>'));
        expect(lastBlock, contains('<file>lib/src/c.dart</file>'));
        expect(
          synced.substring(0, synced.lastIndexOf('<files>')),
          isNot(contains('<file>lib/src/c.dart</file>')),
          reason: 'the first block is untouched',
        );
      },
    );

    test('--workspace discovers federated packages', () async {
      write('pubspec.yaml', 'name: root\nworkspace:\n  - packages/foo\n');
      write('packages/foo/pubspec.yaml', 'name: foo\n');
      write('lib/src/root.dart', 'int root() => 1;\n');
      write('packages/foo/lib/src/foo.dart', 'int foo() => 1;\n');
      write(
        'mutation-scope.xml',
        '<mutations version="1.2"><files>'
            '<file>lib/src/root.dart</file></files></mutations>',
      );

      final (code, _, _) = await run(<String>['sync', '--workspace']);

      expect(code, 0);
      expect(
        read('mutation-scope.xml'),
        contains('<file>packages/foo/lib/src/foo.dart</file>'),
      );
    });

    test('surfaces an inert exclusion without deleting it', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');
      write(
        'mutation-scope.xml',
        '<mutations version="1.2"><files>'
            '<file>lib/src/a.dart</file></files>'
            '<exclude><regex pattern="no-such-text-anywhere"/></exclude>'
            '</mutations>',
      );
      lines = <String>[];

      final (code, _, _) = await run(<String>['sync']);

      expect(code, 0);
      expect(lines.join('\n'), contains('inert exclusion'));
      expect(read('mutation-scope.xml'), contains('no-such-text-anywhere'));
    });

    test('keeps an escaped entry and never duplicates it', () async {
      write('lib/src/a&b.dart', 'int ab() => 1;\n');
      write('lib/src/new.dart', 'int fresh() => 1;\n');
      write(
        'mutation-scope.xml',
        '<mutations version="1.2"><files>'
            '<file>lib/src/a&amp;b.dart</file></files></mutations>',
      );

      final (code, _, _) = await run(<String>['sync']);

      expect(code, 0);
      final synced = read('mutation-scope.xml');
      expect(
        RegExp(r'&amp;').allMatches(synced).length,
        1,
        reason: 'the escaped entry is kept once, never doubled',
      );
      expect(synced, contains('<file>lib/src/new.dart</file>'));
    });

    test(
      'a comment that spells <files> does not shadow the real block',
      () async {
        write('lib/src/kept.dart', 'int kept() => 1;\n');
        write('lib/src/new.dart', 'int fresh() => 1;\n');
        write(
          'mutation-scope.xml',
          '<mutations version="1.2">\n'
              '  <!-- the <files> block lists every swept source -->\n'
              '  <files>\n'
              '    <file>lib/src/kept.dart</file>\n'
              '  </files>\n'
              '</mutations>\n',
        );

        final (code, _, _) = await run(<String>['sync']);

        expect(code, 0);
        final synced = read('mutation-scope.xml');
        expect(
          synced,
          contains('<!-- the <files> block lists every swept source -->'),
        );
        expect(synced, contains('<file>lib/src/kept.dart</file>'));
        expect(synced, contains('<file>lib/src/new.dart</file>'));
      },
    );

    test('a missing manifest is a usage error', () async {
      final (code, _, err) = await run(<String>['sync']);

      expect(code, 2);
      expect(err, contains('no manifest'));
    });

    test(
      'sync --workflow without a manifest writes nothing and exits 2',
      () async {
        final (code, _, err) = await run(<String>['sync', '--workflow']);

        expect(code, 2);
        expect(err, contains('no manifest'));
        expect(
          File('${project.path}/.github/workflows/mutation.yml').existsSync(),
          isFalse,
          reason: 'a usage error leaves no workflow behind',
        );
        expect(
          File('${project.path}/.github/workflows/mutation-certification.yml')
              .existsSync(),
          isFalse,
          reason: 'the certification caller is written only after the manifest exists',
        );
      },
    );

    test('a malformed manifest fails closed', () async {
      write('mutation-scope.xml', '<mutations><files>');

      final (code, _, err) = await run(<String>['sync']);

      expect(code, 2);
      expect(err, contains('not valid XML'));
    });

    test(
      'a manifest without a files block fails before workflows are written',
      () async {
        write('lib/src/new.dart', 'int fresh() => 1;\n');
        write(
          'mutation-scope.xml',
          '<mutations version="1.2"><commands/></mutations>',
        );

        final (code, _, err) = await run(<String>['sync', '--workflow']);

        expect(code, 2);
        expect(err, contains('no <files> block to sync'));
        expect(
          File('${project.path}/.github/workflows/mutation.yml').existsSync(),
          isFalse,
          reason: 'a failed sync leaves no caller workflow behind',
        );
        expect(
          File('${project.path}/.github/workflows/mutation-certification.yml')
              .existsSync(),
          isFalse,
        );
      },
    );

    test('a canonical entry keeps its <file> attributes', () async {
      write('lib/src/kept.dart', 'int kept() => 1;\n');
      write('lib/src/new.dart', 'int fresh() => 1;\n');
      write(
        'mutation-scope.xml',
        '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<mutations version="1.2">\n'
            '  <files>\n'
            '    <file custom="1">lib/src/kept.dart</file>\n'
            '  </files>\n'
            '</mutations>\n',
      );

      final (code, _, _) = await run(<String>['sync']);

      expect(code, 0);
      expect(
        read('mutation-scope.xml'),
        contains('<file custom="1">lib/src/kept.dart</file>'),
        reason: 're-emitting an entry never drops its attributes',
      );
    });
  });
  group('the canonical certification caller', () {
    test(
      'init writes the post-merge + daily caller beside the PR one',
      () async {
        write('lib/src/a.dart', 'int a() => 1;\n');

        final (code, _, _) = await run(<String>['init']);

        expect(code, 0);
        final caller = read('.github/workflows/mutation-certification.yml');
        expect(
          caller,
          contains(
            'uses: arrrrny/zuraffa_mutation_gate/.github/workflows/'
            'reusable-certification.yml@master',
          ),
        );
        expect(
          caller,
          contains(
            'group: mutation-certification-'
            r'${{ github.repository }}-${{ github.ref }}',
          ),
          reason: 'consecutive merges share one ref-scoped group',
        );
        expect(caller, contains('cancel-in-progress: true'));
        expect(
          caller,
          contains(
            r"""mode: ${{ github.event_name == 'push' && 'post-merge' || 'daily' }}""",
          ),
        );
        expect(caller, contains('statuses: write'));
        expect(caller, contains('schedule:'));
        expect(caller, contains('workflow_dispatch:'));
      },
    );

    test('--no-workflow writes neither caller', () async {
      write('lib/src/a.dart', 'int a() => 1;\n');

      final (code, _, _) = await run(<String>['init', '--no-workflow']);

      expect(code, 0);
      expect(
        File('${project.path}/.github/workflows/mutation.yml').existsSync(),
        isFalse,
      );
      expect(
        File('${project.path}/.github/workflows/mutation-certification.yml')
            .existsSync(),
        isFalse,
      );
    });

    test(
      'an existing certification caller refuses init without --force',
      () async {
        write('lib/src/a.dart', 'int a() => 1;\n');
        write('.github/workflows/mutation-certification.yml', 'name: mine\n');

        final (code, _, err) = await run(<String>['init']);

        expect(code, 2);
        expect(err, contains('mutation-certification.yml already exists'));
        expect(
          File('${project.path}/mutation-scope.xml').existsSync(),
          isFalse,
        );
      },
    );

    test('sync --workflow writes a missing caller and repairs drift', () async {
      write(
        'mutation-scope.xml',
        '<mutations version="1.2"><files>'
            '<file>lib/src/a.dart</file></files>'
            '<commands><command group="test">dart test -j 2</command>'
            '</commands></mutations>\n',
      );
      write('lib/src/a.dart', 'int a() => 1;\n');

      final (first, _, _) = await run(<String>['sync', '--workflow']);
      expect(first, 0);
      final canonical = read('.github/workflows/mutation-certification.yml');
      expect(canonical, contains('cancel-in-progress: true'));

      write(
        '.github/workflows/mutation-certification.yml',
        'name: hand edited\n',
      );
      final (second, _, _) = await run(<String>['sync', '--workflow']);
      expect(second, 0);
      expect(read('.github/workflows/mutation-certification.yml'), canonical);
      expect(
        read('.github/workflows/mutation.yml'),
        contains('reusable-mutation.yml@master'),
      );
    });

    test('sync --workflow --dry-run writes nothing', () async {
      write(
        'mutation-scope.xml',
        '<mutations version="1.2"><files>'
            '<file>lib/src/a.dart</file></files>'
            '<commands><command group="test">dart test -j 2</command>'
            '</commands></mutations>\n',
      );
      write('lib/src/a.dart', 'int a() => 1;\n');

      final (code, lines, _) = await run(<String>[
        'sync',
        '--workflow',
        '--dry-run',
      ]);

      expect(code, 0);
      expect(lines.join('\n'), contains('would write'));
      expect(
        File('${project.path}/.github/workflows/mutation-certification.yml')
            .existsSync(),
        isFalse,
      );
    });

    test('sync --workspace --workflow writes the certification caller with auto-workspace', () async {
      write(
        'mutation-scope.xml',
        '<mutations version="1.2"><files>'
            '<file>lib/src/a.dart</file></files></mutations>\n',
      );
      write('lib/src/a.dart', 'int a() => 1;\n');
      write('pubspec.yaml', 'name: root\nworkspace:\n  - packages/foo\n');
      write('packages/foo/pubspec.yaml', 'name: foo\n');

      final (code, _, _) = await run(<String>[
        'sync',
        '--workspace',
        '--workflow',
      ]);

      expect(code, 0);
      expect(
        read('.github/workflows/mutation-certification.yml'),
        contains('      auto-workspace: true\n'),
        reason: 'sync --workspace propagates the toggle to the certification caller',
      );
    });

    test('sync --workflow --ref <sha> pins both callers to the sha', () async {
      write(
        'mutation-scope.xml',
        '<mutations version="1.2"><files>'
            '<file>lib/src/a.dart</file></files>'
            '<commands><command group="test">dart test -j 2</command>'
            '</commands></mutations>\n',
      );
      write('lib/src/a.dart', 'int a() => 1;\n');
      write('.github/workflows/mutation.yml', 'name: drifted\n');
      write('.github/workflows/mutation-certification.yml', 'name: drifted\n');

      final (code, _, _) = await run(<String>[
        'sync',
        '--workflow',
        '--ref',
        '0123456789abcdef0123456789abcdef01234567',
      ]);

      expect(code, 0);
      expect(
        read('.github/workflows/mutation.yml'),
        contains(
          'reusable-mutation.yml@0123456789abcdef0123456789abcdef01234567',
        ),
      );
      expect(
        read('.github/workflows/mutation-certification.yml'),
        contains(
          'reusable-certification.yml@0123456789abcdef0123456789abcdef01234567',
        ),
      );
      expect(
        read('.github/workflows/mutation-certification.yml'),
        contains(
          'reusable-certification.yml@0123456789abcdef0123456789abcdef01234567\n'
          '    with:',
        ),
        reason: 'the pinned sha sits on its own line above with: (never glued)',
      );
    });

    test(
      'sync --workflow with no --ref keeps @master on both callers',
      () async {
        write(
          'mutation-scope.xml',
          '<mutations version="1.2"><files>'
              '<file>lib/src/a.dart</file></files></mutations>\n',
        );
        write('lib/src/a.dart', 'int a() => 1;\n');

        final (code, _, _) = await run(<String>['sync', '--workflow']);

        expect(code, 0);
        expect(
          read('.github/workflows/mutation.yml'),
          contains('reusable-mutation.yml@master'),
        );
        expect(
          read('.github/workflows/mutation-certification.yml'),
          contains('reusable-certification.yml@master'),
        );
      },
    );

    test('sync --ref "   " with --workflow is a usage error', () async {
      write(
        'mutation-scope.xml',
        '<mutations version="1.2"><files>'
            '<file>lib/src/a.dart</file></files></mutations>\n',
      );
      write('lib/src/a.dart', 'int a() => 1;\n');

      final (code, _, err) = await run(<String>[
        'sync',
        '--workflow',
        '--ref',
        '   ',
      ]);

      expect(code, 2);
      expect(
        err,
        contains(
          '--ref needs a non-empty tag or commit SHA without whitespace',
        ),
      );
    });
  });

  group('export-only barrel detection with raw/triple-quoted strings', () {
    test('a raw export URI ending in a backslash does not hide a barrel from exclusion', () async {
      // The raw string r'a\' holds a literal backslash and the quote after it
      // closes the string. The old tracker does not know the raw prefix, reads
      // \' as an escape, never closes the string, swallows the following comment
      // and leaves a non-export chunk — wrongly counting this real barrel as a
      // source file (in the sweep). The fix strips the comment and excludes it.
      write('lib/src/keep_plain.dart', 'int plain() => 1;\n');
      write(
        'lib/src/raw_barrel.dart',
        "export r'a\\';\n// a comment here\nexport 'b.dart';\n",
      );

      final (code, _, _) = await run(<String>['init', '--no-workflow']);

      expect(code, 0);
      expect(read('mutation-scope.xml'), isNot(contains('raw_barrel.dart')));
      expect(read('mutation-scope.xml'), contains('keep_plain.dart'));
    });

    test(
      'a triple-quoted string with // inside does not hide a declaration',
      () async {
        write(
          'lib/src/weird_triple.dart',
          "export 'a.dart';\nfinal s = '''// not a comment\nint x = 1;''';\n",
        );

        final (code, _, _) = await run(<String>['init', '--no-workflow']);

        expect(code, 0);
        expect(read('mutation-scope.xml'), contains('weird_triple.dart'));
      },
    );

    test(
      'a real barrel with a // in a block comment is still excluded',
      () async {
        write('lib/src/keep_plain.dart', 'int plain() => 1;\n');
        write('lib/src/real_barrel.dart', "export 'a.dart';\n/* // note */\n");

        final (code, _, _) = await run(<String>['init', '--no-workflow']);

        expect(code, 0);
        expect(read('mutation-scope.xml'), isNot(contains('real_barrel.dart')));
        expect(read('mutation-scope.xml'), contains('keep_plain.dart'));
      },
    );

    test('a real barrel with a triple-quoted export holding an apostrophe is excluded', () async {
      // The apostrophe inside '''it's.dart''' desyncs the old quote tracker
      // into a string that swallows the following // comment, so the old
      // scanner leaves a non-export chunk and wrongly counts this real barrel
      // as a source file. The fix strips the comment and excludes it.
      write('lib/src/keep_plain.dart', 'int plain() => 1;\n');
      write(
        'lib/src/triple_barrel.dart',
        "export '''it's.dart''';\n// a comment here\nexport 'b.dart';\n",
      );

      final (code, _, _) = await run(<String>['init', '--no-workflow']);

      expect(code, 0);
      expect(read('mutation-scope.xml'), isNot(contains('triple_barrel.dart')));
      expect(read('mutation-scope.xml'), contains('keep_plain.dart'));
    });

    test('every raw spelling strips to the same verdict', () async {
      // Parity pin for the O(1) raw-probe strip: the four raw delimiter
      // spellings keep their exports (barrel excluded). The
      // identifier-before-quote path is covered by its own real-scan test,
      // not by the comment-only line below (a `//` line is stripped before
      // it is ever scanned).
      write('lib/src/keep_plain.dart', 'int plain() => 1;\n');
      write(
        'lib/src/raw_spellings.dart',
        "export r'a.dart';\n"
            "export r'''b.dart''';\n"
            'export r"c.dart";\n'
            'export r"""d.dart""";\n'
            "// comment-only illustration (not scanned): var yr=1;r'still-comment';\n"
            "export 'e.dart';\n",
      );

      final (code, _, _) = await run(<String>['init', '--no-workflow']);

      expect(code, 0);
      expect(
        read('mutation-scope.xml'),
        isNot(contains('raw_spellings.dart')),
        reason: 'all raw spellings strip to an export-only barrel',
      );
      expect(read('mutation-scope.xml'), contains('keep_plain.dart'));
    });

    test(
      'an identifier before a quote is not a raw-string prefix (real scan)',
      () async {
        // Real scanned code: `foo_r` is an identifier, so the `'` after it
        // starts a normal string, not a raw-string prefix. The old regex-based
        // stripper mistook `r'` for a raw prefix and desynced on the escaped
        // quote; the new _isIdentifierCodeUnit guard keeps it a normal string,
        // so this real source stays a real source (not swallowed as a barrel).
        write('lib/src/edge_real.dart', r'''
export r'a.dart';
final x = foo_r'it\'s.dart';
export 'b.dart';
''');

        final (code, _, _) = await run(<String>['init', '--no-workflow']);

        expect(code, 0);
        expect(
          read('mutation-scope.xml'),
          contains('edge_real.dart'),
          reason:
              'a real source with an identifier-before-quote is not '
              'misclassified as an export-only barrel',
        );
      },
    );
  });
}
