part of '../gate_command.dart';

extension GateCommandRun1 on GateCommand {
  /// Parses mutant rows, or null when the document is not a report at all.
  MutationGrade? _tryRows(String source) {
    try {
      return MutationGrade.parse(source);
    } on FormatException {
      return null;
    }
  }
}

/// The HTML completeness report a sweep writes beside its xunit sibling.
String? _siblingHtmlReport(String? reportPath) => reportPath == null
    ? null
    : '${File(reportPath).parent.path}/mutation-test-report.html';

extension GateCommandRun2 on GateCommand {
  /// Scoped files the HTML completeness evidence does not account for.
  ///
  /// Only a `0 / 0` row is evidence: it proves the sweep covered the file and
  /// found nothing to mutate. A row with counts means the file *was* mutated,
  /// so the xunit report owes its mutants — HTML cannot waive that.
  List<String> _zeroMutantUncovered(String? evidencePath, List<String> files) {
    if (evidencePath == null || !File(evidencePath).existsSync()) {
      return files;
    }
    final zeroRows = _zeroMutantRows(File(evidencePath).readAsStringSync());
    return <String>[
      for (final file in files)
        if (!zeroRows.contains(file)) file,
    ];
  }
}

/// The file rows of a `mutation_test` HTML report that record `0 / 0`.
///
/// Each file row spans several lines and nests its own detection-rate table,
/// so row depth is tracked: the nested `</tr>` must not end the file row
/// before its counts are read.
Set<String> _zeroMutantRows(String html) {
  final zero = <String>{};
  String? current;
  var depth = 0;
  for (final line in html.split('\n')) {
    if (line.contains('class="FileLink"')) {
      final match = RegExp(r'<a [^>]*>(.*?)</a>').firstMatch(line);
      current = match?.group(1);
      depth = 1;
      if (current != null && line.contains('0 / 0')) zero.add(current);
      continue;
    }
    if (depth > 0) {
      if (current != null && line.contains('0 / 0')) zero.add(current);
      depth += '<tr'.allMatches(line).length;
      depth -= '</tr>'.allMatches(line).length;
      if (depth <= 0) {
        depth = 0;
        current = null;
      }
    }
  }
  return zero;
}

extension GateCommandRun3 on GateCommand {
  /// Scoped files the report never mentions.
  ///
  /// A file is covered when the xunit report carries its `classname`, or when
  /// the HTML evidence records a `0 / 0` row for it — the same pair the sweep
  /// writes, graded the way the sweep means it.
  List<String> _uncoveredFiles(
    String source,
    List<String> scopeFiles,
    String? evidencePath,
  ) {
    final rows = _tryRows(source);
    if (rows == null) {
      return scopeFiles;
    }
    final zeroRows = evidencePath != null && File(evidencePath).existsSync()
        ? _zeroMutantRows(File(evidencePath).readAsStringSync())
        : const <String>{};
    return <String>[
      for (final file in rows.withScope(scopeFiles).zeroMutantFiles)
        if (!zeroRows.contains(file)) file,
    ];
  }
}

int _exitCode(
  MutationGrade grade, {
  required bool strict,
  int minKillRate = 100,
}) {
  if (GateCommand.gradeKillRate(grade) < minKillRate) {
    return 1;
  }
  if (strict && grade.zeroMutantFiles.isNotEmpty) {
    return 1;
  }
  return 0;
}

extension GateCommandRun4 on GateCommand {
  Future<int> _sweepAndGrade(
    ArgResults options,
    MutationScope scope,
    String configPath,
    List<String> scopeFiles,
    ShardPlan plan,
    String? shardSpec,
    int minKillRate,
    int? commandTimeout,
  ) async {
    // Diff scoping: a change confined to files outside the gated library trees
    // (docs, specs, tests) needs no mutation evidence, nor does one inside a
    // tree but under an `--exclude` glob (the proof layer a declaration says is
    // mutation-intractable). A change that reaches neither is exempt; a missing
    // base ref is a configuration error — the gate cannot fail closed against
    // an unknown diff.
    final gatedPaths = _gatedLibPaths(options.multiOption('lib-path'));
    final diffExcludes = <RegExp>[
      for (final glob in options.multiOption('exclude'))
        MutationScope.globToRegExp(glob),
    ];
    final requireReport = options.flag('require-report');
    final base = options.option('base');
    if (base != null) {
      final head = options.option('head')!;
      final changed = await _changedFiles(base, head);
      if (changed == null) {
        stderr.writeln(
          'mutation_gate: FAIL — git diff $base..$head failed (invalid base '
          'ref?)',
        );
        return 2;
      }
      final touched =
          changed
              .where((String path) => gatedPaths.any(path.startsWith))
              .where(
                (String path) =>
                    !diffExcludes.any((RegExp rx) => rx.hasMatch(path)),
              )
              .toList()
            ..sort();
      // `--require-report` is the caller forcing verification: a diff that
      // reaches nothing gated still has to produce the evidence it committed.
      if (touched.isEmpty && !requireReport) {
        log(
          'mutation_gate: SKIPPED: diff touches no scoped files '
          '($base..$head outside ${gatedPaths.join(', ')})',
        );
        return 0;
      }
    }

    var shardFiles = scopeFiles;
    var effectiveConfig = configPath;
    final runConfig = options.option('run');
    if (runConfig != null) {
      if (options.option('report') != null) {
        return _usage(
          '--run sweeps; --report grades an existing sweep — pass one',
        );
      }
      effectiveConfig = runConfig;
      if (commandTimeout != null) {
        // The caller supplied a manifest; honour the bound on a copy rather
        // than editing a file this run does not own.
        final outDir = options.option('out') ?? 'mutation-out';
        final patched = File('$outDir/command-timeout-scope.xml')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(
            ShardPlan.withCommandTimeout(
              File(runConfig).readAsStringSync(),
              commandTimeout,
            ),
          );
        effectiveConfig = patched.path;
        log(
          'mutation_gate: command timeout ${commandTimeout}s applied to '
          '${patched.path}',
        );
      }
    }
    if (shardSpec != null) {
      final (index, _) = _tryShardSpec(shardSpec)!;
      shardFiles = plan.shards[index];
      if (shardFiles.isEmpty) {
        // A slice can legitimately own nothing when the scope is smaller than
        // the shard count: it passes with zero evidence, loudly.
        log('mutation_gate: shard $shardSpec owns no files — 0/0 evidence');
        return 0;
      }
      final shardDir = Directory(options.option('out')!)
        ..createSync(recursive: true);
      final shardConfig = File('${shardDir.path}/shard-scope.xml')
        ..writeAsStringSync(
          plan.emitConfig(
            scope: scope,
            shardIndex: index,
            commandTimeout: commandTimeout,
          ),
        );
      effectiveConfig = shardConfig.path;
    }

    final reportPath = options.option('report');
    // Federated routing: every mutant runs its OWN package's test command in
    // that package's directory. Grading the root suite for a sub-package mutant
    // reports a survivor that is only an import the root suite never had.
    if (scope.packages.isNotEmpty &&
        runConfig != null &&
        reportPath == null &&
        shardSpec == null) {
      return await _guarded(
            () => _runPackages(
              scope: scope,
              configPath: effectiveConfig,
              files: shardFiles,
              outDir: options.option('out')!,
              minKillRate: minKillRate,
              json: options.flag('json'),
            ),
          ) ??
          2;
    }
    if (reportPath == null && options.flag('require-report')) {
      stderr.writeln(
        'mutation_gate: FAIL — no mutation report was supplied '
        '(--require-report)',
      );
      return 1;
    }

    String? source;
    if (reportPath != null) {
      final report = File(reportPath);
      if (!report.existsSync()) {
        stderr.writeln(
          'mutation_gate: FAIL — no mutation report at $reportPath '
          '(the change reaches the mutation scope, so its evidence is owed).',
        );
        return 1;
      }
      source = report.readAsStringSync();
    } else {
      final outDir = options.option('out')!;
      final exitCode = await _guarded(
        () => sweepRunner(effectiveConfig, outDir, '.'),
      );
      if (exitCode == null) return 2;
      final report = GateCommand._findReport(outDir);
      if (report == null) {
        stderr.writeln(
          'mutation_gate: the sweep exited $exitCode and wrote no xunit report '
          'under $outDir',
        );
        return 2;
      }
      source = report.readAsStringSync();
    }

    // A mutation_test report carries suite TOTALS (`tests` / `failures` /
    // `errors`) and is graded on them: they are the same numbers the report's
    // own summary prints, summed across every mutator rule. A fixture report
    // without totals is graded row by row instead, which is what the emission
    // tests in this package use.
    EvidenceGrade? evidence;
    try {
      evidence = EvidenceGrade.parse(source);
    } on FormatException {
      evidence = null;
    }

    final marker = options.option('head-marker');
    if (marker != null) {
      final markerFile = File(marker);
      final expected = await _headSha();
      if (!markerFile.existsSync()) {
        stderr.writeln(
          'mutation_gate: FAIL — mutation run marker is missing at $marker',
        );
        return 1;
      }
      if (expected == null ||
          markerFile.readAsStringSync().trim() != expected) {
        stderr.writeln(
          'mutation_gate: FAIL — the report does not match HEAD (marker '
          '${markerFile.readAsStringSync().trim()} vs $expected)',
        );
        return 1;
      }
    }

    if (evidence != null) {
      if (options.flag('allow-zero-mutants') && evidence.isEmpty) {
        final evidencePath = options.option('zero-mutant-evidence');
        final uncovered = _zeroMutantUncovered(evidencePath, shardFiles);
        if (uncovered.isEmpty) {
          log(
            'mutation_gate: pass — the scope owns only zero-mutant files, with '
            'completeness evidence for each',
          );
          return 0;
        }
        stderr.writeln(
          'mutation_gate: FAIL — the report records 0 mutants and the evidence '
          'does not account for:',
        );
        for (final file in uncovered) {
          stderr.writeln('    $file');
        }
        return 1;
      }
      if (options.flag('require-cover')) {
        final missing = _uncoveredFiles(
          source,
          shardFiles,
          options.option('zero-mutant-evidence') ??
              _siblingHtmlReport(reportPath),
        );
        if (missing.isNotEmpty) {
          stderr.writeln(
            'mutation_gate: FAIL — the report does not include every scoped '
            'source file:',
          );
          for (final file in missing) {
            stderr.writeln('    $file');
          }
          return 1;
        }
      }
      if (options.flag('json')) {
        log(const JsonEncoder.withIndent('  ').convert(evidence.toJson()));
      } else {
        for (final line in evidence.describe()) {
          log(line);
        }
        if (!evidence.passed) {
          final rows = _tryRows(source);
          for (final survivor
              in rows?.survivors.take(20) ?? const <MutantResult>[]) {
            log('survived  $survivor');
          }
        }
      }
      if (evidence.tests == 0) {
        return evidence.passed ? 0 : 1;
      }
      final rate = GateCommand.killRate(evidence.tests, evidence.notKilled);
      if (rate < minKillRate) {
        stderr.writeln(
          'mutation_gate: FAIL — kill rate $rate% is below the '
          '--min-kill-rate floor of $minKillRate%',
        );
        return 1;
      }
      return 0;
    }

    final grade = _tryRows(source);
    if (grade == null) {
      stderr.writeln(
        'mutation_gate: $reportPath is not a mutation_test report (no suite '
        'totals and no mutant testcases)',
      );
      return 2;
    }
    final graded = grade.withScope(shardFiles);
    if (options.flag('json')) {
      log(const JsonEncoder.withIndent('  ').convert(graded.toJson()));
    } else {
      for (final line in graded.describe(strict: options.flag('strict'))) {
        log(line);
      }
    }
    return _exitCode(
      graded,
      strict: options.flag('strict'),
      minKillRate: minKillRate,
    );
  }
}
