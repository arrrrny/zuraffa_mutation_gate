part of '../gate_command.dart';

extension _GateCommandMeasureWeights1 on GateCommand {
  /// Counts the mutants each scoped file contributes, with `mutation_test`'s own
  /// `-d/--dry`.
  ///
  /// A sweep that grades tells you *whether* the mutants died; this tells you
  /// *how many there are*, which is what a mass-balanced partition needs. `--dry`
  /// is that census exactly: it records every mutant `Undetected` (`_runTest`
  /// returns before `system.writeFile`, so no mutated source ever reaches the
  /// tree) and runs no test command at all (`checkTests` returns on dry), while
  /// `createReport` still runs — so `-f xunit` writes the same per-file rows
  /// this reads.
  ///
  /// It is a complete count only because no coverage is loaded:
  /// `sweepArguments` passes no `--coverage`, and `_runTest` tests coverage
  /// *before* it tests `dry`, so a file with no coverage data reads as covered.
  /// Passing `--coverage` here would silently drop every uncovered mutant out of
  /// the census as `NotCovered`, leaving a table that under-counts the scope, so
  /// the flag is not harmless in this argv.
  ///
  /// The config is swept **as written**. Substituting a `true` test command for
  /// the real one measured a document nobody runs, and bought those rows for one
  /// process and one in-place source rewrite per mutant — a counting run that
  /// died half-way left a mutated source in the working tree (issue #130).
  Future<int> _measureWeights(
    List<String> scopeFiles,
    String outPath,
    String sweepDir,
    String configPath, {
    List<String> engineArgs = const <String>[],
    bool allowDirty = false,
    String packageDir = '.',
    String? root,
  }) async {
    // The census reads whatever report `sweepDir` holds, so a report from an
    // earlier run must be impossible to mistake for this one's. The exit code
    // cannot stand in for this check: `-d` records every mutant as Undetected,
    // so `mutation_test` exits non-zero on a *successful* census and a zero exit
    // says nothing about which run wrote the file.
    //
    // Manifests the gate writes into this same directory are not reports: an
    // `--auto-scope` run materializes its manifest here before the census, and
    // deleting it hands `mutation_test` a path that no longer exists.
    //
    // The cleanup runs INSIDE the guarded body (issue #52): when a consumer
    // tracks its reports in `sweepDir` (zuraffa_core commits its xunit files
    // under `mutation-out/`), deleting them first dirties the very tree the
    // guard is about to check, and the refusal path returns before the
    // `finally` restore — so the tracked evidence stayed deleted. Clean is now
    // verified before anything is deleted, and the restore puts the tracked
    // reports back.
    //
    // The report is read here too, before that restore: reading it afterwards
    // would grade the tracked report the restore just put back, which is
    // exactly the earlier-run report the cleanup exists to rule out.
    String? reportSource;
    String? reportPath;
    // Whether THIS run measured a JSON document — captured INSIDE the guarded
    // body, because the restore puts a consumer's committed (stale) census
    // back onto disk: a post-restore `_findJsonReport(sweepDir)` re-query
    // answers with the previous run's file and would flip this run's xunit
    // census into the JSON parser (MG-03).
    var isJson = false;
    // A manifest that reaches into a sibling package spells that entry with
    // `..`, which the engine refuses to load. The census runs against the same
    // document re-spelled from a `..`-free root, and its rows are mapped back
    // below so the weights stay keyed by the manifest's own entries.
    final namespace = ScopeNamespace.of(root ?? packageDir, scopeFiles);
    final exit = await _guarded(
      () async {
        final out = Directory(sweepDir);
        if (out.existsSync()) {
          for (final entity in out.listSync()) {
            if (entity is File &&
                entity.path.endsWith('.xml') &&
                !_sweepManifests.contains(entity.uri.pathSegments.last)) {
              entity.deleteSync();
            }
          }
          // The structured report is a report too: a stale one from an earlier
          // run must not be mistaken for this census' (issue #123).
          final staleJson = File('${out.path}/mutation-test-report.json');
          if (staleJson.existsSync()) staleJson.deleteSync();
        }
        var sweepConfig = configPath;
        if (namespace.translated) {
          out.createSync(recursive: true);
          sweepConfig = '${out.path}/translated-scope.xml';
          // `configPath` is root-relative, like every other `--config` read
          // (`_execute` passes it raw and the sweep resolves it against
          // `namespace.sweepRoot`), so it must be rooted here too: a bare
          // `File(configPath)` reads the process CWD instead, and `--root`
          // exists precisely to run against another checkout from anywhere.
          File(sweepConfig).writeAsStringSync(
            namespace.translateManifest(
              File(_rooted(root ?? packageDir, configPath)).readAsStringSync(),
            ),
          );
        }
        // Forwarded engine arguments reach the census child the same way they reach
        // a sweep: with none, the injected/default runner keeps the sweep it
        // was given; with any, the real dry sweep runs so they arrive.
        final code = await (engineArgs.isEmpty
            ? drySweepRunner(sweepConfig, sweepDir, namespace.sweepRoot)
            : _sweep(
                sweepConfig,
                sweepDir,
                namespace.sweepRoot,
                dry: true,
                engineArgs: engineArgs,
              ));
        final jsonReport = _findJsonReport(sweepDir);
        final report = jsonReport ?? _findReport(sweepDir);
        if (report != null) {
          isJson = jsonReport != null;
          reportPath = report.path;
          reportSource = report.readAsStringSync();
        }
        return code;
      },
      allowDirty: allowDirty,
      root: root,
    );
    if (exit == null) return 2;
    final source = reportSource;
    if (source == null) {
      stderr.writeln(
        'mutation_gate: the counting sweep exited $exit and wrote no report '
        'under $sweepDir',
      );
      return 2;
    }
    final MutationGrade grade;
    if (isJson) {
      // The structured report names every file and carries original/mutated,
      // so the census and its span math read it directly instead of waiting
      // for an xunit sibling. `source` is that document's text.
      grade = namespace.mapGrade(
        JsonMutationReport.parse(source, origin: reportPath ?? sweepDir).grade,
      );
    } else {
      final rows = _tryRows(source);
      if (rows == null) {
        stderr.writeln(
          'mutation_gate: $reportPath is not a mutation_test report, so no '
          'mass can be counted',
        );
        return 2;
      }
      grade = namespace.mapGrade(rows);
    }
    final counts = <String, int>{};
    // The same census rows carry the line each mutant sits on, which is what
    // lets a budget-aware plan divide one file instead of assigning it whole.
    final lineCounts = <String, Map<int, int>>{};
    // And how far each mutant reaches, because a `<lines>` whitelist is checked
    // against a match's start AND end: a range boundary inside one mutant
    // makes both neighbours reject it, and it is swept by no shard at all.
    final spans = <String, Map<int, int>>{};
    for (final mutant in grade.mutants) {
      final file = MutationScope.normalizePath(mutant.file);
      counts[file] = (counts[file] ?? 0) + 1;
      final line = mutant.line;
      if (line != null) {
        final perLine = lineCounts.putIfAbsent(file, () => <int, int>{});
        perLine[line] = (perLine[line] ?? 0) + 1;
        final end = _mutantSpanEnd(line, mutant.detail);
        if (end == null) {
          stderr.writeln(
            'mutation_gate: cannot tell how far the mutant at $file:$line '
            'spans (the report carries no original line), so a shard split '
            'could silently drop it: re-run --measure-weights on a report '
            'with failure details',
          );
          return 2;
        }
        final perStart = spans.putIfAbsent(file, () => <int, int>{});
        final known = perStart[line];
        if (known == null || end > known) perStart[line] = end;
      }
    }
    // A scoped file that produced no mutant is written as `0`, so an
    // incomplete table cannot hide behind the files that did mutate.
    for (final file in scopeFiles) {
      counts.putIfAbsent(file, () => 0);
    }
    final table = MutationWeights(counts, lineCounts, spans);
    File(outPath).writeAsStringSync(table.encode());
    final total = counts.values.fold<int>(0, (int sum, int n) => sum + n);
    log(
      'mutation_gate: measured $total mutants across ${counts.length} '
      'file(s) -> $outPath',
    );
    return 0;
  }

  /// The last line a mutant starting at [line] reaches, read from the report's
  /// own original-line text.
  ///
  /// `mutation_test` writes the whole matched region between
  /// `Original line: ` and the following `Mutation: ` marker, so its newline
  /// count is exactly how many lines the match spans. Null when the report
  /// carries no such text, which the caller treats as a refusal: assuming one
  /// line is how a multi-line mutant gets lost at a range boundary.
  static int? _mutantSpanEnd(int line, String detail) {
    const marker = 'Original line: ';
    final at = detail.indexOf(marker);
    if (at < 0) return null;
    final from = at + marker.length;
    // The LAST marker: an original line that itself contains the marker text
    // would otherwise shorten the span, and a shorter span is the unsafe one.
    final to = detail.lastIndexOf('\nMutation: ');
    if (to < from) return null;
    return line + '\n'.allMatches(detail.substring(from, to)).length;
  }
}
