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
      expect(evidenceGradeJson(grade)['killed'], 412);
    });

    test('a report with zero mutants is a failure, not a pass', () {
      const report =
          '<testsuites><testsuite tests="0" failures="0" errors="0"/></testsuites>';
      final grade = EvidenceGrade.parse(report);

      expect(grade.isEmpty, isTrue);
      expect(grade.passed, isFalse);
      expect(grade.describe().join('\n'), contains('records 0 mutants'));
    });

    test('accumulates across three or more suites, never overwriting', () {
      // `failures +=` versus `failures =` is invisible on two suites where the
      // second is the only one with survivors, and lethal on three: a gate that
      // overwrites reports the LAST suite's survivors as the whole total, so a
      // report with three dead mutants in the middle suite grades as clean.
      const report = '''
<testsuites>
  <testsuite name="builtin.op.eq" tests="300" failures="0" errors="0"/>
  <testsuite name="builtin.arith.add" tests="100" failures="2" errors="1"/>
  <testsuite name="builtin.arith.sub" tests="50" failures="1" errors="0"/>
</testsuites>
''';
      final grade = EvidenceGrade.parse(report);

      expect(grade.tests, 450);
      expect(grade.failures, 3, reason: '2 + 1, not the last suite alone');
      expect(grade.errors, 1);
      expect(grade.notKilled, 4);
      expect(grade.passed, isFalse);
    });

    test('names the exact totals line, with killed derived from notKilled', () {
      const mixed = '''
<testsuites>
  <testsuite tests="300" failures="0" errors="0"/>
  <testsuite tests="100" failures="2" errors="1"/>
</testsuites>
''';
      final grade = EvidenceGrade.parse(mixed);

      // The summary line is the artefact a human reads in a red run's log. Its
      // arithmetic (tests - notKilled) is the difference between "397 killed"
      // and a number above the total.
      expect(
        grade.describe().first,
        'mutants: 400 (397 killed, 2 undetected, 1 blocked/timeout)',
      );
      expect(evidenceGradeJson(grade)['killed'], 397);
    });

    test('names the exact pass line', () {
      final grade = EvidenceGrade.parse(
        '<testsuites><testsuite tests="412" failures="0" errors="0"/></testsuites>',
      );

      expect(
        grade.describe().last,
        'mutation_gate: pass — 100% of 412 mutants killed in the mutation scope',
      );
    });

    test('names the exact reason a report without totals is rejected', () {
      // The message is the whole diagnosis for a caller whose report came from a
      // `-f xml` run instead of `-f xunit`: it has to say WHICH attributes are
      // missing.
      expect(
        () => EvidenceGrade.parse(
          '<testsuites><testsuite name="x"/></testsuites>',
        ),
        throwsA(
          isA<FormatException>().having(
            (FormatException e) => e.message,
            'message',
            'the mutation report carries no testsuite totals '
                '(tests/failures/errors)',
          ),
        ),
      );
    });

    test('a malformed or negative suite attribute fails closed', () {
      // `int.tryParse(...) ?? 0` turned each of these into a clean grade: a
      // corrupt report then reads as 0 failures and can pass the gate.
      for (final report in <String>[
        '<testsuites><testsuite tests="NaN" failures="0" errors="0"/></testsuites>',
        '<testsuites><testsuite tests="0x10" failures="0" errors="0"/></testsuites>',
        '<testsuites><testsuite tests="+5" failures="0" errors="0"/></testsuites>',
        '<testsuites><testsuite tests="10" failures="?" errors="0"/></testsuites>',
        '<testsuites><testsuite tests="10" failures="0" errors="-2"/></testsuites>',
        '<testsuites><testsuite tests="-1" failures="0" errors="0"/></testsuites>',
        '<testsuites><testsuite tests="3" failures="2" errors="2"/></testsuites>',
      ]) {
        expect(
          () => EvidenceGrade.parse(report),
          throwsA(isA<FormatException>()),
          reason: report,
        );
      }
    });

    test(
      'failures + errors equal to tests is a valid all-not-killed grade',
      () {
        final grade = EvidenceGrade.parse(
          '<testsuites><testsuite tests="3" failures="2" errors="1"/></testsuites>',
        );

        expect(grade.notKilled, 3);
        expect(grade.passed, isFalse);
      },
    );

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
