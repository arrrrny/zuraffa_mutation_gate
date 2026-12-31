import 'package:xml/xml.dart';

/// The verdict a **committed-report** gate needs: totals, not rows.
///
/// `mutation_test -f xunit` writes one `<testsuite>` per mutator rule, each
/// carrying `tests` / `failures` / `errors`:
///
///   * `tests`    — every mutant the sweep produced;
///   * `failures` — `undetected`, i.e. the mutant survived the suite;
///   * `errors`   — `blocked`, i.e. `timeout + notCovered`.
///
/// So `failures + errors` is the not-killed count and a killed mutant appears
/// in neither. The totals must be summed across *all* suites: the report groups
/// by rule, so the first suite is never the total — reading only it is how a
/// gate passes over 3 survivors out of 400.
final class EvidenceGrade {
  final int tests;
  final int failures;
  final int errors;

  const EvidenceGrade({
    required this.tests,
    required this.failures,
    required this.errors,
  });

  /// Parses a `mutation_test` xunit report's suite totals.
  ///
  /// Throws [FormatException] when the document carries no `tests` attribute at
  /// all: a report with no totals is not evidence, and grading it as zero
  /// mutants would be a silent pass. A totals attribute that is present but
  /// unreadable (non-integer, negative) or inconsistent
  /// (`failures + errors > tests`) throws too: a corrupt report must never
  /// grade as a clean one.
  factory EvidenceGrade.parse(String xunitXml) {
    final XmlDocument document;
    try {
      document = XmlDocument.parse(xunitXml);
    } on XmlException catch (error) {
      throw FormatException('the mutation report is not valid XML: $error');
    }

    var tests = 0;
    var failures = 0;
    var errors = 0;
    var sawTotals = false;
    for (final suite in document.findAllElements('testsuite')) {
      if (suite.getAttribute('tests') == null) {
        continue;
      }
      sawTotals = true;
      final suiteTests = _count(suite, 'tests');
      final suiteFailures = _count(suite, 'failures');
      final suiteErrors = _count(suite, 'errors');
      if (suiteFailures + suiteErrors > suiteTests) {
        throw FormatException(
          'the mutation report records ${suiteFailures + suiteErrors} '
          'not-killed mutant(s) (failures + errors) in a testsuite of '
          '$suiteTests test(s)',
        );
      }
      tests += suiteTests;
      failures += suiteFailures;
      errors += suiteErrors;
    }
    if (!sawTotals) {
      throw const FormatException(
        'the mutation report carries no testsuite totals (tests/failures/errors)',
      );
    }
    return EvidenceGrade(tests: tests, failures: failures, errors: errors);
  }

  /// [suite]'s [attribute] as a non-negative integer, 0 when absent.
  ///
  /// The one reader for every count: `int.tryParse(raw) ?? 0` silently turned
  /// `failures="NaN"` or a negative count into a clean zero.
  static int _count(XmlElement suite, String attribute) {
    final raw = suite.getAttribute(attribute);
    if (raw == null) {
      return 0;
    }
    // `int.tryParse` also accepts `0x10` and `+5`, so the shape is pinned to
    // decimal digits before parsing.
    final trimmed = raw.trim();
    final value = RegExp(r'^\d+$').hasMatch(trimmed)
        ? int.parse(trimmed)
        : null;
    if (value == null) {
      throw FormatException(
        'the mutation report has an invalid $attribute attribute "$raw": '
        'expected a non-negative integer',
      );
    }
    return value;
  }

  /// True when the report grades as no mutants at all.
  bool get isEmpty => tests == 0;

  /// Survivors plus blocked/timeout — every mutant that was not killed.
  int get notKilled => failures + errors;

  bool get passed => tests > 0 && notKilled == 0;

  List<String> describe() => <String>[
    'mutants: $tests (${tests - notKilled} killed, $failures undetected, '
        '$errors blocked/timeout)',
    if (isEmpty)
      'mutation_gate: FAIL — the report records 0 mutants for the scope'
    else if (passed)
      'mutation_gate: pass — 100% of $tests mutants killed in the mutation scope'
    else
      'mutation_gate: FAIL — $notKilled mutant(s) of $tests NOT killed in the '
          'mutation scope',
  ];
}

/// The wire document for [grade] -- the JSON the gate emits for an `--json`
/// run and the shape its consumers parse.
///
/// [evidenceGradeJson] replaces the former `toJson` member: the wire shape is
/// explicit and named, so the report boundary is not an implicit JSON method
/// (zfa `ZFA012`).
Map<String, Object?> evidenceGradeJson(EvidenceGrade grade) =>
    <String, Object?>{
      'passed': grade.passed,
      'total': grade.tests,
      'killed': grade.tests - grade.notKilled,
      'undetected': grade.failures,
      'blocked': grade.errors,
    };
