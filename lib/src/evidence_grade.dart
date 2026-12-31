import 'package:xml/xml.dart';
import 'package:zorphy_annotation/zorphy_annotation.dart';

part 'evidence_grade.zorphy.dart';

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
///
/// The wire (issue #174) is the flat summary the gate logs and machine readers
/// parse: `passed`, `total`, `killed`, `undetected`, `blocked`. The raw counts
/// are reachable under their historical names through [EvidenceGradeCounts].
@ZorphyValue()
abstract class $EvidenceGrade {
  /// True when the report graded as no mutants at all, i.e. nothing ran.
  bool get passed;

  /// Every mutant the sweep produced across all suites.
  int get total;

  /// Mutants the suite killed: `total - notKilled`.
  int get killed;

  /// Mutants that survived the suite (`failures`).
  int get undetected;

  /// Mutants blocked from a verdict: timeout or no test coverage (`errors`).
  int get blocked;
}

/// The raw counts under their historical names, derived from the wire fields.
extension EvidenceGradeCounts on EvidenceGrade {
  /// Every mutant the sweep produced (the wire's [total]).
  int get tests => total;

  /// Mutants that survived the suite (the wire's [undetected]).
  int get failures => undetected;

  /// Mutants blocked from a verdict (the wire's [blocked]).
  int get errors => blocked;

  /// Survivors plus blocked/timeout — every mutant that was not killed.
  int get notKilled => undetected + blocked;

  /// True when the report graded as no mutants at all.
  bool get isEmpty => total == 0;
}

/// The human report. `strict` promotes the "nothing ran" cases from a warning
/// to a failure line.
extension EvidenceGradeDescribe on EvidenceGrade {
  /// The report lines: the aggregate tally, then per-survivor detail, then the
  /// verdict. The summary line is the artefact a human reads in a red run's
  /// log; its arithmetic (`total - notKilled`) is what separates "397 killed"
  /// from a number above the total.
  List<String> describe() => <String>[
    'mutants: $total (${total - notKilled} killed, $undetected undetected, '
        '$blocked blocked/timeout)',
    if (isEmpty)
      'mutation_gate: FAIL — the report records 0 mutants for the scope'
    else if (passed)
      'mutation_gate: pass — 100% of $total mutants killed in the mutation scope'
    else
      'mutation_gate: FAIL — $notKilled mutant(s) of $total NOT killed in the '
          'mutation scope',
  ];
}

/// Parses a `mutation_test` xunit report's suite totals into [EvidenceGrade].
///
/// Throws [FormatException] when the document carries no `tests` attribute at
/// all: a report with no totals is not evidence, and grading it as zero
/// mutants would be a silent pass. A totals attribute that is present but
/// unreadable (non-integer, negative) or inconsistent
/// (`failures + errors > tests`) throws too: a corrupt report must never
/// grade as a clean one.
EvidenceGrade parseEvidenceGrade(String xunitXml) {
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
  final notKilled = failures + errors;
  return EvidenceGrade.fromTrusted(
    passed: tests > 0 && notKilled == 0,
    total: tests,
    killed: tests - notKilled,
    undetected: failures,
    blocked: errors,
  );
}

/// [suite]'s [attribute] as a non-negative integer, 0 when absent.
///
/// The one reader for every count: `int.tryParse(raw) ?? 0` silently turned
/// `failures="NaN"` or a negative count into a clean zero.
int _count(XmlElement suite, String attribute) {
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