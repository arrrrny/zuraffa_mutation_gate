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
  /// mutants would be a silent pass.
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
      final rawTests = suite.getAttribute('tests');
      if (rawTests == null) {
        continue;
      }
      sawTotals = true;
      tests += int.tryParse(rawTests) ?? 0;
      failures += int.tryParse(suite.getAttribute('failures') ?? '0') ?? 0;
      errors += int.tryParse(suite.getAttribute('errors') ?? '0') ?? 0;
    }
    if (!sawTotals) {
      throw const FormatException(
        'the mutation report carries no testsuite totals (tests/failures/errors)',
      );
    }
    return EvidenceGrade(tests: tests, failures: failures, errors: errors);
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

  Map<String, Object?> toJson() => <String, Object?>{
    'passed': passed,
    'total': tests,
    'killed': tests - notKilled,
    'undetected': failures,
    'blocked': errors,
  };
}
