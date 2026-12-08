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
  });
}
