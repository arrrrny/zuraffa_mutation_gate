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

void main() {
  group('MutationGrade', () {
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
