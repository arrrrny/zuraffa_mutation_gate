import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:xml/xml.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// A `Stdout`/`Stderr` that only records, so a test can read what the CLI wrote
/// without a subprocess.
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

String _git(Directory root, List<String> args) {
  final result = Process.runSync('git', args, workingDirectory: root.path);
  if (result.exitCode != 0) {
    fail('git ${args.join(' ')} failed: ${result.stderr}');
  }
  return (result.stdout as String).trim();
}

void _write(Directory root, String relative, String content) {
  File('${root.path}/$relative')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
}

String _manifest({
  List<String> files = const <String>[],
  String command = 'dart test',
}) =>
    '<mutations version="1.2">\n'
    '  <files>\n'
    '${files.map((String f) => '    <file>$f</file>').join('\n')}\n'
    '  </files>\n'
    '  <commands>\n'
    '    <command group="test" expected-return="0">$command</command>\n'
    '  </commands>\n'
    '</mutations>\n';

/// The `<file>` entries of [config], XML-decoded, in document order.
List<String> _configFiles(String config) =>
    XmlDocument.parse(config)
        .findAllElements('file')
        .map((XmlElement element) => element.innerText)
        .toList();

/// [value] escaped for an XML attribute, so a report round-trips the real path.
String _attrEscape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('"', '&quot;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

/// The package root, resolved from the package URI rather than the process
/// working directory — the subprocess tests run the gate with cwd = a temp
/// package dir, never the checkout.
Future<String> _packageRoot() async {
  final resolved = await Isolate.resolvePackageUri(
    Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
  );
  return Directory(resolved!.toFilePath()).parent.parent.path;
}

void main() {
  group('zmutation_gate delta', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('delta_subcommand_');
      _git(root, <String>['init', '-q']);
      _git(root, <String>['config', 'user.email', 't@t']);
      _git(root, <String>['config', 'user.name', 't']);
      _write(root, 'README.md', '# base\n');
      _write(root, 'lib/src/aaa.dart', '// aaa\n');
      _write(
        root,
        'mutation-scope.xml',
        _manifest(files: <String>['lib/src/aaa.dart', 'lib/src/mmm.dart']),
      );
      _git(root, <String>['add', '-A']);
      _git(root, <String>['commit', '-qm', 'base']);
    });

    tearDown(() {
      root.deleteSync(recursive: true);
    });

    String commit(Map<String, String> files, String message) {
      files.forEach(
        (String path, String content) => _write(root, path, content),
      );
      _git(root, <String>['add', '-A']);
      _git(root, <String>['commit', '-qm', message]);
      return _git(root, <String>['rev-parse', 'HEAD']);
    }

    Future<(int, List<String>)> delta(
      String base, [
      List<String> extra = const [],
    ]) async {
      final lines = <String>[];
      final code = await GateCommand(log: lines.add)
          .run(<String>['--root', root.path, 'delta', base, ...extra]);
      return (code, lines);
    }

    Future<(int, List<String>, String)> deltaWithStderr(
      String base, [
      List<String> extra = const [],
    ]) async {
      final lines = <String>[];
      final captured = _CapturedStdout();
      final code = await IOOverrides.runZoned(
        () =>
            GateCommand(log: lines.add)
                .run(<String>['--root', root.path, 'delta', base, ...extra]),
        stderr: () => captured,
      );
      final err = captured.buffer.toString();
      await captured.close();
      return (code, lines, err);
    }

    test('a scoped source change requires the sweep', () async {
      final base = _git(root, <String>['rev-parse', 'HEAD']);
      commit(<String, String>{'lib/src/aaa.dart': '// changed\n'}, 'lib');

      final (code, lines, err) = await deltaWithStderr(base);

      expect(code, 0);
      expect(lines, <String>['required=true']);
      expect(err, contains('a gated source, registry or gate script changed'));
    });

    test('a docs-only change does not require the sweep', () async {
      final base = _git(root, <String>['rev-parse', 'HEAD']);
      commit(<String, String>{'docs/notes.md': '# notes\n'}, 'docs');

      final (code, lines) = await delta(base);

      expect(code, 0);
      expect(lines, <String>['required=false']);
    });

    test('a weights table change requires the sweep', () async {
      final base = _git(root, <String>['rev-parse', 'HEAD']);
      commit(<String, String>{
        'mutation-weights.txt': 'lib/src/aaa.dart 3\n',
      }, 'weights');

      final (code, lines) = await delta(base);

      expect(code, 0);
      expect(lines, <String>['required=true']);
    });

    test(
      'a formatting-only manifest edit does not require the sweep',
      () async {
        final base = _git(root, <String>['rev-parse', 'HEAD']);
        commit(<String, String>{
          'mutation-scope.xml':
              '<mutations version="1.2">\n'
              '  <files>\n\n'
              '    <file>lib/src/mmm.dart</file>\n'
              '    <file>lib/src/aaa.dart</file>\n\n'
              '  </files>\n'
              '  <commands>\n'
              '    <command group="test" expected-return="0">dart test</command>\n'
              '  </commands>\n'
              '</mutations>\n',
        }, 'manifest layout');

        final (code, lines, err) = await deltaWithStderr(base);

        expect(code, 0);
        expect(lines, <String>['required=false']);
        expect(err, contains('judges the same files by the same command'));
      },
    );

    test('a named manifest deleted by the diff still answers', () async {
      final base = _git(root, <String>['rev-parse', 'HEAD']);
      _git(root, <String>['rm', '-q', 'mutation-scope.xml']);
      _git(root, <String>['commit', '-qm', 'drop the manifest']);

      final (code, lines) = await delta(base, <String>['mutation-scope.xml']);

      expect(code, 0);
      expect(lines, <String>['required=true']);
    });

    test('an unknown --root fails closed with exit 2', () async {
      final captured = _CapturedStdout();
      final code = await IOOverrides.runZoned(
        () => GateCommand(log: (_) {})
            .run(<String>['--root', '${root.path}/missing', 'delta', 'HEAD']),
        stderr: () => captured,
      );
      await captured.close();

      expect(code, 2);
      expect(captured.buffer.toString(), contains('no such root'));
    });

    test('a manifest that gains a file requires the sweep', () async {
      final base = _git(root, <String>['rev-parse', 'HEAD']);
      commit(<String, String>{
        'mutation-scope.xml': _manifest(
          files: <String>[
            'lib/src/aaa.dart',
            'lib/src/mmm.dart',
            'lib/src/zzz.dart',
          ],
        ),
      }, 'manifest widens');

      final (code, lines, err) = await deltaWithStderr(base);

      expect(code, 0);
      expect(lines, <String>['required=true']);
      expect(err, contains('judges a different file set'));
    });

    test('--gated-prefix keeps a sibling package out of this gate', () async {
      _write(root, 'zorphy_migrator/lib/src/rw.dart', '// rw\n');
      final base = commit(<String, String>{
        'zorphy_migrator/lib/src/rw.dart': '// rw\n',
      }, 'two packages');
      commit(<String, String>{
        'zorphy_migrator/lib/src/rw.dart': '// changed\n',
      }, 'migrator only');

      final (_, scoped) = await delta(base, <String>[
        '--gated-prefix',
        'zorphy/',
      ]);
      final (_, wide) = await delta(base);

      expect(scoped, <String>['required=false']);
      expect(wide, <String>['required=true']);
    });

    test('an unresolvable base fails closed with exit 2', () async {
      final (code, _, err) = await deltaWithStderr('no-such-ref');

      expect(code, 2);
      expect(err, contains('cannot resolve base ref'));
    });

    test('a missing base argument fails closed with exit 2', () async {
      final captured = _CapturedStdout();
      final code = await IOOverrides.runZoned(
        () =>
            GateCommand(log: (_) {})
                .run(<String>['--root', root.path, 'delta']),
        stderr: () => captured,
      );
      await captured.close();

      expect(code, 2);
      expect(captured.buffer.toString(), contains('delta needs a <base-ref>'));
    });

    test('every default manifest is judged when it is present', () async {
      for (final manifest in <String>[
        'zorphy/mutation-scope.xml',
        'zorphy_migrator/mutation-scope.xml',
        'mutation-scope-catalog.xml',
        'mutation-scope-di-bootstrap.xml',
      ]) {
        _write(root, manifest, _manifest(files: <String>['lib/src/aaa.dart']));
        final base = commit(<String, String>{
          manifest: _manifest(files: <String>['lib/src/aaa.dart']),
        }, 'seed $manifest');
        commit(<String, String>{
          manifest: _manifest(
            files: <String>['lib/src/aaa.dart', 'lib/src/zzz.dart'],
          ),
        }, 'widen $manifest');

        final (code, lines) = await delta(base);

        expect(code, 0, reason: manifest);
        expect(lines, <String>['required=true'], reason: manifest);
      }
    });

    test(
      'a manifest that runs a different command requires the sweep',
      () async {
        final base = _git(root, <String>['rev-parse', 'HEAD']);
        commit(<String, String>{
          'mutation-scope.xml': _manifest(
            files: <String>['lib/src/aaa.dart', 'lib/src/mmm.dart'],
            command: 'dart test --only aaa',
          ),
        }, 'command changes');

        final (code, lines, err) = await deltaWithStderr(base);

        expect(code, 0);
        expect(lines, <String>['required=true']);
        expect(err, contains('runs a different test command'));
      },
    );

    test('an empty commands block is compared without error', () async {
      String empty(String first, String second) =>
          '<mutations version="1.2">\n'
          '  <files>\n'
          '    <file>lib/src/$first.dart</file>\n'
          '    <file>lib/src/$second.dart</file>\n'
          '  </files>\n'
          '  <commands></commands>\n'
          '</mutations>\n';
      final base = commit(<String, String>{
        'mutation-scope.xml': empty('aaa', 'mmm'),
      }, 'empty commands');
      commit(<String, String>{
        'mutation-scope.xml': empty('mmm', 'aaa'),
      }, 'reordered, still empty');

      final (code, lines) = await delta(base);

      expect(code, 0);
      expect(lines, <String>['required=false']);
    });

    test('a comment after the commands block does not require the sweep', () async {
      final base = _git(root, <String>['rev-parse', 'HEAD']);
      commit(<String, String>{
        'mutation-scope.xml':
            '${_manifest(files: <String>['lib/src/aaa.dart', 'lib/src/mmm.dart'])}'
            '<!-- a note after the commands -->\n',
      }, 'comment after commands');

      final (code, lines) = await delta(base);

      expect(code, 0);
      expect(
        lines,
        <String>['required=false'],
        reason: 'only the commands block is compared, not the tail of the file',
      );
    });

    test('a diff with no merge base fails closed with exit 2', () async {
      final branch = _git(root, <String>['rev-parse', '--abbrev-ref', 'HEAD']);
      _git(root, <String>['checkout', '-q', '--orphan', 'unrelated']);
      _write(root, 'README.md', '# unrelated\n');
      _git(root, <String>['add', '-A']);
      _git(root, <String>['commit', '-qm', 'unrelated']);
      final orphan = _git(root, <String>['rev-parse', 'HEAD']);
      _git(root, <String>['checkout', '-q', branch]);

      final (code, _, err) = await deltaWithStderr(orphan);

      expect(code, 2);
      expect(err, contains('git diff'));
    });
  });

  group('zmutation_gate tree-guard', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('tree_guard_');
      _git(root, <String>['init', '-q']);
      _git(root, <String>['config', 'user.email', 't@t']);
      _git(root, <String>['config', 'user.name', 't']);
      _write(root, 'tracked.dart', '// original\n');
      _git(root, <String>['add', '-A']);
      _git(root, <String>['commit', '-qm', 'base']);
    });

    tearDown(() {
      root.deleteSync(recursive: true);
    });

    test('a clean tree passes', () async {
      final lines = <String>[];
      final code = await GateCommand(log: lines.add)
          .run(<String>['--root', root.path, 'tree-guard']);

      expect(code, 0);
      expect(lines.single, contains('clean'));
    });

    test('a dirty tree fails and names the change', () async {
      _write(root, 'tracked.dart', '// edited\n');
      final code = await GateCommand(log: (_) {})
          .run(<String>['--root', root.path, 'tree-guard']);

      // 3, not 1: the fleet's scripts already read "dirty" as 3, and this
      // guard is the replacement for the one they called.
      expect(code, 3);
    });

    test('an untracked file alone is not a dirty tree (MG-12)', () async {
      // The whole-tree caller passes includeUntracked: false (tracked edits
      // only, issue 122 contract), so a lone untracked file must pass. This
      // pins the public contract _dirty must keep honouring in whole-tree
      // mode: the flag, not the mode, decides whether untracked files count.
      _write(root, 'untracked.txt', 'sweep output\n');
      final lines = <String>[];
      final code = await GateCommand(log: lines.add)
          .run(<String>['--root', root.path, 'tree-guard']);

      expect(code, 0);
      expect(lines.single, contains('clean'));
    });

    test('outside a git work tree there is nothing to guard', () async {
      final plain = Directory.systemTemp.createTempSync('plain_tree_');
      addTearDown(() => plain.deleteSync(recursive: true));
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--root', plain.path, 'tree-guard']);

      expect(code, 0);
      expect(lines.single, contains('not a git work tree'));
    });

    test('a dirty tree names the change on stderr', () async {
      _write(root, 'tracked.dart', '// edited\n');
      final captured = _CapturedStdout();
      final code = await IOOverrides.runZoned(
        () =>
            GateCommand(log: (_) {})
                .run(<String>['--root', root.path, 'tree-guard']),
        stderr: () => captured,
      );
      final err = captured.buffer.toString();
      await captured.close();

      expect(code, 3);
      expect(err, contains('refusing to sweep'));
      expect(err, contains('M tracked.dart'));
    });

    test('--restore puts a tracked file back', () async {
      _write(root, 'tracked.dart', '// edited\n');
      final lines = <String>[];
      final code = await GateCommand(log: lines.add)
          .run(<String>['--root', root.path, 'tree-guard', '--restore']);

      expect(code, 0);
      expect(
        File('${root.path}/tracked.dart').readAsStringSync(),
        '// original\n',
      );
      expect(lines.join('\n'), contains('restored'));
    });

    test('--restore unstages before it checks out', () async {
      // A staged edit lives in the index, and `checkout -- .` copies the INDEX
      // over the work tree: without the reset first, "restore" restores the
      // edit it was asked to undo.
      _write(root, 'tracked.dart', '// staged edit\n');
      _git(root, <String>['add', 'tracked.dart']);
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--root', root.path, 'tree-guard', '--restore']);

      expect(code, 0);
      expect(
        File('${root.path}/tracked.dart').readAsStringSync(),
        '// original\n',
      );
      expect(lines.join('\n'), contains('restored'));
    });

    /// Both files tracked, so a later edit is a modification and not an
    /// untracked file the guard would also refuse.
    void commitTree() {
      _write(root, 'swept.dart', '// swept\n');
      _write(root, 'elsewhere.dart', '// elsewhere\n');
      _git(root, <String>['add', '-A']);
      _git(root, <String>['commit', '-qm', 'tree']);
    }

    test('--path passes while a change outside the slice is present', () async {
      commitTree();
      _write(root, 'elsewhere.dart', '// edited outside the sweep\n');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--root',
        root.path,
        'tree-guard',
        '--path',
        'swept.dart',
      ]);

      // A change outside the swept slice is none of the sweep's business — the
      // whole-tree guard made every unrelated edit block a sweep.
      expect(code, 0);
    });

    test('--path fails on a change inside the slice, and names it', () async {
      commitTree();
      _write(root, 'swept.dart', '// leftover mutant\n');
      final captured = _CapturedStdout();

      final code = await IOOverrides.runZoned(
        () => GateCommand(log: (_) {}).run(<String>[
          '--root',
          root.path,
          'tree-guard',
          '--path',
          'swept.dart',
        ]),
        stderr: () => captured,
      );
      final err = captured.buffer.toString();
      await captured.close();

      expect(code, 3);
      expect(err, contains('swept.dart'));
      expect(err, isNot(contains('elsewhere.dart')));
      // The hint is the half that turns a refusal into a fix.
      expect(err, contains('A leftover mutant reads as the ORIGINAL'));
      expect(err, contains('checkout -- swept.dart'));
    });

    test('--restore --path puts back only the swept slice', () async {
      commitTree();
      _write(root, 'swept.dart', '// leftover mutant\n');
      _write(root, 'elsewhere.dart', '// an author edit\n');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--root',
        root.path,
        'tree-guard',
        '--path',
        'swept.dart',
        '--restore',
      ]);

      expect(code, 0);
      expect(File('${root.path}/swept.dart').readAsStringSync(), '// swept\n');
      // The author's edit is not the guard's to throw away.
      expect(
        File('${root.path}/elsewhere.dart').readAsStringSync(),
        '// an author edit\n',
      );
    });

    test('--path ignores an untracked file under the slice', () async {
      // An untracked file is the sweep's own output, not a mutant: whole-tree
      // mode already ignores them and the scoped guard must match it.
      _write(root, 'lib/kept.dart', '// kept\n');
      _write(root, 'lib/untracked.dart', '// untracked output\n');
      _git(root, <String>['add', 'lib/kept.dart']);
      _git(root, <String>['commit', '-qm', 'lib']);

      final code = await GateCommand(log: (_) {})
          .run(<String>['--root', root.path, 'tree-guard', '--path', 'lib']);

      expect(code, 0);
    });

    test(
      '--path still fails on a modified tracked file under the slice',
      () async {
        // The fix must not over-suppress: a tracked edit inside the slice is
        // still a leftover mutant and still refuses the sweep.
        _write(root, 'lib/kept.dart', '// kept\n');
        _write(root, 'lib/untracked.dart', '// untracked output\n');
        _git(root, <String>['add', 'lib/kept.dart']);
        _git(root, <String>['commit', '-qm', 'lib']);
        _write(root, 'lib/kept.dart', '// leftover mutant\n');

        final code = await GateCommand(log: (_) {})
            .run(<String>['--root', root.path, 'tree-guard', '--path', 'lib']);

        expect(code, 3);
      },
    );

    test(
      '--restore --path restores the slice and leaves the untracked file',
      () async {
        _write(root, 'lib/kept.dart', '// kept\n');
        _write(root, 'lib/untracked.dart', '// untracked output\n');
        _git(root, <String>['add', 'lib/kept.dart']);
        _git(root, <String>['commit', '-qm', 'lib']);
        _write(root, 'lib/kept.dart', '// leftover mutant\n');

        final code = await GateCommand(log: (_) {}).run(<String>[
          '--root',
          root.path,
          'tree-guard',
          '--path',
          'lib',
          '--restore',
        ]);

        expect(code, 0);
        expect(
          File('${root.path}/lib/kept.dart').readAsStringSync(),
          '// kept\n',
        );
        // The untracked file is the sweep's output: the guard never deletes it.
        expect(File('${root.path}/lib/untracked.dart').existsSync(), isTrue);
        expect(
          File('${root.path}/lib/untracked.dart').readAsStringSync(),
          '// untracked output\n',
        );
      },
    );

    test(
      'a scoped listing names each entry, and no rename source field',
      () async {
        commitTree();
        _write(root, 'a.dart', '// a\n');
        _write(root, 'rename-me.dart', '// r\n');
        _git(root, <String>['add', '-A']);
        _git(root, <String>['commit', '-qm', 'entries']);
        _write(root, 'a.dart', '// edited a\n');
        _git(root, <String>['mv', 'rename-me.dart', 'renamed.dart']);
        final captured = _CapturedStdout();

        final code = await IOOverrides.runZoned(
          () => GateCommand(log: (_) {})
              .run(<String>['--root', root.path, 'tree-guard', '--path', '.']),
          stderr: () => captured,
        );
        final err = captured.buffer.toString();
        await captured.close();

        // `git status -z` puts a rename's source path in its own field. Read as
        // an entry it becomes a file nobody modified, so the guard reports a
        // change that does not exist.
        final named = err
            .split('\n')
            .where(
              (String line) =>
                  line.startsWith('    ') && line.contains('.dart'),
            )
            .map((String line) => line.trim())
            .toList();
        expect(code, 3);
        expect(named, <String>['a.dart', 'renamed.dart']);
      },
    );

    test('--exec restores the slice a command mutated', () async {
      commitTree();

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--root',
        root.path,
        'tree-guard',
        '--path',
        'swept.dart',
        '--exec',
        '--',
        '/bin/sh',
        '-c',
        'printf "// mutant\\n" > "${root.path}/swept.dart"',
      ]);

      expect(code, 0);
      expect(File('${root.path}/swept.dart').readAsStringSync(), '// swept\n');
    });

    test('a restore that cannot complete exits 4 and says so', () async {
      _write(root, 'sub/swept.dart', '// swept\n');
      _git(root, <String>['add', '-A']);
      _git(root, <String>['commit', '-qm', 'sub']);
      // A read-only parent is what makes `git checkout` fail in the real world
      // (a locked file, a permissions surprise on a network share).
      addTearDown(
        () => Process.runSync('chmod', <String>['-R', 'u+w', root.path]),
      );
      final lines = <String>[];
      final captured = _CapturedStdout();

      final code = await IOOverrides.runZoned(
        () => GateCommand(log: lines.add).run(<String>[
          '--root',
          root.path,
          'tree-guard',
          '--path',
          'sub',
          '--exec',
          '--',
          '/bin/sh',
          '-c',
          'printf "// mutant\\n" > "${root.path}/sub/swept.dart"; '
              'chmod a-w "${root.path}/sub"',
        ]),
        stderr: () => captured,
      );
      final err = captured.buffer.toString();
      await captured.close();

      // The sweep's verdict is worthless if the tree it left behind cannot be
      // put back: this is the exit that must never be reported as success.
      expect(code, 4);
      expect(err, contains('before the swept tree was restored'));
      expect(lines.join('\n'), contains('could not restore'));
    });

    test('--exec exits with the command status, not its own', () async {
      commitTree();

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--root',
        root.path,
        'tree-guard',
        '--exec',
        '--',
        '/bin/sh',
        '-c',
        'exit 7',
      ]);

      // The wrapped command owns the verdict; a guard that reported 0 here
      // would turn every failed sweep into a pass.
      expect(code, 7);
    });

    test('--exec refuses to start on a dirty slice', () async {
      commitTree();
      _write(root, 'swept.dart', '// leftover mutant\n');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--root',
        root.path,
        'tree-guard',
        '--path',
        'swept.dart',
        '--exec',
        '--',
        '/bin/sh',
        '-c',
        'printf ran > ran.txt',
      ]);

      expect(code, 3);
      expect(File('${root.path}/ran.txt').existsSync(), isFalse);
    });

    Future<(int, String)> usage(List<String> args) async {
      final captured = _CapturedStdout();
      final code = await IOOverrides.runZoned(
        () =>
            GateCommand(log: (_) {})
                .run(<String>['--root', root.path, ...args]),
        stderr: () => captured,
      );
      final err = captured.buffer.toString();
      await captured.close();
      return (code, err);
    }

    test('--exec without a command is usage', () async {
      final (code, err) = await usage(<String>['tree-guard', '--exec']);

      expect(code, 2);
      expect(err, contains('tree-guard --exec needs a command after --'));
    });

    test('--restore with --exec is usage', () async {
      final (code, err) = await usage(<String>[
        'tree-guard',
        '--restore',
        '--exec',
        '--',
        '/bin/sh',
        '-c',
        'exit 0',
      ]);

      expect(code, 2);
      expect(err, contains('tree-guard takes --restore or --exec, never both'));
    });

    test(
      'a positional argument is usage: the slice is named with --path',
      () async {
        final (code, err) = await usage(<String>['tree-guard', 'lib']);

        expect(code, 2);
        expect(err, contains('tree-guard takes no positional arguments'));
      },
    );
  });

  group('zmutation_gate sweep path (MG-12)', () {
    late Directory repo;
    late String gateScript;

    // The fake zuraffa_mutation_test: writes a clean report to -o and exits 0.
    final String fakeEngineSource = '''
      import 'dart:io';
      void main(List<String> args) {
        var out = '';
        var config = '';
        for (var i = 0; i < args.length; i++) {
          final a = args[i];
          if (a == '-o' || a == '--output') { out = args[++i]; }
          else if (a == '-f' || a == '--format') { i++; }
          else if (!a.startsWith('-')) { config = a; }
        }
        final dest = out.startsWith('/') ? out : '\${Directory.current.path}/\$out';
        Directory(dest).createSync(recursive: true);
        final files = RegExp(r'<file>([^<]*)</file>')
            .allMatches(File(config).readAsStringSync())
            .map((m) => m.group(1)!)
            .toList();
        final buf = StringBuffer('<testsuites><testsuite>');
        for (final f in files) {
          buf.write('<testcase classname="\$f:1" name="builtin.op.leq"/>');
        }
        buf.write('</testsuite></testsuites>');
        File('\$dest/mutation-test.xunit.xml').writeAsStringSync(buf.toString());
        exit(0);
      }
    ''';

    Future<ProcessResult> runSweep(List<String> extra) => Process.run(
      Platform.resolvedExecutable,
      ['run', gateScript, '--run', 'mutation-scope.xml', ...extra],
      workingDirectory: repo.path,
      environment: <String, String>{
        ...Platform.environment,
        'PUB_HOSTED_URL': 'https://pub.zuzu.dev',
      }..removeWhere((String k, String v) => v.isEmpty),
      includeParentEnvironment: true,
    );

    setUp(() async {
      final root = Directory.systemTemp.createTempSync('mg12_sweep_');
      repo = Directory('${root.path}/repo')..createSync();
      final fakeEngine = '${repo.path}/fake_engine';
      Directory(fakeEngine).createSync();
      File('$fakeEngine/pubspec.yaml').writeAsStringSync('''
        name: zuraffa_mutation_test
        environment:
          sdk: ^3.13.0
        executables:
          zuraffa_mutation_test: bin/zuraffa_mutation_test.dart
      ''');
      File('$fakeEngine/bin/zuraffa_mutation_test.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(fakeEngineSource);
      // The repo is the single package and depends on the fake engine, so the
      // sweep runs it as the package's zuraffa_mutation_test.
      File('${repo.path}/pubspec.yaml').writeAsStringSync('''
        name: repo
        environment:
          sdk: ^3.13.0
        dependencies:
          zuraffa_mutation_test:
            path: fake_engine
      ''');
      _write(repo, 'lib/a.dart', '// a\n');
      _write(
        repo,
        'mutation-scope.xml',
        _manifest(files: <String>['lib/a.dart']),
      );
      // The sweep tree carries its build outputs ignored, like a real repo, so
      // the one untracked file is the sweep's own output and nothing else.
      _write(repo, '.gitignore', '.dart_tool/\npubspec.lock\n');
      _git(repo, ['init', '-q']);
      _git(repo, ['config', 'user.email', 't@t']);
      _git(repo, ['config', 'user.name', 't']);
      _git(repo, ['add', '-A']);
      _git(repo, ['commit', '-qm', 'fixture']);
      gateScript = '${await _packageRoot()}/bin/zmutation_gate.dart';
      Process.runSync('dart', ['pub', 'get'], workingDirectory: repo.path);
    });

    tearDown(() {
      if (repo.existsSync()) repo.deleteSync(recursive: true);
    });

    test(
      'a sweep in a tree with one untracked file proceeds (MG-12)',
      () async {
        // The sweep writes its own untracked output; it must not refuse on it.
        // Regression for the review finding on #194: _guarded passed the
        // default includeUntracked: true, flipping the sweep path to refuse.
        _write(repo, 'untracked.txt', 'sweep output\n');

        final result = await runSweep(<String>['--allow-local-full']);

        expect(result.exitCode, 0, reason: 'stderr: ${result.stderr}');
        expect(
          result.stdout,
          isNot(contains('refusing to sweep a dirty working tree')),
          reason: 'the sweep path must not refuse on an untracked file',
        );
        expect(
          result.stderr,
          isNot(contains('refusing to sweep a dirty working tree')),
        );
        expect(
          File('${repo.path}/mutation-out/mutation-test.xunit.xml')
              .existsSync(),
          isTrue,
          reason: 'the sweep ran and wrote its report',
        );
      },
    );
  });

  group('zmutation_gate ratchet', () {
    late Directory root;
    late List<String> lines;
    late List<String> ranConfigs;
    String? lastSweepOut;

    setUp(() {
      root = Directory.systemTemp.createTempSync('ratchet_subcommand_');
      lines = <String>[];
      ranConfigs = <String>[];
      _write(root, 'lib/src/kept.dart', '// kept\n');
      _write(
        root,
        'mutation-scope.xml',
        _manifest(files: <String>['lib/src/kept.dart']),
      );
      _write(
        root,
        'mutation-sweep-backlog.txt',
        'lib/src/cheap.dart\tslow\nlib/src/heavy.dart\tslow\n',
      );
      _write(root, 'mutation-weights.txt', 'lib/src/kept.dart 3\n');
      _write(
        root,
        'test/mutation_scope_inventory_test.dart',
        'const int mutationBacklogBudget = 2;\n',
      );
      _git(root, <String>['init', '-q']);
      _git(root, <String>['config', 'user.email', 't@t']);
      _git(root, <String>['config', 'user.name', 't']);
      _git(root, <String>['add', '-A']);
      _git(root, <String>['commit', '-qm', 'fixture']);
    });

    tearDown(() {
      // Idempotent: a nested group may re-point `root` at a subdirectory of a
      // container it removes itself.
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    /// One killed mutant per counted mutant, for every `<file>` in [config].
    String report(Map<String, int> mass, String config) {
      final files = _configFiles(config);
      final rows = StringBuffer('<testsuites><testsuite>');
      for (final file in files) {
        for (var i = 0; i < (mass[file] ?? 1); i += 1) {
          rows.write(
            '<testcase classname="${_attrEscape(file)}:${i + 1}"'
            ' name="builtin.op.leq">'
            '<failure type="undetected">Original line: int x = 1;'
            '\nMutation: int x = 2;</failure></testcase>',
          );
        }
      }
      rows.write('</testsuite></testsuites>');
      return rows.toString();
    }

    /// Killed (or surviving) rows for every `<file>` of [config].
    ///
    /// The config is read as swept, so a translated entry comes back in the
    /// sweep's spelling and the gate is the one that maps it to the manifest's.
    String sweepRows(String config, {bool survive = false}) {
      final rows = StringBuffer('<testsuites><testsuite>');
      for (final file in _configFiles(config)) {
        rows.write(
          '<testcase classname="${_attrEscape(file)}:1"'
          ' name="builtin.op.leq">',
        );
        if (survive) {
          rows.write('<failure type="undetected">survived</failure>');
        }
        rows.write('</testcase>');
      }
      rows.write('</testsuite></testsuites>');
      return rows.toString();
    }

    Future<(int, List<String>, String)> ratchet(
      List<String> extra, {
      Map<String, int> mass = const <String, int>{},
      bool survivor = false,
      int censusExit = 0,
      bool writeCensusReport = true,
      int reweighExit = 0,
      bool writeSweepReport = true,
      bool mutateTracked = false,
      bool throwSweep = false,
      String? mutatePath,
      int sweepExit = 0,
      bool sweepKillsConfig = false,
      bool sweepSurvivesConfig = false,
      // An exact XML body the sweep writes instead of the default/survivor XML.
      String? sweepXml,
      // An exact JSON body the sweep writes as mutation-test-report.json instead
      // of any XML (issue 122: the ratchet must read the structured report).
      String? sweepJson,
      // Stage the mutated batch file with `git add` during the sweep, so the
      // restore must `git reset` the index before `checkout` (issue 122).
      bool stageMutation = false,
    }) async {
      var dryCalls = 0;
      final captured = _CapturedStdout();
      final command = GateCommand(
        log: lines.add,
        drySweepRunner: (String config, String out, String package) async {
          dryCalls += 1;
          final source = File(config).readAsStringSync();
          ranConfigs.add(source);
          XmlDocument.parse(source);
          if (dryCalls > 1) {
            if (reweighExit != 0) return reweighExit;
            Directory(out).createSync(recursive: true);
            File('$out/mutation-test.xunit.xml')
                .writeAsStringSync(report(mass, source));
            return 0;
          }
          if (!writeCensusReport) return censusExit;
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml')
              .writeAsStringSync(report(mass, source));
          return censusExit;
        },
        sweepRunner: (String config, String out, String package) async {
          lastSweepOut = out;
          final source = File(config).readAsStringSync();
          ranConfigs.add(source);
          XmlDocument.parse(source);
          if (mutateTracked) {
            File('${root.path}/lib/src/kept.dart')
                .writeAsStringSync('// mutated\n');
          }
          if (mutatePath != null) {
            File('${root.path}/$mutatePath').writeAsStringSync('// mutated\n');
          }
          if (throwSweep) throw StateError('sweep died');
          if (stageMutation) {
            // Stage the mutation so the restore must reset the index before
            // `checkout`, otherwise the checkout would restore the staged
            // mutation instead of the committed one (issue 122).
            if (mutateTracked) {
              Process.runSync('git', <String>[
                'add',
                '--',
                'lib/src/kept.dart',
              ], workingDirectory: root.path);
            }
            if (mutatePath != null) {
              Process.runSync('git', <String>[
                'add',
                '--',
                mutatePath,
              ], workingDirectory: root.path);
            }
          }
          Directory(out).createSync(recursive: true);
          if (sweepJson != null) {
            File('$out/mutation-test-report.json').writeAsStringSync(sweepJson);
            return sweepExit;
          }
          if (sweepXml != null) {
            File('$out/mutation-test.xunit.xml').writeAsStringSync(sweepXml);
            return sweepExit;
          }
          if (!writeSweepReport) return sweepExit;
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            survivor
                ? '<testsuites><testsuite>'
                      '<testcase classname="lib/src/cheap.dart:1" name="builtin.op.leq">'
                      '<failure type="undetected">survived</failure>'
                      '</testcase></testsuite></testsuites>'
                : sweepSurvivesConfig
                ? sweepRows(source, survive: true)
                : sweepKillsConfig
                ? sweepRows(source)
                : '<testsuites><testsuite>'
                      '<testcase classname="lib/src/cheap.dart:1" name="builtin.op.leq"/>'
                      '</testsuite></testsuites>',
          );
          return sweepExit;
        },
      );
      final code = await IOOverrides.runZoned(
        () => command.run(<String>['--root', root.path, 'ratchet', ...extra]),
        stderr: () => captured,
      );
      final err = captured.buffer.toString();
      await captured.close();
      return (code, lines, err);
    }

    test('an empty backlog is a no-op', () async {
      _write(root, 'mutation-sweep-backlog.txt', '# nothing left\n');

      final (code, output, _) = await ratchet(<String>[]);

      expect(code, 0);
      expect(output.join('\n'), contains('backlog is empty'));
    });

    test(
      'a gate-owned --engine-arg is a usage error, not a crash (MG-04)',
      () async {
        final captured = _CapturedStdout();
        Object? thrown;
        var code = -1;
        try {
          code = await IOOverrides.runZoned(
            () => GateCommand(
              log: lines.add,
            ).run(<String>['--root', root.path, '--engine-arg=-d', 'ratchet']),
            stderr: () => captured,
          );
        } on FormatException catch (error) {
          thrown = error;
        }
        expect(
          thrown,
          isNull,
          reason:
              'ratchet must catch the gate-owned --engine-arg refusal and '
              'answer the usage exit like exclusions and measure do: $thrown',
        );
        expect(code, 2, reason: captured.buffer.toString());
        expect(captured.buffer.toString(), isNotEmpty);
        await captured.close();
      },
    );

    test('a missing registry is a usage error', () async {
      File('${root.path}/mutation-sweep-backlog.txt').deleteSync();

      final (code, _, _) = await ratchet(<String>[]);

      expect(code, 2);
    });

    test('a malformed --max-files is a usage error', () async {
      final (code, _, err) = await ratchet(<String>['--max-files', '0']);

      expect(code, 2);
      expect(err, contains('--max-files needs a positive number'));
    });

    test('--dry-run picks the cheapest batch and changes nothing', () async {
      final manifestBefore = File('${root.path}/mutation-scope.xml')
          .readAsStringSync();

      final (code, output, _) = await ratchet(
        <String>['--dry-run', '--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5, 'lib/src/heavy.dart': 20},
      );

      expect(code, 0);
      expect(output.join('\n'), contains('5\tlib/src/cheap.dart'));
      expect(output.join('\n'), isNot(contains('lib/src/heavy.dart')));
      expect(
        File('${root.path}/mutation-scope.xml').readAsStringSync(),
        manifestBefore,
      );
      expect(
        File('${root.path}/mutation-sweep-backlog.txt').readAsStringSync(),
        contains('lib/src/cheap.dart'),
      );
    });

    test('a clean batch promotes the file and lowers the budget', () async {
      final (code, output, _) = await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5, 'lib/src/heavy.dart': 20},
      );

      expect(code, 0);
      expect(
        File('${root.path}/mutation-scope.xml').readAsStringSync(),
        contains('<file>lib/src/cheap.dart</file>'),
      );
      expect(
        File('${root.path}/mutation-sweep-backlog.txt').readAsStringSync(),
        isNot(contains('lib/src/cheap.dart')),
      );
      expect(
        File('${root.path}/test/mutation_scope_inventory_test.dart')
            .readAsStringSync(),
        contains('const int mutationBacklogBudget = 1;'),
      );
      expect(
        File('${root.path}/mutation-weights.txt').readAsStringSync(),
        contains('lib/src/cheap.dart 5'),
      );
      expect(
        ranConfigs[0].split('\n').first,
        '<?xml version="1.0" encoding="UTF-8"?>',
      );
      final census = XmlDocument.parse(ranConfigs[0]);
      expect(census.findAllElements('command').single.innerText, 'true');
      final batch = XmlDocument.parse(ranConfigs.last);
      final command = batch.findAllElements('command').single;
      // Issue 206: the batch command is narrowed to the import-selected suite
      // instead of the scope's full-suite command.
      expect(command.getAttribute('select-tests'), 'imports');
      expect(command.innerText, 'dart test {tests}');
      expect(command.getAttribute('working-directory'), root.path);
      expect(output.join('\n'), contains('batch (mutants, file):'));
      expect(output.join('\n'), contains('mutationBacklogBudget lowered to 1'));
      expect(output.join('\n'), contains('batch landed cleanly'));
      expect(
        lastSweepOut,
        '${root.path}/mutation-out',
        reason: 'the sweep report is read from <root>/mutation-out',
      );
    });

    test('a promoted batch manifest narrows the test command to the importing '
        'suites (issue 206)', () async {
      final (code, _, _) = await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5, 'lib/src/heavy.dart': 20},
      );

      expect(code, 0);
      // The batch is the promoted file only: the manifest is narrow in
      // <files>, not just the command.
      final batch = XmlDocument.parse(ranConfigs.last);
      expect(
        batch
            .findAllElements('file')
            .map((XmlElement e) => e.innerText)
            .toList(),
        <String>['lib/src/cheap.dart'],
      );
      // The test command carries the import selection and the {tests}
      // placeholder, so the batch no longer runs the scope's full-suite
      // command once per mutant. The other attributes ride along untouched.
      final commands = batch.findAllElements('command');
      expect(commands, hasLength(1));
      final command = commands.single;
      expect(command.getAttribute('select-tests'), 'imports');
      expect(command.innerText, contains('dart test'));
      expect(command.innerText, contains('{tests}'));
      expect(command.getAttribute('expected-return'), '0');
      expect(command.getAttribute('working-directory'), root.path);
      // The full-scope census manifest is NOT narrowed: it is still the
      // never-runs `true` command over the whole backlog, so a non-ratchet
      // full-scope sweep keeps today's full-suite manifest.
      expect(ranConfigs.first, isNot(contains('{tests}')));
      expect(ranConfigs.first, isNot(contains('select-tests')));
      final census = XmlDocument.parse(ranConfigs.first);
      expect(census.findAllElements('command').single.innerText, 'true');
      expect(
        census
            .findAllElements('file')
            .map((XmlElement e) => e.innerText)
            .toList(),
        containsAll(<String>['lib/src/cheap.dart', 'lib/src/heavy.dart']),
      );
    });

    test('a promoted batch manifest narrows only the test command and leaves '
        'a non-test command whole (issue 206)', () async {
      // Two-command scope: a compile leg and the test leg. #207 claimed a
      // non-test command is left as the scope wrote it but no fixture covered
      // that branch — this is the covering fixture. The compile leg is not a
      // `dart test` command, so `_isDartTestCommand` must leave it whole.
      _write(
        root,
        'mutation-scope.xml',
        '<mutations version="1.2">\n'
            '  <files>\n'
            '    <file>lib/src/kept.dart</file>\n'
            '  </files>\n'
            '  <commands>\n'
            '    <command group="test" expected-return="0">'
            'dart compile exe bin/main.dart -o out/main</command>\n'
            '    <command group="test" expected-return="0">dart test</command>\n'
            '  </commands>\n'
            '</mutations>\n',
      );

      final (code, _, _) = await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5, 'lib/src/heavy.dart': 20},
      );

      expect(code, 0);
      final batch = XmlDocument.parse(ranConfigs.last);
      final commands = batch.findAllElements('command');
      expect(commands, hasLength(2));
      // The compile leg is NOT narrowed: same body, no import selection, no
      // {tests} placeholder — it runs whole for the batch. Its
      // working-directory is repointed at the root like every command.
      final compile = commands.first;
      expect(compile.innerText, 'dart compile exe bin/main.dart -o out/main');
      expect(compile.getAttribute('select-tests'), isNull);
      expect(compile.innerText, isNot(contains('{tests}')));
      expect(compile.getAttribute('working-directory'), root.path);
      // The test leg IS narrowed: import selection + the {tests} placeholder.
      final testCommand = commands.last;
      expect(testCommand.getAttribute('select-tests'), 'imports');
      expect(testCommand.innerText, 'dart test {tests}');
      expect(testCommand.getAttribute('working-directory'), root.path);
      // The census manifest is untouched: still the never-runs `true` command.
      final census = XmlDocument.parse(ranConfigs.first);
      expect(census.findAllElements('command').single.innerText, 'true');
    });

    test('a survivor reverts the batch, restores the tree and fails', () async {
      final manifestBefore = File('${root.path}/mutation-scope.xml')
          .readAsStringSync();
      final registryBefore = File('${root.path}/mutation-sweep-backlog.txt')
          .readAsStringSync();
      final weightsBefore = File('${root.path}/mutation-weights.txt')
          .readAsStringSync();

      final (code, _, err) = await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5, 'lib/src/heavy.dart': 20},
        survivor: true,
        mutateTracked: true,
      );

      expect(code, 1);
      expect(
        File('${root.path}/mutation-scope.xml').readAsStringSync(),
        manifestBefore,
      );
      expect(
        File('${root.path}/mutation-sweep-backlog.txt').readAsStringSync(),
        registryBefore,
      );
      expect(
        File('${root.path}/mutation-weights.txt').readAsStringSync(),
        weightsBefore,
      );
      expect(
        File('${root.path}/lib/src/kept.dart').readAsStringSync(),
        '// kept\n',
      );
      expect(
        File('${root.path}/mutation-ratchet-survivors.md').readAsStringSync(),
        contains('File: lib/src/cheap.dart'),
      );
      expect(err, contains('survivors'));
    });

    test(
      'a revert deletes weights the run created when none existed',
      () async {
        // The run starts with no weights table at all: the re-measure writes
        // one before the sweep, and the revert must not leave a file the run
        // invented behind (a tracked-absent backup is null, so a restore that
        // only writes non-null backups would strand it).
        File('${root.path}/mutation-weights.txt').deleteSync();
        _git(root, <String>['add', '-A']);
        _git(root, <String>['commit', '-qm', 'drop the weights table']);

        final (code, _, err) = await ratchet(
          <String>['--budget', '10'],
          mass: <String, int>{
            'lib/src/cheap.dart': 5,
            'lib/src/heavy.dart': 20,
          },
          survivor: true,
          mutateTracked: true,
        );

        expect(code, 1);
        expect(err, contains('survivors'));
        expect(
          File('${root.path}/mutation-weights.txt').existsSync(),
          isFalse,
          reason: 'the revert must delete a weights table the run created',
        );
        expect(
          File('${root.path}/lib/src/kept.dart').readAsStringSync(),
          '// kept\n',
        );
      },
    );

    test('a sweep that wrote no report is a finding, not a pass', () async {
      final (code, _, _) = await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5},
        writeSweepReport: false,
      );

      expect(code, 1);
      expect(
        File('${root.path}/mutation-ratchet-survivors.md').readAsStringSync(),
        contains('MISSING REPORT'),
      );
    });

    test('a stale report in mutation-out is not graded', () async {
      final stale = Directory('${root.path}/mutation-out')..createSync();
      File('${stale.path}/mutation-test.xunit.xml').writeAsStringSync(
        '<testsuites><testsuite>'
        '<testcase classname="lib/src/cheap.dart:1" name="builtin.op.leq"/>'
        '</testsuite></testsuites>',
      );

      final (code, _, _) = await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5},
        writeSweepReport: false,
      );

      expect(code, 1);
      expect(
        File('${root.path}/mutation-ratchet-survivors.md').readAsStringSync(),
        contains('MISSING REPORT'),
      );
    });

    test('a sweep that throws still restores the tree', () async {
      await expectLater(
        ratchet(
          <String>['--budget', '10'],
          mass: <String, int>{'lib/src/cheap.dart': 5},
          mutateTracked: true,
          throwSweep: true,
        ),
        throwsA(isA<StateError>()),
      );
      expect(
        File('${root.path}/lib/src/kept.dart').readAsStringSync(),
        '// kept\n',
      );
    });

    test('a census that wrote no weights is a configuration error', () async {
      final (code, _, err) = await ratchet(
        <String>[],
        censusExit: 1,
        writeCensusReport: false,
      );

      expect(code, 2);
      expect(err, contains('census failed'));
    });

    test('a failed re-measure reverts the batch', () async {
      final manifestBefore = File('${root.path}/mutation-scope.xml')
          .readAsStringSync();
      final registryBefore = File('${root.path}/mutation-sweep-backlog.txt')
          .readAsStringSync();

      final (code, _, err) = await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5},
        reweighExit: 1,
      );

      expect(code, 1);
      expect(err, contains('could not re-measure'));
      expect(
        File('${root.path}/mutation-scope.xml').readAsStringSync(),
        manifestBefore,
      );
      expect(
        File('${root.path}/mutation-sweep-backlog.txt').readAsStringSync(),
        registryBefore,
      );
    });

    test('an inventory without the budget constant fails', () async {
      _write(
        root,
        'test/mutation_scope_inventory_test.dart',
        '// no constant here\n',
      );

      final (code, _, err) = await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5},
      );

      expect(code, 1);
      expect(err, contains('no mutationBacklogBudget'));
    });

    test(
      'an ampersand in the root stays inside the emitted manifests',
      () async {
        // `&` is illegal raw inside an XML attribute: the emitted census
        // manifest spells the working directory with it, so it must carry
        // the escaped value or refuse the whole config. The batch manifest
        // is built only in the non-dry-run sweep, so this dry-run pin
        // covers the census alone.
        final parent = root.parent.path;
        final previous = root.uri.pathSegments.where((s) => s.isNotEmpty).last;
        final renamed = Directory('$parent/ratchet_sub_a&p_$previous');
        root.renameSync(renamed.path);
        root = renamed;

        final (code, _, err) = await ratchet(
          <String>['--dry-run', '--budget', '10'],
          mass: <String, int>{'lib/src/cheap.dart': 5},
        );

        expect(code, 0);
        expect(err, isEmpty);
        expect(
          ranConfigs.first,
          contains('&amp;'),
          reason: 'census manifest must carry the escaped root',
        );
      },
    );

    test('a lone file over budget is still promoted', () async {
      _write(root, 'mutation-sweep-backlog.txt', 'lib/src/cheap.dart\tslow\n');

      final (_, output, _) = await ratchet(
        <String>['--dry-run', '--budget', '5'],
        mass: <String, int>{'lib/src/cheap.dart': 100},
      );

      expect(output.join('\n'), contains('100\tlib/src/cheap.dart'));
    });

    test('the accumulated mass decides, not the last file', () async {
      _write(
        root,
        'mutation-sweep-backlog.txt',
        'lib/src/aaa.dart\tslow\nlib/src/bbb.dart\tslow\nlib/src/ccc.dart\tslow\n',
      );

      final (_, output, _) = await ratchet(
        <String>['--dry-run', '--budget', '8', '--max-files', '3'],
        mass: <String, int>{
          'lib/src/aaa.dart': 3,
          'lib/src/bbb.dart': 3,
          'lib/src/ccc.dart': 5,
        },
      );

      expect(output.join('\n'), contains('lib/src/bbb.dart'));
      expect(output.join('\n'), isNot(contains('lib/src/ccc.dart')));
    });

    test('a file that fits exactly the budget is promoted', () async {
      final (_, output, _) = await ratchet(
        <String>['--dry-run', '--budget', '6'],
        mass: <String, int>{'lib/src/cheap.dart': 3, 'lib/src/heavy.dart': 3},
      );

      expect(output.join('\n'), contains('lib/src/heavy.dart'));
    });

    test('the lightest file is chosen even when it sorts last', () async {
      _write(
        root,
        'mutation-sweep-backlog.txt',
        'lib/src/aaa.dart\tslow\nlib/src/zzz.dart\tslow\n',
      );

      final (_, output, _) = await ratchet(
        <String>['--dry-run', '--max-files', '1', '--budget', '100'],
        mass: <String, int>{'lib/src/aaa.dart': 20, 'lib/src/zzz.dart': 5},
      );

      expect(output.join('\n'), contains('5\tlib/src/zzz.dart'));
    });

    test('--max-files bounds the batch', () async {
      final (_, output, _) = await ratchet(
        <String>['--dry-run', '--max-files', '1', '--budget', '100'],
        mass: <String, int>{'lib/src/cheap.dart': 3, 'lib/src/heavy.dart': 3},
      );

      expect(RegExp(r'\tlib/src/').allMatches(output.join('\n')).length, 1);
    });

    test('a 0-mutant file never enters the batch, even when it sorts first', () async {
      // Issue 177: a re-export barrel has 0 mutants by construction. The old
      // batch took the first --max-files entries of the mass order, so three
      // 0-mutant barrels filled the batch ahead of the mutant-bearing file and
      // the mutant sat off the end of the window. The batch must skip 0-mutant
      // files and promote the mutants instead.
      _write(
        root,
        'mutation-sweep-backlog.txt',
        'lib/src/zero1.dart\tbarrel\n'
            'lib/src/zero2.dart\tbarrel\n'
            'lib/src/zero3.dart\tbarrel\n'
            'lib/src/cheap.dart\treal\n',
      );
      for (final file in <String>['zero1', 'zero2', 'zero3', 'cheap']) {
        _write(root, 'lib/src/$file.dart', '// $file\n');
      }

      final (code, output, _) = await ratchet(
        <String>['--dry-run', '--budget', '100', '--max-files', '3'],
        mass: <String, int>{
          'lib/src/zero1.dart': 0,
          'lib/src/zero2.dart': 0,
          'lib/src/zero3.dart': 0,
          'lib/src/cheap.dart': 5,
        },
      );

      expect(code, 0);
      final batchPaths = output
          .where((line) => line.contains('\tlib/src/'))
          .map((line) => line.split('\t').last)
          .toList();
      // Exactly the mutant-bearing file: the three 0-mutant barrels are
      // skipped, not promoted, and do not crowd cheap.dart out of the window.
      expect(batchPaths, <String>['lib/src/cheap.dart']);
    });

    test(
      'an all-0-mutant backlog exits non-zero with a diagnosis and no report',
      () async {
        _write(
          root,
          'mutation-sweep-backlog.txt',
          'lib/src/zero1.dart\tbarrel\nlib/src/zero2.dart\tbarrel\n',
        );
        _write(root, 'lib/src/zero1.dart', '// barrel\n');
        _write(root, 'lib/src/zero2.dart', '// barrel\n');

        final (code, _, err) = await ratchet(
          <String>['--budget', '10', '--max-files', '2'],
          mass: <String, int>{'lib/src/zero1.dart': 0, 'lib/src/zero2.dart': 0},
          sweepXml: '<testsuites><testsuite></testsuite></testsuites>',
        );

        expect(code, 1);
        expect(err, contains('batch has no mutants'));
        expect(
          File('${root.path}/mutation-ratchet-survivors.md').existsSync(),
          isFalse,
          reason:
              'an all-0 batch must not write a survivors report (issue 177)',
        );
        // Nothing promoted: the backlog still holds both barrels.
        expect(
          File('${root.path}/mutation-sweep-backlog.txt').readAsStringSync(),
          contains('lib/src/zero1.dart'),
        );
      },
    );

    test(
      'a normal mutant batch still promotes every mutant (no behaviour change)',
      () async {
        _write(
          root,
          'mutation-sweep-backlog.txt',
          'lib/src/cheap.dart\tslow\nlib/src/heavy.dart\tslow\n',
        );

        final (code, output, _) = await ratchet(
          <String>['--dry-run', '--budget', '100', '--max-files', '2'],
          mass: <String, int>{
            'lib/src/cheap.dart': 5,
            'lib/src/heavy.dart': 20,
          },
        );

        expect(code, 0);
        final batchPaths = output
            .where((line) => line.contains('\tlib/src/'))
            .map((line) => line.split('\t').last)
            .toList();
        expect(batchPaths.length, 2);
        expect(batchPaths, contains('lib/src/cheap.dart'));
        expect(batchPaths, contains('lib/src/heavy.dart'));
      },
    );

    test('--inventory finds the budget constant outside test/', () async {
      // codegen keeps its inventory test at `test/release/`; the constant it
      // lowers is the same constant, wherever the file sits.
      _write(
        root,
        'test/release/mutation_scope_inventory_test.dart',
        'const int mutationBacklogBudget = 5;\n',
      );

      final (code, _, _) = await ratchet(
        <String>[
          '--inventory',
          'test/release/mutation_scope_inventory_test.dart',
          '--max-files',
          '1',
          '--budget',
          '10',
        ],
        mass: <String, int>{'lib/src/cheap.dart': 5},
      );

      expect(code, 0);
      // One of the two registry rows drained, so the constant names the one
      // that is left — in the file `--inventory` names.
      expect(
        File('${root.path}/test/release/mutation_scope_inventory_test.dart')
            .readAsStringSync(),
        contains('const int mutationBacklogBudget = 1;'),
      );
      // The default location is untouched: the option moved the constant, it
      // did not write to both.
      expect(
        File('${root.path}/test/mutation_scope_inventory_test.dart')
            .readAsStringSync(),
        contains('const int mutationBacklogBudget = 2;'),
      );
    });

    test('--registry names the backlog, wherever a repo keeps it', () async {
      // codegen's registry is `mutation-scope-exempt.txt`; the point of the
      // option is that it does not need a copy of this command to read it.
      _write(
        root,
        'mutation-scope-exempt.txt',
        'lib/src/cheap.dart\truns a compiler\n',
      );
      _write(root, 'mutation-sweep-backlog.txt', '');

      final (_, output, _) = await ratchet(
        <String>[
          '--dry-run',
          '--registry',
          'mutation-scope-exempt.txt',
          '--budget',
          '10',
        ],
        mass: <String, int>{'lib/src/cheap.dart': 5},
      );

      expect(output.join('\n'), contains('5\tlib/src/cheap.dart'));
    });

    test('a registry that is not there is usage, naming the file', () async {
      final (code, _, err) = await ratchet(<String>[
        '--registry',
        'absent-registry.txt',
      ]);

      expect(code, 2);
      expect(err, contains('no registry at absent-registry.txt'));
    });

    test('a row already in the scope is not added twice', () async {
      _write(root, 'mutation-sweep-backlog.txt', 'lib/src/kept.dart\tslow\n');

      final (code, _, _) = await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/kept.dart': 2},
      );

      expect(code, 0);
      expect(
        RegExp('<file>lib/src/kept.dart</file>')
            .allMatches(
              File('${root.path}/mutation-scope.xml').readAsStringSync(),
            )
            .length,
        1,
      );
    });

    test('a run leaves no temporary work directory behind', () async {
      final before = Directory.systemTemp
          .listSync()
          .map((FileSystemEntity e) => e.path)
          .where((String path) => path.contains('mutation_ratchet_'))
          .toSet();

      await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5},
      );

      final after = Directory.systemTemp
          .listSync()
          .map((FileSystemEntity e) => e.path)
          .where((String path) => path.contains('mutation_ratchet_'))
          .toSet();
      expect(after.difference(before), isEmpty);
    });

    Future<String> batchWorkingDirectory(String declared) async {
      _write(
        root,
        'mutation-scope.xml',
        '<mutations version="1.2">\n'
            '  <files>\n'
            '    <file>lib/src/kept.dart</file>\n'
            '  </files>\n'
            '  <commands>\n'
            '    <command group="test" expected-return="0" '
            'working-directory="$declared">dart test</command>\n'
            '  </commands>\n'
            '</mutations>\n',
      );
      _git(root, <String>['add', '-A']);
      _git(root, <String>['commit', '-qm', 'working-directory $declared']);
      ranConfigs = <String>[];

      final (code, _, _) = await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5},
      );

      expect(code, 0);
      expect(
        RegExp('working-directory').allMatches(ranConfigs.last).length,
        1,
        reason: 'the declared attribute is replaced, never duplicated',
      );
      return XmlDocument.parse(ranConfigs.last)
          .findAllElements('command')
          .first
          .getAttribute('working-directory')!;
    }

    test('a declared working-directory is rewritten to this package', () async {
      expect(await batchWorkingDirectory('.'), root.path);
    });

    test('an empty working-directory is rewritten too', () async {
      expect(await batchWorkingDirectory(''), root.path);
    });

    group('a swept ledger is the queue', () {
      /// The ledger row for [entry]: the ledger stores repo-root-relative paths.
      ///
      /// This group's root is the git top-level (setUp inits it), so the fixed
      /// `_repoTarget` yields the entry itself — the old helper prepended the
      /// directory name, which the issue-122 fix removed. The nested
      /// `packages/foo` case (prefix kept) and the repo-root case (no prefix)
      /// are covered by their own tests in the issue-122 group.
      String row(String entry) => entry;

      String ledger() =>
          File('${root.path}/mutation-swept.txt').readAsStringSync();

      test('L1: a scoped file the ledger does not name is queued', () async {
        _write(
          root,
          'mutation-scope.xml',
          _manifest(files: <String>['lib/src/kept.dart', 'lib/src/fresh.dart']),
        );
        _write(root, 'lib/src/fresh.dart', '// fresh\n');
        _write(
          root,
          'mutation-swept.txt',
          '# already graded\n${row('lib/src/kept.dart')}\n',
        );
        _write(root, 'mutation-sweep-backlog.txt', '');

        final (_, output, _) = await ratchet(
          <String>[
            '--dry-run',
            '--swept',
            'mutation-swept.txt',
            '--budget',
            '10',
          ],
          mass: <String, int>{'lib/src/fresh.dart': 4},
        );

        expect(output.join('\n'), contains('4\tlib/src/fresh.dart'));
        expect(output.join('\n'), isNot(contains('lib/src/kept.dart')));
      });

      test(
        'L2: a clean batch appends itself to the ledger, comments kept',
        () async {
          _write(
            root,
            'mutation-scope.xml',
            _manifest(
              files: <String>['lib/src/kept.dart', 'lib/src/fresh.dart'],
            ),
          );
          _write(root, 'lib/src/fresh.dart', '// fresh\n');
          // An existing row and a comment: the append must keep both, and the
          // count it reports must ignore the comment.
          _write(
            root,
            'mutation-swept.txt',
            '# graded so far\n${row('lib/src/old.dart')}\n',
          );
          _write(root, 'mutation-sweep-backlog.txt', '');

          final (code, output, _) = await ratchet(
            <String>['--swept', 'mutation-swept.txt', '--budget', '10'],
            mass: <String, int>{
              'lib/src/kept.dart': 1,
              'lib/src/fresh.dart': 1,
            },
          );

          expect(code, 0);
          final written = ledger();
          expect(written, startsWith('# graded so far\n'));
          expect(written, contains('${row('lib/src/fresh.dart')}\n'));
          expect(written, contains('${row('lib/src/kept.dart')}\n'));
          // A row that was already there is evidence, so an append never
          // rewrites the ledger down to this batch.
          expect(written, contains('${row('lib/src/old.dart')}\n'));
          // What it drained, and into which ledger: the package prefix is
          // computed once, behind this message, so the message pins it.
          expect(
            output.join('\n'),
            contains('2 file(s) joined mutation-swept.txt'),
          );
          expect(output.join('\n'), contains('1 file(s) already graded'));
        },
      );

      test('L3: a survivor batch leaves the ledger untouched', () async {
        _write(
          root,
          'mutation-scope.xml',
          _manifest(files: <String>['lib/src/kept.dart', 'lib/src/fresh.dart']),
        );
        _write(root, 'lib/src/fresh.dart', '// fresh\n');
        _write(root, 'mutation-swept.txt', '# graded so far\n');
        _write(root, 'mutation-sweep-backlog.txt', '');
        final before = ledger();

        final (code, _, _) = await ratchet(
          <String>['--swept', 'mutation-swept.txt', '--budget', '10'],
          mass: <String, int>{'lib/src/kept.dart': 1, 'lib/src/fresh.dart': 1},
          survivor: true,
        );

        expect(code, 1);
        expect(ledger(), before);
      });

      test('L4: --dry-run appends nothing', () async {
        _write(
          root,
          'mutation-scope.xml',
          _manifest(files: <String>['lib/src/kept.dart', 'lib/src/fresh.dart']),
        );
        _write(root, 'lib/src/fresh.dart', '// fresh\n');
        _write(root, 'mutation-swept.txt', '# graded so far\n');
        _write(root, 'mutation-sweep-backlog.txt', '');
        final before = ledger();

        final (code, _, _) = await ratchet(
          <String>[
            '--dry-run',
            '--swept',
            'mutation-swept.txt',
            '--budget',
            '10',
          ],
          mass: <String, int>{'lib/src/fresh.dart': 1},
        );

        expect(code, 0);
        expect(ledger(), before);
      });

      test('L5: a missing ledger is usage, exit 2', () async {
        final (code, _, err) = await ratchet(<String>[
          '--swept',
          'absent-ledger.txt',
        ]);

        expect(code, 2);
        expect(err, contains('no swept ledger at absent-ledger.txt'));
      });

      test(
        'L6: a sibling package entry lands as the sibling, not under ../',
        () async {
          _write(
            root,
            'mutation-scope.xml',
            _manifest(
              files: <String>[
                'lib/src/kept.dart',
                '../sibling/lib/src/shared.dart',
              ],
            ),
          );
          _write(root, 'mutation-swept.txt', '# graded so far\n');
          _write(root, 'mutation-sweep-backlog.txt', '');

          final (code, _, _) = await ratchet(
            <String>['--swept', 'mutation-swept.txt', '--budget', '10'],
            mass: <String, int>{
              'lib/src/kept.dart': 1,
              '../sibling/lib/src/shared.dart': 1,
            },
          );

          expect(code, 0);
          final written = ledger();
          expect(written, contains('sibling/lib/src/shared.dart\n'));
          expect(written, isNot(contains('../')));
        },
      );

      test('L8: a ledger batch lowers the constant it was told to lower', () async {
        _write(
          root,
          'mutation-scope.xml',
          _manifest(files: <String>['lib/src/kept.dart', 'lib/src/fresh.dart']),
        );
        _write(root, 'lib/src/fresh.dart', '// fresh\n');
        _write(root, 'mutation-swept.txt', '# graded so far\n');
        _write(root, 'mutation-sweep-backlog.txt', '');
        _write(
          root,
          'test/mutation_scope_inventory_test.dart',
          'const int mutationBacklogBudget = 0;\n'
              'const int mutationUngradedBudget = 9;\n',
        );

        final (code, _, _) = await ratchet(
          <String>[
            '--swept',
            'mutation-swept.txt',
            '--budget-constant',
            'mutationUngradedBudget',
            '--budget',
            '10',
          ],
          mass: <String, int>{'lib/src/kept.dart': 1, 'lib/src/fresh.dart': 1},
        );

        expect(code, 0);
        final inventory = File(
          '${root.path}/test/mutation_scope_inventory_test.dart',
        ).readAsStringSync();
        // The ledger's own ceiling counts scoped-but-ungraded files: both were
        // graded by this batch, so it reaches 0 — and the backlog constant is
        // not the number this queue measures.
        expect(inventory, contains('const int mutationUngradedBudget = 0;'));
        expect(inventory, contains('const int mutationBacklogBudget = 0;'));
      });

      test(
        'L9: a constant that is not declared fails, naming the constant',
        () async {
          _write(
            root,
            'mutation-scope.xml',
            _manifest(files: <String>['lib/src/kept.dart']),
          );
          _write(root, 'mutation-swept.txt', '# graded so far\n');
          _write(root, 'mutation-sweep-backlog.txt', '');

          final (code, _, err) = await ratchet(
            <String>[
              '--swept',
              'mutation-swept.txt',
              '--budget-constant',
              'mutationUngradedBudget',
              '--budget',
              '10',
            ],
            mass: <String, int>{'lib/src/kept.dart': 1},
          );

          expect(code, 1);
          expect(err, contains('no mutationUngradedBudget constant to lower'));
        },
      );

      test('L9b: a dotted budget constant is matched literally, never as a '
          'regex wildcard (MG-13)', () async {
        // `RegExp('const int foo.bar = \\d+;')` matches fooXbar: the dot
        // is a wildcard. The ratchet then rewrites a constant it was never
        // asked to lower and reports success.
        _write(
          root,
          'mutation-scope.xml',
          _manifest(files: <String>['lib/src/kept.dart']),
        );
        _write(root, 'mutation-swept.txt', '# graded so far\n');
        _write(root, 'mutation-sweep-backlog.txt', '');
        _write(
          root,
          'test/mutation_scope_inventory_test.dart',
          'const int fooXbar = 5;\n',
        );
        final before = File(
          '${root.path}/test/mutation_scope_inventory_test.dart',
        ).readAsStringSync();

        final (code, _, err) = await ratchet(
          <String>[
            '--swept',
            'mutation-swept.txt',
            '--budget-constant',
            'foo.bar',
            '--budget',
            '10',
          ],
          mass: <String, int>{'lib/src/kept.dart': 1},
        );

        expect(code, 1);
        expect(err, contains('no foo.bar constant to lower'));
        expect(
          File('${root.path}/test/mutation_scope_inventory_test.dart')
              .readAsStringSync(),
          before,
          reason: 'fooXbar is a different constant: it must stay untouched',
        );
      });

      test(
        'L10: a batch that does not finish the scope leaves the rest counted',
        () async {
          _write(
            root,
            'mutation-scope.xml',
            _manifest(
              files: <String>[
                'lib/src/a.dart',
                'lib/src/b.dart',
                'lib/src/c.dart',
              ],
            ),
          );
          for (final file in <String>['a', 'b', 'c']) {
            _write(root, 'lib/src/$file.dart', '// $file\n');
          }
          _write(root, 'mutation-swept.txt', '# graded so far\n');
          _write(root, 'mutation-sweep-backlog.txt', '');
          _write(
            root,
            'test/mutation_scope_inventory_test.dart',
            'const int mutationUngradedBudget = 3;\n',
          );

          final (code, _, _) = await ratchet(
            <String>[
              '--swept',
              'mutation-swept.txt',
              '--budget-constant',
              'mutationUngradedBudget',
              '--budget',
              '100',
              '--max-files',
              '2',
            ],
            mass: <String, int>{
              'lib/src/a.dart': 1,
              'lib/src/b.dart': 1,
              'lib/src/c.dart': 1,
            },
          );

          expect(code, 0);
          // One file is still ungraded, so the ceiling says one — not zero.
          expect(
            File('${root.path}/test/mutation_scope_inventory_test.dart')
                .readAsStringSync(),
            contains('const int mutationUngradedBudget = 1;'),
          );
        },
      );

      test(
        'L11: dot and doubled segments normalise out of a ledger row',
        () async {
          _write(
            root,
            'mutation-scope.xml',
            _manifest(
              files: <String>['./lib/src/dot.dart', 'lib//src/slash.dart'],
            ),
          );
          _write(root, 'lib/src/dot.dart', '// dot\n');
          _write(root, 'lib/src/slash.dart', '// slash\n');
          _write(root, 'mutation-swept.txt', '# graded so far\n');
          _write(root, 'mutation-sweep-backlog.txt', '');

          final (code, _, _) = await ratchet(
            <String>['--swept', 'mutation-swept.txt', '--budget', '100'],
            mass: <String, int>{
              './lib/src/dot.dart': 1,
              'lib//src/slash.dart': 1,
            },
          );

          expect(code, 0);
          final written = ledger();
          expect(written, contains('${row('lib/src/dot.dart')}\n'));
          expect(written, contains('${row('lib/src/slash.dart')}\n'));
          expect(written, isNot(contains('/./')), reason: written);
          expect(written, isNot(contains('//')), reason: written);
        },
      );

      test('L7: an empty registry leaves the budget constant alone', () async {
        _write(
          root,
          'mutation-scope.xml',
          _manifest(files: <String>['lib/src/kept.dart', 'lib/src/fresh.dart']),
        );
        _write(root, 'lib/src/fresh.dart', '// fresh\n');
        _write(root, 'mutation-swept.txt', '# graded so far\n');
        _write(root, 'mutation-sweep-backlog.txt', '');
        final inventory = 'const int mutationBacklogBudget = 0;\n';
        _write(root, 'test/mutation_scope_inventory_test.dart', inventory);

        final (code, _, _) = await ratchet(
          <String>['--swept', 'mutation-swept.txt', '--budget', '10'],
          mass: <String, int>{'lib/src/kept.dart': 1, 'lib/src/fresh.dart': 1},
        );

        expect(code, 0);
        expect(
          File('${root.path}/test/mutation_scope_inventory_test.dart')
              .readAsStringSync(),
          inventory,
        );
      });
    });

    group('the issue 107 ratchet fixes', () {
      test('a batch manifest keeps <exclude>/<package> and XML-escapes file entries', () async {
        _write(
          root,
          'mutation-scope.xml',
          '<mutations version="1.2">\n'
              '  <files>\n'
              '    <file>lib/src/kept.dart</file>\n'
              '  </files>\n'
              '  <exclude>\n'
              '    <regex pattern="gen/.*"/>\n'
              '  </exclude>\n'
              '  <package root="." test-command="dart test"/>\n'
              '  <commands>\n'
              '    <command group="test" expected-return="0">dart test</command>\n'
              '  </commands>\n'
              '</mutations>\n',
        );
        _write(root, 'lib/src/rock&roll.dart', '// rock\n');
        _write(
          root,
          'mutation-sweep-backlog.txt',
          'lib/src/rock&roll.dart\tslow\n',
        );

        final (code, output, _) = await ratchet(
          <String>['--budget', '10'],
          mass: <String, int>{'lib/src/rock&roll.dart': 5},
        );

        expect(code, 0);
        expect(output.join('\n'), contains('5\tlib/src/rock&roll.dart'));
        // The batch manifest is the last config the sweep saw.
        final batch = ranConfigs.last;
        expect(batch, contains('<exclude>'));
        expect(batch, contains('pattern="gen/.*"'));
        expect(batch, contains('<package'));
        expect(batch, contains('test-command="dart test"'));
        expect(batch, contains('lib/src/rock&amp;roll.dart'));
        expect(batch, isNot(contains('<file>lib/src/rock&roll.dart</file>')));
        expect(
          XmlDocument.parse(batch)
              .findAllElements('file')
              .map((XmlElement element) => element.innerText),
          contains('lib/src/rock&roll.dart'),
        );
      });

      test('promote inserts into the real files block past a commented closing tag '
          'and removes bare and tabbed registry rows', () async {
        _write(
          root,
          'mutation-scope.xml',
          '<mutations version="1.2">\n'
              '  <!--\n'
              '  </files>\n'
              '  -->\n'
              '  <files>\n'
              '      <file>lib/src/kept.dart</file>\n'
              '      </files>\n'
              '  <commands>\n'
              '    <command group="test" expected-return="0">dart test</command>\n'
              '  </commands>\n'
              '</mutations>\n',
        );
        _write(root, 'lib/src/a&b.dart', '// amp\n');
        _write(root, 'lib/src/plain.dart', '// plain\n');
        _write(root, 'lib/src/tabbed.dart', '// tabbed\n');
        _write(
          root,
          'mutation-sweep-backlog.txt',
          '# backlog\n'
              'lib/src/a&b.dart\tslow\n'
              'lib/src/plain.dart\tslow\n'
              'lib/src/tabbed.dart\ta reason\n',
        );

        final (code, _, _) = await ratchet(
          <String>['--budget', '30', '--max-files', '10'],
          mass: <String, int>{
            'lib/src/a&b.dart': 5,
            'lib/src/plain.dart': 5,
            'lib/src/tabbed.dart': 5,
          },
        );

        expect(code, 0);
        final manifest = File('${root.path}/mutation-scope.xml')
            .readAsStringSync();
        // The entry is a real <file> element, XML-escaped on disk, inside the
        // real block — not the commented one.
        final files = XmlDocument.parse(manifest)
            .findAllElements('files')
            .single
            .findAllElements('file')
            .map((XmlElement element) => element.innerText)
            .toList();
        expect(files, contains('lib/src/a&b.dart'));
        expect(files, contains('lib/src/plain.dart'));
        expect(files, contains('lib/src/tabbed.dart'));
        expect(manifest, contains('lib/src/a&amp;b.dart'));
        expect(manifest, isNot(contains('<file>lib/src/a&b.dart</file>')));
        // The commented closing tag is byte-preserved and received nothing; the
        // promoted entries took the real block's own (custom 6-space) indent.
        expect(manifest, contains('  <!--\n  </files>\n  -->'));
        expect(manifest, contains('      <file>lib/src/a&amp;b.dart</file>'));
        // Every promoted row is gone from the registry; the comment stays.
        expect(
          File('${root.path}/mutation-sweep-backlog.txt').readAsStringSync(),
          '# backlog\n',
        );
      });

      test('a tracked manifest in mutation-out survives; stale reports are removed', () async {
        final out = Directory('${root.path}/mutation-out')..createSync();
        File('${out.path}/shard-scope.xml')
            .writeAsStringSync('<!-- tracked -->');
        File('${out.path}/mutation-test.xunit.xml').writeAsStringSync('STALE');
        File('${out.path}/mutation-test-report.json').writeAsStringSync('{}');
        File('${out.path}/report.xml').writeAsStringSync('<testsuites/>');

        final (code, _, _) = await ratchet(
          <String>['--budget', '10'],
          mass: <String, int>{'lib/src/cheap.dart': 5},
        );

        expect(code, 0);
        expect(
          File('${out.path}/shard-scope.xml').readAsStringSync(),
          '<!-- tracked -->',
          reason: 'a tracked manifest is not a report and must survive',
        );
        expect(
          File('${out.path}/mutation-test-report.json').existsSync(),
          isFalse,
        );
        expect(File('${out.path}/report.xml').existsSync(), isFalse);
        expect(
          File('${out.path}/mutation-test.xunit.xml').readAsStringSync(),
          contains('<testsuites'),
          reason: 'the stale report was replaced by this run\'s',
        );
      });

      test(
        'a missing budget constant restores the ledger as well as the rest',
        () async {
          _write(
            root,
            'mutation-scope.xml',
            _manifest(files: <String>['lib/src/scope.dart']),
          );
          _write(root, 'lib/src/scope.dart', '// scope\n');
          _write(root, 'mutation-swept.txt', '# graded so far\n');
          _write(
            root,
            'test/mutation_scope_inventory_test.dart',
            '// no constant here\n',
          );
          final registryBefore = File('${root.path}/mutation-sweep-backlog.txt')
              .readAsStringSync();
          final manifestBefore = File('${root.path}/mutation-scope.xml')
              .readAsStringSync();
          final weightsBefore = File('${root.path}/mutation-weights.txt')
              .readAsStringSync();
          final ledgerBefore = File('${root.path}/mutation-swept.txt')
              .readAsStringSync();

          final (code, _, err) = await ratchet(
            <String>['--swept', 'mutation-swept.txt', '--budget', '10'],
            mass: <String, int>{
              'lib/src/scope.dart': 5,
              'lib/src/cheap.dart': 5,
              'lib/src/heavy.dart': 20,
            },
          );

          expect(code, 1);
          expect(err, contains('no mutationBacklogBudget'));
          expect(
            File('${root.path}/mutation-sweep-backlog.txt').readAsStringSync(),
            registryBefore,
          );
          expect(
            File('${root.path}/mutation-scope.xml').readAsStringSync(),
            manifestBefore,
          );
          expect(
            File('${root.path}/mutation-weights.txt').readAsStringSync(),
            weightsBefore,
          );
          expect(
            File('${root.path}/mutation-swept.txt').readAsStringSync(),
            ledgerBefore,
            reason: 'the ledger appended by the batch is reverted too',
          );
        },
      );
    });

    group('a sibling package in the scope', () {
      late Directory container;

      setUp(() {
        container = Directory.systemTemp.createTempSync('ratchet_sibling_');
        addTearDown(() {
          if (container.existsSync()) container.deleteSync(recursive: true);
        });
        // A realistic monorepo: both packages are children of one git root, so
        // the sibling is inside the work tree and `git checkout` can restore it.
        root = Directory('${container.path}/pkg')..createSync();
        _write(root, 'lib/src/kept.dart', '// kept\n');
        _write(root, '../sibling/lib/src/shared.dart', '// shared\n');
        _write(root, '../sibling/lib/src/other.dart', '// other\n');
        _write(
          root,
          'mutation-scope.xml',
          _manifest(
            files: <String>[
              'lib/src/kept.dart',
              '../sibling/lib/src/shared.dart',
            ],
          ),
        );
        _write(
          root,
          'mutation-sweep-backlog.txt',
          'lib/src/cheap.dart\tslow\n../sibling/lib/src/other.dart\tslow\n',
        );
        _write(
          root,
          'mutation-weights.txt',
          'lib/src/kept.dart 1\n../sibling/lib/src/shared.dart 1\n',
        );
        _write(
          root,
          'test/mutation_scope_inventory_test.dart',
          'const int mutationBacklogBudget = 2;\n',
        );
        _git(container, <String>['init', '-q']);
        _git(container, <String>['config', 'user.email', 't@t']);
        _git(container, <String>['config', 'user.name', 't']);
        _git(container, <String>['add', '-A']);
        _git(container, <String>['commit', '-qm', 'sibling fixture']);
      });

      String sibling(String path) =>
          File('${container.path}/sibling/$path').readAsStringSync();

      test(
        'census measures the sibling and the batch keeps its mass',
        () async {
          final (code, output, _) = await ratchet(
            <String>['--budget', '5', '--max-files', '2'],
            mass: <String, int>{
              'sibling/lib/src/other.dart': 2,
              'pkg/lib/src/cheap.dart': 9,
            },
            sweepKillsConfig: true,
          );

          expect(code, 0);
          // The census manifest is `..`-free and reads from the directory both
          // packages share; the in-package entry is re-rooted with it.
          expect(
            ranConfigs.first,
            contains('<file>sibling/lib/src/other.dart</file>'),
          );
          expect(
            ranConfigs.first,
            contains('<file>pkg/lib/src/cheap.dart</file>'),
          );
          expect(ranConfigs.first, isNot(contains('<file>..')));
          // The measured mass landed on the manifest's spelling, so the batch
          // took the 2-mutant sibling and left the 9-mutant file out of a
          // 5-mutant budget. A table keyed by the sweep's spelling would have
          // read both as 1 and promoted both.
          expect(
            output.join('\n'),
            contains('2\t../sibling/lib/src/other.dart'),
          );
          expect(output.join('\n'), isNot(contains('\tlib/src/cheap.dart')));
          expect(
            File('${root.path}/mutation-scope.xml').readAsStringSync(),
            contains('<file>../sibling/lib/src/other.dart</file>'),
          );
          expect(
            File('${root.path}/mutation-weights.txt').readAsStringSync(),
            contains('../sibling/lib/src/other.dart 2'),
          );
        },
      );

      test('a survivor is reported in the manifest spelling', () async {
        final (code, _, _) = await ratchet(
          <String>['--budget', '10', '--max-files', '1'],
          mass: <String, int>{
            'sibling/lib/src/other.dart': 1,
            'pkg/lib/src/cheap.dart': 1,
          },
          sweepSurvivesConfig: true,
          mutatePath: '../sibling/lib/src/other.dart',
        );

        expect(code, 1);
        final report = File('${root.path}/mutation-ratchet-survivors.md')
            .readAsStringSync();
        expect(report, contains('File: ../sibling/lib/src/other.dart'));
        expect(report, isNot(contains('File: sibling/')));
        expect(sibling('lib/src/other.dart'), '// other\n');
      });

      for (final (label, exit) in <(String, int)>[
        ('a clean', 0),
        ('a timed-out', 2),
        ('an interrupted', 130),
      ]) {
        test('$label sweep restores the sibling source', () async {
          final (code, _, _) = await ratchet(
            <String>['--budget', '10', '--max-files', '1'],
            mass: <String, int>{'sibling/lib/src/other.dart': 1},
            mutatePath: '../sibling/lib/src/other.dart',
            writeSweepReport: exit == 0,
            sweepKillsConfig: exit == 0,
            sweepExit: exit,
          );

          expect(code, exit == 0 ? 0 : 1);
          expect(sibling('lib/src/other.dart'), '// other\n');
        });
      }

      test('an unrestorable sibling source fails the batch', () async {
        // An untracked sibling cannot be put back by `git checkout`: the batch
        // must not be recorded as landed clean with a mutated source on disk.
        _write(root, '../sibling/lib/src/untracked.dart', '// untracked\n');
        _write(
          root,
          'mutation-sweep-backlog.txt',
          '../sibling/lib/src/untracked.dart\tslow\n',
        );

        final (code, _, err) = await ratchet(
          <String>['--budget', '10', '--max-files', '1'],
          mass: <String, int>{'sibling/lib/src/untracked.dart': 1},
          mutatePath: '../sibling/lib/src/untracked.dart',
          sweepKillsConfig: true,
        );

        expect(code, 1);
        expect(err, contains('could not restore'));
        final report = File('${root.path}/mutation-ratchet-survivors.md')
            .readAsStringSync();
        expect(report, contains('UNRESTORED SOURCE'));
        expect(report, contains('File: ../sibling/lib/src/untracked.dart'));
      });
    });

    group('the issue 122 ratchet fixes', () {
      // A 0-mutant xunit report: no <testcase>, so MutationGrade.parse yields
      // an empty mutant list — a batch that must NOT be treated as clean.
      const zeroMutantXml = '<testsuites><testsuite></testsuite></testsuites>';

      // A JSON report with one killed mutant for [file].
      String jsonKilled(String file, {int line = 1}) =>
          '{"files":[{"path":"$file","mutations":'
          '[{"status":"killed","line":$line,"mutator":"op.leq"}]}]}';

      // A JSON report with one surviving mutant for [file].
      String jsonSurvived(String file, {int line = 1}) =>
          '{"files":[{"path":"$file","mutations":'
          '[{"status":"survived","line":$line,"mutator":"op.leq"}]}]}';

      // A JSON report with zero mutants (empty mutation list).
      String jsonEmpty(String file) =>
          '{"files":[{"path":"$file","mutations":[]}]}';

      test('a JSON clean batch lands cleanly', () async {
        final (code, output, _) = await ratchet(
          <String>['--budget', '10'],
          mass: <String, int>{
            'lib/src/cheap.dart': 5,
            'lib/src/heavy.dart': 20,
          },
          sweepJson: jsonKilled('lib/src/cheap.dart'),
        );

        expect(code, 0, reason: 'a JSON report must be graded, not MISSING');
        expect(
          File('${root.path}/mutation-scope.xml').readAsStringSync(),
          contains('<file>lib/src/cheap.dart</file>'),
          reason: 'the clean batch promoted the file',
        );
        expect(output.join('\n'), contains('batch landed cleanly'));
      });

      test('a JSON report with one survivor fails and reverts', () async {
        // kept.dart is tracked, so the revert is observable; the batch is the
        // single backlog row.
        _write(root, 'mutation-sweep-backlog.txt', 'lib/src/kept.dart\tslow\n');
        final manifestBefore = File('${root.path}/mutation-scope.xml')
            .readAsStringSync();
        final registryBefore = File('${root.path}/mutation-sweep-backlog.txt')
            .readAsStringSync();
        final weightsBefore = File('${root.path}/mutation-weights.txt')
            .readAsStringSync();

        final (code, _, err) = await ratchet(
          <String>['--budget', '10'],
          mass: <String, int>{'lib/src/kept.dart': 1},
          mutateTracked: true,
          sweepJson: jsonSurvived('lib/src/kept.dart'),
        );

        expect(code, 1);
        expect(err, contains('survivors'));
        final report = File('${root.path}/mutation-ratchet-survivors.md')
            .readAsStringSync();
        expect(report, contains('File: lib/src/kept.dart'));
        expect(report, contains('Mutation: op.leq'));
        // The batch reverted and the tree restored.
        expect(
          File('${root.path}/mutation-scope.xml').readAsStringSync(),
          manifestBefore,
        );
        expect(
          File('${root.path}/mutation-sweep-backlog.txt').readAsStringSync(),
          registryBefore,
        );
        expect(
          File('${root.path}/mutation-weights.txt').readAsStringSync(),
          weightsBefore,
        );
        expect(
          File('${root.path}/lib/src/kept.dart').readAsStringSync(),
          '// kept\n',
        );
      });

      test(
        'a 0-mutant XML report fails with EMPTY REPORT and reverts',
        () async {
          // The strong reproduction: the old code read this XML, saw 0 mutants
          // and returned an empty survivor list, so the batch LANCED clean.
          _write(
            root,
            'mutation-sweep-backlog.txt',
            'lib/src/kept.dart\tslow\n',
          );
          final manifestBefore = File('${root.path}/mutation-scope.xml')
              .readAsStringSync();
          final registryBefore = File('${root.path}/mutation-sweep-backlog.txt')
              .readAsStringSync();
          final weightsBefore = File('${root.path}/mutation-weights.txt')
              .readAsStringSync();

          final (code, _, err) = await ratchet(
            <String>['--budget', '10'],
            mass: <String, int>{'lib/src/kept.dart': 1},
            mutateTracked: true,
            sweepXml: zeroMutantXml,
          );

          expect(code, 1, reason: 'a 0-mutant batch must fail, not land clean');
          expect(err, contains('EMPTY REPORT'));
          final report = File('${root.path}/mutation-ratchet-survivors.md')
              .readAsStringSync();
          expect(report, contains('EMPTY REPORT'));
          expect(report, contains('0 mutants'));
          // The batch reverted, including the tree the sweep mutated.
          expect(
            File('${root.path}/mutation-scope.xml').readAsStringSync(),
            manifestBefore,
          );
          expect(
            File('${root.path}/mutation-sweep-backlog.txt').readAsStringSync(),
            registryBefore,
          );
          expect(
            File('${root.path}/mutation-weights.txt').readAsStringSync(),
            weightsBefore,
          );
          expect(
            File('${root.path}/lib/src/kept.dart').readAsStringSync(),
            '// kept\n',
          );
        },
      );

      test(
        'a 0-mutant JSON report fails with EMPTY REPORT and reverts',
        () async {
          _write(
            root,
            'mutation-sweep-backlog.txt',
            'lib/src/kept.dart\tslow\n',
          );
          final manifestBefore = File('${root.path}/mutation-scope.xml')
              .readAsStringSync();

          final (code, _, err) = await ratchet(
            <String>['--budget', '10'],
            mass: <String, int>{'lib/src/kept.dart': 1},
            mutateTracked: true,
            sweepJson: jsonEmpty('lib/src/kept.dart'),
          );

          expect(code, 1);
          expect(err, contains('EMPTY REPORT'));
          final report = File('${root.path}/mutation-ratchet-survivors.md')
              .readAsStringSync();
          expect(report, contains('EMPTY REPORT'));
          expect(
            File('${root.path}/mutation-scope.xml').readAsStringSync(),
            manifestBefore,
          );
          expect(
            File('${root.path}/lib/src/kept.dart').readAsStringSync(),
            '// kept\n',
          );
        },
      );

      test('at the repo root the ledger stores the entry with no package prefix', () async {
        // root == the git top-level here, so the ledger row must be the bare
        // entry; the old _repoTarget prepended the directory name.
        _write(root, 'lib/src/fresh.dart', '// fresh\n');
        _write(
          root,
          'mutation-scope.xml',
          _manifest(files: <String>['lib/src/fresh.dart']),
        );
        _write(
          root,
          'mutation-sweep-backlog.txt',
          'lib/src/fresh.dart\tslow\n',
        );
        _write(root, 'mutation-weights.txt', 'lib/src/fresh.dart 1\n');
        _write(root, 'mutation-swept.txt', '# empty\n');

        final (code, _, _) = await ratchet(
          <String>['--swept', 'mutation-swept.txt', '--budget', '10'],
          mass: <String, int>{'lib/src/fresh.dart': 1},
          sweepKillsConfig: true,
        );

        expect(code, 0);
        final rows = File('${root.path}/mutation-swept.txt')
            .readAsStringSync()
            .split('\n')
            .where((String line) => line.isNotEmpty && !line.startsWith('#'))
            .toList();
        expect(rows, contains('lib/src/fresh.dart'));
        expect(
          rows,
          isNot(
            contains(
              '${Directory(root.path).uri.pathSegments.last}/lib/src/fresh.dart',
            ),
          ),
          reason: 'the repo root must not prefix the ledger row',
        );
      });

      test('_ratchetRestoreTree reverts a staged git add mutation in lib/', () async {
        // The sweep mutates lib/src/kept.dart AND stages it; the restore must
        // reset the index before checkout, or the checkout restores the staged
        // mutation and the batch lands with a mutated source on disk.
        _write(root, 'mutation-sweep-backlog.txt', 'lib/src/kept.dart\tslow\n');

        final (code, _, _) = await ratchet(
          <String>['--budget', '10'],
          mass: <String, int>{'lib/src/kept.dart': 1},
          mutateTracked: true,
          stageMutation: true,
          sweepKillsConfig: true,
        );

        expect(code, 0);
        expect(
          File('${root.path}/lib/src/kept.dart').readAsStringSync(),
          '// kept\n',
          reason: 'the staged mutation must be reset and reverted',
        );
      });

      test(
        'a dirty non-batch lib/ file refuses the sweep and survives',
        () async {
          // kept.dart is not in the batch but lives under lib/, which the
          // restore puts back wholesale: the pre-check must cover the restore
          // set, or the sweep would silently revert the author's edit (review
          // finding on PR #142). The fake sweep mutates kept.dart, so on the
          // old guard the batch would land and the edit would be reverted.
          File('${root.path}/lib/src/kept.dart')
              .writeAsStringSync('// author edit\n');

          final (code, _, err) = await ratchet(
            <String>['--budget', '10'],
            mass: <String, int>{
              'lib/src/cheap.dart': 5,
              'lib/src/heavy.dart': 20,
            },
            mutateTracked: true,
            sweepKillsConfig: true,
          );

          expect(code, 1);
          expect(err, contains('refusing to sweep over them'));
          expect(err, contains('lib/src/kept.dart'));
          // The refusal reverted the promotion, so cheap.dart was not landed.
          expect(
            File('${root.path}/mutation-scope.xml').readAsStringSync(),
            isNot(contains('<file>lib/src/cheap.dart</file>')),
          );
          // The pre-existing edit survived untouched — the sweep never ran.
          expect(
            File('${root.path}/lib/src/kept.dart').readAsStringSync(),
            '// author edit\n',
          );
        },
      );

      test('a dirty tracked file outside the restore set does not refuse the sweep', () async {
        // The guard covers the restore set (lib + the batch), nothing wider:
        // a dirty tracked file the sweep neither mutates nor restores must
        // not block it (the whole-tree guard made every unrelated edit block
        // a sweep).
        _write(root, 'test/scratch.dart', '// scratch\n');
        _git(root, <String>['add', '-A']);
        _git(root, <String>['commit', '-qm', 'scratch']);
        File('${root.path}/test/scratch.dart')
            .writeAsStringSync('// author edit\n');

        final (code, _, _) = await ratchet(
          <String>['--budget', '10'],
          mass: <String, int>{
            'lib/src/cheap.dart': 5,
            'lib/src/heavy.dart': 20,
          },
          sweepKillsConfig: true,
        );

        expect(
          code,
          0,
          reason: 'outside the restore set is none of the ratchet\'s business',
        );
        expect(
          File('${root.path}/mutation-scope.xml').readAsStringSync(),
          contains('<file>lib/src/cheap.dart</file>'),
          reason: 'the clean batch landed',
        );
      });

      test('an untracked non-batch lib/ file does not refuse the sweep', () async {
        // Untracked files are unrestorable-sibling territory, not pre-existing
        // edits: the guard counts tracked changes only (issue 122 contract).
        File('${root.path}/lib/src/scratch.dart')
            .writeAsStringSync('// scratch\n');

        final (code, _, _) = await ratchet(
          <String>['--budget', '10'],
          mass: <String, int>{
            'lib/src/cheap.dart': 5,
            'lib/src/heavy.dart': 20,
          },
          sweepKillsConfig: true,
        );

        expect(code, 0);
        expect(
          File('${root.path}/mutation-scope.xml').readAsStringSync(),
          contains('<file>lib/src/cheap.dart</file>'),
          reason: 'the clean batch landed',
        );
        expect(
          File('${root.path}/lib/src/scratch.dart').existsSync(),
          isTrue,
          reason: 'the untracked file is left alone',
        );
      });

      test('_repoTarget keeps the packages/ prefix under a nested package', () async {
        // Monorepo: git root = repo, package = repo/packages/foo. The ledger
        // row for packages/foo/lib/src/a.dart must keep the packages/ prefix;
        // the old basename-based _repoTarget dropped it (foo/lib/src/a.dart).
        final repo = Directory.systemTemp.createTempSync('ratchet_nested_');
        addTearDown(() {
          if (repo.existsSync()) repo.deleteSync(recursive: true);
        });
        final pkg = Directory('${repo.path}/packages/foo')
          ..createSync(recursive: true);
        _write(pkg, 'lib/src/a.dart', '// a\n');
        _write(
          pkg,
          'mutation-scope.xml',
          _manifest(files: <String>['lib/src/a.dart']),
        );
        _write(pkg, 'mutation-sweep-backlog.txt', 'lib/src/a.dart\tslow\n');
        _write(pkg, 'mutation-weights.txt', 'lib/src/a.dart 1\n');
        _write(pkg, 'mutation-swept.txt', '# empty\n');
        _write(
          pkg,
          'test/mutation_scope_inventory_test.dart',
          'const int mutationBacklogBudget = 1;\n',
        );
        _git(repo, <String>['init', '-q']);
        _git(repo, <String>['config', 'user.email', 't@t']);
        _git(repo, <String>['config', 'user.name', 't']);
        _git(repo, <String>['add', '-A']);
        _git(repo, <String>['commit', '-qm', 'fixture']);

        final lines = <String>[];
        final captured = _CapturedStdout();
        final command = GateCommand(
          log: lines.add,
          drySweepRunner: (String config, String out, String package) async {
            Directory(out).createSync(recursive: true);
            final files = _configFiles(File(config).readAsStringSync());
            final rows = StringBuffer('<testsuites><testsuite>');
            for (final f in files) {
              // The census needs the original line to compute each mutant's
              // span; the verdict is irrelevant to it, so the detail carries.
              rows.write(
                '<testcase classname="${_attrEscape(f)}:1" name="builtin.op.leq">'
                '<failure type="undetected">Original line: int x = 1;\n'
                'Mutation: int x = 2;</failure></testcase>',
              );
            }
            rows.write('</testsuite></testsuites>');
            File('$out/mutation-test.xunit.xml')
                .writeAsStringSync(rows.toString());
            return 0;
          },
          sweepRunner: (String config, String out, String package) async {
            Directory(out).createSync(recursive: true);
            final files = _configFiles(File(config).readAsStringSync());
            final rows = StringBuffer('<testsuites><testsuite>');
            for (final f in files) {
              rows.write(
                '<testcase classname="${_attrEscape(f)}:1" name="builtin.op.leq"/>',
              );
            }
            rows.write('</testsuite></testsuites>');
            File('$out/mutation-test.xunit.xml')
                .writeAsStringSync(rows.toString());
            return 0;
          },
        );
        final code = await IOOverrides.runZoned(
          () => command.run(<String>[
            '--root',
            pkg.path,
            'ratchet',
            '--swept',
            'mutation-swept.txt',
            '--budget',
            '10',
          ]),
          stderr: () => captured,
        );
        final err = captured.buffer.toString();
        await captured.close();

        expect(code, 0, reason: 'stderr: $err');
        final rows = File('${pkg.path}/mutation-swept.txt')
            .readAsStringSync()
            .split('\n')
            .where((String line) => line.isNotEmpty && !line.startsWith('#'))
            .toList();
        expect(rows, contains('packages/foo/lib/src/a.dart'));
        expect(rows, isNot(contains('foo/lib/src/a.dart')));
      });

      test('_repoTarget reads the prefix through a symlinked checkout', () async {
        // git answers --show-toplevel with the physical path while a temp
        // checkout may stand behind a symlink (macOS /tmp -> /private/tmp).
        // --show-prefix keeps the caller's spelling, so the ledger row is
        // repo-root-relative from either spelling.
        final container = Directory.systemTemp.createTempSync('ratchet_link_');
        addTearDown(() {
          if (container.existsSync()) container.deleteSync(recursive: true);
        });
        final repo = Directory('${container.path}/real')
          ..createSync(recursive: true);
        final pkg = Directory('${repo.path}/packages/foo')
          ..createSync(recursive: true);
        final link = Link('${container.path}/link')..createSync(repo.path);
        _write(pkg, 'lib/src/a.dart', '// a\n');
        _write(
          pkg,
          'mutation-scope.xml',
          _manifest(files: <String>['lib/src/a.dart']),
        );
        _write(pkg, 'mutation-sweep-backlog.txt', 'lib/src/a.dart\tslow\n');
        _write(pkg, 'mutation-weights.txt', 'lib/src/a.dart 1\n');
        _write(pkg, 'mutation-swept.txt', '# empty\n');
        _write(
          pkg,
          'test/mutation_scope_inventory_test.dart',
          'const int mutationBacklogBudget = 1;\n',
        );
        _git(repo, <String>['init', '-q']);
        _git(repo, <String>['config', 'user.email', 't@t']);
        _git(repo, <String>['config', 'user.name', 't']);
        _git(repo, <String>['add', '-A']);
        _git(repo, <String>['commit', '-qm', 'fixture']);

        final lines = <String>[];
        final captured = _CapturedStdout();
        final command = GateCommand(
          log: lines.add,
          drySweepRunner: (String config, String out, String package) async {
            Directory(out).createSync(recursive: true);
            final files = _configFiles(File(config).readAsStringSync());
            final rows = StringBuffer('<testsuites><testsuite>');
            for (final f in files) {
              rows.write(
                '<testcase classname="${_attrEscape(f)}:1" name="builtin.op.leq">'
                '<failure type="undetected">Original line: int x = 1;\n'
                'Mutation: int x = 2;</failure></testcase>',
              );
            }
            rows.write('</testsuite></testsuites>');
            File('$out/mutation-test.xunit.xml')
                .writeAsStringSync(rows.toString());
            return 0;
          },
          sweepRunner: (String config, String out, String package) async {
            Directory(out).createSync(recursive: true);
            final files = _configFiles(File(config).readAsStringSync());
            final rows = StringBuffer('<testsuites><testsuite>');
            for (final f in files) {
              rows.write(
                '<testcase classname="${_attrEscape(f)}:1" name="builtin.op.leq"/>',
              );
            }
            rows.write('</testsuite></testsuites>');
            File('$out/mutation-test.xunit.xml')
                .writeAsStringSync(rows.toString());
            return 0;
          },
        );
        final code = await IOOverrides.runZoned(
          () => command.run(<String>[
            '--root',
            '${link.path}/packages/foo',
            'ratchet',
            '--swept',
            'mutation-swept.txt',
            '--budget',
            '10',
          ]),
          stderr: () => captured,
        );
        final err = captured.buffer.toString();
        await captured.close();

        expect(code, 0, reason: 'stderr: $err');
        final rows = File('${pkg.path}/mutation-swept.txt')
            .readAsStringSync()
            .split('\n')
            .where((String line) => line.isNotEmpty && !line.startsWith('#'))
            .toList();
        expect(rows, contains('packages/foo/lib/src/a.dart'));
        expect(rows, isNot(contains('foo/lib/src/a.dart')));
      }, skip: Platform.isWindows ? 'symlinks need a privilege on Windows' : null);
    });
  });

  group('zmutation_gate --emit-shard-plan', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('shard_plan_subcommand_');
      _write(root, 'lib/heavy.dart', '// heavy\n');
      _write(root, 'lib/small.dart', '// small\n');
      _write(
        root,
        'mutation-scope.xml',
        _manifest(files: <String>['lib/heavy.dart', 'lib/small.dart']),
      );
      _write(
        root,
        'mutation-weights.txt',
        'lib/heavy.dart 300\n'
            'lib/small.dart 10\n'
            '# mutant-line lib/heavy.dart 10 50\n'
            '# mutant-line lib/heavy.dart 20 50\n'
            '# mutant-line lib/heavy.dart 30 50\n'
            '# mutant-line lib/heavy.dart 40 50\n'
            '# mutant-line lib/heavy.dart 50 50\n'
            '# mutant-line lib/heavy.dart 60 50\n'
            '# mutant-span lib/heavy.dart 10 10\n'
            '# mutant-span lib/heavy.dart 20 20\n'
            '# mutant-span lib/heavy.dart 30 30\n'
            '# mutant-span lib/heavy.dart 40 40\n'
            '# mutant-span lib/heavy.dart 50 50\n'
            '# mutant-span lib/heavy.dart 60 60\n',
      );
    });

    tearDown(() {
      root.deleteSync(recursive: true);
    });

    Future<(int, List<String>)> emit(List<String> extra) async {
      final lines = <String>[];
      final code = await GateCommand(log: lines.add).run(<String>[
        '--root',
        root.path,
        '--weights',
        '${root.path}/mutation-weights.txt',
        ...extra,
      ]);
      return (code, lines);
    }

    test('prints the assigned line-range units of one shard', () async {
      final (code, lines) = await emit(<String>[
        '--shard-budget',
        '100',
        '--emit-shard-plan',
        '0/4',
      ]);

      expect(code, 0);
      expect(lines, contains('100\tlib/heavy.dart lines 10-20'));
      expect(lines.join('\n'), contains('mass 100'));
    });

    test('a budget below one is a usage error', () async {
      final (code, _) = await emit(<String>[
        '--shard-budget',
        '0',
        '--emit-shard-plan',
        '0/4',
      ]);

      expect(code, 2);
    });

    test('a heavy file without per-line mass is a usage error', () async {
      _write(root, 'mutation-weights.txt', 'lib/heavy.dart 300\n');
      final (code, _) = await emit(<String>[
        '--shard-budget',
        '100',
        '--emit-shard-plan',
        '0/4',
      ]);

      expect(code, 2);
    });

    test('the emitted shard config narrows a split file', () async {
      final (code, lines) = await emit(<String>[
        '--shard-budget',
        '100',
        '--emit-shard-config',
        '0/4',
      ]);

      expect(code, 0);
      final manifest = lines.join('\n');
      expect(
        manifest,
        contains('<file>lib/heavy.dart<lines begin="10" end="20"/></file>'),
      );
    });
  });

  group('zmutation_gate --emit-shard-config across packages', () {
    late Directory container;
    late Directory root;

    setUp(() {
      container = Directory.systemTemp.createTempSync('emit_sibling_');
      root = Directory('${container.path}/pkg')..createSync();
      _write(root, 'lib/a.dart', '// a\n');
      _write(root, '../sibling/lib/b.dart', '// b\n');
      _write(
        root,
        'mutation-scope.xml',
        _manifest(files: <String>['lib/a.dart', '../sibling/lib/b.dart']),
      );
      _write(
        root,
        'mutation-weights.txt',
        'lib/a.dart 1\n../sibling/lib/b.dart 1\n',
      );
      _git(container, <String>['init', '-q']);
      _git(container, <String>['config', 'user.email', 't@t']);
      _git(container, <String>['config', 'user.name', 't']);
      _git(container, <String>['add', '-A']);
      _git(container, <String>['commit', '-qm', 'sibling fixture']);
    });

    tearDown(() {
      container.deleteSync(recursive: true);
    });

    test('the emitted shard loads from the repository root', () async {
      final out = '${container.path}/shard.xml';
      final lines = <String>[];

      final code = await GateCommand(log: lines.add).run(<String>[
        '--root',
        root.path,
        '--weights',
        '${root.path}/mutation-weights.txt',
        '--emit-shard-config',
        '0/1',
        '--emit-out',
        out,
      ]);

      expect(code, 0);
      final emitted = File(out).readAsStringSync();
      // No `..` reaches a <file>: the engine's path matcher refuses it.
      expect(emitted, isNot(contains('<file>..')));
      expect(emitted, contains('<file>pkg/lib/a.dart</file>'));
      expect(emitted, contains('<file>sibling/lib/b.dart</file>'));
      // The command directory moves with the files: the shard is swept from
      // the repository root, and `.` there is not the package.
      expect(emitted, contains('working-directory="pkg"'));
    });
  });

  group('zmutation_gate ratchet multi-package report location', () {
    // Issue #86: for a batch that escapes into a sibling package (a `../` entry),
    // the sweep engine runs with cwd = the git top-level (sweepRoot) while the
    // ratchet built its out dir from the package root. With no --root the out dir
    // is relative, so the engine writes <sweepRoot>/mutation-out and the gate reads
    // <cwd>/mutation-out (the package dir) -> MISSING REPORT. This runs the REAL
    // gate as a subprocess with cwd = the package dir and NO --root (root = '.'),
    // faking the engine with its real cwd-relative `-o` behavior (writes the report
    // to <cwd>/<out>, where cwd is the directory the gate hands it). The fixture is
    // a monorepo: pkg (the cwd / package) and sibling (inside the git top-level),
    // so sweepRoot != cwd. Unfixed: the sweep gets a relative out and the gate
    // reads a different one -> MISSING REPORT. Fixed: the sweep gets
    // <sweepRoot>/mutation-out absolute and the gate reads the same path.
    late Directory
    repo; // git top-level == sweepRoot; also a package (fake engine)
    late Directory pkg; // the gate cwd / package root (root = '.')
    late String fakeEngine; // path to the fake zuraffa_mutation_test package
    late String gateScript; // <checkout>/bin/zmutation_gate.dart

    /// The fake zuraffa_mutation_test: writes a report to -o, resolving a
    /// relative -o against the process cwd (like the real engine, which runs with
    /// cwd = the gate's packageDir). -d (dry/census) emits a mass report (one
    /// undetected failure per <file>); otherwise a clean report (one passing
    /// testcase per <file>).
    final String fakeEngineSource = '''
      import 'dart:io';
      void main(List<String> args) {
        var out = '';
        var config = '';
        var dry = false;
        for (var i = 0; i < args.length; i++) {
          final a = args[i];
          if (a == '-o' || a == '--output') { out = args[++i]; }
          else if (a == '-d') { dry = true; }
          else if (a == '-f' || a == '--format') { i++; }
          else if (!a.startsWith('-')) { config = a; }
        }
        final dest = out.startsWith('/') ? out : '\${Directory.current.path}/\$out';
        Directory(dest).createSync(recursive: true);
        final survivor = Platform.environment['FAKE_SURVIVOR'];
        final files = RegExp(r'<file>([^<]*)</file>')
            .allMatches(File(config).readAsStringSync())
            .map((m) => m.group(1)!)
            .toList();
        final buf = StringBuffer('<testsuites><testsuite>');
        for (final f in files) {
          if (dry) {
            buf.write('<testcase classname="\$f:1" name="builtin.op.leq">'
                '<failure type="undetected">Original line: int x = 1;\\nMutation: int x = 2;</failure></testcase>');
          } else if (f == survivor) {
            buf.write('<testcase classname="\$f:1" name="builtin.op.leq">'
                '<failure type="undetected">survived</failure></testcase>');
          } else {
            buf.write('<testcase classname="\$f:1" name="builtin.op.leq"/>');
          }
        }
        buf.write('</testsuite></testsuites>');
        File('\$dest/mutation-test.xunit.xml').writeAsStringSync(buf.toString());
        exit(0);
      }
    ''';

    void writeFakeEngine() {
      Directory(fakeEngine).createSync();
      File('$fakeEngine/pubspec.yaml').writeAsStringSync('''
        name: zuraffa_mutation_test
        environment:
          sdk: ^3.13.0
        executables:
          zuraffa_mutation_test: bin/zuraffa_mutation_test.dart
      ''');
      File('$fakeEngine/bin/zuraffa_mutation_test.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(fakeEngineSource);
    }

    void writeFixturePackage(String path, String enginePath) {
      File('$path/pubspec.yaml').writeAsStringSync('''
        name: ${path.split('/').last}
        environment:
          sdk: ^3.13.0
        dependencies:
          zuraffa_mutation_test:
            path: $enginePath
      ''');
    }

    Future<ProcessResult> runGate(List<String> extra, {String? fakeSurvivor}) =>
        Process.run(
          Platform.resolvedExecutable,
          ['run', gateScript, 'ratchet', ...extra],
          workingDirectory: pkg.path,
          environment: fakeSurvivor == null
              ? null
              : {...Platform.environment, 'FAKE_SURVIVOR': fakeSurvivor},
        );

    setUp(() async {
      final root = Directory.systemTemp.createTempSync('fix86_mp_');
      repo = Directory('${root.path}/repo')..createSync();
      pkg = Directory('${repo.path}/pkg')..createSync();
      fakeEngine = '${repo.path}/fake_engine';
      Directory(fakeEngine).createSync();
      // Derive the gate from the checkout, never a scratch path: a hardcoded
      // /var/tmp path does not exist in a clean checkout (the merge gate), and
      // the gate runs with cwd = a temp package dir, so the root comes from
      // the package URI, not the cwd.
      gateScript = '${await _packageRoot()}/bin/zmutation_gate.dart';
      writeFakeEngine();
      writeFixturePackage(repo.path, 'fake_engine');
      writeFixturePackage(pkg.path, '../fake_engine');
      _write(pkg, 'lib/src/kept.dart', '// kept\n');
      _write(repo, 'sibling/lib/src/shared.dart', '// shared\n');
      _write(
        pkg,
        'mutation-scope.xml',
        _manifest(
          files: ['lib/src/kept.dart', '../sibling/lib/src/shared.dart'],
        ),
      );
      // The backlog is only the sibling, so the promoted batch is the multi-package
      // file and the sweep root is the repo top-level (not the package dir).
      _write(
        pkg,
        'mutation-sweep-backlog.txt',
        '../sibling/lib/src/shared.dart\tslow\n',
      );
      _write(
        pkg,
        'mutation-weights.txt',
        'lib/src/kept.dart 1\n../sibling/lib/src/shared.dart 1\n',
      );
      _write(
        pkg,
        'test/mutation_scope_inventory_test.dart',
        'const int mutationBacklogBudget = 2;\n',
      );
      _git(repo, ['init', '-q']);
      _git(repo, ['config', 'user.email', 't@t']);
      _git(repo, ['config', 'user.name', 't']);
      _git(repo, ['add', '-A']);
      _git(repo, ['commit', '-qm', 'fixture']);
      // Resolve the fake engine from both the sweep cwd (repo root) and the dry
      // cwd (pkg) via their path dependency, offline.
      Process.runSync('dart', [
        'pub',
        'get',
        '--offline',
      ], workingDirectory: repo.path);
      Process.runSync('dart', [
        'pub',
        'get',
        '--offline',
      ], workingDirectory: pkg.path);
    });

    tearDown(() {
      if (repo.existsSync()) repo.deleteSync(recursive: true);
    });

    test('a multi-package batch finds the sweep report under sweepRoot (no --root)', () async {
      final result = await runGate(['--budget', '5', '--max-files', '1']);
      // Unfixed: exit 1 with MISSING REPORT (the gate read <pkg>/mutation-out but
      // the engine wrote <repo>/mutation-out). Fixed: exit 0, no MISSING REPORT.
      expect(
        result.stderr,
        isNot(contains('MISSING REPORT')),
        reason: 'stderr: ${result.stderr}',
      );
      expect(result.exitCode, 0, reason: 'stderr: ${result.stderr}');
      // The report the engine wrote sits next to the sweep root, and the gate read it.
      expect(
        File('${repo.path}/mutation-out/mutation-test.xunit.xml').existsSync(),
        isTrue,
      );
    });

    test('a multi-package batch with a survivor lists it from the sweepRoot report', () async {
      final result = await runGate([
        '--budget',
        '5',
        '--max-files',
        '1',
      ], fakeSurvivor: 'sibling/lib/src/shared.dart');
      // The sweep report was found and read (not MISSING REPORT) and the survivor
      // is listed in the manifest spelling.
      expect(
        result.stderr,
        isNot(contains('MISSING REPORT')),
        reason: 'stderr: ${result.stderr}',
      );
      expect(result.exitCode, 1, reason: 'stderr: ${result.stderr}');
      final report = File('${pkg.path}/mutation-ratchet-survivors.md')
          .readAsStringSync();
      expect(report, contains('File: ../sibling/lib/src/shared.dart'));
    });
  });

  group('the issue 122 ratchet fixes (real gate)', () {
    late Directory repo;
    late String gateScript;

    // A fake zuraffa_mutation_test that records its argv to FAKE_ENGINE_LOG and
    // writes a clean report (dry runs carry the original line so the census can
    // compute spans). Real-gate tests only: the in-process harness injects its
    // own seam, which cannot observe engineArgs forwarding.
    final String recordingEngineSource = '''
      import 'dart:io';
      void main(List<String> args) {
        final log = Platform.environment['FAKE_ENGINE_LOG'];
        if (log != null) {
          File(log).writeAsStringSync('\$args\\n', mode: FileMode.append);
        }
        var out = '';
        var config = '';
        var dry = false;
        for (var i = 0; i < args.length; i++) {
          final a = args[i];
          if (a == '-o' || a == '--output') { out = args[++i]; }
          else if (a == '-d') { dry = true; }
          else if (a == '-f' || a == '--format') { i++; }
          else if (!a.startsWith('-')) { config = a; }
        }
        final dest = out.startsWith('/') ? out : '\${Directory.current.path}/\$out';
        Directory(dest).createSync(recursive: true);
        final files = RegExp(r'<file>([^<]*)</file>')
            .allMatches(File(config).readAsStringSync())
            .map((m) => m.group(1)!).toList();
        final buf = StringBuffer('<testsuites><testsuite>');
        for (final f in files) {
          if (dry) {
            buf.write('<testcase classname="\$f:1" name="builtin.op.leq">'
                '<failure type="undetected">Original line: int x = 1;\\nMutation: int x = 2;</failure></testcase>');
          } else {
            buf.write('<testcase classname="\$f:1" name="builtin.op.leq"/>');
          }
        }
        buf.write('</testsuite></testsuites>');
        File('\$dest/mutation-test.xunit.xml').writeAsStringSync(buf.toString());
        exit(0);
      }
    ''';

    Future<ProcessResult> runGate(
      List<String> extra, {
      Map<String, String>? env,
    }) {
      // The gate reads GITHUB_ACTIONS to choose hosted vs local consent; pin
      // these tests to the local path so they pass on hosted CI too.
      final environment = <String, String>{...Platform.environment, ...?env}
        ..remove('GITHUB_ACTIONS');
      return Process.run(
        Platform.resolvedExecutable,
        ['run', gateScript, 'ratchet', ...extra],
        workingDirectory: repo.path,
        environment: environment,
        includeParentEnvironment: false,
      );
    }

    setUp(() async {
      final root = Directory.systemTemp.createTempSync('iss122_rt_');
      repo = Directory('${root.path}/repo')..createSync();
      final fakeEngine = '${repo.path}/fake_engine';
      Directory(fakeEngine).createSync();
      File('$fakeEngine/pubspec.yaml').writeAsStringSync('''
        name: zuraffa_mutation_test
        environment:
          sdk: ^3.13.0
        executables:
          zuraffa_mutation_test: bin/zuraffa_mutation_test.dart
      ''');
      File('$fakeEngine/bin/zuraffa_mutation_test.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(recordingEngineSource);
      // The repo is the single package and depends on the fake engine, so the
      // gate sweeps it with the fake engine as its zuraffa_mutation_test.
      File('${repo.path}/pubspec.yaml').writeAsStringSync('''
        name: repo
        environment:
          sdk: ^3.13.0
        dependencies:
          zuraffa_mutation_test:
            path: fake_engine
      ''');
      _write(repo, 'lib/a.dart', '// a\n');
      _write(repo, 'mutation-scope.xml', _manifest(files: ['lib/a.dart']));
      _write(repo, 'mutation-sweep-backlog.txt', 'lib/a.dart\tslow\n');
      _write(repo, 'mutation-weights.txt', 'lib/a.dart 1\n');
      _write(repo, 'mutation-swept.txt', '# empty\n');
      _write(
        repo,
        'test/mutation_scope_inventory_test.dart',
        'const int mutationBacklogBudget = 1;\n',
      );
      _git(repo, ['init', '-q']);
      _git(repo, ['config', 'user.email', 't@t']);
      _git(repo, ['config', 'user.name', 't']);
      _git(repo, ['add', '-A']);
      _git(repo, ['commit', '-qm', 'fixture']);
      gateScript = '${await _packageRoot()}/bin/zmutation_gate.dart';
      Process.runSync('dart', [
        'pub',
        'get',
        '--offline',
      ], workingDirectory: repo.path);
    });
    tearDown(() {
      if (repo.existsSync()) repo.deleteSync(recursive: true);
    });

    test('root == "." logs the ledger name without truncating it', () async {
      // No --root: root is "." (the cwd == git top-level). The ledger log must
      // say "mutation-swept.txt", not "tation-swept.txt", and the ledger row
      // is the bare entry (repo root, no package prefix).
      final result = await runGate([
        '--allow-local-full',
        '--swept',
        'mutation-swept.txt',
        '--budget',
        '10',
      ]);
      expect(result.exitCode, 0, reason: 'stderr: ${result.stderr}');
      expect(result.stdout, contains('joined mutation-swept.txt'));
      // The buggy path truncated the ledger name to 'tation-swept.txt'; match
      // the full joined line so the correct name's substring can't false-pass.
      expect(result.stdout, isNot(contains('joined tation-swept.txt')));
      final rows = File('${repo.path}/mutation-swept.txt')
          .readAsStringSync()
          .split('\n')
          .where((String l) => l.isNotEmpty && !l.startsWith('#'))
          .toList();
      expect(rows, contains('lib/a.dart'));
      expect(
        rows,
        isNot(
          contains('${Directory(repo.path).uri.pathSegments.last}/lib/a.dart'),
        ),
      );
    });

    test(
      '--allow-local-full --engine-arg reaches the census and the batch sweep',
      () async {
        final log = '${repo.path}/engine-argv.log';
        final result = await runGate(
          [
            '--allow-local-full',
            '--engine-arg=--concurrency=2',
            '--budget',
            '10',
          ],
          env: {'FAKE_ENGINE_LOG': log},
        );
        expect(result.exitCode, 0, reason: 'stderr: ${result.stderr}');
        expect(
          File(log).existsSync(),
          isTrue,
          reason: 'the fake engine never ran',
        );
        final invocations = File(log).readAsStringSync().trim().split('\n');
        expect(invocations, isNotEmpty);
        for (final inv in invocations) {
          expect(
            inv,
            contains('--allow-local-full'),
            reason: 'invocation: $inv',
          );
          expect(inv, contains('--concurrency=2'), reason: 'invocation: $inv');
        }
        // The census (dry, -d) and the batch sweep both received the forwarded
        // engine arguments via _measureWeights and _sweep.
        final hasCensus = invocations.any((String i) {
          final toks = i.replaceAll('[', '').replaceAll(']', '').split(', ');
          return toks.contains('-d');
        });
        expect(
          hasCensus,
          isTrue,
          reason: 'expected a census invocation with -d: $invocations',
        );
      },
    );
  });
}
