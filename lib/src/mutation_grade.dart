import 'dart:convert';

import 'package:xml/xml.dart';

import 'mutation_scope.dart';

import 'package:zorphy_annotation/zorphy_annotation.dart';

part 'mutation_grade.zorphy.dart';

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

  /// True when the report does not show this mutant as killed for a blocking
  /// reason (a timeout, or no test coverage) rather than a plain survival. A
  /// blocked mutant is still not killed and still counts as a survivor —
  /// `blocked` records the reason, not the verdict.
  final bool blocked;

  const MutantResult({
    required this.file,
    required this.mutator,
    required this.killed,
    this.line,
    this.excluded = false,
    this.detail = '',
    this.blocked = false,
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
          blocked: error != null,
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

  int get blockedCount => mutants.where((MutantResult m) => m.blocked).length;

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

  /// The aggregate tally line: the summary a consumer parses to record a
  /// run's mutant counts.
  ///
  /// Printed by [describe], and by the gate's skip paths so a sweep that
  /// measured zero mutants reports a measured zero instead of silence.
  String get tally =>
      'mutants: ${mutants.length} '
      '($killedCount killed, $excludedCount excluded by proof, '
      '${survivors.length} survived)';

  /// The human report. `strict` promotes the "nothing ran" cases from a warning
  /// to a failure line.
  List<String> describe({bool strict = false}) {
    final lines = <String>[tally];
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

  /// The wire document: the run summary as `--json` and the survivors
  /// artifact emit it.
  ///
  /// The codec is generated by zorphy (build.yaml); this projection maps the
  /// grade onto the generated [MutationSummary] model.
  Map<String, Object?> toWire() => MutationSummary.fromTrusted(
    passed: passed,
    total: mutants.length,
    killed: killedCount,
    excluded: excludedCount,
    blocked: blockedCount,
    survived: survivors.length,
    zeroMutantFiles: zeroMutantFiles,
    survivors: [
      for (final survivor in survivors)
        SurvivorWire.fromTrusted(
          file: survivor.file,
          line: survivor.line,
          mutator: survivor.mutator,
        ),
    ],
  ).toWire();
}

/// One survivor as the wire document spells it.
///
/// Generated by the zorphy builder (build.yaml); never hand-written.
@ZorphyValue()
abstract class $SurvivorWire {
  String get file;

  int? get line;

  String get mutator;
}

/// The run summary as `--json` and the survivors artifact emit it.
///
/// Generated by the zorphy builder (build.yaml); never hand-written.
@ZorphyValue()
abstract class $MutationSummary {
  bool get passed;

  int get total;

  int get killed;

  int get excluded;

  int get blocked;

  int get survived;

  List<String> get zeroMutantFiles;

  List<SurvivorWire> get survivors;
}

/// One structured sweep report, `mutation-test-report.json`.
///
/// `mutation_test` 1.8.1 writes xunit XML plus an HTML completeness report;
/// later engines add a JSON document beside them. When it is present it is the
/// first-class source: it names every swept file (a file that produced no
/// mutant included) and every mutant's verdict, so the gate needs neither the
/// suite totals nor an HTML scrape.
///
/// The accepted shape is the engine's own result model, one entry per file:
///
/// ```json
/// {"files": [
///   {"path": "lib/a.dart", "mutations": [
///     {"line": 3, "mutator": "builtin.op.leq", "status": "killed"},
///     {"line": 9, "mutator": "builtin.if", "status": "survived",
///      "detail": "all tests passed"}
///   ]}
/// ]}
/// ```
///
/// `status` is one of `killed`/`detected`, `survived`/`undetected`, `timeout`,
/// `notCovered` or `excluded`/`skipped`. An unknown status is a configuration
/// error, never a silent kill.
final class JsonMutationReport {
  /// The per-mutant rows, in the same model the xunit report grades into.
  final MutationGrade grade;

  /// Every file the document names, whether it produced a mutant or not.
  final Set<String> files;

  /// Mutants whose timeout or missing coverage blocks a verdict.
  final int blockedCount;

  const JsonMutationReport({
    required this.grade,
    required this.files,
    this.blockedCount = 0,
  });

  /// Parses [source]; [origin] names the document in every error raised.
  factory JsonMutationReport.parse(
    String source, {
    String origin = 'mutation-test-report.json',
  }) {
    final Object? document;
    try {
      document = jsonDecode(source);
    } on FormatException catch (error) {
      throw FormatException('$origin is not valid JSON: ${error.message}');
    }
    if (document is! Map<String, Object?>) {
      throw FormatException('$origin is not a JSON object');
    }
    final entries = document['files'];
    if (entries is! List<Object?>) {
      throw FormatException('$origin carries no "files" list');
    }
    final embedded = <MutantResult>[];
    final files = <String>{};
    var embeddedBlocked = 0;
    for (final entry in entries) {
      if (entry is! Map<String, Object?>) {
        throw FormatException('$origin: every "files" entry must be an object');
      }
      final path = entry['path'];
      if (path is! String || path.trim().isEmpty) {
        throw FormatException('$origin: a file entry carries no "path"');
      }
      final file = MutationScope.normalizePath(path.trim());
      files.add(file);
      final mutations = entry['mutations'];
      if (mutations == null) continue;
      if (mutations is! List<Object?>) {
        throw FormatException(
          '$origin: the mutations of "$file" are not a list',
        );
      }
      for (final mutation in mutations) {
        if (mutation is! Map<String, Object?>) {
          throw FormatException(
            '$origin: every mutation of "$file" must be an object',
          );
        }
        final mutant = _mutant(file, mutation, origin);
        embedded.add(mutant);
        if (_isBlocked(mutation)) embeddedBlocked += 1;
      }
    }
    // One shape is the report: a document that carries the published
    // top-level list AND per-file mutations (a transitional engine, or a
    // hand-merged report) would otherwise count every mutant twice.
    final mutants = <MutantResult>[];
    var blockedCount = 0;
    final publishedMutants = document['mutants'];
    if (publishedMutants != null) {
      if (publishedMutants is! List<Object?>) {
        throw FormatException('$origin: "mutants" is not a list');
      }
      for (final mutation in publishedMutants) {
        if (mutation is! Map<String, Object?>) {
          throw FormatException('$origin: every mutant must be an object');
        }
        final path = mutation['file'];
        if (path is! String || path.trim().isEmpty) {
          throw FormatException('$origin: a mutant carries no "file"');
        }
        final file = MutationScope.normalizePath(path.trim());
        files.add(file);
        mutants.add(
          _mutant(file, <String, Object?>{
            ...mutation,
            'mutator': mutation['ruleId'] ?? mutation['mutator'],
          }, origin),
        );
        if (_isBlocked(mutation)) blockedCount += 1;
      }
    } else {
      mutants.addAll(embedded);
      blockedCount = embeddedBlocked;
    }
    mutants.sort((MutantResult a, MutantResult b) {
      final byFile = a.file.compareTo(b.file);
      if (byFile != 0) return byFile;
      return (a.line ?? 0).compareTo(b.line ?? 0);
    });
    return JsonMutationReport(
      grade: MutationGrade(mutants: mutants),
      files: files,
      blockedCount: blockedCount,
    );
  }

  static bool _isBlocked(Map<String, Object?> entry) {
    final status = entry['status'];
    if (status is! String) return false;
    final normalized = status.replaceAll(RegExp(r'[-_]'), '').toLowerCase();
    return normalized == 'timeout' || normalized == 'notcovered';
  }

  /// One mutation [entry] of [file], with its verdict read from `status`.
  static MutantResult _mutant(
    String file,
    Map<String, Object?> entry,
    String origin,
  ) {
    final rawStatus = entry['status'];
    if (rawStatus is! String) {
      throw FormatException('$origin: a mutant of "$file" carries no status');
    }
    final status = rawStatus.replaceAll(RegExp(r'[-_]'), '').toLowerCase();
    final bool killed;
    final bool excluded;
    switch (status) {
      case 'killed' || 'detected':
        killed = true;
        excluded = false;
      case 'survived' || 'undetected' || 'timeout' || 'notcovered':
        killed = false;
        excluded = false;
      case 'excluded' || 'skipped':
        killed = false;
        excluded = true;
      default:
        throw FormatException(
          '$origin: unknown mutant status "$rawStatus" in "$file"',
        );
    }
    final line = entry['line'];
    final mutator = entry['mutator'];
    final rawDetail = entry['detail'];
    final original = entry['original'];
    final mutated = entry['mutated'];
    final String detail;
    if (rawDetail is String && rawDetail.isNotEmpty) {
      detail = rawDetail;
    } else if (original is String || mutated is String) {
      // `zuraffa_mutation_test` 2.0.7+ emits original/mutated and no detail, so
      // synthesize the same 'Original line: ...\nMutation: ...' text that
      // MutationSurvey.renderOne and _mutantSpanEnd already parse — without
      // this every survivor's detail (and measured span) is empty.
      detail =
          'Original line: ${original is String ? original : ''}\n'
          'Mutation: ${mutated is String ? mutated : ''}';
    } else {
      detail = '';
    }
    return MutantResult(
      file: file,
      mutator: mutator is String && mutator.isNotEmpty ? mutator : 'mutation',
      line: line is int ? line : null,
      killed: killed,
      excluded: excluded,
      blocked: status == 'timeout' || status == 'notcovered',
      detail: detail,
    );
  }
}
