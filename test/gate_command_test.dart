import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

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
    project = Directory.systemTemp.createTempSync('zmg_');
    Directory('${project.path}/lib/src').createSync(recursive: true);
    for (final file in <String>['lib/a.dart', 'lib/src/b.dart']) {
      File('${project.path}/$file').writeAsStringSync('// scoped\n');
    }
    File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>
</mutations>
''');
    Directory.current = project.path;
  });

  tearDown(() {
    Directory.current = Directory.systemTemp.path;
    project.deleteSync(recursive: true);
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
    final code =
        await GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async => 0,
        ).run(<String>[
          '--report',
          report.path,
          '--shard',
          '0/2',
          '--out',
          '${project.path}/out',
        ]);
    expect(code, 2, reason: 'a usage error, not a silent re-partition');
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
        .run(<String>['--report', report.path]);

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
      ).run(<String>['--run', 'mutation-config.xml']);

      expect(sweptConfig, 'mutation-config.xml');
      expect(sweptOut, isNotNull);
      expect(
        code,
        0,
        reason: 'a 100% report is the verdict, not the tool exit',
      );
    },
  );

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
        expect(emitted, contains('<file>../other/lib/x.dart</file>'));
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
        await GateCommand(log: (_) {})
            .run(<String>['--report', report.path, '--min-kill-rate', '90']),
        0,
      );
      expect(
        await GateCommand(log: (_) {})
            .run(<String>['--report', report.path, '--min-kill-rate', '91']),
        1,
      );
      expect(
        await GateCommand(log: (_) {}).run(<String>['--report', report.path]),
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
        File('${project.path}/mutation-out/packages_foo/scope.xml')
            .readAsStringSync(),
        contains('<file>lib/a.dart</file>'),
        reason: 'the sub-package sweep resolves its own files from its root',
      );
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
  });
}
