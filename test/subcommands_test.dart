import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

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
      Directory.current = root.path;
    });

    tearDown(() {
      Directory.current = Directory.systemTemp.path;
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
          .run(<String>['delta', base, ...extra]);
      return (code, lines);
    }

    test('a scoped source change requires the sweep', () async {
      final base = _git(root, <String>['rev-parse', 'HEAD']);
      commit(<String, String>{'lib/src/aaa.dart': '// changed\n'}, 'lib');

      final (code, lines) = await delta(base);

      expect(code, 0);
      expect(lines, <String>['required=true']);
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

        final (code, lines) = await delta(base);

        expect(code, 0);
        expect(lines, <String>['required=false']);
      },
    );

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

      final (code, lines) = await delta(base);

      expect(code, 0);
      expect(lines, <String>['required=true']);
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
      final (code, _) = await delta('no-such-ref');

      expect(code, 2);
    });

    test('a missing base argument fails closed with exit 2', () async {
      final code = await GateCommand(log: (_) {}).run(<String>['delta']);

      expect(code, 2);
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
      Directory.current = root.path;
    });

    tearDown(() {
      Directory.current = Directory.systemTemp.path;
      root.deleteSync(recursive: true);
    });

    test('a clean tree passes', () async {
      final lines = <String>[];
      final code = await GateCommand(log: lines.add)
          .run(<String>['tree-guard']);

      expect(code, 0);
      expect(lines.single, contains('clean'));
    });

    test('a dirty tree fails and names the change', () async {
      _write(root, 'tracked.dart', '// edited\n');
      final code = await GateCommand(log: (_) {}).run(<String>['tree-guard']);

      expect(code, 1);
    });

    test('--restore puts a tracked file back', () async {
      _write(root, 'tracked.dart', '// edited\n');
      final lines = <String>[];
      final code = await GateCommand(log: lines.add)
          .run(<String>['tree-guard', '--restore']);

      expect(code, 0);
      expect(
        File('${root.path}/tracked.dart').readAsStringSync(),
        '// original\n',
      );
      expect(lines.join('\n'), contains('restored'));
    });
  });

  group('zmutation_gate ratchet', () {
    late Directory root;
    late List<String> lines;

    setUp(() {
      root = Directory.systemTemp.createTempSync('ratchet_subcommand_');
      Directory.current = root.path;
      lines = <String>[];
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
    });

    tearDown(() {
      Directory.current = Directory.systemTemp.path;
      root.deleteSync(recursive: true);
    });

    /// A census runner: writes [mass] mutants per file in the manifest.
    Future<int> census(
      Map<String, int> mass,
      String config,
      String out,
      String package,
    ) async {
      Directory(out).createSync(recursive: true);
      final files = RegExp(r'<file>([^<]*)</file>')
          .allMatches(File(config).readAsStringSync())
          .map((RegExpMatch m) => m.group(1)!)
          .toList();
      final rows = StringBuffer('<testsuites><testsuite>');
      for (final file in files) {
        for (var i = 0; i < (mass[file] ?? 1); i += 1) {
          rows.write(
            '<testcase classname="$file:${i + 1}" name="builtin.op.leq"/>',
          );
        }
      }
      rows.write('</testsuite></testsuites>');
      File('$out/mutation-test.xunit.xml').writeAsStringSync(rows.toString());
      return 0;
    }

    Future<(int, List<String>)> ratchet(
      List<String> extra, {
      Map<String, int> mass = const <String, int>{},
      bool survivor = false,
    }) async {
      final command = GateCommand(
        log: lines.add,
        drySweepRunner: (String config, String out, String package) =>
            census(mass, config, out, package),
        sweepRunner: (String config, String out, String package) async {
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            survivor
                ? '<testsuites><testsuite>'
                      '<testcase classname="lib/src/cheap.dart:1" name="builtin.op.leq">'
                      '<failure type="undetected">survived</failure>'
                      '</testcase></testsuite></testsuites>'
                : '<testsuites><testsuite>'
                      '<testcase classname="lib/src/cheap.dart:1" name="builtin.op.leq"/>'
                      '</testsuite></testsuites>',
          );
          return 0;
        },
      );
      final code = await command.run(<String>['ratchet', ...extra]);
      return (code, lines);
    }

    test('an empty backlog is a no-op', () async {
      _write(root, 'mutation-sweep-backlog.txt', '# nothing left\n');

      final (code, output) = await ratchet(<String>[]);

      expect(code, 0);
      expect(output.join('\n'), contains('backlog is empty'));
    });

    test('--dry-run picks the cheapest batch and changes nothing', () async {
      final manifestBefore = File('${root.path}/mutation-scope.xml')
          .readAsStringSync();

      final (code, output) = await ratchet(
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
      final (code, _) = await ratchet(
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
    });

    test('a survivor reverts the batch and fails', () async {
      final manifestBefore = File('${root.path}/mutation-scope.xml')
          .readAsStringSync();
      final registryBefore = File('${root.path}/mutation-sweep-backlog.txt')
          .readAsStringSync();

      final (code, _) = await ratchet(
        <String>['--budget', '10'],
        mass: <String, int>{'lib/src/cheap.dart': 5, 'lib/src/heavy.dart': 20},
        survivor: true,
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
        File('${root.path}/mutation-ratchet-survivors.md').existsSync(),
        isTrue,
      );
    });

    test('a missing registry is a usage error', () async {
      File('${root.path}/mutation-sweep-backlog.txt').deleteSync();

      final (code, _) = await ratchet(<String>[]);

      expect(code, 2);
    });
  });
}
