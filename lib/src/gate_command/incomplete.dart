part of '../gate_command.dart';

/// Issue #93: exit code for a sweep that did not finish (planned !=
/// completed).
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

/// Prints an INCOMPLETE verdict to stderr and returns [exitIncomplete] when
/// [planned] and [completed] differ; returns 0 when they match or [planned]
/// is null (cannot tell), so the caller applies the normal verdict. [what]
/// optionally names the scope (a shard, the aggregate).
///
/// Positional on purpose: the call sites are one-liners
/// (`incompleteExit(planned, completed, 'the sweep')`), which keeps the
/// grading modules inside the 600-line module ceiling. The verdict goes to
/// stderr, not stdout — it is a failure-class exit (3), like every other
/// gate FAIL line — so a consumer sees it on the error stream.
int incompleteExit(int? planned, int completed, [String what = '']) {
  if (planned == null || planned == completed) return 0;
  stderr.writeln(
    'mutation_gate: INCOMPLETE — planned $planned mutant(s), completed '
    '$completed${what.isEmpty ? '' : ' ($what)'}: the sweep did not finish '
    '(cap/timeout/kill). A partial sweep is not a kill-rate failure and not '
    'a pass; re-run it or shard it to completion before it is graded.',
  );
  return exitIncomplete;
}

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
      log('survived  $survivor');
    }
    if (survivors.length > 20) {
      log('... ${survivors.length - 20} more survivor(s) in ${artifact.path}');
    }
  }
  return artifact.path;
}

/// The structured-report INCOMPLETE gate: the exit code to return, or 0.
/// Takes the parsed grade so the call site stays one line.
int structuredGate(int? planned, MutationGrade graded) =>
    incompleteExit(planned, graded.mutants.length, 'the report');

/// The sharded-aggregate verdict (issue #93).
///
/// A shard that left no report (a cap/kill before the engine wrote one) or a
/// total below the planned count is INCOMPLETE — exit 3, never a kill-rate
/// failure and never a pass. Without a census that covers the scope
/// ([planned] == null) a shard left without a report is the plain artifact
/// failure it always was (exit 1), because incompleteness cannot be told from
/// a missing artifact; a complete aggregate under no census falls through to
/// the caller's normal evidence logic (exit 0).
///
/// [entries] are the shard directories and [aggregate] the parsed shards (its
/// `mutants` is the completed total). The verdict is prose on stderr and the
/// exit code (3 incomplete / 1 plain failure / 0 complete) is the contract.
int aggregateIncomplete(
  Iterable<String> entries,
  int? planned,
  ShardAggregate aggregate,
) {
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
  if (planned == completed && noReport.isEmpty) return 0;
  stderr.writeln(
    'mutation_gate: INCOMPLETE — planned $planned mutant(s), completed '
    '$completed${noReport.isEmpty ? '' : ' (no report from '
              '${noReport.join(', ')})'}: the sharded sweep did not finish '
    '(cap/timeout/kill). A partial sweep is not a kill-rate failure and '
    'not a pass; re-run or shard it to completion before it is graded.',
  );
  return exitIncomplete;
}
