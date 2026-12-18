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
    bool allowDirty = false,
    String packageDir = '.',
  }) async {
    // The census reads whatever report `sweepDir` holds, so a report from an
    // earlier run must be impossible to mistake for this one's. The exit code
    // cannot stand in for this check: `-d` records every mutant as Undetected,
    // so `mutation_test` exits non-zero on a *successful* census and a zero exit
    // says nothing about which run wrote the file.
    final out = Directory(sweepDir);
    if (out.existsSync()) {
      for (final entity in out.listSync()) {
        if (entity is File && entity.path.endsWith('.xml')) entity.deleteSync();
      }
    }
    final exit = await _guarded(
      () => drySweepRunner(configPath, sweepDir, packageDir),
      allowDirty: allowDirty,
    );
    if (exit == null) return 2;
    final report = _findReport(sweepDir);
    if (report == null) {
      stderr.writeln(
        'mutation_gate: the counting sweep exited $exit and wrote no report '
        'under $sweepDir',
      );
      return 2;
    }
    final grade = _tryRows(report.readAsStringSync());
    if (grade == null) {
      stderr.writeln(
        'mutation_gate: ${report.path} is not a mutation_test report, so no '
        'mass can be counted',
      );
      return 2;
    }
    final counts = <String, int>{};
    // The same census rows carry the line each mutant sits on, which is what
    // lets a budget-aware plan divide one file instead of assigning it whole.
    final lineCounts = <String, Map<int, int>>{};
    for (final mutant in grade.mutants) {
      final file = MutationScope.normalizePath(mutant.file);
      counts[file] = (counts[file] ?? 0) + 1;
      final line = mutant.line;
      if (line != null) {
        final perLine = lineCounts.putIfAbsent(file, () => <int, int>{});
        perLine[line] = (perLine[line] ?? 0) + 1;
      }
    }
    // A scoped file that produced no mutant is written as `0`, so an
    // incomplete table cannot hide behind the files that did mutate.
    for (final file in scopeFiles) {
      counts.putIfAbsent(file, () => 0);
    }
    final table = MutationWeights(counts, lineCounts);
    File(outPath).writeAsStringSync(table.encode());
    final total = counts.values.fold<int>(0, (int sum, int n) => sum + n);
    log(
      'mutation_gate: measured $total mutants across ${counts.length} '
      'file(s) -> $outPath',
    );
    return 0;
  }
}
