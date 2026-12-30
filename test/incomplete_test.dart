import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';
// The direct source library, so the compat test can call `incompleteExit`
// exactly as an external caller does (prefixed: the barrel exports its own
// GateCommand etc. unprefixed).
import 'package:zuraffa_mutation_gate/src/gate_command.dart' as gate;

/// Regression tests for issue #120: the INCOMPLETE (exit 3) contract.
///
/// Three defects, all reproduced here as failing-first tests on the unfixed
/// tree and fixed by the issue's plan:
///
/// 1. `completed == planned` was the only complete case, so a sweep that
///    completed MORE mutants than planned (or sharded a manifest with
///    `<lines>` ranges that under-counted the plan) was wrongly INCOMPLETE.
/// 2. The planned count summed whole-file mutant mass and ignored `<lines>`
///    ranges in the shard manifest.
/// 3. The exit-3 paths returned before emitting `--json`, so a machine
///    consumer saw zero stdout bytes on a verdict it could not parse.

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

/// Runs [arguments] rooted at [root] with stderr captured and the log stream
/// (stdout) collected. Returns the exit code, the stderr text and the log
/// lines. `--root` re-roots every path explicitly; it never moves the
/// process-wide working directory (`Directory.current`) the concurrent suites
/// in this process share (see `root_isolation_test.dart`).
Future<(int, String, List<String>)> _run(
  String root,
  List<String> arguments,
) async {
  final captured = _CapturedStdout();
  final logLines = <String>[];
  final code = await IOOverrides.runZoned(
    () =>
        GateCommand(log: logLines.add)
            .run(<String>['--root', root, ...arguments]),
    stderr: () => captured,
  );
  final output = captured.buffer.toString();
  await captured.close();
  return (code, output, logLines);
}

/// The single INCOMPLETE JSON document on the log stream, or null when the
/// run emitted none. The emitter writes one pretty-printed document per log
/// call, so each log line is decoded individually and the one carrying
/// `incomplete: true` is returned.
Map<String, Object?>? _incompleteJson(List<String> logLines) {
  for (final line in logLines) {
    try {
      final decoded = jsonDecode(line);
      if (decoded is Map && decoded['incomplete'] == true) {
        return Map<String, Object?>.from(decoded);
      }
    } on FormatException {
      // Not a standalone JSON document; keep scanning.
    }
  }
  return null;
}

void main() {
  late Directory project;

  void wsWrite(String path, String content) {
    File('${project.path}/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  /// A census for the default scope: lib/a.dart [a] mutants, lib/src/b.dart
  /// [b] mutants.
  void writeWeights({int a = 3, int b = 1}) {
    wsWrite('weights.txt', '# test census\nlib/a.dart $a\nlib/src/b.dart $b\n');
  }

  /// A mutation_test xunit report: [tests] completed mutants in [file], of
  /// which [undetected] are survivors.
  String xunitReportFor(String file, {required int tests, int undetected = 0}) {
    final rows = <String>[
      for (var i = 0; i < tests; i++)
        '  <testcase classname="$file:${i + 1}" name="builtin.op.leq"'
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
    required List<String> files,
  }) {
    final dir = Directory('${parent.path}/$name')..createSync(recursive: true);
    File('${dir.path}/mutation-test.xunit.xml').writeAsStringSync(
      '<testsuites><testsuite tests="$tests" failures="0" errors="0"/>'
      '</testsuites>',
    );
    File('${dir.path}/mutation-shard-files')
        .writeAsStringSync('${files.join('\n')}\n');
    File('${dir.path}/mutation-run.head').writeAsStringSync('abc123\n');
  }

  setUp(() {
    project = Directory.systemTemp.createTempSync('zmg_incomplete_');
    Directory('${project.path}/lib/src').createSync(recursive: true);
    for (final file in <String>['lib/a.dart', 'lib/src/b.dart']) {
      File('${project.path}/$file').writeAsStringSync('// scoped\n');
    }
    File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>
</mutations>
''');
  });

  tearDown(() {
    project.deleteSync(recursive: true);
  });

  group('completed > planned passes (issue #120)', () {
    test(
      'single report: 12 completed of a plan of 10, all killed, exits 0',
      () async {
        // Planned 10 (lib/a.dart 6 + lib/src/b.dart 4); the report completes
        // 12. The old `==` plan saw 12 != 10 and exited 3.
        writeWeights(a: 6, b: 4);
        final report = File('${project.path}/report.xml')
          ..writeAsStringSync(xunitReportFor('lib/a.dart', tests: 12));
        final (code, err, _) = await _run(project.path, [
          '--no-require-cover',
          '--report',
          report.path,
          '--weights',
          'weights.txt',
        ]);
        expect(code, 0, reason: err);
      },
    );

    test(
      'aggregate shards: 12 completed of a plan of 10, all killed, exits 0',
      () async {
        writeWeights(a: 6, b: 4);
        final reports = Directory('${project.path}/shards')..createSync();
        writeShard(
          reports,
          'mutation-shard-0',
          tests: 7,
          files: ['lib/a.dart'],
        );
        writeShard(
          reports,
          'mutation-shard-1',
          tests: 5,
          files: ['lib/src/b.dart'],
        );
        final (code, err, _) = await _run(project.path, [
          '--aggregate-shards',
          '${project.path}/shards',
          '--shards',
          '2',
          '--expect-head',
          'abc123',
          '--weights',
          'weights.txt',
        ]);
        expect(code, 0, reason: err);
      },
    );
  });

  group('completed < planned is INCOMPLETE and prints --json (issue #120)', () {
    test('exits 3 and prints one parseable incomplete JSON document', () async {
      writeWeights();
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync(xunitReportFor('lib/a.dart', tests: 2));
      final (code, err, log) = await _run(project.path, [
        '--report',
        report.path,
        '--weights',
        'weights.txt',
        '--json',
      ]);
      expect(code, 3, reason: err);
      final json = _incompleteJson(log);
      expect(
        json,
        isNotNull,
        reason:
            'expected one --json document on stdout, '
            'got: ${log.join('\n')}',
      );
      expect(json!['passed'], false);
      expect(json['incomplete'], true);
      expect(json['planned'], 4);
      expect(json['completed'], 2);
      expect(json['missingReports'], <String>[]);
      expect(json['reason'], contains('planned 4'));
      expect(json['reason'], contains('completed 2'));
    });
  });

  group('split manifest <lines begin end/> planned mass (issue #120)', () {
    // lib/big.dart carries 20 mutants in total; the shard manifest scopes only
    // lines 1..10, which the census records as 5 mutants. The old whole-file
    // sum planned 20, so completing the 5 in-range mutants exited 3.
    const weights = '''
lib/big.dart 20
# mutant-line lib/big.dart 1 1
# mutant-line lib/big.dart 2 1
# mutant-line lib/big.dart 3 1
# mutant-line lib/big.dart 4 1
# mutant-line lib/big.dart 5 1
''';
    const manifest = '''
<mutations version="1.2">
  <files><file>lib/big.dart<lines begin="1" end="10"/></file></files>
</mutations>
''';

    void setUpSplit() {
      wsWrite(
        'lib/big.dart',
        List.generate(30, (i) => 'int v$i = $i;').join('\n'),
      );
      wsWrite('big-weights.txt', weights);
      wsWrite('split.xml', manifest);
    }

    test('5 completed of the 5 in-range planned exits 0', () async {
      setUpSplit();
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync(xunitReportFor('lib/big.dart', tests: 5));
      final (code, err, _) = await _run(project.path, [
        '--config',
        'split.xml',
        '--report',
        report.path,
        '--weights',
        'big-weights.txt',
      ]);
      expect(code, 0, reason: err);
    });

    test('4 completed of the 5 in-range planned exits 3', () async {
      setUpSplit();
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync(xunitReportFor('lib/big.dart', tests: 4));
      final (code, err, _) = await _run(project.path, [
        '--config',
        'split.xml',
        '--report',
        report.path,
        '--weights',
        'big-weights.txt',
      ]);
      expect(code, 3, reason: err);
      expect(err, contains('INCOMPLETE'));
      expect(err, contains('planned 5'));
      expect(err, contains('completed 4'));
    });
  });

  group('negative control (issue #120)', () {
    test('a shard that left no report with no weights still exits 1', () async {
      // No census: incompleteness cannot be told from a plain artifact
      // failure, so the missing report is exit 1, never an invented exit 3.
      final reports = Directory('${project.path}/shards')..createSync();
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
      final (code, err, _) = await _run(project.path, [
        '--aggregate-shards',
        '${project.path}/shards',
        '--shards',
        '2',
        '--expect-head',
        'abc123',
      ]);
      expect(code, 1, reason: err);
      expect(err, isNot(contains('INCOMPLETE')));
      expect(err, contains('carries no xunit or JSON report'));
    });
  });

  group(
    'incompleteExit positional-compat (review finding: public signature)',
    () {
      test('three positional args (old external API) still compile and name the scope', () async {
        final err = _CapturedStdout();
        final code = IOOverrides.runZoned(
          () => gate.incompleteExit(10, 5, 'the shard'),
          stderr: () => err,
        );
        await err.close();
        expect(code, 3);
        expect(err.buffer.toString(), contains('(the shard)'));
      });

      test(
        'two positional args use the old default and still exit 3',
        () async {
          final err = _CapturedStdout();
          final code = IOOverrides.runZoned(
            () => gate.incompleteExit(10, 5),
            stderr: () => err,
          );
          await err.close();
          expect(code, 3);
          expect(err.buffer.toString(), contains('completed 5'));
        },
      );

      test('completed >= planned is not incomplete', () {
        expect(gate.incompleteExit(10, 12), 0);
        expect(gate.incompleteExit(10, 10), 0);
      });
    },
  );

  group('aggregate split-manifest planned mass (issue #120 aggregate gap)', () {
    // Two shards, each scoped by its own shard-scope.xml to lines 1..10 of a
    // 20-mutant file (5 in-range). Each completes its 5 in-range mutants, so
    // the aggregate completed 10 of a planned 10 and must exit 0. The old
    // whole-file sum planned 40 and false-INCOMPLETEed this complete sweep.
    const weights = '''
lib/a.dart 20
# mutant-line lib/a.dart 1 1
# mutant-line lib/a.dart 2 1
# mutant-line lib/a.dart 3 1
# mutant-line lib/a.dart 4 1
# mutant-line lib/a.dart 5 1
lib/src/b.dart 20
# mutant-line lib/src/b.dart 1 1
# mutant-line lib/src/b.dart 2 1
# mutant-line lib/src/b.dart 3 1
# mutant-line lib/src/b.dart 4 1
# mutant-line lib/src/b.dart 5 1
''';
    const scope = '''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>
</mutations>
''';
    const shardAManifest = '''
<mutations version="1.2">
  <files><file>lib/a.dart<lines begin="1" end="10"/></file></files>
</mutations>
''';
    const shardBManifest = '''
<mutations version="1.2">
  <files><file>lib/src/b.dart<lines begin="1" end="10"/></file></files>
</mutations>
''';

    void writePlantedShards({
      required int shard0Tests,
      required int shard1Tests,
    }) {
      wsWrite('weights.txt', weights);
      wsWrite('scope.xml', scope);
      final shards = Directory('${project.path}/shards')..createSync();
      writeShard(
        shards,
        'mutation-shard-0',
        tests: shard0Tests,
        files: ['lib/a.dart'],
      );
      writeShard(
        shards,
        'mutation-shard-1',
        tests: shard1Tests,
        files: ['lib/src/b.dart'],
      );
      File('${shards.path}/mutation-shard-0/shard-scope.xml')
          .writeAsStringSync(shardAManifest);
      File('${shards.path}/mutation-shard-1/shard-scope.xml')
          .writeAsStringSync(shardBManifest);
    }

    test('two line-planned shards completing 5/5 each exit 0', () async {
      writePlantedShards(shard0Tests: 5, shard1Tests: 5);
      final (code, err, _) = await _run(project.path, [
        '--config',
        'scope.xml',
        '--weights',
        'weights.txt',
        '--aggregate-shards',
        '${project.path}/shards',
        '--shards',
        '2',
        '--expect-head',
        'abc123',
      ]);
      expect(code, 0, reason: err);
    });

    test(
      'two line-planned shards 4/5 each exit 3 with planned 10, not 40',
      () async {
        writePlantedShards(shard0Tests: 4, shard1Tests: 4);
        final (code, err, _) = await _run(project.path, [
          '--config',
          'scope.xml',
          '--weights',
          'weights.txt',
          '--aggregate-shards',
          '${project.path}/shards',
          '--shards',
          '2',
          '--expect-head',
          'abc123',
        ]);
        expect(code, 3, reason: err);
        expect(err, contains('INCOMPLETE'));
        expect(err, contains('planned 10'));
        expect(err, contains('completed 8'));
        expect(err, isNot(contains('planned 40')));
      },
    );
  });
}
