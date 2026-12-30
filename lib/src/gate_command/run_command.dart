part of '../gate_command.dart';

extension _GateCommandRun1 on GateCommand {
  /// Parses mutant rows, or null when the document is not a report at all.
  MutationGrade? _tryRows(String source) {
    try {
      return MutationGrade.parse(source);
    } on FormatException {
      return null;
    }
  }
}

/// The explicit `<file>` entries of [configPath], or [fallback] when the
/// document cannot be read or names none.
///
/// A config the caller handed us (`--run`) is the authority on what its sweep
/// reaches; the scope's entry list is only the fallback for a path that is not
/// there yet.
List<String> _manifestEntries(
  String configPath,
  String root, {
  required List<String> fallback,
}) {
  final file = File(_rooted(root, configPath));
  if (!file.existsSync()) return fallback;
  try {
    final entries = MutationScope.parse(file.readAsStringSync()).explicitFiles;
    return entries.isEmpty ? fallback : entries;
  } on FormatException {
    return fallback;
  }
}

extension _GateCommandRun4 on GateCommand {
  Future<int> _sweepAndGrade(
    ArgResults options,
    MutationScope scope,
    String configPath,
    List<String> scopeFiles,
    ShardPlan plan,
    String? shardSpec,
    int minKillRate,
    int? commandTimeout,
    String root,
    List<String> engineArgs,
    MutationWeights? weights,
  ) async {
    // Local automation is changed-scope by default (see _localScope): the
    // refusal is checked immediately before a sweep starts, never before an
    // early verdict, so a diff that touches nothing gated, a usage error or a
    // missing report is answered as it always was.
    final (changedSlice, needsLocalConsent) = _localScope(
      options,
      engineArgs: engineArgs,
      injectedSweep: _injectedSweep,
      hostedCi: hostedCi,
    );
    final reportPath = options.option('report');
    // Injected seam as-is; else authorize the child engine (issue #104).
    final childArgs = _injectedSweep
        ? engineArgs
        : _changedSliceEngineArgs(
            engineArgs,
            changedSlice: changedSlice,
            hostedCi: hostedCi,
          );
    Future<int> sweep(String config, String out, String package) =>
        childArgs.isEmpty
        ? sweepRunner(config, out, package)
        : _sweep(config, out, package, engineArgs: childArgs);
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
    // With --changed-only the slice already made this decision (and it can be
    // a promotion, which touches no source at all): the plain diff gate would
    // answer "nothing changed" for a manifest edit. Skip it there.
    if (base != null && !options.flag('changed-only')) {
      final head = options.option('head')!;
      final changed = await _changedFiles(base, head, root);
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
        _logSkip(
          options,
          'diff touches no scoped files '
          '($base..$head outside ${gatedPaths.join(', ')})',
        );
        return 0;
      }
    }

    var shardFiles = scopeFiles;
    var effectiveConfig = configPath;
    // The spelling of the config this invocation sweeps, and the directory the
    // engine must run in for it. A manifest that reaches into a sibling package
    // is re-rooted (see [ScopeNamespace]); one that does not is swept exactly
    // where it always was.
    var namespace = ScopeNamespace.of(root, scopeFiles);
    var sweepRoot = root;
    var configTranslated = false;
    final runConfig = options.option('run');
    if (runConfig != null) {
      if (reportPath != null) {
        return _usage(
          '--run sweeps; --report grades an existing sweep — pass one',
        );
      }
      effectiveConfig = runConfig;
      // The caller's manifest is the authority on what its sweep reaches, so
      // its own namespace decides whether (and how) it is re-rooted. Deriving
      // one here and discarding it let the scope-based block below re-spell a
      // package-only run config with the scope's namespace, or leave a
      // sibling-reaching one untranslated when the scope stayed inside.
      namespace = ScopeNamespace.of(
        root,
        _manifestEntries(runConfig, root, fallback: scopeFiles),
      );
      if (namespace.translated) {
        final translated =
            File(
                _rooted(root, '${options.option('out')!}/translated-scope.xml'),
              )
              ..parent.createSync(recursive: true)
              ..writeAsStringSync(
                namespace.translateManifest(
                  File(_rooted(root, effectiveConfig)).readAsStringSync(),
                ),
              );
        effectiveConfig = translated.path;
        sweepRoot = namespace.sweepRoot;
        configTranslated = true;
      }
    }
    if (changedSlice && reportPath == null && shardSpec == null) {
      // The sweep mutates the manifest it is handed, so the slice has to BE
      // the manifest: sweeping the full scope and grading a slice would pay
      // the scope's wall time for the diff's answer.
      namespace = ScopeNamespace.of(root, scopeFiles);
      final subset =
          File(_rooted(root, '${options.option('out')!}/changed-scope.xml'))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync(
              namespace.translateManifest(_routedSubset(scope, scopeFiles)),
            );
      effectiveConfig = subset.path;
      sweepRoot = namespace.sweepRoot;
      configTranslated = true;
      if (!options.flag('json')) {
        log(
          'mutation_gate: changed-only slice: ${scopeFiles.length} file(s) -> '
          '${subset.path}',
        );
      }
    }
    if (runConfig != null && commandTimeout != null) {
      // The caller supplied a manifest; honour the bound on a copy rather
      // than editing a file this run does not own.
      final outDir = options.option('out') ?? 'mutation-out';
      final patched = File(_rooted(root, '$outDir/command-timeout-scope.xml'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          ShardPlan.withCommandTimeout(
            File(_rooted(root, effectiveConfig)).readAsStringSync(),
            commandTimeout,
          ),
        );
      effectiveConfig = patched.path;
      if (!options.flag('json')) {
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
        _logSkip(options, 'shard $shardSpec owns no files');
        return 0;
      }
      // The run shard must be the manifest the emitter writes: anchored at the
      // manifest's own directory and namespaced on the full scope, so the two
      // agree on sweepRoot even when only one shard holds a sibling entry.
      final shardNamespace = ScopeNamespace.of(
        _manifestDirectory(root, configPath),
        scopeFiles,
      );
      namespace = shardNamespace;
      final shardDir = Directory(_rooted(root, options.option('out')!))
        ..createSync(recursive: true);
      final shardConfig = File('${shardDir.path}/shard-scope.xml')
        ..writeAsStringSync(
          shardNamespace.translateManifest(
            plan.emitConfig(
              scope: scope,
              shardIndex: index,
              commandTimeout: commandTimeout,
            ),
          ),
        );
      effectiveConfig = shardConfig.path;
      sweepRoot = namespace.sweepRoot;
      configTranslated = true;
    }
    // The manifest itself (or the caller's --run config) may be the thing the
    // engine refuses to load. Re-root it like an emitted shard, into the output
    // directory, so the source document is never rewritten. Every entry of the
    // document is consulted, not only the admitted ones: an excluded sibling
    // still sits in the config the engine parses.
    // Only the scope's own manifest is re-rooted here: a --run config was
    // already read against its own namespace above, and re-spelling it with
    // the scope's would translate a document the scope does not describe.
    if (runConfig == null && !configTranslated && reportPath == null) {
      final entries = scope.explicitFiles.isNotEmpty
          ? scope.explicitFiles
          : scopeFiles;
      final sweepNamespace = ScopeNamespace.of(root, entries);
      if (sweepNamespace.translated) {
        namespace = sweepNamespace;
        final translated =
            File(
                _rooted(root, '${options.option('out')!}/translated-scope.xml'),
              )
              ..parent.createSync(recursive: true)
              ..writeAsStringSync(
                namespace.translateManifest(
                  File(_rooted(root, effectiveConfig)).readAsStringSync(),
                ),
              );
        effectiveConfig = translated.path;
        sweepRoot = namespace.sweepRoot;
      }
    }

    // --require-report demands a report while --run sweeps instead of grading
    // one, so this is answered BEFORE the federated branch below, which
    // sweeps: a changed slice that fell back to the full scope (an empty diff
    // with --require-report) would otherwise sweep every package locally
    // without consent.
    if (reportPath == null && options.flag('require-report')) {
      stderr.writeln(
        'mutation_gate: FAIL — no mutation report was supplied '
        '(--require-report)',
      );
      return 1;
    }

    // Federated routing: every mutant runs its OWN package's test command in
    // that package's directory. Grading the root suite for a sub-package mutant
    // reports a survivor that is only an import the root suite never had.
    if (scope.packages.isNotEmpty &&
        runConfig != null &&
        reportPath == null &&
        shardSpec == null) {
      return await _runFederated(
        scope: scope,
        configPath: effectiveConfig,
        shardFiles: shardFiles,
        outDir: options.option('out')!,
        minKillRate: minKillRate,
        json: options.flag('json'),
        failFast: options.flag('fail-fast'),
        strict: options.flag('strict'),
        weights: weights,
        commandTimeout: commandTimeout,
        root: root,
        sweep: sweep,
        needsLocalConsent: needsLocalConsent,
      );
    }

    String? source;
    JsonMutationReport? structured;
    if (reportPath != null) {
      final report = File(_rooted(root, reportPath));
      if (!report.existsSync()) {
        stderr.writeln(
          'mutation_gate: FAIL — no mutation report at $reportPath '
          '(the change reaches the mutation scope, so its evidence is owed).',
        );
        return 1;
      }
      final text = report.readAsStringSync();
      // A JSON document is the structured report whatever the file is called;
      // anything else is the xunit report the gate has always graded.
      if (text.trimLeft().startsWith('{')) {
        structured = JsonMutationReport.parse(text, origin: report.path);
      } else {
        source = text;
      }
    } else {
      if (needsLocalConsent) {
        stderr.writeln('mutation_gate: $_localFullRefusal');
        return 2;
      }
      final outDir = _rooted(root, options.option('out')!);
      final exitCode = await _guarded(
        () => sweep(effectiveConfig, outDir, sweepRoot),
        root: root,
      );
      if (exitCode == null) return 2;
      final jsonReport = _findJsonReport(outDir);
      if (jsonReport != null) {
        structured = JsonMutationReport.parse(
          jsonReport.readAsStringSync(),
          origin: jsonReport.path,
        );
      } else {
        final report = _findReport(outDir);
        if (report == null) {
          stderr.writeln(
            'mutation_gate: the sweep exited $exitCode and wrote no xunit report '
            'under $outDir',
          );
          return 2;
        }
        source = report.readAsStringSync();
      }
    }

    // The structured report is the first-class source when the engine wrote
    // one: it carries every mutant's verdict and every swept file, so the
    // suite totals and the HTML completeness scrape are not consulted. The
    // HEAD pin runs before either source is graded: a stale report must not
    // grade a fresh commit whichever shape it is written in.
    final marker = options.option('head-marker');
    if (marker != null) {
      final markerFile = File(_rooted(root, marker));
      final expected = await _headSha(root);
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

    // Issue #93/#120: completed < planned is INCOMPLETE (exit 3); planned mass
    // honors <lines> whitelists and completed > planned counts as complete.
    final planned = plannedMutantsForManifest(
      reportPath != null ? configPath : effectiveConfig,
      root,
      shardFiles,
      weights,
    );

    if (structured != null) {
      // The report is written in the sweep's spelling; the scope and the
      // verdict are read in the manifest's.
      return _gradeStructured(
        options,
        namespace.mapReport(structured),
        shardFiles,
        minKillRate,
        root,
        planned,
      );
    }

    // The structured branch returned above, so an xunit document is the only
    // source left.
    final xunit = source;
    if (xunit == null) {
      stderr.writeln('mutation_gate: FAIL — no mutation report was read');
      return 2;
    }

    // A mutation_test report carries suite TOTALS (`tests` / `failures` /
    // `errors`) and is graded on them: they are the same numbers the report's
    // own summary prints, summed across every mutator rule. A fixture report
    // without totals is graded row by row instead, which is what the emission
    // tests in this package use.
    EvidenceGrade? evidence;
    try {
      evidence = EvidenceGrade.parse(xunit);
    } on FormatException catch (error) {
      // A report that declares suite totals but cannot be read is malformed
      // evidence, never a row-graded pass: its rows are valid-looking by
      // construction, and grading them green is how a corrupted report slips
      // through. Only a report with no totals at all falls back to rows (the
      // emission fixtures).
      if (_declaresSuiteTotals(xunit)) {
        stderr.writeln('mutation_gate: FAIL — ${error.message}');
        return 2;
      }
      evidence = null;
    }

    if (evidence != null) {
      final json = options.flag('json');
      final inc = _exitOptions(planned, evidence.tests, json: json, log: log);
      if (inc != 0) return inc;
      if (options.flag('allow-zero-mutants') && evidence.isEmpty) {
        final rawEvidence = options.option('zero-mutant-evidence');
        final evidencePath = rawEvidence == null
            ? null
            : _rooted(root, rawEvidence);
        final uncovered = _zeroMutantUncovered(
          evidencePath,
          shardFiles,
          namespace: namespace,
        );
        if (uncovered.isEmpty) {
          if (options.flag('json')) {
            _logJson(<String, Object?>{
              'passed': true,
              'total': 0,
              'killed': 0,
              'undetected': 0,
              'blocked': 0,
              'allowZeroMutants': true,
            });
          } else {
            log(
              'mutation_gate: pass — the scope owns only zero-mutant files, with '
              'completeness evidence for each',
            );
          }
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
        final rawEvidence = options.option('zero-mutant-evidence');
        final missing = _uncoveredFiles(
          xunit,
          shardFiles,
          rawEvidence != null
              ? _rooted(root, rawEvidence)
              : _siblingHtmlReport(
                  reportPath == null ? null : _rooted(root, reportPath),
                ),
          namespace: namespace,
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
      }
      if (!evidence.passed) {
        final rate = GateCommand.killRate(evidence.tests, evidence.notKilled);
        final parsedRows = _tryRows(xunit);
        final rows = parsedRows == null ? null : namespace.mapGrade(parsedRows);
        // A pass under a floor below 100 leaves no artifact and no excerpt: a
        // stale mutation-survivors.json reads as a failure to scripts, and
        // the gate itself is green.
        if (rows != null && rate < minKillRate) {
          writeSurvivorsArtifact(
            root: root,
            out: options.option('out')!,
            total: evidence.tests,
            notKilled: evidence.notKilled,
            survivors: rows.survivors,
            log: log,
            json: options.flag('json'),
          );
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

    final parsedGrade = _tryRows(xunit);
    if (parsedGrade == null) {
      stderr.writeln(
        'mutation_gate: $reportPath is not a mutation_test report (no suite '
        'totals and no mutant testcases)',
      );
      return 2;
    }
    final graded = namespace.mapGrade(parsedGrade).withScope(shardFiles);
    // require-cover guards the fixture path too, when the caller demands it:
    // an explicitly passed --require-cover means "every scoped file must
    // appear", and a row-graded report that never mentions a scoped file
    // graded green on the covered files alone. The default (no explicit flag)
    // keeps the fixture path's row verdict: an absent file is a zero-mutant
    // file, reported and fatal under --strict only (AGENTS rule 4) — there is
    // no evidence channel on this path to excuse it with.
    if (options.wasParsed('require-cover') && options.flag('require-cover')) {
      final rawEvidence = options.option('zero-mutant-evidence');
      final missing = _uncoveredFiles(
        xunit,
        shardFiles,
        rawEvidence != null
            ? _rooted(root, rawEvidence)
            : _siblingHtmlReport(
                reportPath == null ? null : _rooted(root, reportPath),
              ),
        namespace: namespace,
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
    // No suite totals: the fixture row-grading path. A real engine report
    // carries totals (evidence path above) or is JSON (structured path in
    // _gradeStructured), both of which enforce INCOMPLETE; this fixture path
    // keeps the original row verdict.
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

/// One mutant as the JSON documents spell it.
Map<String, Object?> _mutantJson(MutantResult mutant) => <String, Object?>{
  'file': mutant.file,
  'line': mutant.line,
  'mutator': mutant.mutator,
  'detail': mutant.detail,
};

/// The grade of a run that swept no file: a measured zero-mutant run, not an
/// unmeasured one.
const MutationGrade _zeroGrade = MutationGrade(mutants: <MutantResult>[]);

extension _GateCommandRun5 on GateCommand {
  /// One JSON document on the log stream.
  ///
  /// Every `--json` path funnels through here: a machine consumer parses the
  /// output once, so several concatenated objects (one per package, say) are
  /// not a document at all.
  void _logJson(Map<String, Object?> document) =>
      log(const JsonEncoder.withIndent('  ').convert(document));

  /// The skip verdict, as JSON when the caller asked for a machine document
  /// and as prose otherwise.
  ///
  /// A skipped sweep measured zero mutants, and consumers parse the aggregate
  /// tally (`N killed` / `N survived`) out of the output: a bare skip line
  /// records the run as unmeasured (issue #80). Both shapes therefore carry
  /// the zero grade beside the skip.
  void _logSkip(ArgResults options, String reason) {
    if (options.flag('json')) {
      _logJson(<String, Object?>{
        'skipped': true,
        'reason': reason,
        ..._zeroGrade.toJson(),
      });
    } else {
      log('mutation_gate: SKIPPED: $reason');
      log(_zeroGrade.tally);
    }
  }
}
