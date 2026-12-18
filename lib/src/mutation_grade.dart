import 'package:xml/xml.dart';

/// One mutant from a `mutation_test` xunit report.
final class MutantResult {
  /// Repo-relative source path the mutant was written into.
  final String file;

  /// The mutation_test mutator name, e.g. `builtin.op.leq`.
  final String mutator;

  /// The mutated line, when the report carries it.
  final int? line;

  final bool killed;
  final bool excluded;
  final String detail;

  const MutantResult({
    required this.file,
    required this.mutator,
    required this.killed,
    this.line,
    this.excluded = false,
    this.detail = '',
  });

  bool get survived => !killed && !excluded;

  String get location => line == null ? file : '$file:$line';

  @override
  String toString() =>
      '$location $mutator${detail.isEmpty ? '' : ' — $detail'}';
}

/// The graded verdict over one sweep.
///
/// One model for every repo: a sweep is green only when every mutant in the
/// report is killed and every scoped file produced mutants. A scoped file with
/// zero mutants is the failure mode a file-count partition hides — the shard
/// looks clean because nothing ran.
final class MutationGrade {
  final List<MutantResult> mutants;

  /// Scoped files that produced no mutant at all.
  final List<String> zeroMutantFiles;

  const MutationGrade({
    required this.mutants,
    this.zeroMutantFiles = const <String>[],
  });

  /// Parses a `mutation_test` xunit report.
  ///
  /// Tolerant on purpose: the report carries `testcase` elements whose
  /// `classname` is the swept file and whose `name` is the mutant. The child
  /// element is the verdict, and `mutation_test` writes exactly three:
  ///
  ///   * `<failure type="undetected">` — the tests passed anyway: survived.
  ///   * `<error type="timeout">` — the test command hung: **not** killed. A
  ///     hung command proves nothing about the mutant, and grading it as a kill
  ///     would make every future per-mutant timeout a silent pass.
  ///   * `<error type="not covered by tests">` — no test executes the line: not
  ///     killed either. This is the quieter half of the same bug: a file whose
  ///     tests are absent from the graded command used to grade 100% killed.
  ///
  /// A bare `testcase` is a kill; a `skipped` child means excluded by a proof.
  factory MutationGrade.parse(String xunitXml) {
    final XmlDocument document;
    try {
      document = XmlDocument.parse(xunitXml);
    } on XmlException catch (error) {
      // A truncated report is a gate-configuration error, not a green sweep:
      // grade nothing rather than reporting zero survivors.
      throw FormatException(
        'the mutation_test report is not valid XML: $error',
      );
    }
    final mutants = <MutantResult>[];
    for (final testcase in document.findAllElements('testcase')) {
      final className = testcase.getAttribute('classname') ?? '';
      final name = testcase.getAttribute('name') ?? '';
      final failure = testcase.findElements('failure').firstOrNull;
      final error = testcase.findElements('error').firstOrNull;
      final skipped = testcase.findElements('skipped').isNotEmpty;
      // A timeout or an uncovered line carries an `error`, not a `failure`, and
      // both mean "this mutant was not shown to be killed".
      final verdict = failure ?? error;
      // A mutation_test xunit testcase is named `Line12_<mutator>_<n>` and its
      // classname is the swept file. Older reports carried the line in the
      // classname (`file:12`), so both are read; the name wins when present.
      final classNameMatch = RegExp(r':(\d+)(?::\d+)?$').firstMatch(className);
      final file = classNameMatch == null
          ? className
          : className.substring(
              0,
              className.length - classNameMatch.group(0)!.length,
            );
      final nameMatch = RegExp(r'^Line(\d+)_').firstMatch(name);
      final line = nameMatch != null
          ? int.parse(nameMatch.group(1)!)
          : classNameMatch == null
          ? null
          : int.parse(classNameMatch.group(1)!);
      mutants.add(
        MutantResult(
          file: file,
          mutator: name,
          line: line,
          killed: verdict == null && !skipped,
          excluded: skipped,
          detail: verdict == null
              ? ''
              : [
                  if (verdict.getAttribute('message') case final String message)
                    message,
                  verdict.innerText,
                ].join(' — ').trim(),
        ),
      );
    }
    mutants.sort((MutantResult a, MutantResult b) {
      final byFile = a.file.compareTo(b.file);
      if (byFile != 0) return byFile;
      return (a.line ?? 0).compareTo(b.line ?? 0);
    });
    return MutationGrade(mutants: mutants);
  }

  /// Attaches the scoped files that the report never mentions.
  MutationGrade withScope(Iterable<String> scopeFiles) {
    final reported = mutants.map((MutantResult m) => m.file).toSet();
    final missing = <String>[
      for (final file in scopeFiles)
        if (!reported.contains(file)) file,
    ]..sort();
    return MutationGrade(mutants: mutants, zeroMutantFiles: missing);
  }

  List<MutantResult> get survivors =>
      mutants.where((MutantResult m) => m.survived).toList(growable: false);

  int get killedCount => mutants.where((MutantResult m) => m.killed).length;

  int get excludedCount => mutants.where((MutantResult m) => m.excluded).length;

  bool get passed => survivors.isEmpty && zeroMutantFiles.isEmpty;

  /// Per-file survivor counts, worst first — the list a shard budget is sized
  /// from.
  List<MapEntry<String, int>> get survivorMassByFile {
    final counts = <String, int>{};
    for (final survivor in survivors) {
      counts[survivor.file] = (counts[survivor.file] ?? 0) + 1;
    }
    final entries = counts.entries.toList()
      ..sort((MapEntry<String, int> a, MapEntry<String, int> b) {
        final delta = b.value - a.value;
        return delta != 0 ? delta : a.key.compareTo(b.key);
      });
    return entries;
  }

  /// The human report. `strict` promotes the "nothing ran" cases from a warning
  /// to a failure line.
  List<String> describe({bool strict = false}) {
    final lines = <String>[
      'mutants: ${mutants.length} '
          '($killedCount killed, $excludedCount excluded by proof, '
          '${survivors.length} survived)',
    ];
    for (final entry in survivorMassByFile) {
      lines.add('survivor  ${entry.key}: ${entry.value}');
    }
    for (final survivor in survivors) {
      lines.add('survived  $survivor');
    }
    if (zeroMutantFiles.isNotEmpty) {
      lines.add(
        '${strict ? 'missing' : 'warning'}: '
        '${zeroMutantFiles.length} scoped file(s) produced no mutant',
      );
      for (final file in zeroMutantFiles) {
        lines.add('  $file');
      }
    }
    lines.add(passed ? 'mutation_gate: pass' : 'mutation_gate: FAIL');
    return lines;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'passed': passed,
    'total': mutants.length,
    'killed': killedCount,
    'excluded': excludedCount,
    'survived': survivors.length,
    'zeroMutantFiles': zeroMutantFiles,
    'survivors': <Map<String, Object?>>[
      for (final survivor in survivors)
        <String, Object?>{
          'file': survivor.file,
          'line': survivor.line,
          'mutator': survivor.mutator,
        },
    ],
  };
}
