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

void main() {
  group('MutationGrade', () {
    test('a timeout is not a kill', () {
      // A hung test command proves nothing about the mutant. Counting it as
      // killed would turn every per-mutant timeout into a silent pass — and the
      // shard that hung for three hours on `declaration_scanner.dart` would have
      // reported 100%.
      final grade = MutationGrade.parse(_unproven);

      expect(grade.killedCount, 1);
      expect(grade.survivors.map((MutantResult m) => m.line), [12, 14]);
      expect(grade.survivors.first.detail, contains('timed out'));
      expect(grade.passed, isFalse);
    });

    test('an uncovered line is not a kill either', () {
      // The quieter half: a file whose tests are absent from the graded command
      // used to grade 100% killed, which is how a promotion can look clean while
      // no test executes the file at all.
      final grade = MutationGrade.parse(_unproven);
      final uncovered = grade.survivors.firstWhere(
        (MutantResult m) => m.line == 14,
      );
      expect(uncovered.detail, contains('not covered by tests'));
      expect(grade.passed, isFalse);
    });

    test('separates killed, proved-excluded and survived mutants', () {
      final grade = MutationGrade.parse(_report);

      expect(grade.mutants, hasLength(3));
      expect(grade.killedCount, 1);
      expect(grade.excludedCount, 1);
      expect(grade.survivors.single.line, 14);
      expect(grade.survivors.single.file, 'lib/a.dart');
      expect(grade.survivors.single.mutator, 'builtin.arith.add');
      expect(grade.passed, isFalse);
    });

    test('a scoped file the report never mentions fails the grade', () {
      final grade = MutationGrade.parse(_report)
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
      final grade = MutationGrade.parse(clean)
          .withScope(<String>['lib/a.dart']);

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
      final grade = MutationGrade.parse(heavy);

      expect(grade.survivorMassByFile.first.key, 'lib/a.dart');
      expect(grade.survivorMassByFile.first.value, 2);
      expect(grade.toJson()['survived'], 3);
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
      final mutant = MutationGrade.parse(withColumn).mutants.single;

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
      final grade = MutationGrade.parse(interleaved);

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
      final grade = MutationGrade.parse(heavyZ);

      expect(grade.survivorMassByFile.first.key, 'lib/z.dart');
    });

    test('equal-mass files fall back to path order', () {
      // Built out of path order on purpose: parse() always sorts by file, so a
      // parsed report can never show the tie-break. A comparator that returns
      // the mass delta alone keeps this input order.
      final grade = MutationGrade(
        mutants: const <MutantResult>[
          MutantResult(
            file: 'lib/z.dart',
            mutator: 'm1',
            line: 1,
            killed: false,
          ),
          MutantResult(
            file: 'lib/a.dart',
            mutator: 'm2',
            line: 1,
            killed: false,
          ),
        ],
      );

      expect(
        grade.survivorMassByFile.map((MapEntry<String, int> e) => e.key),
        <String>['lib/a.dart', 'lib/z.dart'],
      );
    });

    test('describe opens with the mutant tally', () {
      final grade = MutationGrade.parse(_report);

      expect(
        grade.describe().first,
        'mutants: 3 (1 killed, 1 excluded by proof, 1 survived)',
      );
    });

    test('toJson names every survivor with its file, line and mutator', () {
      final grade = MutationGrade.parse(_report);

      expect(grade.toJson()['survivors'], <Map<String, Object?>>[
        <String, Object?>{
          'file': 'lib/a.dart',
          'line': 14,
          'mutator': 'builtin.arith.add',
        },
      ]);
    });
  });
}
