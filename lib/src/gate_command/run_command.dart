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

/// Whether [xunitXml] declares any `<testsuite tests=…>` total.
///
/// Tells "a fixture report with no totals" (graded row by row) apart from "a
/// report whose totals are malformed" (a configuration error, exit 2).
bool _declaresSuiteTotals(String xunitXml) {
  try {
    return XmlDocument.parse(xunitXml)
        .findAllElements('testsuite')
        .any((XmlElement suite) => suite.getAttribute('tests') != null);
  } on XmlException {
    return false;
  }
}

/// The HTML completeness report a sweep writes beside its xunit sibling.
String? _siblingHtmlReport(String? reportPath) => reportPath == null
    ? null
    : '${File(reportPath).parent.path}/mutation-test-report.html';

extension _GateCommandRun2 on GateCommand {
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

extension _GateCommandRun3 on GateCommand {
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
  ) async {
    // Local automation is changed-scope by default (see _localScope): the
    // refusal is checked immediately before a sweep starts, never before an
    // early verdict, so a diff that touches nothing gated, a usage error or a
    // missing report is answered as it always was.
    final (changedSlice, needsLocalConsent) = _localScope(
      options,
      engineArgs: engineArgs,
      injectedSweep: _injectedSweep,
    );
    final reportPath = options.option('report');
    // One runner for this invocation: forwarded engine arguments are a
    // process-level concern, so they go through the gate's own sweep. With
    // none forwarded, the injected runner keeps the sweep it was given.
    Future<int> sweep(String config, String out, String package) =>
        engineArgs.isEmpty
        ? sweepRunner(config, out, package)
        : _sweep(config, out, package, engineArgs: engineArgs);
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
    final runConfig = options.option('run');
    if (runConfig != null) {
      if (reportPath != null) {
        return _usage(
          '--run sweeps; --report grades an existing sweep — pass one',
        );
      }
      effectiveConfig = runConfig;
    }
    if (changedSlice && reportPath == null && shardSpec == null) {
      // The sweep mutates the manifest it is handed, so the slice has to BE
      // the manifest: sweeping the full scope and grading a slice would pay
      // the scope's wall time for the diff's answer.
      final subset =
          File(_rooted(root, '${options.option('out')!}/changed-scope.xml'))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync(scope.emitSubset(scopeFiles));
      effectiveConfig = subset.path;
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
        log('mutation_gate: shard $shardSpec owns no files — 0/0 evidence');
        return 0;
      }
      final shardDir = Directory(_rooted(root, options.option('out')!))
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
      if (needsLocalConsent) {
        stderr.writeln('mutation_gate: $_localFullRefusal');
        return 2;
      }
      return await _guarded(
            () => _runPackages(
              scope: scope,
              configPath: effectiveConfig,
              files: shardFiles,
              outDir: options.option('out')!,
              minKillRate: minKillRate,
              json: options.flag('json'),
              failFast: options.flag('fail-fast'),
              commandTimeout: commandTimeout,
              checkoutRoot: root,
              runner: sweep,
            ),
            root: root,
          ) ??
          2;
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
        () => sweep(effectiveConfig, outDir, root),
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

    if (structured != null) {
      return _gradeStructured(
        options,
        structured,
        shardFiles,
        minKillRate,
        root,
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
      if (options.flag('allow-zero-mutants') && evidence.isEmpty) {
        final rawEvidence = options.option('zero-mutant-evidence');
        final evidencePath = rawEvidence == null
            ? null
            : _rooted(root, rawEvidence);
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
        final rawEvidence = options.option('zero-mutant-evidence');
        final missing = _uncoveredFiles(
          xunit,
          shardFiles,
          rawEvidence != null
              ? _rooted(root, rawEvidence)
              : _siblingHtmlReport(
                  reportPath == null ? null : _rooted(root, reportPath),
                ),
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
        final rows = _tryRows(xunit);
        if (rows != null) {
          // The whole list, not the stdout excerpt: a survivor that scrolls
          // off the terminal is still one a fixes round must see.
          final artifact =
              File(
                  _rooted(
                    root,
                    '${options.option('out')!}/mutation-survivors.json',
                  ),
                )
                ..parent.createSync(recursive: true)
                ..writeAsStringSync(
                  const JsonEncoder.withIndent('  ').convert(<String, Object?>{
                    'total': evidence.tests,
                    'notKilled': evidence.notKilled,
                    'survivors': <Map<String, Object?>>[
                      for (final survivor in rows.survivors)
                        _mutantJson(survivor),
                    ],
                  }),
                );
          if (!options.flag('json')) {
            for (final survivor in rows.survivors.take(20)) {
              log('survived  $survivor');
            }
            if (rows.survivors.length > 20) {
              log(
                '... ${rows.survivors.length - 20} more survivor(s) in '
                '${artifact.path}',
              );
            }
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

    final grade = _tryRows(xunit);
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

/// One mutant as the JSON documents spell it.
Map<String, Object?> _mutantJson(MutantResult mutant) => <String, Object?>{
  'file': mutant.file,
  'line': mutant.line,
  'mutator': mutant.mutator,
  'detail': mutant.detail,
};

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
  void _logSkip(ArgResults options, String reason) {
    if (options.flag('json')) {
      _logJson(<String, Object?>{'skipped': true, 'reason': reason});
    } else {
      log('mutation_gate: SKIPPED: $reason');
    }
  }

  /// Lists the exclusion proofs no scoped source matches any more.
  ///
  /// An exclusion is a proof of equivalence, so one that masks nothing is
  /// stale: the mutant it was proved against is no longer excluded, or the
  /// source moved and the proof needs re-deriving. `--strict` turns that into
  /// a failure, the shape `--survey` already uses.
  int _inertExclusions(
    ArgResults options,
    MutationScope scope,
    List<String> scopeFiles,
    String root,
  ) {
    final sources = <String, String>{
      for (final path in scopeFiles)
        if (File(_rooted(root, path)).existsSync())
          path: File(_rooted(root, path)).readAsStringSync(),
    };
    final inert = scope.inertExclusions(
      sources,
      candidateFiles: _candidateFiles(root),
    );
    if (options.flag('json')) {
      _logJson(<String, Object?>{
        'checked': sources.length,
        'proofs': scope.exclusions.length,
        'inert': <Map<String, Object?>>[
          for (final exclusion in inert)
            <String, Object?>{
              'pattern': exclusion.pattern,
              'dotAll': exclusion.dotAll,
              'reason': exclusion.reason,
              'owner': exclusion.owner,
            },
        ],
      });
    } else {
      for (final exclusion in inert) {
        log('inert  $exclusion');
      }
      log(
        'mutation_gate: ${inert.length} inert of ${scope.exclusions.length} '
        'exclusion proof(s), ${sources.length} source(s) checked',
      );
    }
    return options.flag('strict') && inert.isNotEmpty ? 1 : 0;
  }
}
