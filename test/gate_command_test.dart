import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:args/args.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// A `Stdout` that only records, so a test can read what the CLI wrote to
/// stderr without a subprocess.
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

/// Runs [command] with stderr redirected into a buffer, and returns its exit
/// code together with everything it wrote there.
Future<(int, String)> _runCapturingStderr(
  GateCommand command,
  List<String> arguments,
) async {
  final captured = _CapturedStdout();
  final code = await IOOverrides.runZoned(
    () => command.run(arguments),
    stderr: () => captured,
  );
  final output = captured.buffer.toString();
  await captured.close();
  return (code, output);
}

void main() {
  late Directory project;

  void wsWrite(String path, String content) {
    File('${project.path}/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  void wsGit(List<String> args) => Process.runSync('git', <String>[
    '-c',
    'user.email=t@t',
    '-c',
    'user.name=t',
    ...args,
  ], workingDirectory: project.path);

  void wsCommit(String message) {
    wsGit(<String>['add', '-A']);
    wsGit(<String>['commit', '-qm', message]);
  }

  setUp(() {
    final savedCwd = Directory.current;
    project = Directory.systemTemp.createTempSync('zmg_');
    addTearDown(() {
      if (project.existsSync()) {
        project.deleteSync(recursive: true);
      }
    });
    Directory('${project.path}/lib/src').createSync(recursive: true);
    for (final file in <String>['lib/a.dart', 'lib/src/b.dart']) {
      File('${project.path}/$file').writeAsStringSync('// scoped\n');
    }
    File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>
</mutations>
''');
    // Registered last so LIFO runs it before the temp directory is deleted.
    addTearDown(() => Directory.current = savedCwd);
    Directory.current = project.path;
  });

  test('grades a report and exits 1 on a survivor', () async {
    final report = File('${project.path}/report.xml')
      ..writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"><failure/></testcase>
  <testcase classname="lib/src/b.dart:1" name="builtin.op.leq"/>
</testsuite></testsuites>
''');
    final lines = <String>[];
    final command = GateCommand(log: lines.add);

    final code = await command.run(<String>['--report', report.path]);

    expect(code, 1);
    expect(lines.join('\n'), contains('survived  lib/a.dart:1 builtin.op.leq'));
    expect(
      lines.join('\n'),
      isNot(contains('more survivor(s)')),
      reason: 'a short survivor list is printed whole, with no elision',
    );
  });

  test('an explicit --require-cover fails a row-graded report missing a scope '
      'file', () async {
    final report = File('${project.path}/report.xml')
      ..writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"/>
</testsuite></testsuites>
''');

    final (code, err) = await _runCapturingStderr(
      GateCommand(log: (_) {}),
      <String>['--report', report.path, '--require-cover'],
    );

    expect(code, 1);
    expect(err, contains('does not include every scoped source file'));
    expect(err, contains('lib/src/b.dart'));
  });

  test('exits 0 when every mutant is killed', () async {
    final report = File('${project.path}/report.xml')
      ..writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"/>
  <testcase classname="lib/src/b.dart:1" name="builtin.op.leq"/>
</testsuite></testsuites>
''');
    final code = await GateCommand(log: (_) {})
        .run(<String>['--report', report.path]);

    expect(code, 0);
  });

  test(
    'fails a scoped file that produced no mutant under --strict only',
    () async {
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"/>
</testsuite></testsuites>
''');
      final lenient = await GateCommand(log: (_) {})
          .run(<String>['--report', report.path]);
      final strict = await GateCommand(log: (_) {})
          .run(<String>['--report', report.path, '--strict']);

      expect(lenient, 0);
      expect(strict, 1);
    },
  );

  test('refuses to GRADE a shard, because that re-partitions the scope', () async {
    // One scope, two partitions: a sweep partitions by the measured mass table,
    // a grading `--shard` re-derives a round-robin slice, and the gate then
    // demands a report for files another shard swept (the 2026-12-07 outage).
    // Grading takes the swept config itself; `--shard` stays for `--run` and for
    // planning/emitting, so this specific pairing is a usage error.
    final report = File('${project.path}/report.xml')
      ..writeAsStringSync('<testsuites><testsuite/></testsuites>');
    final (code, err) = await _runCapturingStderr(
      GateCommand(
        log: (_) {},
        sweepRunner: (String config, String out, String package) async => 0,
      ),
      <String>[
        '--report',
        report.path,
        '--shard',
        '0/2',
        '--out',
        '${project.path}/out',
      ],
    );
    expect(code, 2, reason: 'a usage error, not a silent re-partition');
    expect(err, contains('Pass `--scope <shard-config.xml>`'));
    expect(err, contains('instead of re-deriving the partition here'));
  });

  test(
    'grades the swept config through --config, whatever --shard said',
    () async {
      // The supported pairing after the split: the gate reads the config the
      // sweep wrote, so its slice IS the swept slice.
      final swept = File('${project.path}/shard-config.xml')
        ..writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
  <commands><command group="test" expected-return="0">true</command></commands>
</mutations>
''');
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync('<testsuites><testsuite/></testsuites>');
      final html = File('${project.path}/mutation-test-report.html')
        ..writeAsStringSync(
          '<html><body><table><tbody><tr>'
          '<td width="60%" class="FileLink"><a href="lib/a.dart.html">lib/a.dart</a></td>'
          '<td class="ItemReportHigh" width="10%">0 / 0</td>'
          '<td class="ItemReportHigh" width="10%">0 / 0</td></tr></tbody></table></body></html>',
        );
      expect(swept.existsSync() && html.existsSync(), isTrue);

      final lines = <String>[];
      final code =
          await GateCommand(
            log: lines.add,
            sweepRunner: (String config, String out, String package) async => 0,
          ).run(<String>[
            '--config',
            swept.path,
            '--report',
            report.path,
            '--require-cover',
            '--allow-zero-mutants',
          ]);
      expect(code, 0, reason: lines.join('\n'));
    },
  );

  test('emits a shard manifest whose union covers the scope', () async {
    final captured = <String>[];
    final command = GateCommand(log: captured.add);

    final code = await command.run(<String>['--emit-shard-config', '1/2']);

    expect(code, 0);
    final manifest = captured.join('\n');
    expect(
      manifest,
      anyOf(
        contains('<file>lib/a.dart</file>'),
        contains('<file>lib/src/b.dart</file>'),
      ),
    );
  });

  test('grades a totals report on its summed suite attributes', () async {
    final report = File('${project.path}/totals.xml')
      ..writeAsStringSync('''
<testsuites>
  <testsuite tests="10" failures="0" errors="0"/>
  <testsuite tests="5" failures="1" errors="0"/>
</testsuites>
''');
    final lines = <String>[];
    final code = await GateCommand(log: lines.add)
        .run(<String>['--no-require-cover', '--report', report.path]);

    expect(code, 1);
    expect(lines.join('\n'), contains('1 mutant(s) of 15 NOT killed'));
  });

  test(
    'fails when the scope changed and --require-report has no report',
    () async {
      final code = await GateCommand(log: (_) {})
          .run(const <String>['--require-report']);

      expect(code, 1);
    },
  );

  test(
    'a generated part is out of scope by default and in with the flag',
    () async {
      File('${project.path}/lib/a.zorphy.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('// generated\n');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/a.zorphy.dart</file>
  </files>
</mutations>
''');
      final report = File('${project.path}/r.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite tests="0" failures="0" errors="0"/></testsuites>',
        );
      final evidence = File('${project.path}/evidence.html')
        ..writeAsStringSync(
          '<table><tr><td class="FileLink">'
          '<a href="x">lib/a.dart</a>0 / 0</td></tr></table>',
        );
      final defaultLines = <String>[];
      await GateCommand(log: defaultLines.add).run(<String>[
        '--report',
        report.path,
        '--allow-zero-mutants',
        '--zero-mutant-evidence',
        evidence.path,
      ]);
      expect(
        defaultLines.join('\n'),
        contains('owns only zero-mutant files'),
        reason: 'the generated part must not be owed a mutant',
      );

      final defaultCode = await GateCommand(log: (_) {}).run(<String>[
        '--report',
        report.path,
        '--allow-zero-mutants',
        '--zero-mutant-evidence',
        evidence.path,
      ]);
      expect(
        defaultCode,
        0,
        reason: 'a generated part excluded from scope is never owed a mutant',
      );

      final includedCode = await GateCommand(log: (_) {}).run(<String>[
        '--report',
        report.path,
        '--require-cover',
        '--include-generated',
      ]);
      expect(
        includedCode,
        1,
        reason:
            '--include-generated puts the part back in scope, so the report '
            'owes it coverage',
      );
    },
  );

  test(
    '--run sweeps with the given config and grades the report it writes',
    () async {
      String? sweptConfig;
      String? sweptOut;
      final code = await GateCommand(
        log: (_) {},
        sweepRunner: (String config, String out, String package) async {
          sweptConfig = config;
          sweptOut = out;
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite tests="4" failures="0" errors="0"/></testsuites>',
          );
          return 1;
        },
      ).run(<String>['--no-require-cover', '--run', 'mutation-config.xml']);

      expect(sweptConfig, 'mutation-config.xml');
      expect(sweptOut, isNotNull);
      expect(
        code,
        0,
        reason: 'a 100% report is the verdict, not the tool exit',
      );
    },
  );

  test('--measure-weights reads its config from --root, not the CWD', () async {
    // The translated census rewrites the config it was handed; that path is
    // root-relative, so it must be read from --root like every other --config
    // read. Reading the process CWD instead censuses a same-named manifest
    // from the wrong tree.
    wsWrite('repo/pkg/lib/rooted.dart', '// rooted\n');
    wsWrite('repo/sibling/lib/b.dart', '// b\n');
    wsWrite(
      'repo/pkg/mutation-scope.xml',
      '<mutations version="1.2">\n'
          '  <files>\n'
          '    <file>lib/rooted.dart</file>\n'
          '    <file>../sibling/lib/b.dart</file>\n'
          '  </files>\n'
          '</mutations>\n',
    );
    wsGit(<String>['init', '-q', 'repo']);
    final root = Directory('${project.path}/repo/pkg').absolute.path;
    String? sweptConfig;
    String? sweptRoot;
    final code =
        await GateCommand(
          log: (_) {},
          drySweepRunner: (String config, String out, String package) async {
            sweptConfig = File(config).readAsStringSync();
            sweptRoot = package;
            Directory(out).createSync(recursive: true);
            File('$out/mutation-test.xunit.xml')
                .writeAsStringSync('<testsuites><testsuite/></testsuites>');
            return 0;
          },
        ).run(<String>[
          '--root',
          root,
          '--measure-weights',
          'weights.txt',
          '--out',
          'count-out',
        ]);

    expect(code, 0);
    expect(sweptRoot, Directory('${project.path}/repo').absolute.path);
    // The CWD's manifest names lib/a.dart and lib/src/b.dart; the root's names
    // lib/rooted.dart and a sibling. Only the root's may reach the census.
    expect(sweptConfig, contains('<file>pkg/lib/rooted.dart</file>'));
    expect(sweptConfig, contains('<file>sibling/lib/b.dart</file>'));
    expect(sweptConfig, isNot(contains('lib/a.dart')));
  });

  test('--run re-roots its own config, not the scope\'s', () async {
    // The run config reaches a sibling while the scope stays inside the
    // package: only the run config's own namespace can translate it.
    wsWrite('repo/pkg/lib/a.dart', '// a\n');
    wsWrite('repo/sibling/lib/b.dart', '// b\n');
    wsWrite(
      'repo/pkg/mutation-scope.xml',
      '<mutations version="1.2">\n'
          '  <files><file>lib/a.dart</file></files>\n'
          '</mutations>\n',
    );
    wsWrite(
      'repo/pkg/mutation-config.xml',
      '<mutations version="1.2">\n'
          '  <files>\n'
          '    <file>lib/a.dart</file>\n'
          '    <file>../sibling/lib/b.dart</file>\n'
          '  </files>\n'
          '  <commands>\n'
          '    <command group="test" expected-return="0" '
          'working-directory=".">dart test</command>\n'
          '  </commands>\n'
          '</mutations>\n',
    );
    wsGit(<String>['init', '-q', 'repo']);
    final root = Directory('${project.path}/repo/pkg').absolute.path;
    String? sweptConfig;
    String? sweptRoot;
    final code =
        await GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async {
            sweptConfig = File(config).readAsStringSync();
            sweptRoot = package;
            Directory(out).createSync(recursive: true);
            File('$out/mutation-test.xunit.xml')
                .writeAsStringSync('<testsuites><testsuite/></testsuites>');
            return 0;
          },
        ).run(<String>[
          '--root',
          root,
          '--run',
          'mutation-config.xml',
          '--out',
          'mutation-out',
        ]);

    expect(code, 0);
    expect(sweptRoot, Directory('${project.path}/repo').absolute.path);
    expect(sweptConfig, contains('<file>pkg/lib/a.dart</file>'));
    expect(sweptConfig, contains('<file>sibling/lib/b.dart</file>'));
    expect(sweptConfig, isNot(contains('<file>..')));
    expect(sweptConfig, contains('working-directory="pkg"'));
  });

  test('--run and --report together are a usage error', () async {
    final report = File('${project.path}/r.xml')..writeAsStringSync('<x/>');
    final code = await GateCommand(
      log: (_) {},
      sweepRunner: (String config, String out, String package) async => 0,
    ).run(<String>['--run', 'c.xml', '--report', report.path]);
    expect(code, 2);
  });

  test("--emit-shard-plan prints a shard's mass and files", () async {
    File('${project.path}/weights.txt')
        .writeAsStringSync('lib/a.dart 10\nlib/src/b.dart 3\n');
    final lines = <String>[];
    final code = await GateCommand(log: lines.add)
        .run(<String>['--weights', 'weights.txt', '--emit-shard-plan', '0/2']);
    expect(code, 0, reason: lines.join('\n'));
    final out = lines.join('\n');
    expect(out, contains('mass 10'));
    expect(out, contains('lib/a.dart'));
    expect(out, isNot(contains('lib/src/b.dart')));
  });

  test('--measure-weights writes the table --weights reads', () async {
    // A counting sweep: every mutant is recorded as Undetected, so the rows are
    // the census. `lib/src/b.dart` produces none and must still be listed.
    final code = await GateCommand(
      log: (_) {},
      drySweepRunner: (String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite tests="3" failures="3" errors="0">'
          '<testcase classname="lib/a.dart" name="builtin.op.eq"><failure/></testcase>'
          '<testcase classname="lib/a.dart" name="builtin.and"><failure/></testcase>'
          '<testcase classname="lib/a.dart" name="builtin.or"><failure/></testcase>'
          '</testsuite></testsuites>',
        );
        return 1;
      },
    ).run(<String>['--measure-weights', 'weights.txt', '--out', 'count-out']);

    expect(code, 0);
    final table = File('${project.path}/weights.txt').readAsStringSync();
    expect(table, contains('lib/a.dart 3'));
    expect(
      table,
      contains('lib/src/b.dart 0'),
      reason: 'a scoped file with no mutants is listed as 0, not omitted',
    );
  });

  test('--measure-weights records how far each mutant spans', () async {
    // The xunit failure text carries the whole matched region, so its newline
    // count is the span: a range cut inside a multi-line mutant is rejected by
    // both neighbouring shards and the mutant is swept by neither.
    final code = await GateCommand(
      log: (_) {},
      drySweepRunner: (String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite tests="2" failures="2" errors="0">'
          '<testcase classname="lib/a.dart" name="Line12_builtin.if_0">'
          '<failure type="undetected">\nFile: lib/a.dart\nLine: 12\n'
          'Original line: if (x &amp;&amp;\n  y) {\nMutation: if (x ||\n  y) {\n'
          '</failure></testcase>'
          '<testcase classname="lib/a.dart" name="Line30_builtin.op.eq_0">'
          '<failure type="undetected">\nFile: lib/a.dart\nLine: 30\n'
          'Original line: a == b;\nMutation: a != b;\n</failure></testcase>'
          '</testsuite></testsuites>',
        );
        return 1;
      },
    ).run(<String>['--measure-weights', 'weights.txt', '--out', 'count-out']);

    expect(code, 0);
    final table = File('${project.path}/weights.txt').readAsStringSync();
    expect(table, contains('# mutant-line lib/a.dart 12 1'));
    expect(table, contains('# mutant-span lib/a.dart 12 13'));
    expect(table, contains('# mutant-span lib/a.dart 30 30'));
  });

  test(
    '--measure-weights refuses a mutant whose span it cannot read',
    () async {
      final lines = <String>[];
      final code = await GateCommand(
        log: lines.add,
        drySweepRunner: (String config, String out, String package) async {
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite tests="1" failures="1" errors="0">'
            '<testcase classname="lib/a.dart" name="Line12_builtin.if_0">'
            '<failure type="undetected"/></testcase>'
            '</testsuite></testsuites>',
          );
          return 1;
        },
      ).run(<String>['--measure-weights', 'weights.txt', '--out', 'count-out']);

      expect(code, 2, reason: lines.join('\n'));
      expect(
        File('${project.path}/weights.txt').existsSync(),
        isFalse,
        reason: 'a span the census cannot read must not become a table',
      );
    },
  );

  test('--measure-weights sweeps dry, and the config as written', () async {
    // The census is the sweep's own `-d/--dry`: mutation_test records every
    // mutant as Undetected without spawning a test process and without writing
    // a mutated source (`lib/src/mutation_test.dart`: `checkTests` returns on
    // dry, `_runTest` returns before `system.writeFile`, and `createReport`
    // still runs). Substituting a `true` command instead bought the same rows
    // for one process per mutant and one in-place rewrite of each scoped source
    // per mutant — a counting run that dies mid-way leaves a mutated source in
    // the tree, and a config it rewrote is not the config it measured
    // (issue #130).
    final scope = File('${project.path}/mutation-scope.xml').readAsStringSync();
    var graded = false;
    String? sweptConfig;
    final code = await GateCommand(
      log: (_) {},
      sweepRunner: (String config, String out, String package) async {
        graded = true;
        return 0;
      },
      drySweepRunner: (String config, String out, String package) async {
        sweptConfig = File(config).readAsStringSync();
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite tests="1" failures="1" errors="0">'
          '<testcase classname="lib/a.dart" name="builtin.op.eq"><failure/></testcase>'
          '</testsuite></testsuites>',
        );
        return 0;
      },
    ).run(<String>['--measure-weights', 'weights.txt', '--out', 'count-out']);

    expect(code, 0);
    expect(
      graded,
      isFalse,
      reason: 'a counting sweep must not run a single mutant test',
    );
    expect(
      sweptConfig,
      scope,
      reason:
          'the census reads the config as written; rewriting its command '
          'measures a document no one runs',
    );
  });

  test('--measure-weights refuses a report a previous census left', () async {
    // `-d` makes every mutant Undetected, so `mutation_test` exits non-zero on a
    // *successful* census and the exit code cannot say which run wrote the
    // report. A sweep that aborts before `createReport` leaves the previous
    // census's xunit file in the out dir, and reading it would write a mass
    // table that no longer describes the scope — the silent mis-partition
    // `MutationWeights` exists to prevent.
    Directory('count-out').createSync(recursive: true);
    File('count-out/mutation-test.xunit.xml').writeAsStringSync(
      '<testsuites><testsuite tests="1" failures="1" errors="0">'
      '<testcase classname="lib/a.dart" name="builtin.op.eq"><failure/></testcase>'
      '</testsuite></testsuites>',
    );
    final lines = <String>[];
    final code = await GateCommand(
      log: lines.add,
      drySweepRunner: (String config, String out, String package) async => 255,
    ).run(<String>['--measure-weights', 'weights.txt', '--out', 'count-out']);

    expect(code, 2, reason: lines.join('\n'));
    expect(
      File('${project.path}/weights.txt').existsSync(),
      isFalse,
      reason: 'a stale report must not become this run\'s mass table',
    );
  });

  test('the census argv is a dry sweep and the grading argv is not', () {
    final census = GateCommand.sweepArguments('scope.xml', 'out', dry: true);
    final grading = GateCommand.sweepArguments('scope.xml', 'out');

    expect(
      GateCommand(log: (_) {}).drySweepRunner,
      isNot(same(GateCommand(log: (_) {}).sweepRunner)),
      reason: 'the census must never be wired to the grading sweep',
    );
    expect(census, contains('-d'));
    expect(grading, isNot(contains('-d')));
    expect(census.where((String a) => a != '-d'), grading);
    expect(census, contains('scope.xml'));
    expect(census, contains('out'));
  });

  test('passes a diff that touches no scoped file', () async {
    void git(List<String> args) =>
        Process.runSync('git', args, workingDirectory: project.path);
    git(<String>['init', '-q']);
    git(<String>['add', '-A']);
    git(<String>[
      '-c', 'user.email=t@t', '-c', 'user.name=t', 'commit', '-qm', 'one', //
    ]);
    File('${project.path}/README.md').writeAsStringSync('docs\n');
    git(<String>['add', '-A']);
    git(<String>[
      '-c', 'user.email=t@t', '-c', 'user.name=t', 'commit', '-qm', 'docs', //
    ]);

    final lines = <String>[];
    final code = await GateCommand(log: lines.add)
        .run(<String>['--base', 'HEAD~1']);

    expect(code, 0);
    expect(lines.join('\n'), contains('SKIPPED: diff touches no scoped files'));
    expect(
      lines.join('\n'),
      contains('mutants: 0 (0 killed, 0 excluded by proof, 0 survived)'),
      reason: 'a skipped sweep is a measured zero-mutant run, not unmeasured',
    );
  });

  test(
    'a base branch that moved does not hand the diff its own changes',
    () async {
      void git(List<String> args) => Process.runSync('git', <String>[
        '-c',
        'user.email=t@t',
        '-c',
        'user.name=t',
        ...args,
      ], workingDirectory: project.path);
      git(<String>['init', '-q']);
      git(<String>['add', '-A']);
      git(<String>['commit', '-qm', 'base']);
      final baseBranch = Process.runSync('git', <String>[
        'rev-parse',
        '--abbrev-ref',
        'HEAD',
      ], workingDirectory: project.path).stdout.toString().trim();

      // The PR: documentation only.
      git(<String>['checkout', '-q', '-b', 'pr']);
      File('${project.path}/README.md').writeAsStringSync('docs\n');
      git(<String>['add', '-A']);
      git(<String>['commit', '-qm', 'docs']);

      // The base branch moves: a gated file lands while the PR is open.
      git(<String>['checkout', '-q', baseBranch]);
      File('${project.path}/lib/a.dart').writeAsStringSync('// mainline\n');
      git(<String>['add', '-A']);
      git(<String>['commit', '-qm', 'feat: mainline lib change']);

      final lines = <String>[];
      final code = await GateCommand(log: lines.add)
          .run(<String>['--base', 'pr', '--head', 'pr']);

      expect(
        code,
        0,
        reason:
            'the diff starts at the merge base, so a lib change only the base '
            'branch made is not this change\'s evidence to produce',
      );
      expect(
        lines.join('\n'),
        contains('SKIPPED: diff touches no scoped files'),
      );
    },
  );

  test(
    'emits a shard manifest to a file when a path follows the spec',
    () async {
      final out = '${project.path}/shard-scope.xml';
      final code = await GateCommand(log: (_) {}).run(<String>[
        '--emit-shard-config', '0/2', '--emit-out', out, //
      ]);

      expect(code, 0);
      expect(File(out).readAsStringSync(), contains('<file>'));
    },
  );

  test(
    'rejects a scope that resolves to nothing instead of reporting green',
    () async {
      File('${project.path}/mutation-scope.xml').writeAsStringSync(
        '<mutations><files><file>lib/gone.dart</file></files></mutations>',
      );
      final code = await GateCommand(log: (_) {}).run(const <String>[]);

      expect(code, 2);
    },
  );

  group('--survey', () {
    String survivorReport() => '''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:2" name="builtin.op.and"><failure>File: lib/a.dart
Original line: if (a &amp;&amp; b) return 1;
Mutation: if (a || b) return 1;
</failure></testcase>
  <testcase classname="lib/a.dart:5" name="builtin.op.eq"/>
</testsuite></testsuites>
''';

    test(
      'names every survivor with the text it changed, and exits 1',
      () async {
        final lines = <String>[];
        String? swept;
        final command = GateCommand(
          log: lines.add,
          sweepRunner: (String config, String out, String package) async {
            swept = File(config).readAsStringSync();
            Directory(out).createSync(recursive: true);
            File('$out/mutation-test.xunit.xml')
                .writeAsStringSync(survivorReport());
            return 0;
          },
        );

        final code = await command.run(<String>[
          '--survey',
          '--file',
          'lib/a.dart',
          '--command',
          'dart test test/a_test.dart',
          '--out',
          '${project.path}/survey-out',
        ]);

        expect(code, 1);
        expect(swept, contains('<file>lib/a.dart</file>'));
        expect(
          swept,
          contains(
            '<command group="test">dart test test/a_test.dart</command>',
          ),
        );
        final out = lines.join('\n');
        expect(out, contains('1 file(s)'));
        expect(out, contains('2 mutant(s), 1 survivor(s)'));
        expect(out, contains('lib/a.dart:2'));
        expect(out, contains('was: if (a && b) return 1;'));
        expect(out, contains('now: if (a || b) return 1;'));
      },
    );

    test('falls back to the scope command and exits 0 when clean', () async {
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
  <commands>
    <command group="test">dart test test/scoped_test.dart</command>
  </commands>
</mutations>
''');
      final lines = <String>[];
      String? swept;
      final command = GateCommand(
        log: lines.add,
        sweepRunner: (String config, String out, String package) async {
          swept = File(config).readAsStringSync();
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:2" name="builtin.op.eq"/>
</testsuite></testsuites>
''');
          return 0;
        },
      );

      final code = await command.run(<String>[
        '--survey',
        '--out',
        '${project.path}/survey-out-clean',
      ]);

      expect(code, 0);
      expect(
        swept,
        contains(
          '<command group="test">dart test test/scoped_test.dart</command>',
        ),
      );
      expect(lines.join('\n'), contains('every surveyed mutant was killed'));
    });

    test(
      'reads <command> through the XML parser, entities and CDATA too',
      () async {
        File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
  <commands>
    <command group="test">echo a &amp;&amp; b</command>
    <command group="test"><![CDATA[test a < b]]></command>
    <command group="test">dart test \\
  --coverage</command>
  </commands>
</mutations>
''');
        String? swept;
        final code = await GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async {
            swept = File(config).readAsStringSync();
            Directory(out).createSync(recursive: true);
            File('$out/mutation-test.xunit.xml').writeAsStringSync(
              '<testsuites><testsuite>'
              '<testcase classname="lib/a.dart:1" name="m"/>'
              '</testsuite></testsuites>',
            );
            return 0;
          },
        ).run(<String>['--survey', '--out', '${project.path}/survey-out-xml']);

        expect(code, 0);
        // Decoded by the parser, then re-escaped into the emitted manifest: a
        // regex over the raw source would leave `&amp;&amp;` undecoded and truncate
        // the CDATA command at its `<`.
        expect(swept, contains('echo a &amp;&amp; b'));
        expect(swept, contains('test a &lt; b'));
        // A command is shell text: its own line break and indentation are
        // collapsed to one space, never carried into the emitted manifest.
        expect(swept, contains(r'dart test \ --coverage'));
      },
    );

    test('carries every scope command into the survey, so a ladder is not cut '
        'to its first leg', () async {
      // `mutation_test` grades a mutant against each `<command>` in turn. A
      // survey that kept only the first leg would grade against the cheap suite
      // alone and report the survivors of a suite that never ran.
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
  <commands>
    <command group="test">bash ../scripts/mutation_test_command.sh</command>
    <command group="test">dart test test/parser/a_test.dart</command>
  </commands>
</mutations>
''');
      String? swept;
      final command = GateCommand(
        log: (String _) {},
        sweepRunner: (String config, String out, String package) async {
          swept = File(config).readAsStringSync();
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:2" name="builtin.op.eq"/>
</testsuite></testsuites>
''');
          return 0;
        },
      );

      final code = await command.run(<String>[
        '--survey',
        '--out',
        '${project.path}/survey-out-ladder',
      ]);

      expect(code, 0);
      expect(
        swept,
        contains(
          '<command group="test">bash ../scripts/mutation_test_command.sh'
          '</command>',
        ),
      );
      expect(
        swept,
        contains(
          '<command group="test">dart test test/parser/a_test.dart</command>',
        ),
      );
      // Document order, not sorted: the ladder's cheap leg must stay first.
      expect(
        swept!.indexOf('mutation_test_command.sh'),
        lessThan(swept!.indexOf('test/parser/a_test.dart')),
      );
    });

    test('is a usage error when there is nothing to sweep', () async {
      File('${project.path}/mutation-scope.xml').writeAsStringSync(
        '<mutations version="1.2"><files></files>'
        '<commands><command group="test">true</command></commands></mutations>',
      );

      final code = await GateCommand(
        log: (String _) {},
      ).run(<String>['--survey', '--out', '${project.path}/survey-out-empty']);

      expect(code, 2);
    });
  });

  group('--survey — nothing swept', () {
    test('a survey that produced no mutants is a config error, not a pass', () async {
      final lines = <String>[];
      final command = GateCommand(
        log: lines.add,
        sweepRunner: (String config, String out, String package) async {
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite></testsuite></testsuites>',
          );
          return 0;
        },
      );

      final code = await command.run(<String>[
        '--survey',
        '--file',
        'lib/a.dart',
        '--command',
        'true',
        '--out',
        '${project.path}/survey-out-none',
      ]);

      // Exit 2, not 0: nothing was probed, so "every surveyed mutant was
      // killed" would be a silent pass — and the usual cause is a consumer that
      // does not depend on mutation_test at all.
      expect(code, 2);
      expect(lines.join('\n'), isNot(contains('was killed')));
    });

    test('names a surveyed file that produced no mutants', () async {
      final lines = <String>[];
      final command = GateCommand(
        log: lines.add,
        sweepRunner: (String config, String out, String package) async {
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:2" name="builtin.op.eq"/>
</testsuite></testsuites>
''');
          return 0;
        },
      );

      final code = await command.run(<String>[
        '--survey',
        '--file',
        'lib/a.dart',
        '--file',
        'lib/src/b.dart',
        '--command',
        'true',
        '--out',
        '${project.path}/survey-out-partial',
      ]);

      expect(code, 0);
      // A surveyed file with zero mutants is reported, never hidden behind the
      // files that did mutate.
      expect(lines.join('\n'), contains('no mutants in lib/src/b.dart'));
    });
  });

  group('--emit-changed-config', () {
    void git(List<String> args) => Process.runSync('git', <String>[
      '-c',
      'user.email=t@t',
      '-c',
      'user.name=t',
      ...args,
    ], workingDirectory: project.path);

    void commitAll(String message) {
      git(<String>['add', '-A']);
      git(<String>['commit', '-qm', message]);
    }

    setUp(() {
      git(<String>['init', '-q']);
      commitAll('base');
    });

    test('a promotion sweeps the file the manifest just scoped', () async {
      // arrrrny/zorphy#978 promoted `lib/src/c.dart` by editing the manifest
      // only. The path diff sees the manifest, not the source, so this command
      // answered "touches no scoped file — nothing to sweep": the push twin
      // skipped and the promoted file's mutants were graded by nobody
      // (zorphy#981). A newly scoped file's first sweep is the one that decides
      // whether its assertions exist at all.
      //
      // The file has to exist BEFORE the promotion commit, or the path diff
      // finds it as an added source and this case proves nothing.
      File('${project.path}/lib/src/c.dart').writeAsStringSync('// scoped\n');
      commitAll('add an unscoped source');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/src/b.dart</file>
    <file>lib/src/c.dart</file>
  </files>
</mutations>
''');
      commitAll('promote c');

      final lines = <String>[];
      final code = await GateCommand(log: lines.add).run(<String>[
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed-scope.xml',
      ]);

      expect(code, 0);
      final emitted = File('${project.path}/changed-scope.xml')
          .readAsStringSync();
      expect(
        emitted,
        contains('<file>lib/src/c.dart</file>'),
        reason:
            'a promotion is a change to what the sweep judges, so the newly '
            'scoped file must be swept:\n$emitted',
      );
      expect(
        emitted,
        isNot(contains('<file>lib/a.dart</file>')),
        reason: 'an untouched scoped file stays out of the slice',
      );
    });

    test('a promotion outside --lib-path stays out of the slice', () async {
      // The caller declares the trees its sweep owns. A promotion that names
      // another repository's tree must not widen the slice past that
      // namespace: a sweep handed it would try to mutate a path outside its
      // write scope (arrrrny/zorphy's tree guard only covers LIB_PATHS).
      Directory('${project.path}/other/lib').createSync(recursive: true);
      File('${project.path}/other/lib/x.dart')
          .writeAsStringSync('// sibling\n');
      File('${project.path}/lib/src/c.dart').writeAsStringSync('// own\n');
      commitAll('add sources');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/src/b.dart</file>
    <file>lib/src/c.dart</file>
    <file>../other/lib/x.dart</file>
  </files>
</mutations>
''');
      commitAll('promote c and the sibling');

      final code = await GateCommand(log: (String _) {}).run(<String>[
        '--base',
        'HEAD~1',
        '--lib-path',
        'lib/',
        // A second declared tree that owns nothing in this promotion: the
        // entry is kept because ONE declared tree covers it, not because
        // every one does.
        '--lib-path',
        'otherlib/',
        '--emit-changed-config',
        'changed-scope.xml',
      ]);

      expect(code, 0);
      final emitted = File('${project.path}/changed-scope.xml')
          .readAsStringSync();
      expect(emitted, contains('<file>lib/src/c.dart</file>'));
      expect(
        emitted,
        isNot(contains('<file>../other/lib/x.dart</file>')),
        reason:
            'the caller declared lib/ as the tree its sweep owns:\n$emitted',
      );
    });

    test('a package-dir manifest folds to the declared tree', () async {
      // `_dirOf(manifestPath)` is the part most likely to regress: a manifest
      // under pkg/ spells its entries package-relative, so the comparison has
      // to resolve them before matching. The tree is written without its
      // trailing slash on purpose: `startsWith` is a raw prefix, and only
      // normalization keeps `pkg/lib` from also matching `pkg/library/`.
      Directory('${project.path}/pkg/lib/src').createSync(recursive: true);
      Directory('${project.path}/pkg/library').createSync(recursive: true);
      Directory('${project.path}/other/lib').createSync(recursive: true);
      File('${project.path}/pkg/lib/src/c.dart').writeAsStringSync('// own\n');
      File('${project.path}/pkg/library/l.dart')
          .writeAsStringSync('// prefix\n');
      File('${project.path}/other/lib/x.dart')
          .writeAsStringSync('// sibling\n');
      File('${project.path}/pkg/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
</mutations>
''');
      commitAll('base for the package manifest');
      File('${project.path}/pkg/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/src/c.dart</file>
    <file>../other/lib/x.dart</file>
    <file>library/l.dart</file>
  </files>
</mutations>
''');
      commitAll('promote under the package manifest');

      final code = await GateCommand(log: (String _) {}).run(<String>[
        '--config',
        'pkg/mutation-scope.xml',
        '--base',
        'HEAD~1',
        '--lib-path',
        'pkg/lib',
        '--emit-changed-config',
        'changed-scope.xml',
      ]);

      expect(code, 0);
      final emitted = File('${project.path}/changed-scope.xml')
          .readAsStringSync();
      expect(emitted, contains('<file>lib/src/c.dart</file>'));
      expect(
        emitted,
        isNot(contains('<file>../other/lib/x.dart</file>')),
        reason: 'the sibling resolves outside pkg/lib/:\n$emitted',
      );
      expect(
        emitted,
        isNot(contains('<file>library/l.dart</file>')),
        reason:
            'pkg/lib is a directory, not a prefix of pkg/library:\n$emitted',
      );
    });

    test('a changed sibling outside --lib-path stays out of the slice', () async {
      // The diff intersection is the slice's second source, and the existing
      // promotion test never exercises it: the sibling is committed before the
      // promotion, so it is not in the diff. Here it is scoped at the base and
      // then changed, which lands it in the intersection while the promotion
      // never names it.
      Directory('${project.path}/other/lib').createSync(recursive: true);
      File('${project.path}/other/lib/x.dart')
          .writeAsStringSync('// sibling\n');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/src/b.dart</file>
    <file>../other/lib/x.dart</file>
  </files>
</mutations>
''');
      commitAll('scope the sibling');
      File('${project.path}/other/lib/x.dart')
          .writeAsStringSync('// changed\n');
      File('${project.path}/lib/src/c.dart').writeAsStringSync('// promoted\n');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/src/b.dart</file>
    <file>../other/lib/x.dart</file>
    <file>lib/src/c.dart</file>
  </files>
</mutations>
''');
      commitAll('change the sibling and promote c');

      final code = await GateCommand(log: (String _) {}).run(<String>[
        '--base',
        'HEAD~1',
        // `./` is the spelling a caller naturally writes; before normalization
        // it matched nothing and the slice came out empty.
        '--lib-path',
        './lib/',
        '--emit-changed-config',
        'changed-scope.xml',
      ]);

      expect(code, 0);
      final emitted = File('${project.path}/changed-scope.xml')
          .readAsStringSync();
      expect(emitted, contains('<file>lib/src/c.dart</file>'));
      expect(
        emitted,
        isNot(contains('<file>../other/lib/x.dart</file>')),
        reason:
            'the sibling changed, but it is outside the declared tree:\n'
            '$emitted',
      );
    });

    test('a manifest that did not exist at the base sweeps nothing', () async {
      // A NEW manifest is a new scope, not a promotion: sweeping the whole tree
      // because somebody created the file is not what this gate is for.
      File('${project.path}/mutation-scope.xml').deleteSync();
      File('${project.path}/lib/a.dart').writeAsStringSync('// changed\n');
      commitAll('drop the manifest');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/src/b.dart</file>
  </files>
</mutations>
''');
      commitAll('recreate the manifest');

      final lines = <String>[];
      final code = await GateCommand(log: lines.add).run(<String>[
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed-scope.xml',
      ]);

      expect(code, 0);
      expect(
        File('${project.path}/changed-scope.xml').existsSync(),
        isFalse,
        reason: 'the base carries no manifest, so nothing was promoted',
      );
      expect(lines.join('\n'), contains('touches no scoped file'));
    });

    test('writes only the scoped files the diff touches', () async {
      File('${project.path}/lib/src/b.dart').writeAsStringSync('// changed\n');
      commitAll('touch b');

      final lines = <String>[];
      final code = await GateCommand(log: lines.add).run(<String>[
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed-scope.xml',
      ]);

      expect(code, 0);
      final emitted = File('${project.path}/changed-scope.xml')
          .readAsStringSync();
      expect(emitted, contains('<file>lib/src/b.dart</file>'));
      expect(emitted, isNot(contains('<file>lib/a.dart</file>')));
      expect(
        lines.join('\n'),
        contains('1/2 scoped file(s) touched by HEAD~1..HEAD'),
      );
    });

    test(
      'keeps the scope command and exclusions in the emitted slice',
      () async {
        File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/src/b.dart</file>
  </files>
  <exclude><regex pattern="generated"/></exclude>
  <commands>
    <command group="test">dart test test/a_test.dart</command>
  </commands>
</mutations>
''');
        File('${project.path}/lib/a.dart').writeAsStringSync('// changed\n');
        commitAll('touch a');

        final code = await GateCommand(log: (String _) {}).run(<String>[
          '--base',
          'HEAD~1',
          '--emit-changed-config',
          'slice.xml',
        ]);

        expect(code, 0);
        final emitted = File('${project.path}/slice.xml').readAsStringSync();
        // A slice is the same sweep narrowed, never a second config with
        // different rules: the command and the exclusions must survive.
        expect(
          emitted,
          contains(
            '<command group="test">dart test test/a_test.dart</command>',
          ),
        );
        expect(emitted, contains('pattern="generated"'));
        expect(emitted, contains('<file>lib/a.dart</file>'));
        expect(emitted, isNot(contains('<file>lib/src/b.dart</file>')));
      },
    );

    test(
      'matches a sibling-package entry the way the diff spells it',
      () async {
        // The manifest is written in its package's spelling; the diff never is.
        Directory('${project.path}/pkg').createSync(recursive: true);
        Directory('${project.path}/other/lib').createSync(recursive: true);
        File('${project.path}/other/lib/x.dart').writeAsStringSync('// base\n');
        File('${project.path}/pkg/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files>
    <file>lib/own.dart</file>
    <file>../other/lib/x.dart</file>
  </files>
  <commands><command group="test">true</command></commands>
</mutations>
''');
        File('${project.path}/pkg/lib/own.dart').parent
            .createSync(recursive: true);
        File('${project.path}/pkg/lib/own.dart').writeAsStringSync('// base\n');
        commitAll('scaffold');

        File('${project.path}/other/lib/x.dart')
            .writeAsStringSync('// changed\n');
        commitAll('touch the sibling');

        final lines = <String>[];
        final code = await GateCommand(log: lines.add).run(<String>[
          '--config',
          'pkg/mutation-scope.xml',
          '--base',
          'HEAD~1',
          '--emit-changed-config',
          'pkg/slice.xml',
        ]);

        expect(code, 0);
        final emitted = File('${project.path}/pkg/slice.xml')
            .readAsStringSync();
        // Re-spelled from the repository root: the engine refuses `..` in a
        // <file>, and the command directory moves with the entry.
        expect(emitted, contains('<file>other/lib/x.dart</file>'));
        expect(emitted, isNot(contains('<file>..')));
        expect(emitted, isNot(contains('<file>lib/own.dart</file>')));
      },
    );

    test('says so and writes nothing when the diff misses the scope', () async {
      File('${project.path}/NOTES.md').writeAsStringSync('docs\n');
      commitAll('docs only');

      final lines = <String>[];
      final code = await GateCommand(
        log: lines.add,
      ).run(<String>['--base', 'HEAD~1', '--emit-changed-config', 'never.xml']);

      expect(code, 0);
      expect(
        lines.join('\n'),
        contains('touches no scoped file — nothing to sweep'),
      );
      expect(File('${project.path}/never.xml').existsSync(), isFalse);
    });

    test('is a usage error without a base ref', () async {
      final code = await GateCommand(log: (String _) {})
          .run(<String>['--emit-changed-config', 'x.xml']);

      expect(code, 2);
    });
  });

  group('--emit-files-config', () {
    // The outer fixture provides `project` (lib/a.dart, lib/src/b.dart and a
    // scope over them) with the working directory already set to it. Add a
    // third file and widen the scope so the "not listed stays out" assertion
    // has a real excluded file; cwd and the lifecycle belong to the fixture.
    setUp(() {
      File('${project.path}/lib/src/d.dart').writeAsStringSync('// scoped\n');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file><file>lib/src/d.dart</file></files>
</mutations>
''');
    });

    test('emits exactly the listed files, not the rest of the scope', () async {
      final lines = <String>[];
      final code = await GateCommand(log: lines.add).run(<String>[
        '--files',
        'lib/a.dart,lib/src/d.dart',
        '--emit-files-config',
        'out.xml',
      ]);

      expect(code, 0);
      final emitted = File('${project.path}/out.xml').readAsStringSync();
      expect(emitted, contains('<file>lib/a.dart</file>'));
      expect(emitted, contains('<file>lib/src/d.dart</file>'));
      expect(
        emitted,
        isNot(contains('lib/src/b.dart')),
        reason: 'a file not in the --files list stays out of the manifest',
      );
    });

    test('repeatable --files entries union into one set', () async {
      final code = await GateCommand(log: (_) {}).run(<String>[
        '--files',
        'lib/a.dart',
        '--files',
        'lib/src/d.dart',
        '--emit-files-config',
        'out.xml',
      ]);

      expect(code, 0);
      final emitted = File('${project.path}/out.xml').readAsStringSync();
      expect(emitted, contains('<file>lib/a.dart</file>'));
      expect(emitted, contains('<file>lib/src/d.dart</file>'));
      expect(emitted, isNot(contains('lib/src/b.dart')));
    });

    test('a path that does not exist is a usage error (exit 2)', () async {
      final code = await GateCommand(log: (_) {}).run(<String>[
        '--files',
        'lib/a.dart,nope.dart',
        '--emit-files-config',
        'out.xml',
      ]);

      expect(code, 2);
    });

    test('--emit-files-config without --files is a usage error', () async {
      final code = await GateCommand(log: (_) {})
          .run(<String>['--emit-files-config', 'out.xml']);

      expect(code, 2);
    });

    test('a requested file with no explicit manifest entry is emitted, not '
        'dropped', () async {
      // Reproduces the review finding: --files names c, the manifest lists a,b
      // explicitly and scopes nothing else, yet the emitted manifest held only
      // a — a requested file silently dropped (false-green under-cover).
      File('${project.path}/lib/c.dart').writeAsStringSync('// scoped\n');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>
</mutations>
''');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--files',
        'lib/a.dart,lib/c.dart',
        '--emit-files-config',
        'out.xml',
      ]);

      expect(code, 0);
      final emitted = File('${project.path}/out.xml').readAsStringSync();
      expect(emitted, contains('<file>lib/a.dart</file>'));
      expect(
        emitted,
        contains('<file>lib/c.dart</file>'),
        reason:
            'a requested file the manifest does not list explicitly must '
            'still be carried — never silently dropped',
      );
      expect(
        emitted,
        isNot(contains('lib/src/b.dart')),
        reason: 'a file not in the --files list stays out of the manifest',
      );
    });

    test(
      'a requested file covered only by an include is emitted, not dropped',
      () async {
        // The include variant: the manifest scopes c via <include> but has no
        // explicit entry for it. mutation_test reads <files>, not <include>, so
        // the subset must materialize c as an explicit entry or the slice
        // under-covers the requested set.
        File('${project.path}/lib/c.dart').writeAsStringSync('// scoped\n');
        File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>
  <include>lib/*.dart</include>
</mutations>
''');

        final code = await GateCommand(log: (_) {}).run(<String>[
          '--files',
          'lib/a.dart,lib/c.dart',
          '--emit-files-config',
          'out.xml',
        ]);

        expect(code, 0);
        final emitted = File('${project.path}/out.xml').readAsStringSync();
        expect(emitted, contains('<file>lib/a.dart</file>'));
        expect(
          emitted,
          contains('<file>lib/c.dart</file>'),
          reason:
              'an include-covered requested file must be carried as an '
              'explicit <file> entry — mutation_test reads <files> only',
        );
        expect(
          emitted,
          isNot(contains('lib/src/b.dart')),
          reason: 'a file not in the --files list stays out of the manifest',
        );
      },
    );
  });

  group('--aggregate-shards', () {
    void shard(
      Directory root,
      String name, {
      required int tests,
      int failures = 0,
      int errors = 0,
      String head = 'abc123',
      List<String> files = const <String>['lib/a.dart'],
      bool writeFiles = true,
      bool writeHead = true,
      String? report,
    }) {
      final dir = Directory('${root.path}/$name')..createSync(recursive: true);
      File('${dir.path}/mutation-test.xunit.xml').writeAsStringSync(
        report ??
            '<testsuites><testsuite tests="$tests" failures="$failures" '
                'errors="$errors"/></testsuites>',
      );
      if (writeHead) {
        File('${dir.path}/mutation-run.head').writeAsStringSync('$head\n');
      }
      if (writeFiles) {
        File('${dir.path}/mutation-shard-files')
            .writeAsStringSync('${files.join('\n')}\n');
      }
    }

    test('passes with published JSON evidence and no xunit sibling', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      final dir = Directory('${reports.path}/mutation-shard-0')
        ..createSync(recursive: true);
      File('${dir.path}/mutation-test-report.json').writeAsStringSync('''
{
  "schemaVersion": 1,
  "toolVersion": "mutation-test version: 2.0.0",
  "summary": {"total": 1, "detected": 1, "undetected": 0},
  "files": [
    {"path": "lib/a.dart", "total": 1, "detected": 1},
    {"path": "lib/src/b.dart", "total": 0, "detected": 0}
  ],
  "mutants": [
    {"id": 0, "file": "lib/a.dart", "line": 2, "ruleId": "builtin.if", "status": "detected"}
  ]
}
''');
      File('${dir.path}/mutation-shard-files')
          .writeAsStringSync('lib/a.dart\nlib/src/b.dart\n');
      File('${dir.path}/mutation-run.head').writeAsStringSync('abc123\n');

      final lines = <String>[];
      final code = await GateCommand(log: lines.add).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '1',
        '--expect-head',
        'abc123',
      ]);

      expect(code, 0, reason: lines.join('\n'));
      expect(
        lines.join('\n'),
        contains('mutation-shard-0 — 1 mutants, 0 undetected, 0 blocked'),
      );
    });

    test(
      'JSON survivors and blocked mutants keep their distinct totals',
      () async {
        final reports = Directory('${project.path}/shards')
          ..createSync(recursive: true);
        final dir = Directory('${reports.path}/mutation-shard-0')
          ..createSync(recursive: true);
        File('${dir.path}/mutation-test-report.json').writeAsStringSync('''
{
  "schemaVersion": 1,
  "files": [
    {"path": "lib/a.dart", "total": 3},
    {"path": "lib/src/b.dart", "total": 0}
  ],
  "mutants": [
    {"file": "lib/a.dart", "line": 1, "ruleId": "builtin.if", "status": "detected"},
    {"file": "lib/a.dart", "line": 2, "ruleId": "builtin.if", "status": "undetected"},
    {"file": "lib/a.dart", "line": 3, "ruleId": "builtin.if", "status": "timeout"},
    {"file": "lib/a.dart", "line": 4, "ruleId": "builtin.if", "status": "notCovered"}
  ]
}
''');
        File('${dir.path}/mutation-shard-files')
            .writeAsStringSync('lib/a.dart\nlib/src/b.dart\n');
        File('${dir.path}/mutation-run.head').writeAsStringSync('abc123\n');

        final lines = <String>[];
        final code = await GateCommand(log: lines.add).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '1',
          '--expect-head',
          'abc123',
        ]);

        expect(code, 1);
        expect(
          lines.join('\n'),
          contains('mutation-shard-0 — 4 mutants, 1 undetected, 2 blocked'),
        );
      },
    );

    test('--strict trusts the JSON files list over the mutant rows', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      final dir = Directory('${reports.path}/mutation-shard-0')
        ..createSync(recursive: true);
      File('${dir.path}/mutation-test-report.json').writeAsStringSync('''
{
  "schemaVersion": 1,
  "files": [
    {"path": "lib/a.dart", "total": 1},
    {"path": "lib/src/b.dart", "total": 0}
  ],
  "mutants": [
    {"file": "lib/a.dart", "line": 1, "ruleId": "builtin.if", "status": "detected"}
  ]
}
''');
      File('${dir.path}/mutation-shard-files')
          .writeAsStringSync('lib/a.dart\nlib/src/b.dart\n');
      File('${dir.path}/mutation-run.head').writeAsStringSync('abc123\n');

      final lines = <String>[];
      final code = await GateCommand(log: lines.add).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '1',
        '--expect-head',
        'abc123',
        '--strict',
      ]);

      expect(code, 0, reason: lines.join('\n'));
    });

    test(
      'a document carrying both JSON shapes counts each mutant once',
      () async {
        final reports = Directory('${project.path}/shards')
          ..createSync(recursive: true);
        final dir = Directory('${reports.path}/mutation-shard-0')
          ..createSync(recursive: true);
        File('${dir.path}/mutation-test-report.json').writeAsStringSync('''
{
  "schemaVersion": 1,
  "files": [
    {"path": "lib/a.dart", "mutations": [
      {"line": 1, "mutator": "builtin.if", "status": "detected"}
    ]},
    {"path": "lib/src/b.dart", "total": 0}
  ],
  "mutants": [
    {"file": "lib/a.dart", "line": 1, "ruleId": "builtin.if", "status": "detected"}
  ]
}
''');
        File('${dir.path}/mutation-shard-files')
            .writeAsStringSync('lib/a.dart\nlib/src/b.dart\n');
        File('${dir.path}/mutation-run.head').writeAsStringSync('abc123\n');

        final lines = <String>[];
        final code = await GateCommand(log: lines.add).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '1',
          '--expect-head',
          'abc123',
        ]);

        expect(code, 0, reason: lines.join('\n'));
        expect(
          lines.join('\n'),
          contains('mutation-shard-0 — 1 mutants, 0 undetected, 0 blocked'),
        );
      },
    );

    test('passes when every shard is fresh, complete and clean', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      shard(
        reports,
        'mutation-shard-0',
        tests: 4,
        files: <String>['lib/a.dart'],
      );
      shard(
        reports,
        'mutation-shard-1',
        tests: 6,
        files: <String>['lib/src/b.dart'],
      );
      final lines = <String>[];

      final code = await GateCommand(log: lines.add).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '2',
        '--expect-head',
        'abc123',
      ]);

      expect(code, 0);
      final joined = lines.join('\n');
      expect(
        joined,
        contains('mutation-shard-0 — 4 mutants, 0 undetected, 0 blocked'),
      );
      expect(joined, contains('mutation-shard-1 — 6 mutants'));
      expect(
        joined,
        contains('pass — 2 shard reports, 10 mutants, 0 undetected, 0 blocked'),
      );
    });

    test('fails when a delivered shard leaves a scoped file unswept', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      shard(
        reports,
        'mutation-shard-0',
        tests: 4,
        files: <String>['lib/a.dart'],
      );

      final code = await GateCommand(log: (String _) {}).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '2',
        '--expect-head',
        'abc123',
      ]);

      expect(code, 1);
    });

    test('passes fewer shards than the matrix when the union covers it', () async {
      // A slice that owns no file uploads no artifact, so a complete sweep can
      // deliver fewer artifacts than the matrix scheduled.
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      shard(
        reports,
        'mutation-shard-0',
        tests: 4,
        files: <String>['lib/a.dart'],
      );
      shard(
        reports,
        'mutation-shard-1',
        tests: 6,
        files: <String>['lib/src/b.dart'],
      );

      final code = await GateCommand(log: (String _) {}).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '3',
        '--expect-head',
        'abc123',
      ]);

      expect(code, 0);
    });

    test('fails on a shard directory without mutation-shard-files', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      shard(
        reports,
        'mutation-shard-0',
        tests: 4,
        files: <String>['lib/a.dart'],
        writeFiles: false,
      );

      final code = await GateCommand(log: (String _) {}).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '1',
        '--expect-head',
        'abc123',
      ]);

      expect(code, 1);
    });

    test('fails on a shard directory without mutation-run.head', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      shard(
        reports,
        'mutation-shard-0',
        tests: 4,
        files: <String>['lib/a.dart', 'lib/src/b.dart'],
        writeHead: false,
      );

      final code = await GateCommand(log: (String _) {}).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '1',
        '--expect-head',
        'abc123',
      ]);

      expect(code, 1);
    });

    test(
      'a sweep of empty reports fails without --allow-zero-mutants',
      () async {
        final reports = Directory('${project.path}/shards')
          ..createSync(recursive: true);
        shard(
          reports,
          'mutation-shard-0',
          tests: 0,
          files: <String>['lib/a.dart'],
        );
        shard(
          reports,
          'mutation-shard-1',
          tests: 0,
          files: <String>['lib/src/b.dart'],
        );
        final lines = <String>[];

        final code = await GateCommand(log: lines.add).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '2',
          '--expect-head',
          'abc123',
        ]);

        expect(code, 1);
        expect(lines.join('\n'), isNot(contains('pass')));

        final allowed = await GateCommand(log: lines.add).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '2',
          '--expect-head',
          'abc123',
          '--allow-zero-mutants',
        ]);

        expect(allowed, 0);
        expect(
          lines.join('\n'),
          contains('with the shard file lists covering the scope'),
        );
      },
    );

    test(
      'one empty shard among healthy ones fails without --allow-zero-mutants',
      () async {
        final reports = Directory('${project.path}/shards')
          ..createSync(recursive: true);
        shard(
          reports,
          'mutation-shard-0',
          tests: 4,
          files: <String>['lib/a.dart'],
        );
        shard(
          reports,
          'mutation-shard-1',
          tests: 0,
          files: <String>['lib/src/b.dart'],
        );

        final code = await GateCommand(log: (_) {}).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '2',
          '--expect-head',
          'abc123',
        ]);

        expect(code, 1);

        final allowed = await GateCommand(log: (_) {}).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '2',
          '--expect-head',
          'abc123',
          '--allow-zero-mutants',
        ]);

        expect(allowed, 0);
      },
    );

    test('--strict fails a swept file that produced no mutant', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      shard(
        reports,
        'mutation-shard-0',
        tests: 1,
        files: <String>['lib/a.dart', 'lib/src/b.dart'],
        report:
            '<testsuites><testsuite tests="1"><testcase '
            'classname="lib/a.dart:1" name="builtin.op.leq"/>'
            '</testsuite></testsuites>',
      );

      final lenient = await GateCommand(log: (String _) {}).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '1',
        '--expect-head',
        'abc123',
      ]);
      final strict = await GateCommand(log: (String _) {}).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '1',
        '--expect-head',
        'abc123',
        '--strict',
      ]);

      expect(lenient, 0);
      expect(strict, 1);
    });

    test('fails on a shard swept at another commit', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      shard(
        reports,
        'mutation-shard-0',
        tests: 4,
        files: <String>['lib/a.dart'],
      );
      shard(
        reports,
        'mutation-shard-1',
        tests: 6,
        head: 'older',
        files: <String>['lib/src/b.dart'],
      );

      final code = await GateCommand(log: (String _) {}).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '2',
        '--expect-head',
        'abc123',
      ]);

      expect(code, 1);
    });

    test('fails on a surviving mutant anywhere in the union', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      shard(
        reports,
        'mutation-shard-0',
        tests: 4,
        files: <String>['lib/a.dart'],
      );
      shard(
        reports,
        'mutation-shard-1',
        tests: 6,
        failures: 2,
        files: <String>['lib/src/b.dart'],
      );

      final code = await GateCommand(log: (String _) {}).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '2',
        '--expect-head',
        'abc123',
      ]);

      expect(code, 1);
    });

    test('fails on a shard with no report instead of skipping it', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      shard(
        reports,
        'mutation-shard-0',
        tests: 4,
        files: <String>['lib/a.dart'],
      );
      Directory('${reports.path}/mutation-shard-1').createSync();

      final code = await GateCommand(log: (String _) {}).run(<String>[
        '--aggregate-shards',
        reports.path,
        '--shards',
        '2',
        '--expect-head',
        'abc123',
      ]);

      expect(code, 1);
    });

    test(
      'defaults --expect-head to HEAD, and a blank value is absent',
      () async {
        void git(List<String> args) =>
            Process.runSync('git', args, workingDirectory: project.path);
        git(<String>['init', '-q']);
        git(<String>['add', '-A']);
        git(<String>[
          '-c',
          'user.email=t@t',
          '-c',
          'user.name=t',
          'commit',
          '-qm',
          'one', //
        ]);
        final head =
            (Process.runSync('git', <String>[
                      'rev-parse',
                      'HEAD',
                    ], workingDirectory: project.path).stdout
                    as String)
                .trim();
        final reports = Directory('${project.path}/shards')
          ..createSync(recursive: true);
        shard(
          reports,
          'mutation-shard-0',
          tests: 4,
          head: head,
          files: <String>['lib/a.dart'],
        );
        shard(
          reports,
          'mutation-shard-1',
          tests: 6,
          head: head,
          files: <String>['lib/src/b.dart'],
        );

        final defaults = await GateCommand(log: (String _) {})
            .run(<String>['--aggregate-shards', reports.path, '--shards', '2']);
        expect(defaults, 0);

        // `--expect-head ''` must mean "read HEAD", never a commit no shard can
        // match.
        final blank = await GateCommand(log: (String _) {}).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '2',
          '--expect-head',
          '',
        ]);
        expect(blank, 0);
      },
    );

    test('is a usage error without a shard count or a directory', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);

      expect(
        await GateCommand(log: (String _) {})
            .run(<String>['--aggregate-shards', reports.path]),
        2,
      );
      expect(
        await GateCommand(log: (String _) {}).run(<String>[
          '--aggregate-shards',
          '${project.path}/missing',
          '--shards',
          '2',
        ]),
        2,
      );
      expect(
        await GateCommand(
          log: (String _) {},
        ).run(<String>['--aggregate-shards', reports.path, '--shards', 'nope']),
        2,
      );
    });

    test(
      'min-kill-rate: honors the floor — a 9/10 aggregate passes at a 90% '
      'floor and reports killRate/shardCount/expectedShards in --json',
      () async {
        final reports = Directory('${project.path}/shards')
          ..createSync(recursive: true);
        shard(
          reports,
          'mutation-shard-0',
          tests: 5,
          files: <String>['lib/a.dart'],
        );
        shard(
          reports,
          'mutation-shard-1',
          tests: 5,
          failures: 1,
          files: <String>['lib/src/b.dart'],
        );
        final lines = <String>[];

        final code = await GateCommand(log: lines.add).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '2',
          '--expect-head',
          'abc123',
          '--min-kill-rate',
          '90',
          '--json',
        ]);

        expect(code, 0, reason: lines.join('\n'));
        final doc = jsonDecode(lines.join('\n')) as Map<String, Object?>;
        expect(doc['passed'], true);
        expect(doc['killRate'], 90);
        expect(doc['minKillRate'], 90);
        expect(doc['shardCount'], 2);
        expect(doc['expectedShards'], 2);
      },
    );

    test('min-kill-rate: fails the same 9/10 aggregate one point above the '
        'floor and at the default 100', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      shard(
        reports,
        'mutation-shard-0',
        tests: 5,
        files: <String>['lib/a.dart'],
      );
      shard(
        reports,
        'mutation-shard-1',
        tests: 5,
        failures: 1,
        files: <String>['lib/src/b.dart'],
      );

      // One point above the floor: 90 < 91.
      final above = <String>[];
      expect(
        await GateCommand(log: above.add).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '2',
          '--expect-head',
          'abc123',
          '--min-kill-rate',
          '91',
          '--json',
        ]),
        1,
      );
      var doc = jsonDecode(above.join('\n')) as Map<String, Object?>;
      expect(doc['passed'], false);
      expect(doc['killRate'], 90);
      expect(doc['minKillRate'], 91);

      // The default floor (option omitted) is 100: 90 < 100.
      final defaulted = <String>[];
      expect(
        await GateCommand(log: defaulted.add).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '2',
          '--expect-head',
          'abc123',
          '--json',
        ]),
        1,
      );
      doc = jsonDecode(defaulted.join('\n')) as Map<String, Object?>;
      expect(doc['passed'], false);
      expect(doc['killRate'], 90);
      expect(doc['minKillRate'], 100);
    });

    test('min-kill-rate: truncates the rate — 999/1000 fails the default 100 '
        'floor but passes a 99 floor', () async {
      final reports = Directory('${project.path}/shards')
        ..createSync(recursive: true);
      shard(
        reports,
        'mutation-shard-0',
        tests: 500,
        files: <String>['lib/a.dart'],
      );
      shard(
        reports,
        'mutation-shard-1',
        tests: 500,
        failures: 1,
        files: <String>['lib/src/b.dart'],
      );

      // The default floor: 999/1000 truncates to 99, still below 100.
      final defaulted = <String>[];
      expect(
        await GateCommand(log: defaulted.add).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '2',
          '--expect-head',
          'abc123',
          '--json',
        ]),
        1,
      );
      final doc = jsonDecode(defaulted.join('\n')) as Map<String, Object?>;
      expect(doc['killRate'], 99);
      expect(doc['passed'], false);

      // An explicit 99 floor is met by the truncated rate — no rounding up.
      final floored = <String>[];
      expect(
        await GateCommand(log: floored.add).run(<String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '2',
          '--expect-head',
          'abc123',
          '--min-kill-rate',
          '99',
          '--json',
        ]),
        0,
      );
      expect(
        (jsonDecode(floored.join('\n')) as Map<String, Object?>)['passed'],
        true,
      );
    });
  });

  group('INCOMPLETE — planned != completed (issue #93)', () {
    /// A census for the default scope: lib/a.dart 3 mutants, lib/src/b.dart 1.
    void writeWeights() {
      File('${project.path}/weights.txt')
          .writeAsStringSync('# test census\nlib/a.dart 3\nlib/src/b.dart 1\n');
    }

    /// A mutation_test xunit report: [tests] completed mutants, [undetected]
    /// of them survivors, spread over the default scope's two files.
    String xunitReport({required int tests, int undetected = 0}) {
      final rows = <String>[
        for (var i = 0; i < tests; i++)
          '  <testcase classname="${i.isEven ? 'lib/a.dart' : 'lib/src/b.dart'}:'
              '${i + 1}" name="builtin.op.leq"'
              '${i >= tests - undetected ? '><failure/></testcase>' : '/>'}',
      ];
      return '''
<testsuites><testsuite tests="$tests" failures="$undetected" errors="0">
${rows.join('\n')}
</testsuite></testsuites>
''';
    }

    /// One shard artifact: a totals report, the files it swept, and the head.
    void writeShard(
      Directory parent,
      String name, {
      required int tests,
      int undetected = 0,
      required List<String> files,
    }) {
      final dir = Directory('${parent.path}/$name')
        ..createSync(recursive: true);
      File('${dir.path}/mutation-test.xunit.xml').writeAsStringSync(
        '<testsuites><testsuite tests="$tests" failures="$undetected" '
        'errors="0"/></testsuites>',
      );
      File('${dir.path}/mutation-shard-files')
          .writeAsStringSync('${files.join('\n')}\n');
      File('${dir.path}/mutation-run.head').writeAsStringSync('abc123\n');
    }

    test('a partial sweep (completed 3 of planned 4) is INCOMPLETE, not a '
        'kill-rate failure', () async {
      writeWeights();
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync(xunitReport(tests: 3));
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--report', report.path, '--weights', 'weights.txt'],
      );
      expect(code, 3, reason: err);
      expect(err, contains('INCOMPLETE'));
      expect(err, contains('planned 4'));
      expect(err, contains('completed 3'));
      expect(
        err,
        isNot(contains('kill rate')),
        reason: 'a partial sweep is not scored as a kill-rate failure',
      );
    });

    test(
      'a complete sweep (completed 4 == planned 4, all killed) passes',
      () async {
        writeWeights();
        final report = File('${project.path}/report.xml')
          ..writeAsStringSync(xunitReport(tests: 4));
        final code = await GateCommand(log: (_) {})
            .run(<String>['--report', report.path, '--weights', 'weights.txt']);
        expect(code, 0);
      },
    );

    test('a complete sweep with a survivor (completed 4 == planned 4) still '
        'fails as a survivor, not INCOMPLETE', () async {
      writeWeights();
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync(xunitReport(tests: 4, undetected: 1));
      final lines = <String>[];
      final code = await GateCommand(log: lines.add)
          .run(<String>['--report', report.path, '--weights', 'weights.txt']);
      expect(code, 1);
      expect(lines.join('\n'), isNot(contains('INCOMPLETE')));
      expect(lines.join('\n'), contains('survived'));
    });

    test('a partial structured (JSON) report is INCOMPLETE', () async {
      writeWeights();
      final report = File('${project.path}/report.json')
        ..writeAsStringSync('''
{
  "schemaVersion": 1,
  "files": [
    {"path": "lib/a.dart", "mutations": [
      {"line": 1, "mutator": "builtin.op.leq", "status": "detected"},
      {"line": 2, "mutator": "builtin.op.leq", "status": "detected"}
    ]},
    {"path": "lib/src/b.dart", "mutations": [
      {"line": 1, "mutator": "builtin.op.leq", "status": "detected"}
    ]}
  ]
}
''');
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--report', report.path, '--weights', 'weights.txt'],
      );
      expect(code, 3, reason: err);
      expect(err, contains('INCOMPLETE'));
      expect(err, contains('planned 4'));
      expect(err, contains('completed 3'));
    });

    test(
      'an aggregate with one short shard is INCOMPLETE, not a failure',
      () async {
        writeWeights();
        final reports = Directory('${project.path}/shards')..createSync();
        writeShard(
          reports,
          'mutation-shard-0',
          tests: 2,
          files: ['lib/a.dart'],
        );
        writeShard(
          reports,
          'mutation-shard-1',
          tests: 1,
          files: ['lib/src/b.dart'],
        );
        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>[
            '--aggregate-shards',
            '${project.path}/shards',
            '--shards',
            '2',
            '--expect-head',
            'abc123',
            '--weights',
            'weights.txt',
          ],
        );
        expect(code, 3, reason: err);
        expect(err, contains('INCOMPLETE'));
        expect(err, contains('planned 4'));
        expect(err, contains('completed 3'));
        expect(err, isNot(contains('kill rate')));
      },
    );

    test(
      'a complete aggregate (completed 4 == planned 4) passes with weights',
      () async {
        writeWeights();
        final reports = Directory('${project.path}/shards')..createSync();
        writeShard(
          reports,
          'mutation-shard-0',
          tests: 3,
          files: ['lib/a.dart'],
        );
        writeShard(
          reports,
          'mutation-shard-1',
          tests: 1,
          files: ['lib/src/b.dart'],
        );
        final lines = <String>[];
        final code = await GateCommand(log: lines.add).run(<String>[
          '--aggregate-shards',
          '${project.path}/shards',
          '--shards',
          '2',
          '--expect-head',
          'abc123',
          '--weights',
          'weights.txt',
        ]);
        expect(code, 0, reason: lines.join('\n'));
        expect(lines.join('\n'), contains('pass — 2 shard reports, 4 mutants'));
      },
    );

    test('a complete aggregate with a survivor (completed 4 == planned 4) '
        'fails as a survivor, not INCOMPLETE', () async {
      writeWeights();
      final reports = Directory('${project.path}/shards')..createSync();
      writeShard(
        reports,
        'mutation-shard-0',
        tests: 3,
        undetected: 1,
        files: ['lib/a.dart'],
      );
      writeShard(
        reports,
        'mutation-shard-1',
        tests: 1,
        files: ['lib/src/b.dart'],
      );
      final lines = <String>[];
      final code = await GateCommand(log: lines.add).run(<String>[
        '--aggregate-shards',
        '${project.path}/shards',
        '--shards',
        '2',
        '--expect-head',
        'abc123',
        '--weights',
        'weights.txt',
      ]);
      expect(code, 1);
      expect(lines.join('\n'), isNot(contains('INCOMPLETE')));
    });

    test('a shard that left no report is INCOMPLETE when the census covers the '
        'scope, and a plain failure when it cannot be planned', () async {
      writeWeights();
      final reports = Directory('${project.path}/shards')..createSync();
      // shard-0 has files and a head but no report (killed before writing one);
      // shard-1 is complete. Planned 4, completed 1 -> INCOMPLETE.
      final zero = Directory('${reports.path}/mutation-shard-0')
        ..createSync(recursive: true);
      File('${zero.path}/mutation-shard-files')
          .writeAsStringSync('lib/a.dart\n');
      File('${zero.path}/mutation-run.head').writeAsStringSync('abc123\n');
      writeShard(
        reports,
        'mutation-shard-1',
        tests: 1,
        files: ['lib/src/b.dart'],
      );

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>[
          '--aggregate-shards',
          '${project.path}/shards',
          '--shards',
          '2',
          '--expect-head',
          'abc123',
          '--weights',
          'weights.txt',
        ],
      );
      expect(code, 3, reason: err);
      expect(err, contains('INCOMPLETE'));
      expect(err, contains('no report from mutation-shard-0'));

      // Without a census the gate cannot plan, so a missing report is the
      // plain artifact failure it always was, not an invented INCOMPLETE.
      final (code2, err2) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>[
          '--aggregate-shards',
          '${project.path}/shards',
          '--shards',
          '2',
          '--expect-head',
          'abc123',
        ],
      );
      expect(code2, 1);
      expect(err2, isNot(contains('INCOMPLETE')));
      expect(err2, contains('carries no xunit or JSON report'));
    });
  });

  group('--min-kill-rate', () {
    String rowsReport() => '''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="m1"><failure/></testcase>
  <testcase classname="lib/src/b.dart:1" name="m2"/>
</testsuite></testsuites>
''';

    String totalsReport() => '''
<testsuites><testsuite tests="10" failures="1" errors="0">
  <testcase classname="lib/a.dart:1" name="m1"><failure/></testcase>
</testsuite></testsuites>
''';

    test('rejects a rate outside 0..100 or not a number', () async {
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync(rowsReport());
      for (final bad in <String>['101', '-1', 'nope']) {
        expect(
          await GateCommand(log: (_) {})
              .run(<String>['--report', report.path, '--min-kill-rate', bad]),
          2,
          reason: bad,
        );
      }
    });

    test(
      'the row path passes at a floor it reaches and fails above it',
      () async {
        final report = File('${project.path}/report.xml')
          ..writeAsStringSync(rowsReport());

        expect(
          await GateCommand(log: (_) {})
              .run(<String>['--report', report.path, '--min-kill-rate', '50']),
          0,
        );
        expect(
          await GateCommand(log: (_) {})
              .run(<String>['--report', report.path, '--min-kill-rate', '51']),
          1,
        );
        expect(
          await GateCommand(log: (_) {}).run(<String>['--report', report.path]),
          1,
          reason: 'the default floor is 100',
        );
      },
    );

    test('the totals path applies the same floor', () async {
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync(totalsReport());

      expect(
        await GateCommand(log: (_) {}).run(<String>[
          '--no-require-cover',
          '--report',
          report.path,
          '--min-kill-rate',
          '90',
        ]),
        0,
      );
      expect(
        await GateCommand(log: (_) {}).run(<String>[
          '--no-require-cover',
          '--report',
          report.path,
          '--min-kill-rate',
          '91',
        ]),
        1,
      );
      expect(
        await GateCommand(log: (_) {})
            .run(<String>['--no-require-cover', '--report', report.path]),
        1,
      );
    });

    test('an empty report never passes on the rate alone', () async {
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync('<testsuites><testsuite tests="0"/></testsuites>');

      expect(
        await GateCommand(log: (_) {})
            .run(<String>['--report', report.path, '--min-kill-rate', '0']),
        1,
      );
    });
  });

  group('--auto-workspace', () {
    setUp(() {
      wsWrite('pubspec.yaml', 'name: root\nworkspace:\n  - packages/foo\n');
      wsWrite(
        'packages/foo/pubspec.yaml',
        'name: foo\ndependencies:\n  flutter:\n    sdk: flutter\n',
      );
      wsWrite('packages/foo/lib/a.dart', '// sub\n');
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
</mutations>
''');
      wsGit(<String>['init', '-q']);
      wsCommit('base');
      wsWrite('packages/foo/lib/a.dart', '// sub changed\n');
      wsCommit('touch the sub-package');
    });

    test('routes an emitted slice to its owning package command', () async {
      final code = await GateCommand(log: (_) {}).run(<String>[
        '--auto-workspace',
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed.xml',
      ]);

      expect(code, 0);
      final emitted = File('${project.path}/changed.xml').readAsStringSync();
      expect(emitted, contains('<file>packages/foo/lib/a.dart</file>'));
      expect(
        emitted,
        contains(
          '<package root="packages/foo" '
          'test-command="flutter test --concurrency=2"/>',
        ),
      );
      expect(emitted, isNot(contains('<package root="."')));
    });

    test('an explicit manifest package wins over discovery', () async {
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <package root="packages/foo" test-command="dart test -j 2"/>
</mutations>
''');
      wsCommit('pin the sub-package command');
      wsWrite('packages/foo/lib/a.dart', '// sub changed again\n');
      wsCommit('touch the sub-package again');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--auto-workspace',
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed.xml',
      ]);

      expect(code, 0);
      expect(
        File('${project.path}/changed.xml').readAsStringSync(),
        contains(
          '<package root="packages/foo" test-command="dart test -j 2"/>',
        ),
      );
    });

    test('an emitted slice carries a command leg per owning package', () async {
      // mutation_test reads only the legacy <commands> block: the root command
      // runs the root suite, which never imports a federated member, so every
      // member mutant survived a sweep that never ran its tests (issue #75).
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <commands>
    <command group="test" expected-return="0" working-directory="." timeout="900">dart test -j 2</command>
  </commands>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');
      wsCommit('declare the sweep command');
      wsWrite('packages/foo/lib/a.dart', '// sub changed by the leg test\n');
      wsCommit('touch the sub-package again');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--auto-workspace',
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed.xml',
      ]);

      expect(code, 0);
      final emitted = XmlDocument.parse(
        File('${project.path}/changed.xml').readAsStringSync(),
      );
      final commands = emitted.findAllElements('command').toList();
      final legs = <String, String>{
        for (final command in commands)
          command.getAttribute('working-directory') ?? '.': command.innerText
              .trim(),
      };
      expect(legs['.'], 'dart test -j 2', reason: 'the root leg is kept');
      expect(legs['packages/foo'], 'flutter test --concurrency=2');
    });

    test('an already declared package leg is not duplicated', () async {
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <commands>
    <command group="test" expected-return="0" working-directory="." timeout="900">dart test -j 2</command>
    <command group="test" expected-return="0" working-directory="packages/foo" timeout="900">flutter test --concurrency=2</command>
  </commands>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');
      wsCommit('declare the routed command');
      wsWrite('packages/foo/lib/a.dart', '// sub changed by the dedup test\n');
      wsCommit('touch the sub-package once more');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--auto-workspace',
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed.xml',
      ]);

      expect(code, 0);
      final commands = XmlDocument.parse(
        File('${project.path}/changed.xml').readAsStringSync(),
      ).findAllElements('command');
      expect(
        commands.where(
          (command) =>
              command.getAttribute('working-directory') == 'packages/foo',
        ),
        hasLength(1),
      );
    });

    test('a comment spelling the closing tag is not the insertion point', () async {
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <!-- mutation_test reads the sweep out of the </commands> block -->
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <commands>
    <command group="test" expected-return="0" working-directory="." timeout="900">dart test -j 2</command>
  </commands>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');
      wsCommit('declare a manifest whose comment spells the closing tag');
      wsWrite('packages/foo/lib/a.dart', '// sub changed under the comment\n');
      wsCommit('touch the sub-package under the comment');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--auto-workspace',
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed.xml',
      ]);

      expect(code, 0);
      final emitted = File('${project.path}/changed.xml').readAsStringSync();
      expect(
        emitted,
        contains(
          '<!-- mutation_test reads the sweep out of the </commands> block -->',
        ),
        reason: 'the comment is carried verbatim, never rewritten',
      );
      final legs = <String, String>{
        for (final command in XmlDocument.parse(
          emitted,
        ).findAllElements('command'))
          command.getAttribute('working-directory') ?? '.': command.innerText
              .trim(),
      };
      expect(legs['packages/foo'], 'flutter test --concurrency=2');
    });

    test('a leg declared with another spelling is not duplicated', () async {
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <commands>
    <command group="test" expected-return="0" working-directory="." timeout="900">dart test -j 2</command>
    <command group="test" expected-return="0" working-directory="./packages/foo/" timeout="900">flutter test --concurrency=2</command>
  </commands>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');
      wsCommit('declare the routed command with a relative spelling');
      wsWrite(
        'packages/foo/lib/a.dart',
        '// sub changed by the dedup spelling\n',
      );
      wsCommit('touch the sub-package again');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--auto-workspace',
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed.xml',
      ]);

      expect(code, 0);
      final commands = XmlDocument.parse(
        File('${project.path}/changed.xml').readAsStringSync(),
      ).findAllElements('command');
      expect(
        commands.where(
          (command) =>
              WorkspacePackage.normalize(
                command.getAttribute('working-directory') ?? '.',
              ) ==
              'packages/foo',
        ),
        hasLength(1),
      );
    });

    test('the root test leg is the template, not the first command', () async {
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <commands>
    <command group="compile" expected-return="1" working-directory="." timeout="60">dart analyze</command>
    <command group="test" expected-return="0" working-directory="." timeout="900" retry="2">dart test -j 2</command>
  </commands>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');
      wsCommit('declare a compile leg before the test leg');
      wsWrite(
        'packages/foo/lib/a.dart',
        '// sub changed under the compile leg\n',
      );
      wsCommit('touch the sub-package under the compile leg');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--auto-workspace',
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed.xml',
      ]);

      expect(code, 0);
      final leg =
          XmlDocument.parse(
                File('${project.path}/changed.xml').readAsStringSync(),
              )
              .findAllElements('command')
              .singleWhere(
                (command) =>
                    command.getAttribute('working-directory') == 'packages/foo',
              );
      expect(leg.getAttribute('group'), 'test');
      expect(leg.getAttribute('expected-return'), '0');
      expect(leg.getAttribute('timeout'), '900');
      expect(
        leg.getAttribute('retry'),
        '2',
        reason: 'the whole leg rides along',
      );
    });

    test('a root leg spelled with a slash is still the template', () async {
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <commands>
    <command group="test" expected-return="0" working-directory="./" timeout="900">dart test -j 2</command>
  </commands>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');
      wsCommit('declare the root leg with a slash');
      wsWrite('packages/foo/lib/a.dart', '// sub changed under the slash\n');
      wsCommit('touch the sub-package under the slash');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--auto-workspace',
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed.xml',
      ]);

      expect(code, 0);
      final leg =
          XmlDocument.parse(
                File('${project.path}/changed.xml').readAsStringSync(),
              )
              .findAllElements('command')
              .singleWhere(
                (command) =>
                    command.getAttribute('working-directory') == 'packages/foo',
              );
      expect(leg.getAttribute('timeout'), '900');
    });

    test('with no root leg the routed leg keeps the test defaults', () async {
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <commands>
    <command group="compile" expected-return="1" working-directory="packages/bar" timeout="60">make -j8</command>
  </commands>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');
      wsCommit('declare only a member compile leg');
      wsWrite('packages/foo/lib/a.dart', '// sub changed with no root leg\n');
      wsCommit('touch the sub-package with no root leg');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--auto-workspace',
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'changed.xml',
      ]);

      expect(code, 0);
      final leg =
          XmlDocument.parse(
                File('${project.path}/changed.xml').readAsStringSync(),
              )
              .findAllElements('command')
              .singleWhere(
                (command) =>
                    command.getAttribute('working-directory') == 'packages/foo',
              );
      expect(leg.getAttribute('group'), 'test');
      expect(leg.getAttribute('expected-return'), '0');
      expect(leg.getAttribute('timeout'), isNull);
    });

    test('a single-package subset keeps its command unchanged', () async {
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
  </files>
  <commands>
    <command group="test" expected-return="0" working-directory="." timeout="900">dart test -j 2</command>
  </commands>
</mutations>
''');
      wsCommit('declare the root manifest');
      wsWrite('lib/a.dart', '// root changed\n');
      wsCommit('touch the root');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'single.xml',
      ]);

      expect(code, 0);
      final commands = XmlDocument.parse(
        File('${project.path}/single.xml').readAsStringSync(),
      ).findAllElements('command').toList();
      expect(commands, hasLength(1));
      expect(commands.single.getAttribute('working-directory'), '.');
      expect(commands.single.innerText.trim(), 'dart test -j 2');
    });
  });

  group('--run package routing', () {
    setUp(() {
      wsWrite('packages/foo/lib/a.dart', '// sub\n');
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <commands>
    <command group="test">dart test</command>
  </commands>
  <package root="." test-command="dart test -j 2"/>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');
    });

    test('sweeps each package in its own directory with its own command', () async {
      final calls = <String>[];
      final commands = <String, String>{};
      Future<int> runner(String config, String out, String package) async {
        calls.add(package);
        final source = File(config).readAsStringSync();
        commands[package] = RegExp(r'<command[^>]*>([^<]*)</command>')
            .firstMatch(source)!
            .group(1)!;
        final files = RegExp(r'<file>([^<]*)</file>')
            .allMatches(source)
            .map((RegExpMatch m) => m.group(1)!)
            .toList();
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '${files.map((String f) => '<testcase classname="$f:1" name="m"/>').join()}'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final code = await GateCommand(sweepRunner: runner, log: (_) {}).run(
        <String>[
          '--config',
          'mutation-scope.xml',
          '--run',
          'mutation-scope.xml',
          '--out',
          'mutation-out',
        ],
      );

      expect(code, 0);
      expect(calls, <String>['.', 'packages/foo']);
      expect(commands['.'], 'dart test -j 2');
      expect(commands['packages/foo'], 'flutter test --concurrency=2');
      expect(
        File('${project.path}/mutation-out/pkg-packages%2Ffoo/scope.xml')
            .readAsStringSync(),
        contains('<file>lib/a.dart</file>'),
        reason: 'the sub-package sweep resolves its own files from its root',
      );
    });

    test('a federated manifest keeps exclude proofs and the command timeout', () async {
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <commands>
    <command group="test">dart test</command>
  </commands>
  <exclude>
    <regex pattern="lib/a.dart:1 .* equivalent &amp; proved" dotAll="true"/>
    <regex pattern="a&#10;b&#9;c&#13;d"/>
  </exclude>
  <package root="." test-command="dart test -j 2"/>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');
      final manifests = <String, String>{};
      Future<int> runner(String config, String out, String package) async {
        final source = File(config).readAsStringSync();
        manifests[package] = source;
        Directory(out).createSync(recursive: true);
        final files = RegExp(r'<file>([^<]*)</file>')
            .allMatches(source)
            .map((RegExpMatch m) => m.group(1)!)
            .toList();
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '${files.map((String f) => '<testcase classname="$f:1" name="m"/>').join()}'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final code = await GateCommand(sweepRunner: runner, log: (_) {}).run(
        <String>[
          '--config',
          'mutation-scope.xml',
          '--run',
          'mutation-scope.xml',
          '--out',
          'proof-out',
          '--command-timeout',
          '42',
        ],
      );

      expect(code, 0);
      expect(manifests.keys, <String>['.', 'packages/foo']);
      for (final entry in manifests.entries) {
        expect(entry.value, contains('<exclude>'), reason: entry.key);
        expect(
          entry.value,
          contains(
            '<regex pattern="lib/a.dart:1 .* equivalent &amp; proved" '
            'dotAll="true"/>',
          ),
          reason:
              '${entry.key}: the proof must survive, escaped for an attribute',
        );
        expect(entry.value, contains('timeout="42"'), reason: entry.key);
        expect(
          XmlDocument.parse(entry.value)
              .findAllElements('regex')
              .map((XmlElement regex) => regex.getAttribute('pattern')),
          contains('a\nb\tc\rd'),
          reason:
              '${entry.key}: CR/LF/TAB must survive attribute normalization',
        );
      }
    });

    test('distinct roots never share one artifact directory', () async {
      wsWrite('a/b_c/lib/x.dart', '// one\n');
      wsWrite('a_b/c/lib/y.dart', '// two\n');
      // Segment-boundary pair: doubling `_` per segment still aliased these
      // (`a_/b` and `a/_b` both `pkg-a___b`).
      wsWrite('a_/b/lib/z.dart', '// three\n');
      wsWrite('a/_b/lib/w.dart', '// four\n');
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>a/b_c/lib/x.dart</file>
    <file>a_b/c/lib/y.dart</file>
    <file>a_/b/lib/z.dart</file>
    <file>a/_b/lib/w.dart</file>
  </files>
  <commands>
    <command group="test">dart test</command>
  </commands>
  <package root="a/b_c" test-command="t1"/>
  <package root="a_b/c" test-command="t2"/>
  <package root="a_/b" test-command="t3"/>
  <package root="a/_b" test-command="t4"/>
</mutations>
''');
      final dirs = <String, String>{};
      Future<int> runner(String config, String out, String package) async {
        dirs[package] = out;
        Directory(out).createSync(recursive: true);
        final files = RegExp(r'<file>([^<]*)</file>')
            .allMatches(File(config).readAsStringSync())
            .map((RegExpMatch m) => m.group(1)!)
            .toList();
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '${files.map((String f) => '<testcase classname="$f:1" name="m"/>').join()}'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final code = await GateCommand(sweepRunner: runner, log: (_) {}).run(
        <String>[
          '--config',
          'mutation-scope.xml',
          '--run',
          'mutation-scope.xml',
          '--out',
          'slug-out',
        ],
      );

      expect(code, 0);
      // packages route in sorted root order
      expect(dirs.keys, <String>['a/_b', 'a/b_c', 'a_/b', 'a_b/c']);
      expect(
        dirs.values.toSet(),
        hasLength(4),
        reason: 'no two distinct roots may overwrite each other',
      );
      for (final root in dirs.keys) {
        expect(
          File('${dirs[root]}/scope.xml').existsSync(),
          isTrue,
          reason: root,
        );
      }
    });

    test('a survivor in any package fails the aggregate', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        final survivor = package == 'packages/foo' ? '<failure/>' : '';
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="m">$survivor</testcase>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final code = await GateCommand(
        sweepRunner: runner,
        log: (_) {},
      ).run(<String>['--run', 'mutation-scope.xml', '--out', 'mutation-out']);

      expect(code, 1);
    });

    test(
      'a sweep that writes no report is not graded from its manifest',
      () async {
        Future<int> runner(String config, String out, String package) async =>
            1;

        final code = await GateCommand(
          sweepRunner: runner,
          log: (_) {},
        ).run(<String>['--run', 'mutation-scope.xml', '--out', 'mutation-out']);

        expect(code, 2);
      },
    );

    test('an empty package report is not a pass', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File(
          '$out/mutation-test.xunit.xml',
        ).writeAsStringSync('<testsuites><testsuite tests="0"/></testsuites>');
        return 0;
      }

      final code = await GateCommand(
        sweepRunner: runner,
        log: (_) {},
      ).run(<String>['--run', 'mutation-scope.xml', '--out', 'mutation-out']);

      expect(code, 1);
    });

    test('the floor is the aggregate verdict, not a per-package one', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        final total = package == '.' ? 2 : 4;
        final survivors = package == '.' ? 1 : 0;
        final cases = <String>[
          for (var i = 0; i < total; i++)
            '<testcase classname="lib/a.dart:${i + 1}" name="m$i">'
                '${i < survivors ? '<failure/>' : ''}</testcase>',
        ].join();
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>$cases</testsuite></testsuites>',
        );
        return 0;
      }

      // 5 of 6 killed is 83%: the root package is at 50% but the one verdict
      // meets an 80% floor, and misses an 84% one.
      expect(
        await GateCommand(sweepRunner: runner, log: (_) {}).run(<String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'mutation-out',
          '--min-kill-rate',
          '80',
        ]),
        0,
      );
      expect(
        await GateCommand(sweepRunner: runner, log: (_) {}).run(<String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'mutation-out',
          '--min-kill-rate',
          '84',
        ]),
        1,
      );
    });

    test('grades a JSON-only per-package report instead of calling it a missing xunit', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        final files = RegExp(r'<file>([^<]*)</file>')
            .allMatches(File(config).readAsStringSync())
            .map((RegExpMatch m) => m.group(1)!)
            .toList();
        final mutants = files
            .map(
              (String f) =>
                  '{"file": "$f", "line": 1, "ruleId": "builtin.op.leq", '
                  '"status": "killed"}',
            )
            .join(', ');
        // JSON only: no mutation-test.xunit.xml at all.
        File('$out/mutation-test-report.json').writeAsStringSync(
          '{"files": [${files.map((String f) => '{"path": "$f"}').join(', ')}], '
          '"mutants": [$mutants]}',
        );
        return 0;
      }

      final code = await GateCommand(
        sweepRunner: runner,
        log: (_) {},
      ).run(<String>['--run', 'mutation-scope.xml', '--out', 'json-out']);

      expect(code, 0, reason: 'a JSON report is a report, not a missing xunit');
    });

    test(
      'fails a federated package with a zero-mutant file under --strict',
      () async {
        wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/b.dart</file>
  </files>
  <commands>
    <command group="test">dart test</command>
  </commands>
  <package root="." test-command="dart test -j 2"/>
</mutations>
''');
        Future<int> runner(String config, String out, String package) async {
          Directory(out).createSync(recursive: true);
          // lib/a.dart mutated; lib/b.dart produced no mutant row.
          File('$out/mutation-test.xunit.xml').writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"/>
</testsuite></testsuites>
''');
          return 0;
        }

        final lenient = await GateCommand(
          sweepRunner: runner,
          log: (_) {},
        ).run(<String>['--run', 'mutation-scope.xml', '--out', 'strict-out']);
        expect(
          lenient,
          0,
          reason:
              'without --strict a zero-mutant file is a warning, not a failure',
        );

        final strict = await GateCommand(sweepRunner: runner, log: (_) {}).run(
          <String>[
            '--run',
            'mutation-scope.xml',
            '--out',
            'strict-out',
            '--strict',
          ],
        );
        expect(
          strict,
          1,
          reason: '--strict must fail a scoped file that produced no mutant',
        );
      },
    );

    test('returns exit 3 when a federated sweep completes fewer mutants than planned', () async {
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/b.dart</file>
  </files>
  <commands>
    <command group="test">dart test</command>
  </commands>
  <package root="." test-command="dart test -j 2"/>
</mutations>
''');
      wsWrite(
        'mutation-weights.txt',
        '# Mutant-mass weights for zmutation_gate\n'
            'lib/a.dart 5\n'
            'lib/b.dart 5\n',
      );
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        // 3 of the planned 10 mutants ran: a partial sweep, not a pass.
        File('$out/mutation-test.xunit.xml').writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"/>
  <testcase classname="lib/a.dart:2" name="builtin.op.leq"/>
  <testcase classname="lib/a.dart:3" name="builtin.op.leq"/>
</testsuite></testsuites>
''');
        return 0;
      }

      final code = await GateCommand(sweepRunner: runner, log: (_) {}).run(
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'incomplete-out',
          '--weights',
          'mutation-weights.txt',
        ],
      );

      expect(
        code,
        3,
        reason: 'planned 10, completed 3 must be INCOMPLETE (exit 3)',
      );
    });

    test('preserves the source manifest per-package timeout without --command-timeout', () async {
      wsWrite('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <commands>
    <command group="test" expected-return="0" working-directory="." timeout="1800">dart test -j 2</command>
    <command group="test" expected-return="0" working-directory="packages/foo" timeout="1800">flutter test --concurrency=2</command>
  </commands>
  <package root="." test-command="dart test -j 2"/>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');
      final manifests = <String, String>{};
      Future<int> runner(String config, String out, String package) async {
        manifests[package] = File(config).readAsStringSync();
        Directory(out).createSync(recursive: true);
        final files = RegExp(r'<file>([^<]*)</file>')
            .allMatches(File(config).readAsStringSync())
            .map((RegExpMatch m) => m.group(1)!)
            .toList();
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '${files.map((String f) => '<testcase classname="$f:1" name="m"/>').join()}'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final code = await GateCommand(
        sweepRunner: runner,
        log: (_) {},
      ).run(<String>['--run', 'mutation-scope.xml', '--out', 'timeout-out']);

      expect(code, 0);
      expect(manifests.keys, <String>['.', 'packages/foo']);
      for (final entry in manifests.entries) {
        expect(
          entry.value,
          contains('timeout="1800"'),
          reason:
              '${entry.key}: the source manifest own per-package timeout '
              'must survive when --command-timeout is omitted',
        );
      }
    });
  });
  group('CLI surface', () {
    test('the parser documents every option it offers', () {
      final usage = GateCommand(log: (_) {}).buildParser().usage;

      for (final fragment in <String>[
        'Alias for --config (the zorphy/zuraffa_core spelling).',
        'Repo-relative glob a changed path must not match to fire the gate.',
        'This is the diff-side counterpart of the manifest',
        'HTML completeness report backing --allow-zero-mutants.',
        'Gate one slice only, as `<index>/<count>`.',
        'Emit the manifest for one slice, as `<index>/<count>`.',
        'Mass-weight manifest used to partition the scope.',
        'Discover the root package and every federated sub-package',
        '(`workspace:` entries and `packages/*` with a `pubspec.yaml`)',
        'Defaults to 100 (the Tier 1 gate); a diff-only Tier',
        '2/3 PR gate may pass a lower floor.',
        '`*.zorphy.dart`, `*.g.dart`,',
        '`*.zfa.dart` are excluded',
        'Print the files and mutant mass of one slice, as `<index>/<count>`.',
        "--aggregate-shards, judged from each shard report's per-mutant",
        '(`mutation-test.xunit.xml`, `mutation-shard-files` and',
        '`mutation-run.head` per subdirectory',
        'Read with --aggregate-shards:',
        'HEAD. Read with --aggregate-shards.',
        'Sweep only the scoped files the --base/--head diff touches.',
        'A PR gate then costs the diff, not the scope',
        'master and nightly keep the full sweep by omitting it.',
        'Stop at the first failing package of a federated sweep.',
        'Without it every package still runs and the whole report is printed.',
        'List the <exclude><regex> proofs that no longer match any scoped',
        'With --strict, exit 1 when any proof is inert.',
      ]) {
        expect(usage, contains(fragment), reason: fragment);
      }
    });

    test('the parser help texts are exact, not approximate', () {
      // These strings are a contract: change parser.dart and this test
      // together.
      final parser = GateCommand(log: (_) {}).buildParser();
      String help(ArgParser p, String option) => p.options[option]!.help!;

      // Exact equality: a help string is documentation an operator acts on,
      // and a one-character rewrite (`lib/` -> `lib*`) is still a lie.
      expect(
        help(parser, 'lib-path'),
        'Library tree a change must fall under to fire the gate. Repeatable. '
        'When none is given the diff gate defaults to lib/, while a manifest '
        'promotion is unbounded: with no declaration there is no namespace '
        'to bound it to.',
      );
      expect(
        help(parser, 'shard'),
        'Gate one slice only, as `<index>/<count>`. A slice that owns no '
        'files sweeps with 0/0 evidence and exits 0.',
      );
      expect(
        help(parser, 'auto-scope'),
        'Discover the scope from the tree instead of a manifest: every '
        "hand-written Dart source under lib/ (or each package's lib/ with "
        '--auto-workspace), excluding generated files and export-only '
        'barrels.',
      );
      expect(
        help(parser, 'allow-dirty'),
        'Skip the working-tree guard for --measure-weights. The ratchet '
        'promotes scope entries (a dirty tree by design) and then '
        're-measures; a census writes no source, so nothing needs '
        'restoring. A graded sweep still refuses a dirty tree.',
      );
      final init = parser.commands['init']!;
      expect(
        help(init, 'workspace'),
        'Discover the federated packages under packages/ too.',
      );
      expect(
        help(init, 'weights'),
        'Census the new scope and write mutation-weights.txt beside the '
        'manifest.',
      );
      expect(
        help(init, 'workflow'),
        'Write the .github/workflows/mutation.yml caller (--no-workflow '
        'skips it).',
      );
      expect(
        help(parser.commands['sync']!, 'workspace'),
        'Discover the federated packages under packages/ too.',
      );
    });

    test('the defaults the parser advertises are the ones it returns', () {
      final parsed = GateCommand(log: (_) {}).buildParser().parse(<String>[]);

      expect(parsed['out'], 'mutation-out');
      expect(parsed['config'], 'mutation-scope.xml');
      expect(parsed['min-kill-rate'], '100');
      expect(parsed['head'], 'HEAD');
    });

    test(
      'the runner is called with config, out and package, in order',
      () async {
        final calls = <List<String>>[];
        Future<int> runner(String config, String out, String package) async {
          calls.add(<String>[config, out, package]);
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite tests="1" failures="0" errors="0"/></testsuites>',
          );
          return 0;
        }

        final code = await GateCommand(log: (_) {}, sweepRunner: runner).run(
          <String>[
            '--no-require-cover',
            '--run',
            'mutation-scope.xml',
            '--out',
            'sweep-out',
          ],
        );

        expect(code, 0);
        expect(calls, <List<String>>[
          <String>['mutation-scope.xml', 'sweep-out', '.'],
        ]);
      },
    );
  });

  group('usage and error surfaces', () {
    test('an unknown flag prints the parser message and the usage', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--nope'],
      );

      expect(code, 2);
      expect(err, contains('mutation_gate:'));
      expect(err, contains('Could not find an option named "--nope"'));
      expect(err, contains('--min-kill-rate'));
    });

    test('--help logs the usage and exits 0', () async {
      final lines = <String>[];

      final code = await GateCommand(log: lines.add).run(<String>['--help']);

      expect(code, 0);
      expect(lines.join('\n'), contains('--min-kill-rate'));
    });

    test('a subcommand --help logs that subcommand usage', () async {
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['init', '--help']);

      expect(code, 0);
      expect(lines.join('\n'), contains('--workspace'));
    });

    test('--root must name an existing directory', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--root', '${project.path}/missing'],
      );

      expect(code, 2);
      expect(err, contains('mutation_gate: no such root:'));
    });

    test('a missing scope manifest is a config error', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--config', 'nope.xml'],
      );

      expect(code, 2);
      expect(err, contains('mutation_gate: no scope manifest at nope.xml'));
    });

    test('a malformed manifest is a config error', () async {
      File('${project.path}/bad.xml').writeAsStringSync('<mutations>');

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--config', 'bad.xml'],
      );

      expect(code, 2);
      expect(err, contains('mutation-scope.xml is not valid XML'));
    });

    test(
      '--min-kill-rate rejects a rate outside 0..100 with the reason',
      () async {
        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>['--min-kill-rate', '101'],
        );

        expect(code, 2);
        expect(
          err,
          contains(
            '--min-kill-rate needs a number between 0 and 100, not "101"',
          ),
        );
      },
    );

    test('--command-timeout rejects a non-positive number', () async {
      for (final bad in <String>['0', 'nope']) {
        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>['--command-timeout', bad],
        );

        expect(code, 2, reason: bad);
        expect(
          err,
          contains('--command-timeout needs a positive number of seconds'),
          reason: bad,
        );
      }
    });

    test(
      '--emit-changed-config without --base names the missing flag',
      () async {
        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>['--emit-changed-config', 'slice.xml'],
        );

        expect(code, 2);
        expect(
          err,
          contains('--emit-changed-config needs --base (and --head)'),
        );
      },
    );

    test('an unresolvable base ref fails the changed-config slice', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--base', 'no-such-ref', '--emit-changed-config', 'slice.xml'],
      );

      expect(code, 2);
      expect(err, contains('git diff no-such-ref..HEAD failed'));
    });

    test('a failed git diff quotes git on stderr', () async {
      // The slice's failure line says the diff failed; git's own reason is
      // what tells an operator WHY (a bad ref, a shallow clone, a corrupted
      // object). Dropping it leaves the failure with nothing to act on.
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--base', 'no-such-ref', '--emit-changed-config', 'slice.xml'],
      );

      expect(code, 2);
      expect(err, contains('mutation_gate: git diff no-such-ref..HEAD:'));
    });

    test('a bad shard spec is named back', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--shard', 'nope'],
      );

      expect(code, 2);
      expect(
        err,
        contains('`nope` is not a valid `<index>/<count>` shard spec'),
      );
    });

    test('--emit-shard-plan rejects a bad spec', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--emit-shard-plan', 'x/y'],
      );

      expect(code, 2);
      expect(
        err,
        contains('`x/y` is not a valid `<index>/<count>` shard spec'),
      );
    });

    test('--emit-shard-plan says when a slice owns nothing', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--emit-shard-plan', '5/6'],
      );

      expect(code, 2);
      expect(err, contains('shard 5/6 owns no scope files'));
    });

    test('--emit-shard-config rejects a bad spec', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--emit-shard-config', 'x/y'],
      );

      expect(code, 2);
      expect(
        err,
        contains('`x/y` is not a valid `<index>/<count>` shard spec'),
      );
    });

    test('--emit-shard-config exits 3 for a slice that owns nothing', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--emit-shard-config', '5/6'],
      );

      expect(code, 3);
      expect(err, contains('shard 5/6 owns no scope files'));
    });

    test('--emit-shard-config reports where it wrote the slice', () async {
      final lines = <String>[];
      final out = '${project.path}/shard.xml';

      final code = await GateCommand(log: lines.add)
          .run(<String>['--emit-shard-config', '0/2', '--emit-out', out]);

      expect(code, 0);
      expect(lines.join('\n'), contains('shard 0/2 config written to $out'));
    });

    test('--shard cannot grade an existing report', () async {
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync('<testsuites><testsuite/></testsuites>');
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--report', report.path, '--shard', '0/2'],
      );

      expect(code, 2);
      expect(err, contains('cannot grade an existing report'));
      expect(err, contains('--shard 0/2'));
      expect(err, contains('--emit-shard-config'));
    });
  });

  group('grading paths', () {
    File totalsReport(String body) => File('${project.path}/totals.xml')
      ..writeAsStringSync(
        '<testsuites><testsuite tests="$body" failures="0" errors="0"/>'
        '</testsuites>',
      );

    test('a sweep that writes no report is a config error', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async => 7,
        ),
        <String>['--run', 'mutation-scope.xml', '--out', 'sweep-out'],
      );

      expect(code, 2);
      expect(err, contains('the sweep exited 7 and wrote no xunit report'));
    });

    test('--report must name an existing report', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--report', '${project.path}/missing.xml'],
      );

      expect(code, 1);
      expect(err, contains('no mutation report at'));
    });

    test(
      'the command-timeout manifest is never graded as the report',
      () async {
        final (code, err) = await _runCapturingStderr(
          GateCommand(
            log: (_) {},
            sweepRunner: (String config, String out, String package) async => 3,
          ),
          <String>[
            '--run',
            'mutation-scope.xml',
            '--out',
            'timeout-out',
            '--command-timeout',
            '60',
          ],
        );

        expect(code, 2);
        expect(err, contains('wrote no xunit report'));
      },
    );

    test(
      '--require-report names the flag when no report was supplied',
      () async {
        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>['--require-report'],
        );

        expect(code, 1);
        expect(
          err,
          contains('no mutation report was supplied (--require-report)'),
        );
      },
    );

    test('a source that is neither totals nor rows is not a report', () async {
      final report = File('${project.path}/garbage.xml')
        ..writeAsStringSync('<x>');

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--report', report.path],
      );

      expect(code, 2);
      expect(
        err,
        contains(
          'is not a mutation_test report (no suite totals and no mutant '
          'testcases)',
        ),
      );
    });

    test(
      'a totals report with malformed attributes is a config error',
      () async {
        // Valid rows beside a corrupt totals line: `?? 0` graded failures as 0
        // and the run exited green, so a truncated report could pass the gate.
        final report = File('${project.path}/corrupt.xml')
          ..writeAsStringSync('''
<testsuites><testsuite tests="2" failures="?" errors="0">
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"/>
  <testcase classname="lib/src/b.dart:1" name="builtin.op.leq"/>
</testsuite></testsuites>
''');

        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>['--report', report.path],
        );

        expect(code, 2);
        expect(err, contains('failures'));
      },
    );

    test('--json prints the evidence verdict as JSON', () async {
      final report = totalsReport('4');
      final lines = <String>[];

      final code = await GateCommand(
        log: lines.add,
      ).run(<String>['--no-require-cover', '--report', report.path, '--json']);

      expect(code, 0);
      expect(lines.join('\n'), contains('"total": 4'));
      expect(lines.join('\n'), contains('"passed": true'));
    });

    test('--json prints the row verdict as JSON', () async {
      final report = File('${project.path}/rows.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite><testcase classname="lib/a.dart:1" '
          'name="m"/></testsuite></testsuites>',
        );
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--report', report.path, '--json']);

      expect(code, 0);
      expect(lines.join('\n'), contains('"mutants"'));
      expect(lines.join('\n'), contains('"killed": true'));
    });

    test('a failed evidence report names its survivors', () async {
      final report = File('${project.path}/mixed.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite tests="2" failures="1" errors="0">'
          '<testcase classname="lib/a.dart:1" name="m1"><failure/></testcase>'
          '<testcase classname="lib/a.dart:2" name="m2"/>'
          '</testsuite></testsuites>',
        );
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--no-require-cover', '--report', report.path]);

      expect(code, 1);
      expect(lines.join('\n'), contains('survived  lib/a.dart:1 m1'));
    });

    test('a kill-rate failure says the rate and the floor', () async {
      final report = File('${project.path}/half.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite tests="4" failures="2" errors="0"/>'
          '</testsuites>',
        );

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>[
          '--no-require-cover',
          '--report',
          report.path,
          '--min-kill-rate',
          '51',
        ],
      );

      expect(code, 1);
      expect(
        err,
        contains('kill rate 50% is below the --min-kill-rate floor of 51%'),
      );
    });

    test(
      'an empty report without --allow-zero-mutants is not the zero path',
      () async {
        final report = totalsReport('0');

        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>['--no-require-cover', '--report', report.path],
        );

        expect(code, 1);
        expect(
          err,
          isEmpty,
          reason:
              'the zero-mutant branch is guarded by its flag, not by the '
              'report being empty',
        );
      },
    );

    test('--allow-zero-mutants names the files the evidence misses', () async {
      final report = totalsReport('0');

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--report', report.path, '--allow-zero-mutants'],
      );

      expect(code, 1);
      expect(
        err,
        contains(
          'the report records 0 mutants and the evidence does not '
          'account for:',
        ),
      );
      expect(err, contains('lib/a.dart'));
    });

    test('--require-cover names the files the report misses', () async {
      final report = File('${project.path}/partial.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite tests="1" failures="0" errors="0">'
          '<testcase classname="lib/a.dart:1" name="m"/></testsuite></testsuites>',
        );

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--report', report.path, '--require-cover'],
      );

      expect(code, 1);
      expect(
        err,
        contains('the report does not include every scoped source file:'),
      );
      expect(err, contains('lib/src/b.dart'));
    });

    test(
      '--require-cover accepts a sibling HTML row that proves 0 / 0',
      () async {
        final report = File('${project.path}/partial.xml')
          ..writeAsStringSync(
            '<testsuites><testsuite tests="1" failures="0" errors="0">'
            '<testcase classname="lib/a.dart:1" name="m"/></testsuite></testsuites>',
          );
        File('${project.path}/mutation-test-report.html').writeAsStringSync(
          '<tr><td class="FileLink"><a href="x">lib/src/b.dart</a></td>'
          '<td>0 / 0</td></tr>\n',
        );

        final code = await GateCommand(log: (_) {})
            .run(<String>['--report', report.path, '--require-cover']);

        expect(code, 0);
      },
    );

    test('a nested row does not end the file row before its counts', () async {
      final report = File('${project.path}/partial.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite tests="1" failures="0" errors="0">'
          '<testcase classname="lib/a.dart:1" name="m"/></testsuite></testsuites>',
        );
      File('${project.path}/mutation-test-report.html').writeAsStringSync(
        '<tr><td class="FileLink"><a href="x">lib/src/b.dart</a></td>\n'
        '<tr><td>inner</td></tr><tr><td>inner</td></tr>\n'
        '<td>0 / 0</td></tr>\n',
      );

      final code = await GateCommand(log: (_) {})
          .run(<String>['--report', report.path, '--require-cover']);

      expect(code, 0);
    });

    Future<(int, String)> coverWithHtml(String html) {
      File('${project.path}/partial.xml').writeAsStringSync(
        '<testsuites><testsuite tests="1" failures="0" errors="0">'
        '<testcase classname="lib/a.dart:1" name="m"/></testsuite></testsuites>',
      );
      File('${project.path}/mutation-test-report.html').writeAsStringSync(html);
      return _runCapturingStderr(GateCommand(log: (_) {}), <String>[
        '--report',
        '${project.path}/partial.xml',
        '--require-cover',
      ]);
    }

    test(
      'a nested row without `0 / 0` does not prove the file zero-mutant',
      () async {
        // The row's own counts are 3 / 4: only the inner line has no marker,
        // and it must not be mistaken for the file's counts.
        final (code, err) = await coverWithHtml(
          '<tr><td class="FileLink"><a href="x">lib/src/b.dart</a></td>\n'
          '<tr><td>inner</td></tr>\n'
          '<td>3 / 4</td></tr>\n',
        );

        expect(code, 1);
        expect(err, contains('lib/src/b.dart'));
      },
    );

    test('a `0 / 0` row after the file row does not credit the file', () async {
      // Depth tracking must close the row: `</tr>` is a literal, not a glob.
      final (code, err) = await coverWithHtml(
        '<tr><td class="FileLink"><a href="x">lib/src/b.dart</a></td>\n'
        '<tr><td>inner</td></tr>\n'
        '<td>3 / 4</td></tr>\n'
        '<td>0 / 0</td>\n',
      );

      expect(code, 1);
      expect(err, contains('lib/src/b.dart'));
    });

    test('closing tags subtract from depth instead of replacing it', () async {
      // Two rows open, three close: depth reaches -1 and the file row ends.
      // A later `0 / 0` line belongs to no file and must not credit b.dart.
      final (code, err) = await coverWithHtml(
        '<tr><td class="FileLink"><a href="x">lib/src/b.dart</a></td>\n'
        '<tr><td>inner</td></tr></tr></tr>\n'
        '<td>0 / 0</td>\n',
      );

      expect(code, 1);
      expect(err, contains('lib/src/b.dart'));
    });

    test('killRate floors a negative judged total at 100', () {
      // `total <= 0`, not `total == 0`: a negative total is still no evidence
      // against the sweep, and the arithmetic would otherwise exceed 100.
      expect(GateCommand.killRate(-1, 1), 100);
    });

    test('a survey whose sweep wrote no report fails loudly', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async {
            File(config).deleteSync();
            return 0;
          },
        ),
        <String>['--survey', '--file', 'lib/a.dart', '--command', 'true'],
      );

      expect(code, 2);
      expect(err, contains('wrote no report under mutation-out'));
    });

    test('a failed merge-base falls back to the named base', () async {
      // git merge-base can print while exiting non-zero; a printed sha is not
      // evidence the merge base resolved, so the gate must use `base`.
      final fakeBin = Directory('${project.path}/fake-bin')..createSync();
      final git = File('${fakeBin.path}/git')
        ..writeAsStringSync('''
#!/bin/sh
if [ "\$1" = "merge-base" ]; then echo bogus-sha; exit 1; fi
if [ "\$1" = "diff" ]; then
  case "\$3" in bogus-sha*) exit 1 ;; esac
  echo lib/a.dart
  exit 0
fi
exit 0
''');
      Process.runSync('chmod', <String>['+x', git.path]);
      final root = Directory(
        (await Isolate.resolvePackageUri(
          Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
        ))!.toFilePath(),
      ).parent.parent.path;
      final probe = File('${project.path}/probe.dart')
        ..writeAsStringSync(r'''
import 'dart:io';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';
Future<void> main() async {
  final report = File('report.xml')
    ..writeAsStringSync(
      '<testsuites><testsuite tests="1" failures="0" errors="0"/></testsuites>',
    );
  final code = await GateCommand(log: (String line) => stderr.writeln(line))
      .run(<String>[
      '--no-require-cover',
    '--base', 'main', '--head', 'feature', '--report', report.path,
  ]);
  exit(code);
}
''');

      final result = await Process.run(
        Platform.resolvedExecutable,
        <String>['--packages=$root/.dart_tool/package_config.json', probe.path],
        workingDirectory: project.path,
        environment: <String, String>{
          ...Platform.environment,
          'PATH': '${fakeBin.path}:${Platform.environment['PATH']}',
        },
      );

      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    });

    test('--head-marker must exist', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--report', totalsReport('1').path, '--head-marker', 'nope'],
      );

      expect(code, 1);
      expect(err, contains('mutation run marker is missing at nope'));
    });

    test(
      '--head-marker must equal HEAD, and says both shas when it does not',
      () async {
        ProcessResult git(List<String> args) =>
            Process.runSync('git', args, workingDirectory: project.path);
        git(<String>['init', '-q']);
        git(<String>['add', '-A']);
        git(<String>[
          '-c',
          'user.email=t@t',
          '-c',
          'user.name=t',
          'commit',
          '-qm',
          'one', //
        ]);
        final marker = File('${project.path}/marker')
          ..writeAsStringSync('deadbeef\n');
        final report = totalsReport('1');

        final (mismatch, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>['--report', report.path, '--head-marker', marker.path],
        );
        expect(mismatch, 1);
        expect(err, contains('the report does not match HEAD'));
        expect(err, contains('deadbeef'));

        final head =
            (Process.runSync('git', <String>[
                      'rev-parse',
                      'HEAD',
                    ], workingDirectory: project.path).stdout
                    as String)
                .trim();
        marker.writeAsStringSync('$head\n');
        final matching = await GateCommand(log: (_) {}).run(<String>[
          '--no-require-cover',
          '--report',
          report.path,
          '--head-marker',
          marker.path,
        ]);
        expect(matching, 0);
      },
    );

    test('--head-marker pins a JSON report to HEAD too', () async {
      wsGit(<String>['init', '-q']);
      wsCommit('one');
      final marker = File('${project.path}/marker')
        ..writeAsStringSync('deadbeef\n');
      final report = File('${project.path}/structured.json')
        ..writeAsStringSync(
          jsonEncode(<String, Object?>{
            'files': <Object?>[
              <String, Object?>{
                'path': 'lib/a.dart',
                'mutations': <Object?>[
                  <String, Object?>{
                    'line': 1,
                    'mutator': 'm',
                    'status': 'killed',
                  },
                ],
              },
            ],
          }),
        );

      final (mismatch, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--report', report.path, '--head-marker', marker.path],
      );
      expect(mismatch, 1);
      expect(err, contains('the report does not match HEAD'));

      final head =
          (Process.runSync('git', <String>[
                    'rev-parse',
                    'HEAD',
                  ], workingDirectory: project.path).stdout
                  as String)
              .trim();
      marker.writeAsStringSync('$head\n');
      final matching = await GateCommand(log: (_) {}).run(<String>[
        '--no-require-cover',
        '--report',
        report.path,
        '--head-marker',
        marker.path,
      ]);
      expect(matching, 0);
    });
  });

  group('diff scoping', () {
    late Directory repo;

    void git(List<String> args) => Process.runSync('git', <String>[
      '-c',
      'user.email=t@t',
      '-c',
      'user.name=t',
      ...args,
    ], workingDirectory: repo.path);

    setUp(() {
      repo = project;
      git(<String>['init', '-q']);
      git(<String>['add', '-A']);
      git(<String>['commit', '-qm', 'base']);
    });

    test('a lib change is gated by default', () async {
      File('${repo.path}/lib/a.dart').writeAsStringSync('// changed\n');
      git(<String>['commit', '-qam', 'touch a']);
      var swept = false;

      final code = await GateCommand(
        log: (_) {},
        sweepRunner: (String config, String out, String package) async {
          swept = true;
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite tests="1" failures="0" errors="0"/></testsuites>',
          );
          return 0;
        },
      ).run(<String>['--no-require-cover', '--base', 'HEAD~1']);

      expect(code, 0);
      expect(swept, isTrue, reason: 'lib/ is the default gated tree');
    });

    test('the diff starts at the merge base of base and head', () async {
      final baseBranch =
          (Process.runSync('git', <String>[
                    'rev-parse',
                    '--abbrev-ref',
                    'HEAD',
                  ], workingDirectory: repo.path).stdout
                  as String)
              .trim();

      git(<String>['checkout', '-q', '-b', 'pr']);
      File('${repo.path}/README.md').writeAsStringSync('docs\n');
      git(<String>['add', '-A']);
      git(<String>['commit', '-qm', 'docs']);

      git(<String>['checkout', '-q', baseBranch]);
      File('${repo.path}/lib/a.dart').writeAsStringSync('// mainline\n');
      git(<String>['commit', '-qam', 'feat: mainline lib change']);

      final lines = <String>[];
      final code = await GateCommand(log: lines.add)
          .run(<String>['--base', baseBranch, '--head', 'pr']);

      expect(code, 0);
      expect(
        lines.join('\n'),
        contains('SKIPPED: diff touches no scoped files'),
      );
    });
  });

  group('shard dispatch', () {
    test('a shard that owns no files passes with 0/0 evidence', () async {
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--shard', '5/6']);

      expect(code, 0);
      expect(lines.join('\n'), contains('SKIPPED: shard 5/6 owns no files'));
      expect(
        lines.join('\n'),
        contains('mutants: 0 (0 killed, 0 excluded by proof, 0 survived)'),
        reason: 'a shard owning no files is a measured zero-mutant run',
      );
    });

    test(
      '--json: a shard that owns no files prints one skip document',
      () async {
        final lines = <String>[];

        final code = await GateCommand(log: lines.add)
            .run(<String>['--shard', '5/6', '--json']);

        expect(code, 0);
        final document = jsonDecode(lines.join('\n')) as Map<String, Object?>;
        expect(document['skipped'], isTrue);
        expect(document['reason'], contains('shard 5/6 owns no files'));
        expect(document['mutants'], isEmpty);
        expect(document['zeroMutantFiles'], isEmpty);
      },
    );

    test('a shard writes its config where the sweep reads it', () async {
      String? sweptConfig;
      final code =
          await GateCommand(
            log: (_) {},
            sweepRunner: (String config, String out, String package) async {
              sweptConfig = config;
              Directory(out).createSync(recursive: true);
              File('$out/mutation-test.xunit.xml').writeAsStringSync(
                '<testsuites><testsuite tests="1" failures="0" errors="0"/></testsuites>',
              );
              return 0;
            },
          ).run(<String>[
            '--no-require-cover',
            '--shard',
            '0/2',
            '--out',
            'shard-out',
          ]);

      expect(code, 0);
      expect(sweptConfig, 'shard-out/shard-scope.xml');
      expect(File('shard-out/shard-scope.xml').existsSync(), isTrue);
    });

    test(
      '--emit-shard-plan sums the mass of every file on the slice',
      () async {
        File('${project.path}/weights.txt')
            .writeAsStringSync('lib/a.dart 10\nlib/src/b.dart 3\n');
        final lines = <String>[];

        final code = await GateCommand(
          log: lines.add,
        ).run(<String>['--weights', 'weights.txt', '--emit-shard-plan', '0/1']);

        expect(code, 0, reason: lines.join('\n'));
        expect(lines.join('\n'), contains('mass 13 across 2 file(s)'));
      },
    );

    test(
      '--emit-shard-config accepts the spec and path in one argument',
      () async {
        final out = '${project.path}/combined.xml';

        final code = await GateCommand(log: (_) {})
            .run(<String>['--emit-shard-config', '0/2 $out']);

        expect(code, 0);
        expect(File(out).existsSync(), isTrue);
      },
    );

    test(
      '--run with --command-timeout bounds a copy, not the manifest',
      () async {
        final lines = <String>[];
        String? sweptConfig;

        final code =
            await GateCommand(
              log: lines.add,
              sweepRunner: (String config, String out, String package) async {
                sweptConfig = config;
                Directory(out).createSync(recursive: true);
                File('$out/mutation-test.xunit.xml').writeAsStringSync(
                  '<testsuites><testsuite tests="1" failures="0" errors="0"/></testsuites>',
                );
                return 0;
              },
            ).run(<String>[
              '--no-require-cover',
              '--run',
              'mutation-scope.xml',
              '--command-timeout',
              '1800',
            ]);

        expect(code, 0);
        expect(sweptConfig, 'mutation-out/command-timeout-scope.xml');
        expect(
          File('mutation-out/command-timeout-scope.xml').existsSync(),
          isTrue,
        );
        expect(
          lines.join('\n'),
          contains(
            'command timeout 1800s applied to mutation-out/command-timeout-scope.xml',
          ),
        );
      },
    );
  });

  group('aggregate diagnostics', () {
    late Directory reports;

    void shard(
      String name, {
      String? report,
      List<String> files = const <String>['lib/a.dart'],
      bool writeFiles = true,
      String head = 'abc123',
    }) {
      final dir = Directory('${reports.path}/$name')
        ..createSync(recursive: true);
      File('${dir.path}/mutation-test.xunit.xml').writeAsStringSync(
        report ??
            '<testsuites><testsuite tests="1" failures="0" errors="0"/>'
                '</testsuites>',
      );
      File('${dir.path}/mutation-run.head').writeAsStringSync('$head\n');
      if (writeFiles) {
        File('${dir.path}/mutation-shard-files')
            .writeAsStringSync('${files.join('\n')}\n');
      }
    }

    setUp(() {
      reports = Directory('${project.path}/shards')..createSync();
    });

    Future<(int, String)> aggregate(List<String> extra) =>
        _runCapturingStderr(GateCommand(log: (_) {}), <String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '1',
          '--expect-head',
          'abc123',
          ...extra,
        ]);

    test('a shard directory with no report is named', () async {
      Directory('${reports.path}/mutation-shard-0').createSync();

      final (code, err) = await aggregate(<String>[]);

      expect(code, 1);
      expect(
        err,
        contains('FAIL — mutation-shard-0 carries no xunit or JSON report'),
      );
    });

    test('an unreadable shard report is named', () async {
      shard('mutation-shard-0', report: '<testsuites>');

      final (code, err) = await aggregate(<String>[]);

      expect(code, 1);
      expect(err, contains('FAIL — mutation-shard-0:'));
    });

    test('a shard without its file list is named', () async {
      shard('mutation-shard-0', writeFiles: false);

      final (code, err) = await aggregate(<String>[]);

      expect(code, 1);
      expect(
        err,
        contains('FAIL — mutation-shard-0 carries no mutation-shard-files'),
      );
    });

    test('--strict names a shard whose totals exceed its rows', () async {
      shard(
        'mutation-shard-0',
        report:
            '<testsuites><testsuite tests="2" failures="0" errors="0">'
            '<testcase classname="lib/a.dart:1" name="m"/></testsuite>'
            '</testsuites>',
      );

      final (code, err) = await aggregate(<String>['--strict']);

      expect(code, 1);
      expect(err, contains('reports 2 mutant(s) but no per-mutant rows'));
    });

    test('missing shard evidence is listed', () async {
      shard('mutation-shard-0', files: <String>['lib/a.dart']);

      final (code, err) = await aggregate(<String>[]);

      expect(code, 1);
      expect(err, contains('the shard evidence is incomplete:'));
      expect(err, contains('lib/src/b.dart'));
    });

    test('--strict names a swept file that produced no mutant', () async {
      shard(
        'mutation-shard-0',
        files: <String>['lib/a.dart', 'lib/src/b.dart'],
        report:
            '<testsuites><testsuite tests="1" failures="0" errors="0">'
            '<testcase classname="lib/a.dart:1" name="m"/></testsuite>'
            '</testsuites>',
      );

      final (code, err) = await aggregate(<String>['--strict']);

      expect(code, 1);
      expect(err, contains('1 scoped file(s) produced no mutant:'));
      expect(err, contains('lib/src/b.dart'));
    });

    test('an empty shard sweep is not a pass, and says the override', () async {
      shard(
        'mutation-shard-0',
        report:
            '<testsuites><testsuite tests="0" failures="0" errors="0"/>'
            '</testsuites>',
        files: <String>['lib/a.dart', 'lib/src/b.dart'],
      );

      final (code, err) = await aggregate(<String>[]);

      expect(code, 1);
      expect(
        err,
        contains('pass --allow-zero-mutants when the scope is all barrels'),
      );
    });

    test('a surviving mutant fails the aggregate with the totals', () async {
      shard(
        'mutation-shard-0',
        report:
            '<testsuites><testsuite tests="1" failures="1" errors="0"/>'
            '</testsuites>',
        files: <String>['lib/a.dart', 'lib/src/b.dart'],
      );

      final (code, err) = await aggregate(<String>[]);

      expect(code, 1);
      expect(err, contains('FAIL — 1 mutants, 1 undetected, 0 blocked'));
    });

    test('--shards must be positive when given', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>[
          '--aggregate-shards',
          reports.path,
          '--shards',
          '0',
          '--expect-head',
          'abc123',
        ],
      );

      expect(code, 2);
      expect(err, contains('--shards needs a positive number, not "0"'));
    });

    test('a sharded sweep needs --shards', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--aggregate-shards', reports.path, '--expect-head', 'abc123'],
      );

      expect(code, 2);
      expect(err, contains('--aggregate-shards needs --shards <count>'));
    });

    test(
      'an unreadable HEAD is a usage error that names --expect-head',
      () async {
        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>['--aggregate-shards', reports.path, '--shards', '1'],
        );

        expect(code, 2);
        expect(err, contains('cannot read HEAD; pass --expect-head <sha>'));
      },
    );
  });

  group('package routing', () {
    setUp(() {
      File('${project.path}/packages/foo/lib/a.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('// sub\n');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>packages/foo/lib/a.dart</file>
  </files>
  <commands>
    <command group="test">dart test</command>
  </commands>
  <package root="." test-command="dart test &amp;&amp; echo &quot;x&quot; &lt; y"/>
  <package root="packages/foo" test-command="flutter test --concurrency=2"/>
</mutations>
''');
    });

    test('the routed manifest is written exactly', () async {
      final written = <String, String>{};
      Future<int> runner(String config, String out, String package) async {
        written[package] = File(config).readAsStringSync();
        Directory(out).createSync(recursive: true);
        final files = RegExp(r'<file>([^<]*)</file>')
            .allMatches(written[package]!)
            .map((RegExpMatch m) => m.group(1)!)
            .toList();
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '${files.map((String f) => '<testcase classname="$f:1" name="m"/>').join()}'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final code = await GateCommand(
        sweepRunner: runner,
        log: (_) {},
      ).run(<String>['--run', 'mutation-scope.xml', '--out', 'mutation-out']);

      expect(code, 0);
      expect(
        written['.'],
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<mutations version="1.2">\n'
        '  <files>\n'
        '    <file>lib/a.dart</file>\n'
        '  </files>\n'
        '  <commands>\n'
        '    <command group="test" expected-return="0" working-directory="." '
        'timeout="900">dart test &amp;&amp; echo "x" &lt; y</command>\n'
        '  </commands>\n'
        '</mutations>\n',
      );
    });

    test('--json logs the routed verdict as JSON', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="m"/>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final lines = <String>[];
      final code = await GateCommand(sweepRunner: runner, log: lines.add).run(
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'mutation-out',
          '--json',
        ],
      );

      expect(code, 0);
      expect(lines.join('\n'), contains('"passed": true'));
    });

    test('a package sweep without a report is a config error', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async => 4,
        ),
        <String>['--run', 'mutation-scope.xml', '--out', 'mutation-out'],
      );

      expect(code, 2);
      expect(err, contains('sweep exited 4 and wrote no xunit or JSON report'));
    });

    test('a package report that is not a report is named', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync('<x>');
        return 0;
      }

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}, sweepRunner: runner),
        <String>['--run', 'mutation-scope.xml', '--out', 'mutation-out'],
      );

      expect(code, 2);
      expect(err, contains('is not a mutation_test report'));
    });

    test('--json reports the kill rate with its arguments in order', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="killed"/>'
          '<testcase classname="lib/a.dart:2" name="survivor"><failure/></testcase>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final lines = <String>[];
      final code = await GateCommand(sweepRunner: runner, log: lines.add).run(
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'mutation-out',
          '--json',
          '--min-kill-rate',
          '60',
        ],
      );

      // Two packages, two judged each: 4 judged, 2 survivors -> 50%.
      expect(code, 1);
      final document = jsonDecode(
        lines.lastWhere((String line) => line.trimLeft().startsWith('{')),
      ) as Map<String, Object?>;
      expect(document['killRate'], 50);
      expect(document['passed'], isFalse);
    });

    test('--json: the kill-rate floor is inclusive', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="killed"/>'
          '<testcase classname="lib/a.dart:2" name="survivor"><failure/></testcase>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final lines = <String>[];
      final code = await GateCommand(sweepRunner: runner, log: lines.add).run(
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'mutation-out',
          '--json',
          '--min-kill-rate',
          '50',
        ],
      );

      expect(code, 0, reason: '50% meets a 50% floor');
      final document = jsonDecode(
        lines.lastWhere((String line) => line.trimLeft().startsWith('{')),
      ) as Map<String, Object?>;
      expect(document['passed'], isTrue);
    });

    test('--json: a rate above the floor also passes', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="killed"/>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final lines = <String>[];
      final code = await GateCommand(sweepRunner: runner, log: lines.add).run(
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'mutation-out',
          '--json',
          '--min-kill-rate',
          '60',
        ],
      );

      expect(code, 0, reason: '100% clears a 60% floor');
      final document = jsonDecode(
        lines.lastWhere((String line) => line.trimLeft().startsWith('{')),
      ) as Map<String, Object?>;
      expect(document['passed'], isTrue);
    });

    test('a package report with no mutants fails and says so', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml')
            .writeAsStringSync('<testsuites><testsuite/></testsuites>');
        return 0;
      }

      final lines = <String>[];
      final (code, err) = await _runCapturingStderr(
        GateCommand(sweepRunner: runner, log: lines.add),
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'mutation-out',
          '--json',
        ],
      );

      expect(code, 1);
      expect(err, contains('recorded 0 mutants'));
      final document = jsonDecode(
        lines.lastWhere((String line) => line.trimLeft().startsWith('{')),
      ) as Map<String, Object?>;
      expect(jsonEncode(document['failures']), contains('recorded 0 mutants'));
    });

    test(
      'a malformed package report is carried into the JSON failures',
      () async {
        Future<int> runner(String config, String out, String package) async {
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync('<x>');
          return 0;
        }

        final lines = <String>[];
        final code = await GateCommand(sweepRunner: runner, log: lines.add).run(
          <String>[
            '--run',
            'mutation-scope.xml',
            '--out',
            'mutation-out',
            '--json',
          ],
        );

        expect(code, 2);
        final jsonLine = lines.lastWhere(
          (String line) => line.trimLeft().startsWith('{'),
        );
        final report = jsonDecode(jsonLine) as Map<String, Object?>;
        expect(report['failures'], hasLength(2));
        expect(
          jsonEncode(report['failures']),
          contains('not a mutation_test report'),
        );
      },
    );

    test('an excluded mutant leaves the denominator', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="kept"/>'
          '<testcase classname="lib/a.dart:2" name="proof"><skipped/></testcase>'
          '<testcase classname="lib/a.dart:3" name="survivor"><failure/></testcase>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final code = await GateCommand(sweepRunner: runner, log: (_) {}).run(
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'mutation-out',
          '--min-kill-rate',
          '60',
        ],
      );

      expect(
        code,
        1,
        reason:
            'the excluded proof leaves the denominator: 2 judged, 1 '
            'survivor is 50%, below 60; counting it as a mutant would read 75%',
      );
    });

    test('a passing routed sweep logs the aggregate verdict', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="m"/>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final lines = <String>[];
      final code = await GateCommand(
        sweepRunner: runner,
        log: lines.add,
      ).run(<String>['--run', 'mutation-scope.xml', '--out', 'mutation-out']);

      expect(code, 0);
      expect(lines.join('\n'), contains('pass — 2 package(s), kill rate 100%'));
    });

    test('a routed kill-rate failure names the floor', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="s"><failure/></testcase>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}, sweepRunner: runner),
        <String>['--run', 'mutation-scope.xml', '--out', 'mutation-out'],
      );

      expect(code, 1);
      expect(
        err,
        contains('kill rate 0% is below the --min-kill-rate floor of 100%'),
      );
    });
  });

  group('shard spec parsing', () {
    for (final spec in <String>[
      '0/0',
      '-1/2',
      '2/2',
      '3/2',
      '1',
      'a/b',
      '1/2/3',
    ]) {
      test('`$spec` is rejected', () async {
        final code = await GateCommand(
          log: (_) {},
          sweepRunner: (String c, String o, String p) async => 0,
        ).run(<String>['--shard', spec]);

        expect(code, 2);
      });
    }
  });

  group('candidate discovery', () {
    test('only dart files under lib are candidates', () async {
      File('${project.path}/mutation-scope.xml').writeAsStringSync(
        '<mutations version="1.2"><files>'
        '<include>lib/**</include></files></mutations>',
      );
      File('${project.path}/lib/notes.txt').writeAsStringSync('x');
      Directory('${project.path}/lib/dir.dart').createSync();
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--list-scope']);

      expect(code, 0);
      expect(lines, <String>['lib/a.dart', 'lib/src/b.dart']);
    });
  });

  group('report discovery and paths', () {
    test('a manifest in the out dir is never mistaken for a report', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async {
            Directory(out).createSync(recursive: true);
            File('$out/shard-scope.xml').writeAsStringSync('<mutations/>');
            return 3;
          },
        ),
        <String>['--run', 'mutation-scope.xml', '--out', 'empty-out'],
      );

      expect(code, 2);
      expect(err, contains('the sweep exited 3 and wrote no xunit report'));
    });

    test('a manifest in a subdirectory re-roots its entries', () async {
      Directory('${project.path}/pkg/lib').createSync(recursive: true);
      File('${project.path}/pkg/lib/own.dart').writeAsStringSync('// base\n');
      File('${project.path}/pkg/mutation-scope.xml').writeAsStringSync(
        '<mutations version="1.2">'
        '<files><file>lib/own.dart</file></files>'
        '<commands><command group="test">true</command></commands>'
        '</mutations>',
      );
      Process.runSync('git', <String>[
        'init',
        '-q',
      ], workingDirectory: project.path);
      Process.runSync('git', <String>[
        'add',
        '-A',
      ], workingDirectory: project.path);
      Process.runSync('git', <String>[
        '-c',
        'user.email=t@t',
        '-c',
        'user.name=t',
        'commit',
        '-qm',
        'base',
      ], workingDirectory: project.path);
      File('${project.path}/pkg/lib/own.dart')
          .writeAsStringSync('// changed\n');
      Process.runSync('git', <String>[
        '-c',
        'user.email=t@t',
        '-c',
        'user.name=t',
        'commit',
        '-qam',
        'touch',
      ], workingDirectory: project.path);

      final lines = <String>[];
      final code = await GateCommand(log: lines.add).run(<String>[
        '--config',
        'pkg/mutation-scope.xml',
        '--base',
        'HEAD~1',
        '--emit-changed-config',
        'pkg/slice.xml',
      ]);

      expect(code, 0);
      expect(
        File('${project.path}/pkg/slice.xml').readAsStringSync(),
        contains('<file>lib/own.dart</file>'),
      );
      expect(
        lines.join('\n'),
        contains('touched by HEAD~1..HEAD -> pkg/slice.xml'),
      );
    });

    test('the survey writes its manifest into the sweep directory', () async {
      String? configPath;
      await GateCommand(
        log: (_) {},
        sweepRunner: (String config, String out, String package) async {
          configPath = config;
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite>'
            '<testcase classname="lib/a.dart:1" name="m"/>'
            '</testsuite></testsuites>',
          );
          return 0;
        },
      ).run(<String>[
        '--survey',
        '--file',
        'lib/a.dart',
        '--command',
        'true',
        '--out',
        'survey-dir',
      ]);

      expect(configPath, 'survey-dir/survey-scope.xml');
    });

    test('the survey manifest is never graded as its report', () async {
      // The survey writes survey-scope.xml into the directory it sweeps. A
      // sweep that wrote no report must say so, not grade that manifest as an
      // empty report ("the survey produced no mutants at all").
      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async => 3,
        ),
        <String>[
          '--survey',
          '--file',
          'lib/a.dart',
          '--command',
          'true',
          '--out',
          'survey-dir',
        ],
      );

      expect(code, 2);
      expect(err, contains('wrote no report'));
    });
  });

  group('census', () {
    test('a stale report is cleared, but a directory named .xml is not', () async {
      Directory('count-out/sub.xml').createSync(recursive: true);

      final code = await GateCommand(
        log: (_) {},
        drySweepRunner: (String config, String out, String package) async {
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite tests="1" failures="1" errors="0">'
            '<testcase classname="lib/a.dart" name="m"><failure/></testcase>'
            '</testsuite></testsuites>',
          );
          return 0;
        },
      ).run(<String>['--measure-weights', 'weights.txt', '--out', 'count-out']);

      expect(code, 0);
      expect(
        Directory('count-out/sub.xml').existsSync(),
        isTrue,
        reason: 'only files are stale reports',
      );
    });

    test('a tracked stale report is not a tree the census refuses', () async {
      // issue #52: the stale-report cleanup ran before the tree guard, so a
      // tracked report under the sweep dir dirtied the tree the guard then
      // refused — and the refusal path never reached the restore, leaving the
      // tracked report deleted.
      wsGit(<String>['init', '-q']);
      Directory('count-out').createSync();
      File('count-out/mutation-test.xunit.xml').writeAsStringSync(
        '<testsuites><testsuite tests="1" failures="1" errors="0">'
        '<testcase classname="lib/a.dart" name="old"><failure/></testcase>'
        '</testsuite></testsuites>',
      );
      wsGit(<String>['add', '-A']);
      wsGit(<String>['commit', '-qm', 'base']);

      final code = await GateCommand(
        log: (_) {},
        drySweepRunner: (String config, String out, String package) async {
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite tests="2" failures="2" errors="0">'
            '<testcase classname="lib/a.dart" name="m1"><failure/></testcase>'
            '<testcase classname="lib/a.dart" name="m2"><failure/></testcase>'
            '</testsuite></testsuites>',
          );
          return 1;
        },
      ).run(<String>['--measure-weights', 'weights.txt', '--out', 'count-out']);

      expect(code, 0);
      expect(
        File('${project.path}/weights.txt').readAsStringSync(),
        contains('lib/a.dart 2'),
        reason:
            'the census grades its own report, before the restore puts the '
            'tracked one back',
      );
      final status =
          Process.runSync('git', <String>[
                'status',
                '--porcelain',
                '--untracked-files=no',
              ], workingDirectory: project.path).stdout
              as String;
      expect(
        status.trim(),
        isEmpty,
        reason: 'the tracked report is restored, not left deleted',
      );
    });

    test('a census without a report is a config error', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          drySweepRunner: (String config, String out, String package) async =>
              1,
        ),
        <String>['--measure-weights', 'weights.txt', '--out', 'count-out'],
      );

      expect(code, 2);
      expect(err, contains('the counting sweep exited 1 and wrote no report'));
    });

    test('a census report that is not a report is named', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          drySweepRunner: (String config, String out, String package) async {
            Directory(out).createSync(recursive: true);
            File('$out/mutation-test.xunit.xml').writeAsStringSync('<x>');
            return 0;
          },
        ),
        <String>['--measure-weights', 'weights.txt', '--out', 'count-out'],
      );

      expect(code, 2);
      expect(err, contains('is not a mutation_test report, so no mass'));
    });

    test('the census logs the summed mass and the table it wrote', () async {
      final lines = <String>[];

      final code = await GateCommand(
        log: lines.add,
        drySweepRunner: (String config, String out, String package) async {
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite tests="3" failures="3" errors="0">'
            '<testcase classname="lib/a.dart" name="m1"><failure/></testcase>'
            '<testcase classname="lib/a.dart" name="m2"><failure/></testcase>'
            '<testcase classname="lib/a.dart" name="m3"><failure/></testcase>'
            '</testsuite></testsuites>',
          );
          return 0;
        },
      ).run(<String>['--measure-weights', 'weights.txt', '--out', 'count-out']);

      expect(code, 0);
      expect(
        lines.join('\n'),
        contains('measured 3 mutants across 2 file(s) -> weights.txt'),
      );
    });
  });

  group('survey diagnostics', () {
    test('a survey report that is not a report is named', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async {
            Directory(out).createSync(recursive: true);
            File('$out/mutation-test.xunit.xml').writeAsStringSync('<x>');
            return 0;
          },
        ),
        <String>[
          '--survey',
          '--file',
          'lib/a.dart',
          '--command',
          'true',
          '--out',
          'survey-dir',
        ],
      );

      expect(code, 2);
      expect(err, contains('so no survivor can be named'));
    });

    test(
      'a survey that produced no mutants says why it is not a pass',
      () async {
        final (code, err) = await _runCapturingStderr(
          GateCommand(
            log: (_) {},
            sweepRunner: (String config, String out, String package) async {
              Directory(out).createSync(recursive: true);
              File('$out/mutation-test.xunit.xml').writeAsStringSync(
                '<testsuites><testsuite></testsuite></testsuites>',
              );
              return 0;
            },
          ),
          <String>[
            '--survey',
            '--file',
            'lib/a.dart',
            '--command',
            'true',
            '--out',
            'survey-dir',
          ],
        );

        expect(code, 2);
        expect(err, contains('the survey produced no mutants at all'));
      },
    );
  });

  group('more usage paths', () {
    test('the grading argv is the documented one', () {
      expect(GateCommand.sweepArguments('scope.xml', 'out'), <String>[
        'run',
        'zuraffa_mutation_test',
        '-f',
        'all',
        '-o',
        'out',
        'scope.xml',
      ]);
    });

    test('a base ref git cannot diff fails the gate', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--base', 'no-such-ref'],
      );

      expect(code, 2);
      expect(err, contains('git diff no-such-ref..HEAD failed'));
    });

    test('--emit-shard-plan checks the slice against the plan', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--emit-shard-plan', '5/6'],
      );

      expect(code, 2);
      expect(err, contains('shard 5/6 owns no scope files'));
    });

    test('an excluded row leaves the denominator on the rows path', () async {
      final report = File('${project.path}/rows.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="kept"/>'
          '<testcase classname="lib/a.dart:2" name="proof"><skipped/></testcase>'
          '<testcase classname="lib/a.dart:3" name="survivor"><failure/></testcase>'
          '</testsuite></testsuites>',
        );

      final code = await GateCommand(log: (_) {})
          .run(<String>['--report', report.path, '--min-kill-rate', '51']);

      expect(
        code,
        1,
        reason:
            '2 judged, 1 survivor is 50%, below 51; counting the excluded '
            'proof as a mutant would read 75%',
      );
    });
  });

  group('real sweep wiring', () {
    Future<String> packageRoot() async {
      final resolved = await Isolate.resolvePackageUri(
        Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
      );
      return Directory(resolved!.toFilePath()).parent.parent.path;
    }

    test(
      'the default sweep runs zuraffa_mutation_test and echoes its output',
      () async {
        final pkgRoot = await packageRoot();
        // Isolated clean git checkout so a dirty developer working tree never
        // skips this test; reuses pkgRoot's package_config.json with absolute
        // URIs so the engine resolves offline.
        final sweepRoot = Directory.systemTemp.createTempSync('zmg_sweep_');
        addTearDown(() {
          if (sweepRoot.existsSync()) {
            sweepRoot.deleteSync(recursive: true);
          }
        });
        File('$pkgRoot/pubspec.yaml')
            .copySync('${sweepRoot.path}/pubspec.yaml');
        final pkgCfgRaw = jsonDecode(
          File('$pkgRoot/.dart_tool/package_config.json').readAsStringSync(),
        ) as Map<String, Object?>;
        final pkgBase = Uri.directory('$pkgRoot/.dart_tool/');
        final packages = (pkgCfgRaw['packages']! as List<Object?>)
            .cast<Map<String, Object?>>();
        for (final pkg in packages) {
          final rawUri = pkg['rootUri']! as String;
          final parsed = Uri.parse(rawUri);
          if (!parsed.hasScheme) {
            pkg['rootUri'] = pkgBase.resolveUri(parsed).toString();
          }
        }
        Directory('${sweepRoot.path}/.dart_tool').createSync(recursive: true);
        File('${sweepRoot.path}/.dart_tool/package_config.json')
            .writeAsStringSync(jsonEncode(pkgCfgRaw));
        final probe = File('${sweepRoot.path}/probe.dart')
          ..writeAsStringSync('''
int f(int a) {
  if (a > 0) {
    return a + 1;
  }
  return a - 1;
}
''');
        final config = File('${sweepRoot.path}/probe-scope.xml')
          ..writeAsStringSync(
            '<mutations version="1.2">'
            '<files><file>${probe.path}</file></files>'
            '<commands><command group="test" expected-return="0">true'
            '</command></commands></mutations>',
          );
        void gitIn(List<String> args) {
          final r = Process.runSync('git', <String>[
            '-c',
            'user.email=t@t',
            '-c',
            'user.name=t',
            ...args,
          ], workingDirectory: sweepRoot.path);
          expect(r.exitCode, 0, reason: 'git ${args.join(' ')}: ${r.stderr}');
        }

        gitIn(<String>['init', '-q']);
        gitIn(<String>['add', 'pubspec.yaml', 'probe.dart', 'probe-scope.xml']);
        gitIn(<String>['commit', '-qm', 'init']);
        final out = '${project.path}/probe-out';
        final captured = _CapturedStdout();

        await IOOverrides.runZoned(
          // A real full sweep locally: the per-invocation consent the
          // changed-scope default requires, for the gate and for the engine
          // it drives (the same pair the measure tests pass).
          () => GateCommand(log: (_) {}).run(<String>[
            '--root',
            sweepRoot.path,
            '--config',
            config.path,
            '--run',
            config.path,
            '--out',
            out,
            '--allow-local-full',
            '--engine-arg=--allow-local-full',
          ]),
          stdout: () => captured,
        );
        await captured.close();

        final reports = Directory(out)
            .listSync()
            .whereType<File>()
            .where((File f) => f.path.endsWith('.xml'))
            .toList();
        expect(
          reports,
          isNotEmpty,
          reason:
              'the sweep argv must reach zuraffa_mutation_test, which writes a '
              'report: ${captured.buffer}',
        );
      },
      // The isolated checkout resolves the engine cold (JIT + pub resolution)
      // before sweeping, which exceeds the 30s default under load.
      timeout: const Timeout(Duration(minutes: 6)),
    );

    test(
      'MUTATION_COMMAND_TIMEOUT is the --command-timeout fallback',
      () async {
        final root = await packageRoot();
        final probe = File('${project.path}/probe.dart')
          ..writeAsStringSync(r'''
import 'dart:io';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';
Future<void> main() async {
  final code = await GateCommand(
    log: (_) {},
    sweepRunner: (String config, String out, String package) async {
      Directory(out).createSync(recursive: true);
      File('$out/mutation-test.xunit.xml').writeAsStringSync(
        '<testsuites><testsuite tests="1" failures="0" errors="0"/></testsuites>',
      );
      return 0;
    },
  ).run(<String>[
      '--no-require-cover','--run', 'mutation-scope.xml']);
  exit(code);
}
''');

        final result = await Process.run(
          Platform.resolvedExecutable,
          <String>[
            '--packages=$root/.dart_tool/package_config.json',
            probe.path,
          ],
          workingDirectory: project.path,
          environment: <String, String>{'MUTATION_COMMAND_TIMEOUT': '1800'},
        );

        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        expect(
          File('${project.path}/mutation-out/command-timeout-scope.xml')
              .existsSync(),
          isTrue,
          reason: 'the ambient timeout must bound the emitted copy',
        );
      },
    );
  });

  group('working-tree guard', () {
    void gitBase() {
      wsGit(<String>['init', '-q']);
      wsGit(<String>['add', '-A']);
      wsGit(<String>['commit', '-qm', 'base']);
    }

    test('refuses to sweep a tree that already carries changes', () async {
      gitBase();
      File('${project.path}/lib/a.dart').writeAsStringSync('// edited\n');
      var swept = false;

      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async {
            swept = true;
            return 0;
          },
        ),
        <String>['--run', 'mutation-config.xml'],
      );

      expect(code, 2);
      expect(err, contains('refusing to sweep a dirty working tree'));
      expect(err, contains('lib/a.dart'));
      expect(
        swept,
        isFalse,
        reason: 'a pre-existing change cannot be told apart from a mutant',
      );
    });

    test('the census refuses a dirty tree without --allow-dirty', () async {
      gitBase();
      File('${project.path}/lib/a.dart').writeAsStringSync('// edited\n');

      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          drySweepRunner: (String config, String out, String package) async =>
              0,
        ),
        <String>['--measure-weights', 'weights.txt', '--out', 'count-out'],
      );

      expect(code, 2);
      expect(err, contains('refusing to sweep a dirty working tree'));
    });

    test('--allow-dirty runs the census on a promoted tree', () async {
      gitBase();
      final promoted = File('${project.path}/mutation-scope.xml')
        ..writeAsStringSync(
          '<mutations version="1.2"><files>'
          '<file>lib/a.dart</file><file>lib/src/b.dart</file>'
          '</files></mutations>',
        );
      final edited = promoted.readAsStringSync();

      final code =
          await GateCommand(
            log: (_) {},
            drySweepRunner: (String config, String out, String package) async {
              Directory(out).createSync(recursive: true);
              File('$out/mutation-test.xunit.xml').writeAsStringSync(
                '<testsuites><testsuite tests="1" failures="1" errors="0">'
                '<testcase classname="lib/a.dart" name="m"><failure/></testcase>'
                '</testsuite></testsuites>',
              );
              return 0;
            },
          ).run(<String>[
            '--measure-weights',
            'weights.txt',
            '--out',
            'count-out',
            '--allow-dirty',
          ]);

      expect(code, 0);
      expect(
        File('${project.path}/mutation-scope.xml').readAsStringSync(),
        edited,
        reason: 'the promotion is the caller\'s work, not a mutant',
      );
      expect(File('${project.path}/weights.txt').existsSync(), isTrue);
    });

    test('--allow-dirty without --measure-weights is a usage error', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--allow-dirty'],
      );

      expect(code, 2);
      expect(err, contains('--allow-dirty applies to --measure-weights only'));
    });

    test('restores a source the sweep mutated', () async {
      gitBase();
      final before = File('${project.path}/lib/a.dart').readAsStringSync();

      final code = await GateCommand(
        log: (_) {},
        sweepRunner: (String config, String out, String package) async {
          File('lib/a.dart').writeAsStringSync('int f() => 1; // mutant\n');
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite tests="1" failures="0" errors="0"/></testsuites>',
          );
          return 0;
        },
      ).run(<String>['--no-require-cover', '--run', 'mutation-config.xml']);

      expect(code, 0);
      expect(File('${project.path}/lib/a.dart').readAsStringSync(), before);
    });

    test('restores after a sweep throws', () async {
      gitBase();
      final before = File('${project.path}/lib/a.dart').readAsStringSync();

      await expectLater(
        GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async {
            File('lib/a.dart').writeAsStringSync('// mutant\n');
            throw StateError('sweep exploded');
          },
        ).run(<String>['--run', 'mutation-config.xml']),
        throwsA(isA<StateError>()),
      );
      expect(
        File('${project.path}/lib/a.dart').readAsStringSync(),
        before,
        reason: 'the restore is a finally, not a success path',
      );
    });

    test('refuses to sweep when git cannot read the tree', () async {
      gitBase();
      // A corrupt index is the real "cannot tell" shape: `rev-parse
      // --show-toplevel` still resolves the root, but the porcelain listing
      // exits non-zero, so the guard knows nothing about the tree.
      File('${project.path}/.git/index').writeAsStringSync('not an index');
      var swept = false;

      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async {
            swept = true;
            Directory(out).createSync(recursive: true);
            File('$out/mutation-test.xunit.xml').writeAsStringSync(
              '<testsuites><testsuite tests="1" failures="0" errors="0"/></testsuites>',
            );
            return 0;
          },
        ),
        <String>['--run', 'mutation-config.xml'],
      );

      expect(code, 2);
      expect(err, contains('cannot be read as clean'));
      expect(err, contains(project.path));
      expect(
        swept,
        isFalse,
        reason: 'an unreadable tree must never be read as clean',
      );
    });

    test('a restore that cannot complete is not a green exit', () async {
      gitBase();
      Directory('${project.path}/sub').createSync();
      File('${project.path}/sub/swept.dart').writeAsStringSync('// swept\n');
      wsCommit('sub');
      const mutant = '// leftover mutant\n';
      final captured = _CapturedStdout();
      late int code;

      try {
        code = await IOOverrides.runZoned(
          () => GateCommand(
            log: (_) {},
            sweepRunner: (String config, String out, String package) async {
              File('${project.path}/sub/swept.dart').writeAsStringSync(mutant);
              // A read-only parent is what makes `git checkout` fail in the
              // real world (a locked file, a permissions surprise on a share).
              Process.runSync('chmod', <String>['a-w', '${project.path}/sub']);
              Directory(out).createSync(recursive: true);
              File('$out/mutation-test.xunit.xml').writeAsStringSync(
                '<testsuites><testsuite tests="1" failures="0" errors="0"/></testsuites>',
              );
              return 0;
            },
          ).run(<String>['--run', 'mutation-config.xml']),
          stderr: () => captured,
        );
      } finally {
        Process.runSync('chmod', <String>['-R', 'u+w', project.path]);
      }
      final err = captured.buffer.toString();
      await captured.close();

      // The sweep's verdict is worthless if the tree it left behind cannot be
      // put back: a 0 here is the gate reporting on a tree it knows is wrong.
      expect(code, 2);
      expect(err, contains('could not be restored'));
      expect(
        File('${project.path}/sub/swept.dart').readAsStringSync(),
        mutant,
        reason: 'the sweep really did leave a mutant behind',
      );
    });

    test('--root is restored after the run', () async {
      final other = Directory.systemTemp.createTempSync('zmg_other_');
      addTearDown(() => other.deleteSync(recursive: true));
      File('${other.path}/mutation-scope.xml').writeAsStringSync(
        '<mutations version="1.2"><files><file>lib/a.dart</file></files></mutations>',
      );
      Directory('${other.path}/lib').createSync(recursive: true);
      File('${other.path}/lib/a.dart').writeAsStringSync('// scoped\n');
      final started = Directory.current.path;

      final code = await GateCommand(log: (_) {})
          .run(<String>['--root', other.path, '--list-scope']);

      expect(code, 0);
      expect(
        Directory.current.path,
        started,
        reason: 'the process-wide cwd must not leak out of one gate run',
      );
    });
  });

  group('child process', () {
    test('streams a child\'s output instead of buffering it', () async {
      final script = File('${project.path}/say.dart')
        ..writeAsStringSync("void main() { print('one'); print('two'); }");
      final captured = _CapturedStdout();

      final code = await IOOverrides.runZoned(
        () => GateCommand.runChildProcess(Platform.resolvedExecutable, <String>[
          script.path,
        ]),
        stdout: () => captured,
      );

      expect(code, 0);
      expect(
        captured.buffer.toString(),
        allOf(contains('one'), contains('two')),
      );
      await captured.close();
    });

    test('binary output does not mask the exit code', () async {
      final captured = _CapturedStdout();

      final code = await IOOverrides.runZoned(
        () => GateCommand.runChildProcess('/bin/sh', <String>[
          '-c',
          "printf '\\377\\376'; exit 3",
        ]),
        stdout: () => captured,
        stderr: () => captured,
      );

      expect(code, 3, reason: 'the child\'s exit code is the verdict');
      await captured.close();
    });

    test('a descendant holding the pipe does not hang the drain', () async {
      final pidFile = File('${project.path}/drain-child.pid');
      final watch = Stopwatch()..start();

      final code = await GateCommand.runChildProcess('/bin/sh', <String>[
        '-c',
        "sleep 60 & echo \$! > '${pidFile.path}'; exit 0",
      ]);
      watch.stop();
      final pid = int.parse(pidFile.readAsStringSync().trim());
      Process.killPid(pid, ProcessSignal.sigkill);

      expect(code, 0);
      expect(
        watch.elapsed,
        lessThan(const Duration(seconds: 30)),
        reason: 'the drain is bounded, not the lifetime of the pipe',
      );
    });

    test('kills a child that outlives its timeout', () async {
      final script = File('${project.path}/hang.dart')
        ..writeAsStringSync(
          "import 'dart:io';\n"
          'void main() { sleep(const Duration(seconds: 60)); }',
        );
      final watch = Stopwatch()..start();

      final code = await GateCommand.runChildProcess(
        Platform.resolvedExecutable,
        <String>[script.path],
        timeout: const Duration(milliseconds: 1500),
      );
      watch.stop();

      expect(code, 2, reason: 'a killed sweep produced no verdict');
      expect(
        watch.elapsed,
        lessThan(const Duration(seconds: 30)),
        reason: 'the bound must end the wait, not only start a kill',
      );
    });

    test('kills the descendants too, not only the direct child', () async {
      final pidFile = File('${project.path}/grandchild.pid');

      final code = await GateCommand.runChildProcess('/bin/sh', <String>[
        '-c',
        "sleep 60 & echo \$! > '${pidFile.path}'; wait",
      ], timeout: const Duration(milliseconds: 1000));

      expect(code, 2);
      final pid = int.parse(pidFile.readAsStringSync().trim());
      Future<bool> alive() async =>
          (await Process.run('ps', <String>['-p', '$pid'])).exitCode == 0;
      var still = true;
      for (var i = 0; i < 60 && still; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        still = await alive();
      }
      if (still) {
        Process.killPid(pid, ProcessSignal.sigkill);
      }
      expect(still, isFalse, reason: 'the grandchild outlived a killed sweep');
    });

    Future<(int, String)> runCapturingStderr(
      String executable,
      List<String> arguments, {
      Duration? timeout,
    }) async {
      final captured = _CapturedStdout();
      final code = await IOOverrides.runZoned(
        () => GateCommand.runChildProcess(
          executable,
          arguments,
          timeout: timeout,
        ),
        stderr: () => captured,
      );
      final err = captured.buffer.toString();
      await captured.close();
      return (code, err);
    }

    /// Whether [pid] is gone within [bound]: process exit is asynchronous, so
    /// a single sample right after a kill can still see it running (or as a
    /// zombie awaiting its reaper).
    Future<bool> goneWithin(
      int pid, {
      Duration bound = const Duration(seconds: 3),
    }) async {
      final deadline = DateTime.now().add(bound);
      Future<bool> alive() async =>
          (await Process.run('ps', <String>['-p', '$pid'])).exitCode == 0;
      while (DateTime.now().isBefore(deadline)) {
        if (!await alive()) return true;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      return !await alive();
    }

    test('a child that cannot start names it and exits 2', () async {
      final (code, err) = await runCapturingStderr(
        '/no/such/executable-xyz',
        <String>[],
      );

      expect(code, 2);
      expect(
        err,
        contains('mutation_gate: cannot start /no/such/executable-xyz:'),
      );
    });

    test('a timeout says how long the bound was and that it killed', () async {
      final (code, err) = await runCapturingStderr('/bin/sh', <String>[
        '-c',
        'sleep 60',
      ], timeout: const Duration(milliseconds: 300));

      expect(code, 2);
      expect(
        err,
        contains('mutation_gate: the sweep timed out after 0s and was killed'),
      );
    });

    test('a timeout asks the child to stop before force-killing', () async {
      final marker = File('${project.path}/term-marker');

      final code = await GateCommand.runChildProcess('/bin/sh', <String>[
        '-c',
        "trap 'echo handled > ${marker.path}; exit 7' TERM; sleep 60",
      ], timeout: const Duration(milliseconds: 500));

      expect(code, 2);
      expect(
        marker.existsSync(),
        isTrue,
        reason: 'the child gets SIGTERM, so its trap runs before any SIGKILL',
      );
    });

    test(
      'a child that ignores SIGTERM is force-killed after the grace',
      () async {
        final pidFile = File('${project.path}/stubborn.pid');
        final future = GateCommand.runChildProcess('/bin/sh', <String>[
          '-c',
          "trap '' TERM; echo \$\$ > '${pidFile.path}'; exec sleep 60",
        ], timeout: const Duration(milliseconds: 300));
        while (!pidFile.existsSync()) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        final pid = int.parse(pidFile.readAsStringSync().trim());

        // Await the verdict first: the future completes only after the child
        // is gone and reaped, so this is a condition, not a fixed wait that
        // races the five-second SIGKILL grace on a loaded runner.
        expect(await future.timeout(const Duration(seconds: 20)), 2);
        final alive =
            (await Process.run('ps', <String>['-p', '$pid'])).exitCode == 0;
        if (alive) Process.killPid(pid, ProcessSignal.sigkill);
        expect(
          alive,
          isFalse,
          reason: 'the five-second grace ends in SIGKILL, not an endless wait',
        );
      },
    );

    test('output written after the child exits is still drained', () async {
      final captured = _CapturedStdout();

      final code = await IOOverrides.runZoned(
        () => GateCommand.runChildProcess('/bin/sh', <String>[
          '-c',
          '(sleep 0.5; echo late-output) & exit 4',
        ]),
        stdout: () => captured,
        stderr: () => captured,
      );

      expect(code, 4);
      expect(
        captured.buffer.toString(),
        contains('late-output'),
        reason: 'the pipes are awaited, not abandoned when the child exits',
      );
      await captured.close();
    });

    test(
      'a reparented descendant is reached through the process group',
      () async {
        final pidFile = File('${project.path}/orphan.pid');

        final code = await GateCommand.runChildProcess('setsid', <String>[
          'sh',
          '-c',
          "(sleep 60 & echo \$! > '${pidFile.path}'); sleep 60",
        ], timeout: const Duration(milliseconds: 1000));

        expect(code, 2);
        final pid = int.parse(pidFile.readAsStringSync().trim());
        final gone = await goneWithin(pid);
        if (!gone) Process.killPid(pid, ProcessSignal.sigkill);
        expect(
          gone,
          isTrue,
          reason: 'the orphan left the pgrep tree but not the process group',
        );
      },
      // setsid is util-linux-only; nothing else in this suite is Linux-only.
      skip: Platform.isLinux
          ? false
          : 'setsid is util-linux-only; macOS has no such command',
    );

    test('a grandchild is reached by the recursive walk', () async {
      final pidFile = File('${project.path}/grand.pid');

      final code = await GateCommand.runChildProcess('/bin/sh', <String>[
        '-c',
        "sh -c 'sleep 60 & echo \$! > ${pidFile.path}; wait' & wait",
      ], timeout: const Duration(milliseconds: 1000));

      expect(code, 2);
      final pid = int.parse(pidFile.readAsStringSync().trim());
      final gone = await goneWithin(pid);
      if (!gone) Process.killPid(pid, ProcessSignal.sigkill);
      expect(gone, isTrue, reason: 'the walk recurses into the whole tree');
    });

    test('a grandchild that ignores SIGTERM is still reaped on timeout', () async {
      final pidFile = File('${project.path}/stubborn-grand.pid');

      final code = await GateCommand.runChildProcess('/bin/sh', <String>[
        '-c',
        // The middle shell dies on SIGTERM; the grandchild inherited the
        // ignored disposition, so only a SIGKILL can end it -- by then it
        // has been re-parented and no pgrep walk can find it.
        "sh -c 'trap \"\" TERM; sleep 60' & echo \$! > '${pidFile.path}'; wait",
      ], timeout: const Duration(milliseconds: 1000));

      expect(code, 2);
      final pid = int.parse(pidFile.readAsStringSync().trim());
      final gone = await goneWithin(pid);
      if (!gone) Process.killPid(pid, ProcessSignal.sigkill);
      expect(
        gone,
        isTrue,
        reason: 'a descendant that ignored SIGTERM outlived its parent',
      );
    }, timeout: const Timeout(Duration(seconds: 30)));

    Future<ProcessResult> runSignalProbe(String signal, File marker) async {
      final packages = (await Isolate.packageConfig)!.toFilePath();
      final root = File(packages).parent.parent.path;
      return Process.run(Platform.resolvedExecutable, <String>[
        '--packages=$packages',
        '$root/test/support/signal_probe.dart',
        signal,
        marker.path,
      ]);
    }

    test('a delivered SIGTERM is forwarded and answered as 143', () async {
      final marker = File('${project.path}/term-handled');

      final result = await runSignalProbe('term', marker);

      expect(result.stdout, contains('CODE=143'), reason: '${result.stderr}');
      expect(
        marker.existsSync(),
        isTrue,
        reason: 'the child received the signal the gate received',
      );
    });

    test('a delivered SIGINT is forwarded and answered as 130', () async {
      final marker = File('${project.path}/int-handled');

      final result = await runSignalProbe('int', marker);

      expect(result.stdout, contains('CODE=130'), reason: '${result.stderr}');
      expect(
        marker.existsSync(),
        isTrue,
        reason: 'the child received the signal the gate received',
      );
    });
  });

  group('malformed inputs are configuration errors', () {
    test('a malformed weights table exits 2, not 255', () async {
      File('${project.path}/bad-weights.txt').writeAsStringSync('not-a-row\n');

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--weights', 'bad-weights.txt', '--emit-shard-plan', '0/1'],
      );

      expect(code, 2);
      expect(err, contains('is not "<path> <count>"'));
      expect(err, isNot(contains('Unhandled exception')));
    });

    test('an invalid exclusion regex exits 2, not 255', () async {
      File('${project.path}/bad-regex.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
  <exclude><regex pattern="("/></exclude>
</mutations>
''');

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--config', 'bad-regex.xml', '--list-scope'],
      );

      expect(code, 2);
      expect(err, contains('mutation_gate:'));
      expect(err, isNot(contains('Unhandled exception')));
    });

    test('an unwritable output path exits 2, not 255', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>[
          '--emit-shard-config',
          '0/1',
          '--emit-out',
          '${project.path}/missing-dir/shard.xml',
        ],
      );

      expect(code, 2);
      expect(err, contains('mutation_gate:'));
      expect(err, isNot(contains('Unhandled exception')));
    });

    test('a filesystem error names the path it failed on', () async {
      final target = '${project.path}/lib/a.dart/shard.xml';

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--emit-shard-config', '0/1', '--emit-out', target],
      );

      expect(code, 2);
      expect(
        err,
        contains('($target)'),
        reason: 'a path-less message hides which file the run died on',
      );
    });
  });

  group('--auto-scope', () {
    List<String> scopeRows(List<String> lines) => <String>[
      for (final line in lines)
        if (line.startsWith('lib/') || line.startsWith('packages/')) line,
    ];

    test('a report-only run materializes no auto-scope manifest', () async {
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite tests="1" failures="0">'
          '<testcase classname="lib/a.dart:1" name="m"/>'
          '</testsuite></testsuites>',
        );

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--no-require-cover',
        '--auto-scope',
        '--report',
        report.path,
        '--out',
        'auto-report-out',
      ]);

      expect(code, 0);
      expect(
        File('${project.path}/auto-report-out/auto-scope.xml').existsSync(),
        isFalse,
        reason: 'a report-only run reads no manifest, so it writes none',
      );
    });

    test('the materialized auto-scope manifest survives the census cleanup', () async {
      // The census clears stale reports out of the sweep dir, but the auto
      // scope IS a manifest written into that same dir: deleting it hands
      // mutation_test a path that no longer exists (#50).
      Directory('count-out').createSync(recursive: true);
      File('count-out/mutation-test.xunit.xml').writeAsStringSync(
        '<testsuites><testsuite tests="1" failures="1" errors="0">'
        '<testcase classname="lib/a.dart" name="stale"><failure/></testcase>'
        '</testsuite></testsuites>',
      );
      String? sweptConfig;
      var staleSurvived = true;
      final code =
          await GateCommand(
            log: (_) {},
            drySweepRunner: (String config, String out, String package) async {
              expect(
                File(config).existsSync(),
                isTrue,
                reason: 'the pre-sweep cleanup deleted $config',
              );
              sweptConfig = File(config).readAsStringSync();
              staleSurvived = File('$out/mutation-test.xunit.xml').existsSync();
              Directory(out).createSync(recursive: true);
              File('$out/mutation-test.xunit.xml').writeAsStringSync(
                '<testsuites><testsuite tests="1" failures="1" errors="0">'
                '<testcase classname="lib/a.dart" name="builtin.op.eq">'
                '<failure/></testcase>'
                '</testsuite></testsuites>',
              );
              return 0;
            },
          ).run(<String>[
            '--auto-scope',
            '--measure-weights',
            'weights.txt',
            '--out',
            'count-out',
          ]);

      expect(code, 0);
      expect(sweptConfig, contains('<file>lib/a.dart</file>'));
      expect(
        staleSurvived,
        isFalse,
        reason: 'the cleanup still clears a stale report',
      );
      expect(
        File('${project.path}/weights.txt').readAsStringSync(),
        contains('lib/a.dart 1'),
      );
    });

    test(
      'discovers hand-written sources and excludes generated ones',
      () async {
        wsWrite('lib/src/model.g.dart', '// generated\n');
        wsWrite('lib/src/model.zorphy.dart', '// generated\n');
        wsWrite('lib/src/model.freezed.dart', '// generated\n');
        wsWrite('lib/src/model.zfa.dart', '// generated\n');
        wsWrite(
          'lib/src/codegen.dart',
          '// GENERATED BY zuraffa_codegen\nclass A {}\n',
        );
        final lines = <String>[];

        final code = await GateCommand(log: lines.add)
            .run(<String>['--auto-scope', '--list-scope']);

        expect(code, 0);
        expect(scopeRows(lines), <String>['lib/a.dart', 'lib/src/b.dart']);
      },
    );

    test('drops export-only barrels but keeps a mixed file', () async {
      wsWrite('lib/src/barrel.dart', "export 'b.dart';\n");
      wsWrite(
        'lib/src/commented.dart',
        '// a barrel\n\nlibrary;\n\n/* exports */\nexport "b.dart";\n',
      );
      wsWrite('lib/src/mixed.dart', "export 'b.dart';\nint mixed() => 1;\n");
      wsWrite('lib/src/imported.dart', "import 'b.dart';\n");
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--auto-scope', '--list-scope']);

      expect(code, 0);
      expect(scopeRows(lines), <String>[
        'lib/a.dart',
        'lib/src/b.dart',
        'lib/src/imported.dart',
        'lib/src/mixed.dart',
      ]);
    });

    test('a block comment becomes one space, never nothing', () async {
      // `ex/* c */port` must read as `ex port`: the space is what keeps a
      // comment from welding two identifiers into a keyword, and the barrel
      // decision is a text decision.
      wsWrite('lib/src/welded.dart', "ex/* c */port 'b.dart';\n");
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--auto-scope', '--list-scope']);

      expect(code, 0);
      expect(scopeRows(lines), contains('lib/src/welded.dart'));
    });

    test('a backslash in a file name is normalized to a separator', () async {
      // Windows hands back `lib\\src\\a.dart`; the manifest this writes must
      // spell forward slashes on every host, or the sweep cannot read it back.
      wsWrite('lib/src/back\\slash.dart', 'int backslash() => 1;\n');
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--auto-scope', '--list-scope']);

      expect(code, 0);
      expect(scopeRows(lines), contains('lib/src/back/slash.dart'));
    }, skip: Platform.isWindows);

    test('XML metacharacters in a package root are escaped', () async {
      // The emitted shard config is XML: a workspace path carrying `&` must
      // be an entity, or the document the sweep reads back is not a document.
      wsWrite('pubspec.yaml', 'name: root\nworkspace:\n  - packages/a&b\n');
      wsWrite('packages/a&b/pubspec.yaml', 'name: ab\n');
      wsWrite('packages/a&b/lib/src/foo.dart', 'int foo() => 1;\n');

      final code = await GateCommand(log: (_) {}).run(<String>[
        '--auto-scope',
        '--auto-workspace',
        '--emit-shard-config',
        '0/1',
        '--emit-out',
        '${project.path}/shard.xml',
      ]);

      expect(code, 0);
      final shard = File('${project.path}/shard.xml').readAsStringSync();
      // package:xml tolerates a bare `&` and hands back the same attribute
      // value, so the escaping has to be read off the raw document.
      expect(shard, contains('root="packages/a&amp;b"'));
      final emitted = XmlDocument.parse(shard);
      expect(
        emitted.findAllElements('package').single.getAttribute('root'),
        'packages/a&b',
      );
    });

    test('a leading block comment is searched after its opener', () async {
      // `indexOf('*/', index + 2)` starts after `/*`: starting two characters
      // earlier would read a `*/` overlapping the opener, and at index 0 it
      // would call indexOf with a negative start.
      wsWrite('lib/src/leading.dart', "/* header */\nexport 'b.dart';\n");
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--auto-scope', '--list-scope']);

      expect(code, 0);
      expect(scopeRows(lines), isNot(contains('lib/src/leading.dart')));
    });

    test(
      '--include-generated keeps generated files, barrels stay out',
      () async {
        wsWrite('lib/src/model.g.dart', '// generated\n');
        wsWrite(
          'lib/src/codegen.dart',
          '// GENERATED BY zuraffa_codegen\nclass A {}\n',
        );
        wsWrite('lib/src/barrel.dart', "export 'b.dart';\n");
        final lines = <String>[];

        final code = await GateCommand(
          log: lines.add,
        ).run(<String>['--auto-scope', '--include-generated', '--list-scope']);

        expect(code, 0);
        expect(scopeRows(lines), <String>[
          'lib/a.dart',
          'lib/src/b.dart',
          'lib/src/codegen.dart',
          'lib/src/model.g.dart',
        ]);
      },
    );

    test('--auto-workspace walks every federated package', () async {
      wsWrite('pubspec.yaml', 'name: root\nworkspace:\n  - packages/foo\n');
      wsWrite('packages/foo/pubspec.yaml', 'name: foo\n');
      wsWrite('packages/foo/lib/src/foo.dart', 'int foo() => 1;\n');
      wsWrite('packages/foo/lib/src/foo.g.dart', '// generated\n');
      final lines = <String>[];
      final plain = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--auto-scope', '--auto-workspace', '--list-scope']);
      await GateCommand(log: plain.add)
          .run(<String>['--auto-scope', '--list-scope']);

      expect(code, 0);
      expect(scopeRows(lines), <String>[
        'lib/a.dart',
        'lib/src/b.dart',
        'packages/foo/lib/src/foo.dart',
      ]);
      expect(scopeRows(plain), <String>[
        'lib/a.dart',
        'lib/src/b.dart',
      ], reason: 'without --auto-workspace only the root tree is discovered');
    });

    test('an empty tree fails closed', () async {
      Directory('${project.path}/lib').deleteSync(recursive: true);

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--auto-scope', '--list-scope'],
      );

      expect(code, 2);
      expect(err, contains('discovered no hand-written Dart sources'));
    });

    test('an emitted shard carries the sweep command', () async {
      final code = await GateCommand(log: (_) {}).run(<String>[
        '--auto-scope',
        '--emit-shard-config',
        '0/1',
        '--emit-out',
        '${project.path}/shard.xml',
      ]);

      expect(code, 0);
      final emitted = XmlDocument.parse(
        File('${project.path}/shard.xml').readAsStringSync(),
      );
      expect(
        emitted.findAllElements('file').map((XmlElement e) => e.innerText),
        <String>['lib/a.dart', 'lib/src/b.dart'],
      );
      expect(
        emitted.findAllElements('command').single.innerText,
        'dart test -j 2',
        reason: 'a synthesized scope must still tell mutation_test what to run',
      );
    });

    group('--changed-only', () {
      setUp(() {
        wsGit(<String>['init', '-q']);
        wsCommit('base');
      });

      test('narrows the scope to the files the diff touches', () async {
        wsWrite('lib/src/b.dart', '// changed\n');
        wsCommit('change b');
        final lines = <String>[];

        final code = await GateCommand(log: lines.add).run(<String>[
          '--auto-scope',
          '--changed-only',
          '--base',
          'HEAD~1',
          '--list-scope',
        ]);

        expect(code, 0);
        expect(scopeRows(lines), <String>['lib/src/b.dart']);
      });

      test('a diff that touches no scoped file skips the gate', () async {
        wsWrite('README.md', '# docs only\n');
        wsCommit('docs');
        final lines = <String>[];

        final code = await GateCommand(log: lines.add).run(<String>[
          '--auto-scope',
          '--changed-only',
          '--base',
          'HEAD~1',
          '--list-scope',
        ]);

        expect(code, 0);
        expect(lines.join('\n'), contains('SKIPPED'));
      });

      test('needs --base', () async {
        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>['--auto-scope', '--changed-only', '--list-scope'],
        );

        expect(code, 2);
        expect(err, contains('--changed-only needs --base'));
      });

      test('an unresolvable base fails closed', () async {
        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>[
            '--auto-scope',
            '--changed-only',
            '--base',
            'no-such-ref',
            '--list-scope',
          ],
        );

        expect(code, 2);
        expect(err, contains('git diff'));
      });
    });
  });
  group('--changed-only', () {
    void initGit() {
      wsGit(<String>['init', '-q']);
      wsCommit('one');
    }

    test('needs --base', () async {
      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--changed-only'],
      );

      expect(code, 2);
      expect(err, contains('--changed-only needs --base'));
    });

    test('sweeps only the scoped files the diff touches', () async {
      initGit();
      wsWrite('lib/a.dart', '// changed\n');
      wsCommit('two');
      final written = <String>[];
      final lines = <String>[];
      Future<int> runner(String config, String out, String package) async {
        written.add(File(config).readAsStringSync());
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="m"/>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final code = await GateCommand(sweepRunner: runner, log: lines.add).run(
        <String>[
          '--changed-only',
          '--base',
          'HEAD~1',
          '--run',
          'mutation-scope.xml',
          '--out',
          'changed-out',
        ],
      );

      expect(code, 0);
      expect(written, hasLength(1));
      expect(written.single, contains('<file>lib/a.dart</file>'));
      expect(
        written.single,
        isNot(contains('lib/src/b.dart')),
        reason: 'an untouched scoped file must not be swept',
      );
      expect(
        File('${project.path}/changed-out/changed-scope.xml').existsSync(),
        isTrue,
        reason: 'the slice manifest is written under --out',
      );
      expect(
        lines.join('\n'),
        contains(
          'mutation_gate: changed-only slice: 1 file(s) -> '
          'changed-out/changed-scope.xml',
        ),
      );
    });

    test(
      'a promotion is part of the slice even when no source changed',
      () async {
        File('${project.path}/mutation-scope.xml').writeAsStringSync(
          '<mutations version="1.2"><files><file>lib/a.dart</file></files>'
          '</mutations>',
        );
        initGit();
        File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>
</mutations>
''');
        wsCommit('promote b');
        var swept = false;
        Future<int> runner(String config, String out, String package) async {
          swept = true;
          expect(File(config).readAsStringSync(), contains('lib/src/b.dart'));
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite>'
            '<testcase classname="lib/src/b.dart:1" name="m"/>'
            '</testsuite></testsuites>',
          );
          return 0;
        }

        final code = await GateCommand(sweepRunner: runner, log: (_) {}).run(
          <String>[
            '--changed-only',
            '--base',
            'HEAD~1',
            '--run',
            'mutation-scope.xml',
            '--out',
            'promote-out',
          ],
        );

        expect(code, 0);
        expect(
          swept,
          isTrue,
          reason:
              'the plain diff gate would answer "nothing changed" for a '
              'manifest-only promotion',
        );
      },
    );

    test('skips when the diff touches nothing scoped', () async {
      initGit();
      wsWrite('README.md', 'docs\n');
      wsCommit('docs');
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--changed-only', '--base', 'HEAD~1']);

      expect(code, 0);
      expect(lines.join('\n'), contains('SKIPPED: diff touches no scoped'));
      expect(
        lines.join('\n'),
        contains('mutants: 0 (0 killed, 0 excluded by proof, 0 survived)'),
        reason: 'a skipped sweep is a measured zero-mutant run, not unmeasured',
      );
    });

    test('--changed-since prints the zero-mutant tally on the skip', () async {
      initGit();
      wsWrite('README.md', 'docs\n');
      wsCommit('docs');
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--changed-since', 'HEAD~1']);

      expect(code, 0);
      expect(
        lines.join('\n'),
        contains('SKIPPED: diff touches no scoped files'),
      );
      expect(
        lines.join('\n'),
        contains('mutants: 0 (0 killed, 0 excluded by proof, 0 survived)'),
      );
    });

    test('--json prints one skip document', () async {
      initGit();
      wsWrite('README.md', 'docs\n');
      wsCommit('docs');
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--changed-only', '--base', 'HEAD~1', '--json']);

      expect(code, 0);
      final document = jsonDecode(lines.join('\n')) as Map<String, Object?>;
      expect(document['skipped'], isTrue);
      expect(document['reason'], contains('diff touches no scoped files'));
      expect(document['mutants'], isEmpty);
      expect(document['zeroMutantFiles'], isEmpty);
    });

    test('an unresolvable base is a configuration error', () async {
      initGit();

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--changed-only', '--base', 'no-such-ref'],
      );

      expect(code, 2);
      expect(err, contains('so the slice is unknown'));
    });

    test('the slice manifest is never graded as the report', () async {
      initGit();
      wsWrite('lib/a.dart', '// changed\n');
      wsCommit('two');

      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          // The gate itself writes changed-scope.xml into the out dir; the
          // sweep writes nothing, so the manifest is the only XML there.
          sweepRunner: (String config, String out, String package) async => 7,
        ),
        <String>[
          '--changed-only',
          '--base',
          'HEAD~1',
          '--run',
          'mutation-scope.xml',
          '--out',
          'no-report-out',
        ],
      );

      expect(code, 2);
      expect(err, contains('wrote no xunit report'));
    });

    test('--json keeps one document on a non-empty slice', () async {
      initGit();
      wsWrite('lib/a.dart', '// changed\n');
      wsCommit('two');
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="m"/>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final lines = <String>[];
      final code = await GateCommand(sweepRunner: runner, log: lines.add).run(
        <String>[
          '--changed-only',
          '--base',
          'HEAD~1',
          '--run',
          'mutation-scope.xml',
          '--out',
          'json-slice-out',
          '--json',
        ],
      );

      expect(code, 0);
      expect(jsonDecode(lines.join('\n')), isA<Map<String, Object?>>());
    });

    test('--require-report is not bypassed by an empty slice', () async {
      initGit();
      wsWrite('README.md', 'docs\n');
      wsCommit('docs');

      final (code, err) = await _runCapturingStderr(
        GateCommand(log: (_) {}),
        <String>['--changed-only', '--base', 'HEAD~1', '--require-report'],
      );

      expect(code, 1);
      expect(
        err,
        contains('no mutation report was supplied (--require-report)'),
      );
    });
  });

  group('--fail-fast', () {
    setUp(() {
      File('${project.path}/packages/foo/lib/a.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('// foo\n');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>packages/foo/lib/a.dart</file></files>
  <commands><command group="test">dart test</command></commands>
  <package root="." test-command="dart test"/>
  <package root="packages/foo" test-command="dart test"/>
</mutations>
''');
    });

    test('the default runs every package and reports all failures', () async {
      final ran = <String>[];
      Future<int> runner(String config, String out, String package) async {
        ran.add(package);
        Directory(out).createSync(recursive: true);
        if (package == '.') return 1;
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="m"/>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final (code, err) = await _runCapturingStderr(
        GateCommand(sweepRunner: runner, log: (_) {}),
        <String>['--run', 'mutation-scope.xml', '--out', 'full-out'],
      );

      expect(code, 2);
      expect(ran, <String>['.', 'packages/foo']);
      expect(err, contains('sweep exited 1 and wrote no xunit or JSON report'));
    });

    test('--fail-fast stops at the first failed package', () async {
      final ran = <String>[];
      Future<int> runner(String config, String out, String package) async {
        ran.add(package);
        Directory(out).createSync(recursive: true);
        if (package == '.') return 1;
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="m"/>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final (code, _) = await _runCapturingStderr(
        GateCommand(sweepRunner: runner, log: (_) {}),
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'fast-out',
          '--fail-fast',
        ],
      );

      expect(code, 2);
      expect(ran, <String>['.']);
    });

    test('--fail-fast stops on a malformed report too', () async {
      final ran = <String>[];
      Future<int> runner(String config, String out, String package) async {
        ran.add(package);
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          package == '.' ? '<x>' : '<testsuites><testsuite/></testsuites>',
        );
        return 0;
      }

      final (code, err) = await _runCapturingStderr(
        GateCommand(sweepRunner: runner, log: (_) {}),
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'malformed-out',
          '--fail-fast',
        ],
      );

      expect(code, 2);
      expect(ran, <String>['.']);
      expect(err, contains('is not a mutation_test report'));
    });

    test('an empty report fails the run but not the next package', () async {
      final ran = <String>[];
      Future<int> runner(String config, String out, String package) async {
        ran.add(package);
        Directory(out).createSync(recursive: true);
        final rows = package == '.'
            ? ''
            : '<testcase classname="lib/a.dart:1" name="m"/>';
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>$rows</testsuite></testsuites>',
        );
        return 0;
      }

      final (code, err) = await _runCapturingStderr(
        GateCommand(sweepRunner: runner, log: (_) {}),
        <String>['--run', 'mutation-scope.xml', '--out', 'empty-out'],
      );

      expect(code, 1);
      expect(ran, <String>['.', 'packages/foo']);
      expect(err, contains('recorded 0 mutants'));
    });

    test('a configuration failure outranks a package failure', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        if (package == '.') return 1;
        File('$out/mutation-test.xunit.xml')
            .writeAsStringSync('<testsuites><testsuite/></testsuites>');
        return 0;
      }

      final (code, _) = await _runCapturingStderr(
        GateCommand(sweepRunner: runner, log: (_) {}),
        <String>['--run', 'mutation-scope.xml', '--out', 'worst-out'],
      );

      expect(code, 2);
    });

    test('--json --fail-fast emits the document it stops on', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        if (package == '.') return 1;
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="m"/>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final lines = <String>[];
      final code = await GateCommand(sweepRunner: runner, log: lines.add).run(
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'fast-json-out',
          '--fail-fast',
          '--json',
        ],
      );

      expect(code, 2);
      final document = jsonDecode(lines.join('\n')) as Map<String, Object?>;
      expect(document['passed'], isFalse);
      final failures = (document['failures'] as List)
          .cast<Map<String, Object?>>();
      expect(failures.single['package'], '.');
      expect(failures.single['reason'], contains('no xunit or JSON report'));
    });

    test('a failed package is named in the federated document', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        if (package == '.') return 1;
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="m"/>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final lines = <String>[];
      final code = await GateCommand(sweepRunner: runner, log: lines.add).run(
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'full-json-out',
          '--json',
        ],
      );

      expect(code, 2);
      final document = jsonDecode(lines.join('\n')) as Map<String, Object?>;
      expect(document['passed'], isFalse);
      final failures = (document['failures'] as List)
          .cast<Map<String, Object?>>();
      expect(failures.single['package'], '.');
      final packages = (document['packages'] as List)
          .cast<Map<String, Object?>>();
      expect(packages.single['package'], 'packages/foo');
    });
  });

  group('--json is one document everywhere', () {
    Map<String, Object?> onlyDocument(List<String> lines) =>
        jsonDecode(lines.join('\n')) as Map<String, Object?>;

    test('--list-scope prints one document', () async {
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--list-scope', '--json']);

      expect(code, 0);
      expect(onlyDocument(lines)['files'], <String>[
        'lib/a.dart',
        'lib/src/b.dart',
      ]);
    });

    test('--emit-shard-plan prints one document', () async {
      File('${project.path}/weights.txt')
          .writeAsStringSync('lib/a.dart 3\nlib/src/b.dart 1\n');
      final lines = <String>[];

      final code = await GateCommand(log: lines.add).run(<String>[
        '--weights',
        'weights.txt',
        '--emit-shard-plan',
        '0/1',
        '--json',
      ]);

      expect(code, 0);
      expect(onlyDocument(lines), <String, Object?>{
        'shard': '0/1',
        'mass': 4,
        'files': <Map<String, Object?>>[
          <String, Object?>{'file': 'lib/a.dart', 'weight': 3},
          <String, Object?>{'file': 'lib/src/b.dart', 'weight': 1},
        ],
      });
    });

    test('--survey prints one document', () async {
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="m1"><failure/></testcase>'
          '<testcase classname="lib/a.dart:2" name="m2"/>'
          '</testsuite></testsuites>',
        );
        return 1;
      }

      final lines = <String>[];
      final code = await GateCommand(
        sweepRunner: runner,
        log: lines.add,
      ).run(<String>['--survey', '--command', 'dart test', '--json']);

      expect(code, 1);
      expect(onlyDocument(lines), <String, Object?>{
        'surveyed': <String>['lib/a.dart', 'lib/src/b.dart'],
        'mutants': 2,
        'survivors': <Map<String, Object?>>[
          <String, Object?>{
            'file': 'lib/a.dart',
            'line': 1,
            'mutator': 'm1',
            'detail': '',
          },
        ],
        'unmuted': <String>['lib/src/b.dart'],
        'passed': false,
      });
    });

    test('--aggregate-shards prints one passing document', () async {
      final shard = Directory('${project.path}/shards/mutation-shard-0')
        ..createSync(recursive: true);
      File('${shard.path}/mutation-test.xunit.xml').writeAsStringSync(
        '<testsuites><testsuite tests="2" failures="0" errors="0"/>'
        '</testsuites>',
      );
      File('${shard.path}/mutation-run.head').writeAsStringSync('abc123\n');
      File('${shard.path}/mutation-shard-files')
          .writeAsStringSync('lib/a.dart\nlib/src/b.dart\n');
      final lines = <String>[];

      final code = await GateCommand(log: lines.add).run(<String>[
        '--aggregate-shards',
        '${project.path}/shards',
        '--shards',
        '1',
        '--expect-head',
        'abc123',
        '--json',
      ]);

      expect(code, 0);
      expect(onlyDocument(lines), <String, Object?>{
        'shards': <Map<String, Object?>>[
          <String, Object?>{
            'shard': 'mutation-shard-0',
            'mutants': 2,
            'undetected': 0,
            'blocked': 0,
            'head': 'abc123',
            'files': 2,
          },
        ],
        'mutants': 2,
        'undetected': 0,
        'blocked': 0,
        'killRate': 100,
        'minKillRate': 100,
        'shardCount': 1,
        'expectedShards': 1,
        'problems': <String>[],
        'passed': true,
      });
    });

    test('--aggregate-shards prints one failing document', () async {
      final shard = Directory('${project.path}/shards/mutation-shard-0')
        ..createSync(recursive: true);
      File('${shard.path}/mutation-test.xunit.xml').writeAsStringSync(
        '<testsuites><testsuite tests="1" failures="1" errors="0"/>'
        '</testsuites>',
      );
      File('${shard.path}/mutation-run.head').writeAsStringSync('abc123\n');
      File('${shard.path}/mutation-shard-files')
          .writeAsStringSync('lib/a.dart\nlib/src/b.dart\n');
      final lines = <String>[];

      final code = await GateCommand(log: lines.add).run(<String>[
        '--aggregate-shards',
        '${project.path}/shards',
        '--shards',
        '1',
        '--expect-head',
        'abc123',
        '--json',
      ]);

      expect(code, 1);
      expect(onlyDocument(lines), <String, Object?>{
        'shards': <Map<String, Object?>>[
          <String, Object?>{
            'shard': 'mutation-shard-0',
            'mutants': 1,
            'undetected': 1,
            'blocked': 0,
            'head': 'abc123',
            'files': 2,
          },
        ],
        'mutants': 1,
        'undetected': 1,
        'blocked': 0,
        'killRate': 0,
        'minKillRate': 100,
        'shardCount': 1,
        'expectedShards': 1,
        'problems': <String>[],
        'passed': false,
      });
    });

    test('--aggregate-shards names an empty shard unless overridden', () async {
      final shard = Directory('${project.path}/shards/mutation-shard-0')
        ..createSync(recursive: true);
      File('${shard.path}/mutation-test.xunit.xml').writeAsStringSync(
        '<testsuites><testsuite tests="0" failures="0" errors="0"/>'
        '</testsuites>',
      );
      File('${shard.path}/mutation-run.head').writeAsStringSync('abc123\n');
      File('${shard.path}/mutation-shard-files')
          .writeAsStringSync('lib/a.dart\nlib/src/b.dart\n');

      Future<Map<String, Object?>> aggregate(List<String> extra) async {
        final lines = <String>[];
        await GateCommand(log: lines.add).run(<String>[
          '--aggregate-shards',
          '${project.path}/shards',
          '--shards',
          '1',
          '--expect-head',
          'abc123',
          '--json',
          ...extra,
        ]);
        return onlyDocument(lines);
      }

      final refused = await aggregate(<String>[]);
      expect(refused['passed'], isFalse);
      expect(refused['problems'], <String>['mutation-shard-0']);
      final overridden = await aggregate(<String>['--allow-zero-mutants']);
      expect(overridden['passed'], isTrue);
      expect(overridden['problems'], <String>[]);
    });

    test('a federated sweep prints one document', () async {
      File('${project.path}/packages/foo/lib/a.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('// foo\n');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>packages/foo/lib/a.dart</file></files>
  <commands><command group="test">dart test</command></commands>
  <package root="." test-command="dart test"/>
  <package root="packages/foo" test-command="dart test"/>
</mutations>
''');
      Future<int> runner(String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite>'
          '<testcase classname="lib/a.dart:1" name="m"/>'
          '</testsuite></testsuites>',
        );
        return 0;
      }

      final lines = <String>[];
      final code = await GateCommand(sweepRunner: runner, log: lines.add).run(
        <String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'routed-json',
          '--json',
        ],
      );

      expect(code, 0);
      const verdict = <String, Object?>{
        'mutants': [
          <String, Object?>{
            'file': 'lib/a.dart',
            'line': 1,
            'mutator': 'm',
            'killed': true,
            'excluded': false,
            'detail': '',
            'blocked': false,
          },
        ],
        'zeroMutantFiles': <String>[],
      };
      expect(onlyDocument(lines), <String, Object?>{
        'packages': <Map<String, Object?>>[
          <String, Object?>{'package': '.', ...verdict},
          <String, Object?>{'package': 'packages/foo', ...verdict},
        ],
        'failures': <Object?>[],
        'killRate': 100,
        'minKillRate': 100,
        'passed': true,
      });
    });

    test(
      '--json keeps one document when a command timeout is applied',
      () async {
        final lines = <String>[];
        final code =
            await GateCommand(
              log: lines.add,
              sweepRunner: (String config, String out, String package) async {
                Directory(out).createSync(recursive: true);
                File('$out/mutation-test.xunit.xml').writeAsStringSync(
                  '<testsuites><testsuite>'
                  '<testcase classname="lib/a.dart:1" name="m"/>'
                  '</testsuite></testsuites>',
                );
                return 0;
              },
            ).run(<String>[
              '--run',
              'mutation-scope.xml',
              '--command-timeout',
              '60',
              '--json',
            ]);

        expect(code, 0);
        expect(onlyDocument(lines), isA<Map<String, Object?>>());
      },
    );

    test('a survivor report writes the full survivor artifact', () async {
      final cases = <String>[
        for (var i = 0; i < 25; i++)
          '<testcase classname="lib/a.dart:${i + 1}" name="m$i"><failure/>'
              '</testcase>',
      ].join();
      final report = File('${project.path}/many.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite tests="25" failures="25" errors="0">'
          '$cases</testsuite></testsuites>',
        );
      final lines = <String>[];

      final code = await GateCommand(log: lines.add).run(<String>[
        '--no-require-cover',
        '--report',
        report.path,
        '--out',
        'survivor-out',
      ]);

      expect(code, 1);
      expect(
        lines.where((String line) => line.startsWith('survived')).length,
        20,
        reason: 'stdout stays a readable excerpt',
      );
      final artifact = jsonDecode(
        File('${project.path}/survivor-out/mutation-survivors.json')
            .readAsStringSync(),
      ) as Map<String, Object?>;
      expect((artifact['survivors'] as List), hasLength(25));
      expect(
        lines,
        contains(
          '... 5 more survivor(s) in '
          'survivor-out/mutation-survivors.json',
        ),
        reason: 'the elision names how many it hid and where the rest are',
      );
    });

    test('a short survivor list prints no elision line', () async {
      final cases = <String>[
        for (var i = 0; i < 5; i++)
          '<testcase classname="lib/a.dart:${i + 1}" name="m$i"><failure/>'
              '</testcase>',
      ].join();
      final report = File('${project.path}/few.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite tests="5" failures="5" errors="0">'
          '$cases</testsuite></testsuites>',
        );
      final lines = <String>[];

      final code = await GateCommand(log: lines.add).run(<String>[
        '--no-require-cover',
        '--report',
        report.path,
        '--out',
        'few-out',
      ]);

      expect(code, 1);
      expect(
        lines.where((String line) => line.startsWith('survived')).length,
        5,
      );
      expect(
        lines.join('\n'),
        isNot(contains('more survivor(s)')),
        reason: 'nothing was hidden, so there is nothing to point at',
      );
    });
  });

  group('--inert-exclusions', () {
    setUp(() {
      File('${project.path}/lib/a.dart').writeAsStringSync('// live proof\n');
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>
  <exclude>
    <regex pattern="live proof" reason="equivalent" owner="team-a"/>
    <regex pattern="gone\\.dart" reason="stale" owner="team-b"/>
  </exclude>
</mutations>
''');
    });

    test('lists the proof no source matches, and only that one', () async {
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--inert-exclusions']);

      expect(code, 0);
      final joined = lines.join('\n');
      expect(joined, contains('gone\\.dart'));
      expect(joined, contains('reason: stale'));
      expect(joined, contains('owner: team-b'));
      expect(joined, isNot(contains('live proof')));
      expect(joined, contains('1 inert of 2 exclusion proof(s)'));
    });

    test('--strict fails when a proof is inert', () async {
      final code = await GateCommand(log: (_) {})
          .run(<String>['--inert-exclusions', '--strict']);

      expect(code, 1);
    });

    test('--json carries the proof metadata', () async {
      final lines = <String>[];

      final code = await GateCommand(log: lines.add)
          .run(<String>['--inert-exclusions', '--json']);

      expect(code, 0);
      final document = jsonDecode(lines.join('\n')) as Map<String, Object?>;
      expect(document['proofs'], 2);
      final inert = (document['inert'] as List).cast<Map<String, Object?>>();
      expect(inert, hasLength(1));
      expect(inert.single['reason'], 'stale');
      expect(inert.single['owner'], 'team-b');
      expect(inert.single['pattern'], 'gone\\.dart');
    });

    test(
      'a whole-file exclusion stays live while it excludes a file',
      () async {
        File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>
  <exclude>
    <regex pattern="^lib/src/b\\.dart\$" reason="generated" owner="team-a"/>
  </exclude>
</mutations>
''');
        final lines = <String>[];

        final code = await GateCommand(log: lines.add)
            .run(<String>['--inert-exclusions']);

        expect(code, 0);
        expect(lines.join('\n'), contains('0 inert of 1 exclusion proof(s)'));
      },
    );
  });

  group('issue 128 — the four edge-case fixes', () {
    void git(List<String> args) => Process.runSync('git', <String>[
      '-c',
      'user.email=t@t',
      '-c',
      'user.name=t',
      ...args,
    ], workingDirectory: project.path);

    void commitAll(String message) {
      git(<String>['add', '-A']);
      git(<String>['commit', '-qm', message]);
    }

    setUp(() {
      git(<String>['init', '-q']);
      commitAll('base');
    });

    test(
      'issue 128: --emit-changed-config --command-timeout stamps the commands',
      () async {
        // The slice is emitted from the current manifest, which carries a
        // command; the fix applies the caller's bound to the emitted subset.
        File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>
  <commands>
    <command group="test" expected-return="0">dart test</command>
  </commands>
</mutations>
''');
        commitAll('manifest with a command');
        File('${project.path}/lib/a.dart').writeAsStringSync('// changed\n');
        commitAll('change a');

        final code = await GateCommand(log: (_) {}).run(<String>[
          '--base',
          'HEAD~1',
          '--emit-changed-config',
          'changed-scope.xml',
          '--command-timeout',
          '120',
        ]);

        expect(code, 0);
        final emitted = File('${project.path}/changed-scope.xml')
            .readAsStringSync();
        expect(
          emitted,
          contains('timeout="120"'),
          reason:
              'the changed-config slice must carry the command-timeout '
              'bound:\n$emitted',
        );
      },
    );

    test(
      'issue 128: --emit-shard-config and a --shard run agree on the manifest '
      'directory and the scope',
      () async {
        // The manifest lives in pkg/ and reaches a sibling outside it, so the
        // namespace root matters: a shard holding the package-relative
        // `lib/a.dart` must be re-rooted under pkg/, not under the repository
        // root (which turns it into a doubly-prefixed path to a file that is
        // not the one the manifest names).
        Directory('${project.path}/pkg/lib').createSync(recursive: true);
        Directory('${project.path}/other/lib').createSync(recursive: true);
        File('${project.path}/pkg/lib/a.dart').writeAsStringSync('// a\n');
        File('${project.path}/other/lib/x.dart').writeAsStringSync('// x\n');
        File('${project.path}/pkg/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>../other/lib/x.dart</file>
  </files>
  <commands><command group="test" expected-return="0">true</command></commands>
</mutations>
''');
        commitAll('package manifest with a sibling entry');

        final out = Directory('${project.path}/out')
          ..createSync(recursive: true);
        final emitted = <String, String>{};
        for (final index in <int>[0, 1]) {
          final code = await GateCommand(log: (_) {}).run(<String>[
            '--no-require-cover',
            '--config',
            'pkg/mutation-scope.xml',
            '--emit-shard-config',
            '$index/2',
            '--emit-out',
            '${out.path}/emitted-$index.xml',
          ]);
          expect(code, 0);
          emitted['$index'] = File('${out.path}/emitted-$index.xml')
              .readAsStringSync();
        }

        // Every emitted file entry is re-rooted under the repository root with
        // its package prefix: no bare package-relative entry, no stray `..`.
        final emittedFiles = <String>{
          for (final xml in emitted.values)
            for (final match in RegExp(r'<file>(.*?)</file>').allMatches(xml))
              match.group(1)!,
        };
        expect(
          emittedFiles,
          <String>{'pkg/lib/a.dart', 'other/lib/x.dart'},
          reason:
              'the shards must be re-rooted at pkg/, not the repository '
              'root:\n${emitted.values.join('\n---\n')}',
        );

        // The run path sweeps the same manifest it emits, shard for shard.
        for (final index in <int>[0, 1]) {
          String? runConfig;
          final code =
              await GateCommand(
                log: (_) {},
                sweepRunner: (String config, String outDir, String package) async {
                  runConfig = File(config).readAsStringSync();
                  Directory(outDir).createSync(recursive: true);
                  File('$outDir/mutation-test.xunit.xml').writeAsStringSync(
                    '<testsuites><testsuite tests="1" failures="0" errors="0"/>'
                    '</testsuites>',
                  );
                  return 0;
                },
              ).run(<String>[
                '--no-require-cover',
                '--config',
                'pkg/mutation-scope.xml',
                '--shard',
                '$index/2',
                '--out',
                '${out.path}/run-$index',
              ]);
          expect(code, 0);
          expect(
            runConfig,
            emitted['$index'],
            reason: 'the run shard $index must equal the emitted shard $index',
          );
        }
      },
    );

    test('issue 128: --allow-zero-mutants --json on the xunit path prints JSON only', () async {
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
</mutations>
''');
      final report = File('${project.path}/r.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite tests="0" failures="0" errors="0"/>'
          '</testsuites>',
        );
      final evidence = File('${project.path}/evidence.html')
        ..writeAsStringSync(
          '<table><tr><td class="FileLink">'
          '<a href="x">lib/a.dart</a>0 / 0</td></tr></table>',
        );
      final lines = <String>[];

      final code = await GateCommand(log: lines.add).run(<String>[
        '--report',
        report.path,
        '--allow-zero-mutants',
        '--zero-mutant-evidence',
        evidence.path,
        '--json',
      ]);

      expect(code, 0);
      final document = jsonDecode(lines.join('\n')) as Map<String, Object?>;
      expect(document['passed'], true);
      expect(document['total'], 0);
      expect(document['allowZeroMutants'], true);
      expect(
        lines.where((line) => line.contains('mutation_gate:')),
        isEmpty,
        reason: 'zero prose beside the JSON document:\n${lines.join('\n')}',
      );
    });

    test('issue 128: --allow-zero-mutants --json on the structured path prints '
        'JSON only', () async {
      final report = File('${project.path}/structured.json')
        ..writeAsStringSync(
          jsonEncode(<String, Object?>{
            'files': <Object?>[
              <String, Object?>{'path': 'lib/a.dart', 'mutations': <Object?>[]},
              <String, Object?>{
                'path': 'lib/src/b.dart',
                'mutations': <Object?>[],
              },
            ],
          }),
        );
      final lines = <String>[];

      final code = await GateCommand(log: lines.add).run(<String>[
        '--report',
        report.path,
        '--allow-zero-mutants',
        '--json',
      ]);

      expect(code, 0);
      final document = jsonDecode(lines.join('\n')) as Map<String, Object?>;
      expect(document['passed'], true);
      expect(document['total'], 0);
      expect(document['allowZeroMutants'], true);
      expect(document['zeroMutantFiles'], <Object?>[]);
      expect(
        lines.where((line) => line.contains('mutation_gate:')),
        isEmpty,
        reason: 'zero prose beside the JSON document:\n${lines.join('\n')}',
      );
    });

    test('issue 128: a pass under --min-kill-rate 90 writes no survivors artifact; '
        'a failure at 100 does (xunit path)', () async {
      // 19 killed, 1 survivor = 95%.
      final cases = <String>[
        for (var i = 0; i < 19; i++)
          '<testcase classname="lib/a.dart:${i + 1}" name="m$i"/>',
        '<testcase classname="lib/a.dart:20" name="m19"><failure/></testcase>',
      ].join();
      final report = File('${project.path}/r.xml')
        ..writeAsStringSync(
          '<testsuites><testsuite tests="20" failures="1" errors="0">'
          '$cases</testsuite></testsuites>',
        );

      final passOut = '${project.path}/out-pass';
      expect(
        await GateCommand(log: (_) {}).run(<String>[
          '--no-require-cover',
          '--report',
          report.path,
          '--min-kill-rate',
          '90',
          '--out',
          passOut,
        ]),
        0,
        reason: '95% meets a 90% floor',
      );
      expect(
        File('$passOut/mutation-survivors.json').existsSync(),
        isFalse,
        reason: 'a pass under the floor leaves no survivors artifact',
      );

      final failOut = '${project.path}/out-fail';
      expect(
        await GateCommand(log: (_) {}).run(<String>[
          '--no-require-cover',
          '--report',
          report.path,
          '--min-kill-rate',
          '100',
          '--out',
          failOut,
        ]),
        1,
        reason: '95% misses a 100% floor',
      );
      expect(
        File('$failOut/mutation-survivors.json').existsSync(),
        isTrue,
        reason: 'a failure below the floor writes the survivors artifact',
      );
    });

    test('issue 128: a pass under --min-kill-rate 90 writes no survivors artifact; '
        'a failure at 100 does (structured path)', () async {
      File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
</mutations>
''');
      // 20 mutants, 1 survivor = 95%.
      final mutations = <Object?>[
        for (var i = 0; i < 19; i++)
          <String, Object?>{
            'line': i + 1,
            'mutator': 'm$i',
            'status': 'killed',
          },
        <String, Object?>{'line': 500, 'mutator': 's0', 'status': 'survived'},
      ];
      final report = File('${project.path}/structured.json')
        ..writeAsStringSync(
          jsonEncode(<String, Object?>{
            'files': <Object?>[
              <String, Object?>{'path': 'lib/a.dart', 'mutations': mutations},
            ],
          }),
        );

      final passOut = '${project.path}/out-pass';
      expect(
        await GateCommand(log: (_) {}).run(<String>[
          '--report',
          report.path,
          '--min-kill-rate',
          '90',
          '--out',
          passOut,
        ]),
        0,
      );
      expect(
        File('$passOut/mutation-survivors.json').existsSync(),
        isFalse,
        reason: 'a pass under the floor leaves no survivors artifact',
      );

      final failOut = '${project.path}/out-fail';
      expect(
        await GateCommand(log: (_) {}).run(<String>[
          '--report',
          report.path,
          '--min-kill-rate',
          '100',
          '--out',
          failOut,
        ]),
        1,
      );
      expect(
        File('$failOut/mutation-survivors.json').existsSync(),
        isTrue,
        reason: 'a failure below the floor writes the survivors artifact',
      );
    });
  });
}
