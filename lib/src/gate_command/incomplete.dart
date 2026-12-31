part of '../gate_command.dart';

/// Issue #93: exit code for a sweep that did not finish (completed <
/// planned).
///
/// Distinct from 1 (a survivor or a kill-rate floor) and 2 (a configuration
/// error) so a consumer can tell "the sweep did not finish" from "the sweep
/// found a survivor" without parsing prose. An incomplete sweep is never a
/// pass and never a kill-rate failure: the mutants that did not run are not
/// survivors, and scoring the partial total would cap a timeout as a defect.
const int exitIncomplete = 3;

/// The planned mutant count for sweeping [files] under [weights], or null when
/// the table is absent or does not cover every file.
///
/// Null means completeness cannot be decided, and the caller grades normally
/// instead of inventing a verdict from a partial sum: a file the census does
/// not cover means the table is not authoritative for this scope, and a partial
/// sum would under-count and flag a finished sweep as incomplete.
int? plannedMutants(List<String> files, MutationWeights? weights) {
  if (weights == null) return null;
  var total = 0;
  for (final file in files) {
    final mass = weights.byPath[MutationScope.normalizePath(file)];
    if (mass == null) return null;
    total += mass;
  }
  return total;
}

/// The planned mutant count for sweeping [files] under [weights], honoring
/// the `<lines begin end/>` whitelists a manifest carries per `<file>`.
///
/// When [weights] is null, or a manifest entry names a file the census does
/// not cover, completeness cannot be decided and the result is null — the
/// caller grades normally instead of inventing a verdict from a partial sum.
/// A manifest that cannot be read falls back to [plannedMutants] over
/// [files]. The whitelist is the point: a shard manifest scoping a file to
/// `<lines begin="1" end="10"/>` plans the lines in that range, not the
/// file's whole mass, so a split shard is not flagged incomplete for the
/// mutants outside its slice.
int? plannedMutantsForManifest(
  String manifestXml,
  String root,
  List<String> files,
  MutationWeights? weights,
) {
  if (weights == null) return null;
  final manifest = File(_rooted(root, manifestXml));
  if (!manifest.existsSync()) return plannedMutants(files, weights);
  try {
    final document = XmlDocument.parse(manifest.readAsStringSync());
    final filesElements = document.rootElement.findElements('files');
    if (filesElements.isEmpty) return plannedMutants(files, weights);
    var total = 0;
    for (final entry in filesElements.first.findElements('file')) {
      final path = MutationScope.normalizePath(entry.innerText.trim());
      final ranges = <MapEntry<int, int>>[];
      var malformed = false;
      for (final lines in entry.findElements('lines')) {
        final begin = lines.getAttribute('begin');
        final end = lines.getAttribute('end');
        final start = begin == null ? null : int.tryParse(begin);
        final stop = end == null ? null : int.tryParse(end);
        if (start == null || stop == null) {
          malformed = true;
          break;
        }
        ranges.add(MapEntry(start, stop));
      }
      if (malformed) return plannedMutants(files, weights);
      if (ranges.isEmpty) {
        final mass = weights.byPath[path];
        if (mass == null) return null;
        total += mass;
      } else {
        final perLine = weights.linesByPath[path];
        if (perLine == null) return null;
        for (final range in ranges) {
          for (var line = range.key; line <= range.value; line++) {
            total += perLine[line] ?? 0;
          }
        }
      }
    }
    return total;
  } on Exception {
    return plannedMutants(files, weights);
  }
}

/// The one INCOMPLETE JSON document the `--json` exit-3 paths print: a single
/// machine-readable verdict on the log stream, with the human prose kept in
/// [reason] and the missing-shard list in [missingReports] (empty for the
/// single-report path).
String _incompleteJsonDocument(
  int? planned,
  int completed,
  List<String> missingReports,
  String message,
) => const JsonEncoder.withIndent('  ').convert(<String, Object?>{
  'passed': false,
  'incomplete': true,
  'planned': planned,
  'completed': completed,
  'missingReports': missingReports,
  'reason': message,
});

/// Prints an INCOMPLETE verdict to stderr and returns [exitIncomplete] when
/// [completed] is below [planned]; returns 0 when [completed] reaches
/// [planned] or [planned] is null (cannot tell), so the caller applies the
/// normal verdict. More completed than planned is complete, not incomplete.
/// [what] names the scope (a shard, the aggregate). The trailing parameters
/// are positional together and default exactly as before the #120 fix, so
/// external callers using `incompleteExit(planned, completed, 'what')` still
/// compile; the single-report and aggregate call sites pass
/// 'the sweep'/'the report' explicitly. (The trailing parameters are positional
/// as a whole — Dart does not allow a named clause alongside an optional
/// positional list — so the #120 json/log options ride along positionally
/// with their defaults.)
///
/// With [json] and [log] both set, the exit-3 verdict also emits one JSON
/// document on the log stream before returning, so a `--json` consumer gets a
/// parseable verdict instead of zero stdout bytes. The prose still goes to
/// stderr — it is a failure-class exit (3), like every other gate FAIL line.
int incompleteExit(
  int? planned,
  int completed, [
  String what = '',
  bool json = false,
  void Function(String)? log,
]) {
  if (planned == null || completed >= planned) return 0;
  final message =
      'planned $planned mutant(s), completed $completed'
      '${what.isEmpty ? '' : ' ($what)'}: the sweep did not finish '
      '(cap/timeout/kill). A partial sweep is not a kill-rate failure and not '
      'a pass; re-run it or shard it to completion before it is graded.';
  stderr.writeln('mutation_gate: INCOMPLETE — $message');
  if (json && log != null) {
    log(_incompleteJsonDocument(planned, completed, const <String>[], message));
  }
  return exitIncomplete;
}

/// The named-options INCOMPLETE gate the CLI call sites use: the same verdict
/// and JSON emission as [incompleteExit], with named [what]/[json]/[log] so a
/// call site stays one line under the 600-line module ceiling. Private to the
/// library; delegates to the positional [incompleteExit].
int _exitOptions(
  int? planned,
  int completed, {
  String what = 'the sweep',
  bool json = false,
  void Function(String)? log,
}) => incompleteExit(planned, completed, what, json, log);

/// The INCOMPLETE gate for one grading point: the exit code to return, or 0
/// when the report is complete or completeness cannot be decided. A thin
/// positional wrapper so the call site stays one line
/// (`incompleteGate(planned, completed, 'the report')`), which keeps the
/// grading modules inside the 600-line module ceiling.
int incompleteGate(int? planned, int completed, [String what = '']) =>
    incompleteExit(planned, completed, what);

/// Writes `<root>/<out>/mutation-survivors.json` for [survivors] and prints
/// the short excerpt unless [json] is set (the machine document carries the
/// full list). Returns the artifact path.
///
/// The caller gates the call on the kill-rate floor: a sweep that passes under
/// a `--min-kill-rate` below 100 leaves no artifact, so a stale
/// `mutation-survivors.json` cannot read as a failure.
String writeSurvivorsArtifact({
  required String root,
  required String out,
  required int total,
  required int notKilled,
  required List<MutantResult> survivors,
  required void Function(String line) log,
  required bool json,
}) {
  final artifact = File(_rooted(root, '$out/mutation-survivors.json'))
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        'total': total,
        'notKilled': notKilled,
        'survivors': <Map<String, Object?>>[
          for (final survivor in survivors) _mutantJson(survivor),
        ],
      }),
    );
  if (!json) {
    for (final survivor in survivors.take(20)) {
      log('survived  ${survivor.label}');
    }
    if (survivors.length > 20) {
      log('... ${survivors.length - 20} more survivor(s) in ${artifact.path}');
    }
  }
  return artifact.path;
}

/// The structured-report INCOMPLETE gate: the exit code to return, or 0.
/// Takes the parsed grade so the call site stays one line. [json]/[log] make
/// the exit-3 path emit the JSON document before returning.
int structuredGate(
  int? planned,
  MutationGrade graded, {
  bool json = false,
  void Function(String)? log,
}) => _exitOptions(
  planned,
  graded.mutants.length,
  what: 'the report',
  json: json,
  log: log,
);

/// The sharded-aggregate verdict (issue #93).
///
/// A shard that left no report (a cap/kill before the engine wrote one) or a
/// total below the planned count is INCOMPLETE — exit 3, never a kill-rate
/// failure and never a pass. A total AT OR ABOVE the planned count with every
/// shard reporting is complete. Without a census that covers the scope
/// ([planned] == null) a shard left without a report is the plain artifact
/// failure it always was (exit 1), because incompleteness cannot be told from
/// a missing artifact; a complete aggregate under no census falls through to
/// the caller's normal evidence logic (exit 0).
///
/// [entries] are the shard directories and [aggregate] the parsed shards (its
/// `mutants` is the completed total). The verdict is prose on stderr and the
/// exit code (3 incomplete / 1 plain failure / 0 complete) is the contract;
/// with [json] and a [log], the exit-3 verdict also emits one JSON document
/// on the log stream before returning.
int aggregateIncomplete(
  Iterable<String> entries,
  int? planned,
  ShardAggregate aggregate, {
  bool json = false,
  void Function(String)? log,
}) {
  final completed = aggregate.mutants;
  final noReport = <String>[
    for (final path in entries)
      if (_findJsonReport(path) == null && _findReport(path) == null)
        path.split(Platform.pathSeparator).last,
  ];
  if (planned == null) {
    if (noReport.isEmpty) return 0;
    final names = noReport.join(' and ');
    final verb = noReport.length == 1 ? 'carries' : 'carry';
    stderr.writeln(
      'mutation_gate: FAIL — $names $verb no xunit or JSON report and the '
      'census does not cover the scope, so incompleteness cannot be told '
      'from a plain failure',
    );
    return 1;
  }
  if (completed >= planned && noReport.isEmpty) return 0;
  final message =
      'planned $planned mutant(s), completed $completed'
      '${noReport.isEmpty ? '' : ' (no report from ${noReport.join(', ')})'}: '
      'the sharded sweep did not finish (cap/timeout/kill). A partial sweep '
      'is not a kill-rate failure and not a pass; re-run or shard it to '
      'completion before it is graded.';
  stderr.writeln('mutation_gate: INCOMPLETE — $message');
  if (json && log != null) {
    log(_incompleteJsonDocument(planned, completed, noReport, message));
  }
  return exitIncomplete;
}
