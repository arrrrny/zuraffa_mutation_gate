import 'dart:convert';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

const _report = '''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="mutation_test">
    <testcase classname="lib/a.dart:12" name="builtin.op.leq"/>
    <testcase classname="lib/a.dart:14" name="builtin.arith.add">
      <failure message="survived">the mutant survived</failure>
    </testcase>
    <testcase classname="lib/b.dart:3" name="function.arg2">
      <skipped/>
    </testcase>
  </testsuite>
</testsuites>
''';

/// A report where nothing was killed for a reason: one mutant hung the test
/// command, one line no test reaches. `mutation_test` writes both as `<error>`,
/// not `<failure>`.
const _unproven = '''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="mutation_test">
    <testcase classname="lib/a.dart:12" name="builtin.op.leq"><error type="timeout" message="The test command timed out after 600.0 s">File: lib/a.dart</error></testcase>
    <testcase classname="lib/a.dart:14" name="builtin.arith.add"><error type="not covered by tests" message="The line is not covered by tests">File: lib/a.dart</error></testcase>
    <testcase classname="lib/a.dart:16" name="builtin.op.gt"/>
  </testsuite>
</testsuites>
''';

/// One entry of the engine's JSON `mutants` list, in the exact shape
/// `zuraffa_mutation_test` 2.0.x writes (`id/file/line/startOffset/endOffset/
/// ruleId/replacementIndex/original/mutated/status/elapsedMs`). Note there is
/// no `detail` key unless one is passed — the shape that exposes the mapping
/// bug, because the gate's `_mutant` reads only `entry['detail']`.
Map<String, Object?> _mutantJson({
  required String file,
  required int line,
  required String ruleId,
  required String original,
  required String mutated,
  required String status,
  String? detail,
}) {
  final map = <String, Object?>{
    'id': 0,
    'file': file,
    'line': line,
    'startOffset': 0,
    'endOffset': original.length,
    'ruleId': ruleId,
    'replacementIndex': 0,
    'original': original,
    'mutated': mutated,
    'status': status,
    'elapsedMs': 0,
  };
  if (detail != null) map['detail'] = detail;
  return map;
}

/// A faithful `zuraffa_mutation_test` 2.0.x JSON report (the engine's real
/// shape: a `files` count list plus a top-level `mutants` list). The `files`
/// entries carry counts and no `mutations` key, so the gate reads the mutants
/// from the top-level list — exactly as the engine emits it.
String _jsonReport(List<Map<String, Object?>> mutants) =>
    jsonEncode(<String, Object?>{
      'schemaVersion': 1,
      'toolVersion': '2.0.7',
      'files': [
        for (final m in mutants)
          {
            'path': m['file'],
            'total': 1,
            'detected': 0,
            'undetected': m['status'] == 'undetected' ? 1 : 0,
            'timeout': m['status'] == 'timeout' ? 1 : 0,
            'notCovered': m['status'] == 'notCovered' ? 1 : 0,
          },
      ],
      'mutants': mutants,
    });

void main() {
  group('MutationGrade', () {
    test('a timeout is not a kill', () {
      // A hung test command proves nothing about the mutant. Counting it as
      // killed would turn every per-mutant timeout into a silent pass — and the
      // shard that hung for three hours on `declaration_scanner.dart` would have
      // reported 100%.
      final grade = parseMutationGrade(_unproven);

      expect(grade.killedCount, 1);
      expect(grade.survivors.map((MutantResult m) => m.line), [12, 14]);
      expect(grade.survivors.first.detail, contains('timed out'));
      expect(grade.passed, isFalse);
    });

    test('an uncovered line is not a kill either', () {
      // The quieter half: a file whose tests are absent from the graded command
      // used to grade 100% killed, which is how a promotion can look clean while
      // no test executes the file at all.
      final grade = parseMutationGrade(_unproven);
      final uncovered = grade.survivors.firstWhere(
        (MutantResult m) => m.line == 14,
      );
      expect(uncovered.detail, contains('not covered by tests'));
      expect(grade.passed, isFalse);
    });

    test('separates killed, proved-excluded and survived mutants', () {
      final grade = parseMutationGrade(_report);

      expect(grade.mutants, hasLength(3));
      expect(grade.killedCount, 1);
      expect(grade.excludedCount, 1);
      expect(grade.survivors.single.line, 14);
      expect(grade.survivors.single.file, 'lib/a.dart');
      expect(grade.survivors.single.mutator, 'builtin.arith.add');
      expect(grade.passed, isFalse);
    });

    test('a scoped file the report never mentions fails the grade', () {
      final grade = parseMutationGrade(_report)
          .withScope(<String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart']);

      expect(grade.zeroMutantFiles, <String>['lib/c.dart']);
      expect(grade.passed, isFalse);
      expect(
        grade.describe().join('\n'),
        contains('1 scoped file(s) produced no mutant'),
      );
    });

    test('passes only when nothing survived and nothing is missing', () {
      const clean = '''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"/>
</testsuite></testsuites>
''';
      final grade = parseMutationGrade(clean).withScope(<String>['lib/a.dart']);

      expect(grade.passed, isTrue);
      expect(grade.describe().last, 'mutation_gate: pass');
    });

    test('ranks survivors by file mass', () {
      const heavy = '''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="m1"><failure/></testcase>
  <testcase classname="lib/a.dart:2" name="m2"><failure/></testcase>
  <testcase classname="lib/b.dart:1" name="m3"><failure/></testcase>
</testsuite></testsuites>
''';
      final grade = parseMutationGrade(heavy);

      expect(grade.survivorMassByFile.first.key, 'lib/a.dart');
      expect(grade.survivorMassByFile.first.value, 2);
      expect(grade.survivors, hasLength(3));
    });

    test('a classname carrying line and column keeps the line, not the column', () {
      // mutation_test writes `file:line:column` for some mutators. The file is
      // everything before that suffix and the line is the FIRST number: reading
      // the column as the line would move a survivor to a line it never
      // touched.
      const withColumn = '''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:14:7" name="builtin.op.leq"><failure/></testcase>
</testsuite></testsuites>
''';
      final mutant = parseMutationGrade(withColumn).mutants.single;

      expect(mutant.file, 'lib/a.dart');
      expect(mutant.line, 14);
    });

    test('orders mutants by file first, then by line', () {
      // Two files interleaved by line, and two mutants in the same file out of
      // line order: the file order must win over the line, and within a file
      // the line must win over the report order.
      const interleaved = '''
<testsuites><testsuite>
  <testcase classname="lib/b.dart:1" name="m1"><failure/></testcase>
  <testcase classname="lib/a.dart:9" name="m2"><failure/></testcase>
  <testcase classname="lib/a.dart:2" name="m3"><failure/></testcase>
</testsuite></testsuites>
''';
      final grade = parseMutationGrade(interleaved);

      expect(grade.mutants.map((MutantResult m) => m.file), <String>[
        'lib/a.dart',
        'lib/a.dart',
        'lib/b.dart',
      ]);
      expect(grade.mutants.map((MutantResult m) => m.line), <int?>[2, 9, 1]);
    });

    test('ranks the heavier file first even when its path sorts later', () {
      // The mass is the primary key; the path is only the tie-break.
      const heavyZ = '''
<testsuites><testsuite>
  <testcase classname="lib/z.dart:1" name="m1"><failure/></testcase>
  <testcase classname="lib/z.dart:2" name="m2"><failure/></testcase>
  <testcase classname="lib/a.dart:1" name="m3"><failure/></testcase>
</testsuite></testsuites>
''';
      final grade = parseMutationGrade(heavyZ);

      expect(grade.survivorMassByFile.first.key, 'lib/z.dart');
    });

    test('equal-mass files fall back to path order', () {
      // Built out of path order on purpose: parse() always sorts by file, so a
      // parsed report can never show the tie-break. A comparator that returns
      // the mass delta alone keeps this input order.
      final grade = MutationGrade.fromTrusted(
        mutants: const <MutantResult>[
          MutantResult.fromTrusted(
            file: 'lib/z.dart',
            mutator: 'm1',
            line: 1,
            killed: false,
            excluded: false,
            detail: '',
            blocked: false,
          ),
          MutantResult.fromTrusted(
            file: 'lib/a.dart',
            mutator: 'm2',
            line: 1,
            killed: false,
            excluded: false,
            detail: '',
            blocked: false,
          ),
        ],
        zeroMutantFiles: const <String>[],
      );

      expect(
        grade.survivorMassByFile.map((MapEntry<String, int> e) => e.key),
        <String>['lib/a.dart', 'lib/z.dart'],
      );
    });

    test('describe opens with the mutant tally', () {
      final grade = parseMutationGrade(_report);

      expect(
        grade.describe().first,
        'mutants: 3 (1 killed, 1 excluded by proof, 1 survived)',
      );
    });

    test('toJson carries every mutant with its full state', () {
      final grade = parseMutationGrade(_report);

      // The JSON is the full state; the summary tallies are derived from it
      // through the extension getters (`survivors`, `blockedCount`, ...), not
      // emitted as top-level keys.
      expect(grade.toJson()['mutants'], <Map<String, Object?>>[
        <String, Object?>{
          'file': 'lib/a.dart',
          'line': 12,
          'mutator': 'builtin.op.leq',
          'killed': true,
          'excluded': false,
          'detail': '',
          'blocked': false,
        },
        <String, Object?>{
          'file': 'lib/a.dart',
          'line': 14,
          'mutator': 'builtin.arith.add',
          'killed': false,
          'excluded': false,
          'detail': 'survived — the mutant survived',
          'blocked': false,
        },
        <String, Object?>{
          'file': 'lib/b.dart',
          'line': 3,
          'mutator': 'function.arg2',
          'killed': false,
          'excluded': true,
          'detail': '',
          'blocked': false,
        },
      ]);
      expect(grade.toJson()['zeroMutantFiles'], <String>[]);
    });
  });

  group('JsonMutationReport — #109 detail synthesis and blocked', () {
    test('JSON original/mutated (no detail) synthesize MutantResult.detail and renderOne shows was/now', () {
      // The engine writes `original`/`mutated` and no `detail`; the gate must
      // synthesize the same 'Original line: ...\nMutation: ...' detail that
      // renderOne and _mutantSpanEnd already parse.
      final report = JsonMutationReport.parse(
        _jsonReport([
          _mutantJson(
            file: 'lib/a.dart',
            line: 3,
            ruleId: 'builtin.op.leq',
            original: 'int x = 1;',
            mutated: 'int x = 2;',
            status: 'undetected',
          ),
        ]),
      );

      final mutant = report.grade.mutants.single;
      expect(mutant.detail, 'Original line: int x = 1;\nMutation: int x = 2;');

      final rendered = MutationSurvey.renderOne(mutant);
      expect(rendered, contains('was: int x = 1;'));
      expect(rendered, contains('now: int x = 2;'));
    });

    test(
      'explicit detail wins over original/mutated when both are present',
      () {
        final report = JsonMutationReport.parse(
          _jsonReport([
            _mutantJson(
              file: 'lib/a.dart',
              line: 3,
              ruleId: 'builtin.op.leq',
              original: 'int x = 1;',
              mutated: 'int x = 2;',
              status: 'undetected',
              detail: 'explicit failure body',
            ),
          ]),
        );

        expect(report.grade.mutants.single.detail, 'explicit failure body');
      },
    );

    test('JSON timeout/notCovered set blocked and blockedCount; undetected stays unblocked', () {
      final report = JsonMutationReport.parse(
        _jsonReport([
          _mutantJson(
            file: 'lib/a.dart',
            line: 1,
            ruleId: 'm1',
            original: 'a',
            mutated: 'b',
            status: 'timeout',
          ),
          _mutantJson(
            file: 'lib/a.dart',
            line: 2,
            ruleId: 'm2',
            original: 'c',
            mutated: 'd',
            status: 'notCovered',
          ),
          _mutantJson(
            file: 'lib/a.dart',
            line: 3,
            ruleId: 'm3',
            original: 'e',
            mutated: 'f',
            status: 'undetected',
          ),
        ]),
      );
      final byLine = {for (final m in report.grade.mutants) m.line!: m};
      expect(byLine[1]!.blocked, isTrue);
      expect(byLine[2]!.blocked, isTrue);
      expect(byLine[3]!.blocked, isFalse);
      expect(report.grade.blockedCount, 2);
      expect(report.grade.blockedCount, 2);
    });

    test('xunit error=timeout sets blocked; failure=undetected does not', () {
      const xml = '''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"><error type="timeout" message="timed out"/></testcase>
  <testcase classname="lib/a.dart:2" name="builtin.op.gt"><failure type="undetected" message="survived"/></testcase>
</testsuite></testsuites>
''';
      final grade = parseMutationGrade(xml);
      final byLine = {for (final m in grade.mutants) m.line!: m};
      expect(byLine[1]!.blocked, isTrue);
      expect(byLine[2]!.blocked, isFalse);
    });

    test('a blocked mutant is still not killed and still counts as a survivor (survived semantics unchanged)', () {
      final report = JsonMutationReport.parse(
        _jsonReport([
          _mutantJson(
            file: 'lib/a.dart',
            line: 1,
            ruleId: 'm1',
            original: 'a',
            mutated: 'b',
            status: 'timeout',
          ),
        ]),
      );
      final mutant = report.grade.mutants.single;
      expect(mutant.blocked, isTrue);
      expect(mutant.killed, isFalse);
      expect(mutant.excluded, isFalse);
      expect(mutant.survived, isTrue);
      expect(report.grade.survivors, [mutant]);
      expect(report.grade.passed, isFalse);
    });
  });
}
