import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

void main() {
  group('EvidenceGrade', () {
    test('sums tests/failures/errors across every mutator suite', () {
      // mutation_test groups by rule: reading only the first suite reports 100%
      // while three mutants in the second one survived.
      const report = '''
<testsuites>
  <testsuite name="builtin.op.eq" tests="300" failures="0" errors="0"/>
  <testsuite name="builtin.arith.add" tests="100" failures="2" errors="1"/>
</testsuites>
''';
      final grade = EvidenceGrade.parse(report);

      expect(grade.tests, 400);
      expect(grade.failures, 2);
      expect(grade.errors, 1);
      expect(grade.notKilled, 3);
      expect(grade.passed, isFalse);
      expect(grade.describe().last, contains('3 mutant(s) of 400 NOT killed'));
    });

    test('passes only when every mutant was killed', () {
      const report = '''
<testsuites><testsuite tests="412" failures="0" errors="0"/></testsuites>
''';
      final grade = EvidenceGrade.parse(report);

      expect(grade.passed, isTrue);
      expect(grade.toJson()['killed'], 412);
    });

    test('a report with zero mutants is a failure, not a pass', () {
      const report =
          '<testsuites><testsuite tests="0" failures="0" errors="0"/></testsuites>';
      final grade = EvidenceGrade.parse(report);

      expect(grade.isEmpty, isTrue);
      expect(grade.passed, isFalse);
      expect(grade.describe().join('\n'), contains('records 0 mutants'));
    });

    test('a document with no suite totals is not evidence', () {
      expect(
        () => EvidenceGrade.parse(
          '<testsuites><testsuite name="x"/></testsuites>',
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => EvidenceGrade.parse('not xml'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
