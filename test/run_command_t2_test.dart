import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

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

Future<(int, List<String>, String)> _run(
  Directory root,
  List<String> args, {
  SweepRunner? sweepRunner,
  bool hostedCi = true,
}) async {
  final logs = <String>[];
  final err = _CapturedStdout();
  final cmd = GateCommand(
    sweepRunner: sweepRunner,
    log: logs.add,
    invocationDirectory: () => root,
    hostedCi: hostedCi,
  );
  final code = await IOOverrides.runZoned(
    () => cmd.run(<String>['--root', root.path, ...args]),
    stderr: () => err,
  );
  await err.close();
  return (code, logs, err.buffer.toString());
}

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('zmg_run_t2_');
    addTearDown(() => root.deleteSync(recursive: true));
    File('${root.path}/lib/a.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('int a(int x) => x + 1;\n');
    File('${root.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
  <commands>
    <command group="test" expected-return="0" working-directory="." timeout="60">dart test</command>
  </commands>
</mutations>
''');
  });

  group('run_command.dart guard & routing branches (194 mutants)', () {
    test('rejects --run combined with --report (exit 2)', () async {
      // Kills runConfig != null && reportPath != null guard (run_command.dart:129-134).
      final (code, _, err) = await _run(root, <String>[
        '--run',
        'mutation-scope.xml',
        '--report',
        'report.xml',
      ]);
      expect(code, 2);
      expect(err, contains('--run sweeps; --report grades an existing sweep'));
    });

    test(
      'fails with exit 1 when --require-report is set without --report',
      () async {
        // Kills reportPath == null && require-report guard (run_command.dart:270-276).
        final (code, _, err) = await _run(root, const <String>[
          '--require-report',
        ]);
        expect(code, 1);
        expect(
          err,
          contains('no mutation report was supplied (--require-report)'),
        );
      },
    );

    test('fails with exit 1 when --report path does not exist', () async {
      // Kills !report.existsSync() guard (run_command.dart:306-312).
      final (code, _, err) = await _run(root, const <String>[
        '--report',
        'missing-report.xml',
      ]);
      expect(code, 1);
      expect(err, contains('no mutation report at missing-report.xml'));
    });

    test(
      'empty shard owns no files and exits 0 in both text and --json modes',
      () async {
        // Kills shardFiles.isEmpty early return (run_command.dart:205-210).
        final (textCode, textLogs, _) = await _run(root, const <String>[
          '--shard',
          '1/2',
        ]);
        expect(textCode, 0);
        expect(textLogs.join('\n'), contains('owns no files'));

        final (jsonCode, jsonLogs, _) = await _run(root, const <String>[
          '--shard',
          '1/2',
          '--json',
        ]);
        expect(jsonCode, 0);
        final decoded = jsonDecode(jsonLogs.join('\n')) as Map<String, Object?>;
        expect(decoded['skipped'], isTrue);
        expect(decoded['mutants'], isEmpty);
        expect(decoded['zeroMutantFiles'], isEmpty);
      },
    );

    test('--run with --command-timeout rewrites timeout into copy and hands it to SweepRunner', () async {
      // Kills runConfig != null && commandTimeout != null patch & recording
      // SweepRunner handoff (run_command.dart:182-201,326-349).
      String? seenConfig;
      String? seenOut;
      final (code, logs, err) = await _run(
        root,
        const <String>[
          '--run',
          'mutation-scope.xml',
          '--command-timeout',
          '42',
          '--out',
          'sweep-out',
        ],
        sweepRunner: (String config, String outDir, String packageDir) async {
          seenConfig = config;
          seenOut = outDir;
          Directory(outDir).createSync(recursive: true);
          File('$outDir/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite tests="2" failures="0" errors="0">'
            '<testcase classname="lib/a.dart:1" name="op"/>'
            '<testcase classname="lib/a.dart:1" name="op2"/>'
            '</testsuite></testsuites>',
          );
          return 0;
        },
      );
      expect(code, 0, reason: err);
      expect(seenConfig, isNotNull);
      expect(seenConfig!, endsWith('command-timeout-scope.xml'));
      expect(File(seenConfig!).readAsStringSync(), contains('timeout="42"'));
      expect(seenOut, endsWith('sweep-out'));
      expect(logs.join('\n'), contains('command timeout 42s'));
    });

    test(
      '--run exits 2 when SweepRunner writes no xunit or json report',
      () async {
        // Kills report == null guard (run_command.dart:340-346).
        final (code, _, err) = await _run(
          root,
          const <String>['--run', 'mutation-scope.xml', '--out', 'empty-out'],
          sweepRunner: (String _, String outDir, String _) async {
            Directory(outDir).createSync(recursive: true);
            return 0;
          },
        );
        expect(code, 2);
        expect(err, contains('wrote no xunit report'));
      },
    );

    test('fails with exit 1 when --head-marker file is missing', () async {
      // Kills !markerFile.existsSync() guard (run_command.dart:357-365).
      File('${root.path}/report.xml').writeAsStringSync(
        '<testsuites><testsuite tests="1" failures="0" errors="0">'
        '<testcase classname="lib/a.dart:1" name="op"/>'
        '</testsuite></testsuites>',
      );
      final (code, _, err) = await _run(root, const <String>[
        '--report',
        'report.xml',
        '--head-marker',
        'no-such.head',
      ]);
      expect(code, 1);
      expect(err, contains('mutation run marker is missing'));
    });

    test('exits 2 on malformed xunit that declares suite totals', () async {
      // Kills _declaresSuiteTotals(xunit) fail-closed branch (run_command.dart:420-423).
      File('${root.path}/bad-totals.xml').writeAsStringSync(
        '<testsuites><testsuite tests="not-a-number" failures="0" errors="0"/></testsuites>',
      );
      final (code, _, err) = await _run(root, const <String>[
        '--report',
        'bad-totals.xml',
      ]);
      expect(code, 2);
      expect(err, contains('FAIL —'));
    });

    test('exits 2 on a report that is not valid XML at all', () async {
      // Kills parsedGrade == null branch (run_command.dart:531-538). A VALID
      // XML document with no testcase rows is an empty row report (graded
      // lenient under the fixture contract: 0 mutants, zero-mutant warning,
      // exit 0); only a document that cannot parse as XML at all is refused
      // as "not a report".
      File('${root.path}/garbage.xml').writeAsStringSync('<hello>world</hello');
      final (code, _, err) = await _run(root, const <String>[
        '--report',
        'garbage.xml',
      ]);
      expect(code, 2);
      expect(err, contains('is not a mutation_test report'));
    });

    test('grades xunit suite totals against --min-kill-rate boundary (75% pass vs 80% fail)', () async {
      // Kills min-kill-rate boundary comparison mutants in totals path (run_command.dart:427-528).
      File('${root.path}/totals.xml').writeAsStringSync(
        '<testsuites><testsuite tests="4" failures="1" errors="0">'
        '<testcase classname="lib/a.dart:1" name="m1"/>'
        '<testcase classname="lib/a.dart:1" name="m2"/>'
        '<testcase classname="lib/a.dart:1" name="m3"/>'
        '<testcase classname="lib/a.dart:1" name="m4"><failure/></testcase>'
        '</testsuite></testsuites>',
      );
      final (passCode, _, passErr) = await _run(root, const <String>[
        '--report',
        'totals.xml',
        '--min-kill-rate',
        '75',
      ]);
      expect(passCode, 0, reason: passErr);

      final (failCode, _, _) = await _run(root, const <String>[
        '--report',
        'totals.xml',
        '--min-kill-rate',
        '80',
      ]);
      expect(failCode, 1);
    });

    test('--allow-zero-mutants passes with complete HTML evidence and fails when a file is missing', () async {
      // Kills allow-zero-mutants + _zeroMutantUncovered branches (run_command.dart:431-467).
      File('${root.path}/zero.xml').writeAsStringSync(
        '<testsuites><testsuite tests="0" failures="0" errors="0"/></testsuites>',
      );
      // Real mutation_test evidence shape: FileLink rows whose counts read
      // `0 / 0` — _zeroMutantRows tracks row depth across the nested table.
      File('${root.path}/complete.html').writeAsStringSync(
        '<html><body><table><tbody><tr>\n'
        '<td width="60%" class="FileLink"><a href="lib/a.dart.html">lib/a.dart</a></td>\n'
        '<td class="ItemReportHigh" width="10%">0 / 0</td>\n'
        '<td class="ItemReportHigh" width="10%">0 / 0</td></tr></tbody></table></body></html>',
      );
      File('${root.path}/incomplete.html').writeAsStringSync(
        '<html><body><table><tbody><tr>\n'
        '<td width="60%" class="FileLink"><a href="lib/other.dart.html">lib/other.dart</a></td>\n'
        '<td class="ItemReportHigh" width="10%">0 / 0</td>\n'
        '<td class="ItemReportHigh" width="10%">0 / 0</td></tr></tbody></table></body></html>',
      );

      final (passCode, passLogs, passErr) = await _run(root, const <String>[
        '--report',
        'zero.xml',
        '--allow-zero-mutants',
        '--zero-mutant-evidence',
        'complete.html',
        '--json',
      ]);
      expect(passCode, 0, reason: passErr);
      final decoded = jsonDecode(passLogs.join('\n')) as Map<String, Object?>;
      expect(decoded['allowZeroMutants'], isTrue);
      expect(decoded['passed'], isTrue);

      final (failCode, _, failErr) = await _run(root, const <String>[
        '--report',
        'zero.xml',
        '--allow-zero-mutants',
        '--zero-mutant-evidence',
        'incomplete.html',
      ]);
      expect(failCode, 1);
      expect(failErr, contains('lib/a.dart'));
    });

    test('refuses unconsented full local sweep before invoking any subprocess (exit 2)', () async {
      // Kills needsLocalConsent refusal guard (run_command.dart:322-325).
      final (code, _, err) = await _run(root, const <String>[
        '--run',
        'mutation-scope.xml',
      ], hostedCi: false);
      expect(code, 2);
      expect(err, contains('--allow-local-full'));
    });
  });
}
