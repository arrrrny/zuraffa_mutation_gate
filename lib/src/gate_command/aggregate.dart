part of '../gate_command.dart';

/// The aggregate's planned mass: the sum of the per-shard manifest plans, each
/// shard's own `shard-scope.xml` honoring its `<lines begin end/>` whitelists
/// (issue #120's aggregate gap — the aggregate must not plan whole-file mass).
///
/// A shard without a manifest plans whole-file over its swept files, the
/// pre-aggregate behavior. When the census cannot decide any shard's plan, or
/// the weights are absent, the total is null and the caller grades normally
/// instead of inventing a verdict; a shard manifest that exists but is
/// undecidable falls back to the whole-scope total rather than a partial sum.
int? _aggregatePlannedMass(
  List<String> entries,
  List<String> scopeFiles,
  MutationWeights? weights,
) {
  if (weights == null) return null;
  final allManifest = entries.every(
    (entry) => File('$entry/shard-scope.xml').existsSync(),
  );
  if (!allManifest) {
    // Not every shard carries a shard manifest: fall back to the whole-scope
    // plan (the pre-#120 aggregate behavior) so shards without a manifest keep
    // the old verdict. The per-shard sum below is what fixes the over-plan.
    return plannedMutants(scopeFiles, weights);
  }
  var total = 0;
  for (final entry in entries) {
    final plan = plannedMutantsForManifest(
      'shard-scope.xml',
      entry,
      _shardFiles(entry),
      weights,
    );
    if (plan == null) return plannedMutants(scopeFiles, weights);
    total += plan;
  }
  return total;
}

/// The files a shard directory swept, as its `mutation-shard-files` lists them;
/// empty when the shard carries none.
List<String> _shardFiles(String entry) {
  final files = File('$entry/mutation-shard-files');
  return files.existsSync() ? files.readAsLinesSync() : const <String>[];
}

extension _GateCommandAggregate1 on GateCommand {
  /// Grades a sharded sweep from the artifacts it left on disk.
  ///
  /// Each subdirectory is one shard's evidence: its xunit report, the files it
  /// swept, and the commit it swept. The verdict is the aggregate's — a shard
  /// artifact the matrix never declared, a report from another commit, a union
  /// that is not the manifest, or any survivor is a failure. Nothing here is a
  /// silent pass: a directory with no report or no file list is a gate failure,
  /// not a skip, and a sweep of empty reports passes only under
  /// `--allow-zero-mutants` once the shard file lists cover the scope.
  Future<int> _aggregateShards(
    String shardDir,
    ArgResults options,
    List<String> scopeFiles,
    String checkoutRoot,
    MutationWeights? weights, {
    int minKillRate = 100,
  }) async {
    final directory = Directory(_rooted(checkoutRoot, shardDir));
    if (!directory.existsSync()) {
      return _usage('no shard report directory at $shardDir');
    }

    final expected = options.option('shards');
    final expectedShards = expected == null ? null : int.tryParse(expected);
    if (expected != null && (expectedShards == null || expectedShards < 1)) {
      return _usage('--shards needs a positive number, not "$expected"');
    }
    if (expectedShards == null) {
      return _usage(
        '--aggregate-shards needs --shards <count> to judge a full sweep',
      );
    }

    // An explicitly empty `--expect-head ''` is the option absent, never a
    // commit no shard can match: it must not mark every shard stale.
    final headOption = options.option('expect-head');
    final expectedHead = headOption == null || headOption.trim().isEmpty
        ? await _headSha(checkoutRoot)
        : headOption.trim();
    if (expectedHead == null) {
      return _usage(
        'cannot read HEAD; pass --expect-head <sha> so shard freshness is judged',
      );
    }

    final entries = directory
        .listSync()
        .whereType<Directory>()
        .map((Directory d) => d.path)
        .toList();
    entries.sort();

    final shards = <ShardEvidence>[];
    final strictMissing = <String>[];
    for (final path in entries) {
      final name = path.split(Platform.pathSeparator).last;
      final jsonReport = _findJsonReport(path);
      final report = jsonReport ?? _findReport(path);
      if (report == null) continue; // no report — the aggregate verdict decides
      final source = report.readAsStringSync();
      final EvidenceGrade grade;
      final MutationGrade? structured;
      Set<String>? jsonFiles;
      try {
        if (jsonReport != null) {
          final parsed = JsonMutationReport.parse(source, origin: report.path);
          structured = parsed.grade;
          jsonFiles = parsed.files;
          final total = structured.mutants.length;
          final undetected = structured.survivors.length - parsed.blockedCount;
          final blocked = parsed.blockedCount;
          final notKilled = undetected + blocked;
          grade = EvidenceGrade.fromTrusted(
            passed: total > 0 && notKilled == 0,
            total: total,
            killed: total - notKilled,
            undetected: undetected,
            blocked: blocked,
          );
        } else {
          structured = null;
          grade = parseEvidenceGrade(source);
        }
      } on FormatException catch (error) {
        stderr.writeln('mutation_gate: FAIL — $name: ${error.message}');
        return 1;
      }
      final files = File('$path/mutation-shard-files');
      if (!files.existsSync()) {
        stderr.writeln(
          'mutation_gate: FAIL — $name carries no mutation-shard-files',
        );
        return 1;
      }
      final shardFiles = <String>[
        for (final line in files.readAsLinesSync())
          if (line.trim().isNotEmpty) line.trim(),
      ];
      final head = File('$path/mutation-run.head');
      if (options.flag('strict')) {
        final rows = structured ?? _tryRows(source);
        if (rows == null || rows.mutants.length != grade.tests) {
          stderr.writeln(
            'mutation_gate: FAIL — $name reports ${grade.tests} mutant(s) but '
            'no per-mutant rows, so --strict cannot tell which files produced '
            'no mutant',
          );
          return 1;
        }
        strictMissing.addAll(<String>[
          // The JSON document names every swept file, a zero-mutant one
          // included: a file it lists is covered even when it produced no
          // mutant row. That is the same definition the single-report path
          // uses (`_gradeStructured` subtracts `report.files` from the scope).
          for (final file in rows.withScope(shardFiles).zeroMutantFiles)
            if (jsonFiles == null || !jsonFiles.contains(file)) file,
        ]);
      }
      shards.add(
        ShardEvidence(
          shard: name,
          mutants: grade.tests,
          undetected: grade.failures,
          blocked: grade.errors,
          head: head.existsSync() ? head.readAsStringSync().trim() : '',
          files: shardFiles,
        ),
      );
    }

    final json = options.flag('json');
    final aggregate = ShardAggregate(shards);
    if (!json) {
      for (final shard in aggregate.shards) {
        log(
          'mutation_gate: ${shard.shard} — ${shard.mutants} mutants, '
          '${shard.undetected} undetected, ${shard.blocked} blocked',
        );
      }
    }
    final totals =
        '${aggregate.mutants} mutants, ${aggregate.undetected} undetected, '
        '${aggregate.blocked} blocked';
    final rate = GateCommand.killRate(
      aggregate.mutants,
      aggregate.undetected + aggregate.blocked,
    );
    // Issue #93: INCOMPLETE (exit 3) when shards short the plan or left no report.
    // The plan is the sum of the per-shard manifest plans so a line-planned
    // shard is not over-planned as whole-file mass (issue #120, aggregate path).
    final plannedAgg = _aggregatePlannedMass(entries, scopeFiles, weights);
    final code = aggregateIncomplete(
      entries,
      plannedAgg,
      aggregate,
      json: json,
      log: log,
    );
    if (code != 0) return code;
    final problems = aggregate.problems(
      expectedShards: expectedShards,
      expectedHead: expectedHead,
      scopeFiles: scopeFiles,
    );
    final empty = <String>[
      for (final shard in aggregate.shards)
        if (shard.mutants == 0) shard.shard,
    ];
    // A sweep of empty reports is not a green sweep: an empty report is how a
    // shard that swept nothing reads as clean, and only a human override with
    // evidence may pass it.
    final zeroFailure =
        !options.flag('allow-zero-mutants') &&
        (empty.isNotEmpty || aggregate.mutants == 0);
    if (json) {
      _logJson(<String, Object?>{
        'shards': <Map<String, Object?>>[
          for (final shard in aggregate.shards)
            <String, Object?>{
              'shard': shard.shard,
              'mutants': shard.mutants,
              'undetected': shard.undetected,
              'blocked': shard.blocked,
              'head': shard.head,
              'files': shard.files.length,
            },
        ],
        'mutants': aggregate.mutants,
        'undetected': aggregate.undetected,
        'blocked': aggregate.blocked,
        'killRate': rate,
        'minKillRate': minKillRate,
        'shardCount': aggregate.shards.length,
        'expectedShards': expectedShards,
        'problems': <String>[
          ...problems,
          ...strictMissing,
          if (zeroFailure && empty.isEmpty) 'no shard report produced a mutant',
          if (zeroFailure) ...empty,
        ],
        'passed':
            problems.isEmpty &&
            strictMissing.isEmpty &&
            !zeroFailure &&
            rate >= minKillRate,
      });
    }
    if (problems.isNotEmpty) {
      stderr.writeln('mutation_gate: FAIL — the shard evidence is incomplete:');
      for (final problem in problems) {
        stderr.writeln('    $problem');
      }
      return 1;
    }
    if (strictMissing.isNotEmpty) {
      strictMissing.sort();
      stderr.writeln(
        'mutation_gate: FAIL — ${strictMissing.length} scoped file(s) '
        'produced no mutant:',
      );
      for (final file in strictMissing) {
        stderr.writeln('    $file');
      }
      return 1;
    }
    // Judge every shard, not only the total: one empty shard among healthy
    // ones would otherwise pass with its slice covered. The single-report path
    // refuses it too, and only a human override with evidence may pass it.
    if (zeroFailure) {
      final named = empty.isEmpty
          ? 'no shard report produced a mutant'
          : '${empty.join(', ')} swept no mutant';
      stderr.writeln(
        'mutation_gate: FAIL — $totals: $named; a sweep of empty reports is '
        'not a pass; pass --allow-zero-mutants when the scope is all barrels',
      );
      return 1;
    }
    if (rate < minKillRate) {
      stderr.writeln(
        'mutation_gate: FAIL — $totals (kill rate $rate% is below the '
        '--min-kill-rate floor of $minKillRate%)',
      );
      return 1;
    }
    if (!json) {
      if (aggregate.mutants == 0) {
        log(
          'mutation_gate: pass — ${aggregate.shards.length} shard reports, '
          '$totals, with the shard file lists covering the scope',
        );
        return 0;
      }
      log(
        'mutation_gate: pass — ${aggregate.shards.length} shard reports, '
        '$totals',
      );
    }
    return 0;
  }

  /// The current HEAD sha of [root], or null when git cannot answer.
  Future<String?> _headSha(String root) async {
    try {
      final result = await Process.run('git', <String>[
        'rev-parse',
        'HEAD',
      ], workingDirectory: root).timeout(_gitTimeout);
      if (result.exitCode != 0) {
        return null;
      }
      return (result.stdout as String).trim();
    } on ProcessException {
      return null;
    } on TimeoutException {
      return null;
    }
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

/// The structured report a sweep writes beside its xunit sibling, when the
/// engine emits one.
File? _findJsonReport(String outDir) {
  final report = File('$outDir/mutation-test-report.json');
  return report.existsSync() ? report : null;
}

extension _GateCommandStructured1 on GateCommand {
  /// Grades a `mutation-test-report.json` document.
  ///
  /// The structured report is the first-class source: it names every swept
  /// file (including one that produced no mutant) and every mutant's verdict,
  /// so neither the suite totals nor the HTML completeness scrape are needed.
  int _gradeStructured(
    ArgResults options,
    JsonMutationReport report,
    List<String> scopeFiles,
    int minKillRate,
    String root,
    int? planned,
  ) {
    final missing = <String>[
      for (final file in scopeFiles)
        if (!report.files.contains(file)) file,
    ]..sort();
    final graded = MutationGrade.fromTrusted(
      mutants: report.grade.mutants,
      zeroMutantFiles: missing,
    );
    // Issue #93: a structured report short of planned is INCOMPLETE (exit 3).
    final incomplete = structuredGate(
      planned,
      graded,
      json: options.flag('json'),
      log: log,
    );
    if (incomplete != 0) return incomplete;
    if (options.flag('allow-zero-mutants') && graded.mutants.isEmpty) {
      if (graded.zeroMutantFiles.isEmpty) {
        if (options.flag('json')) {
          _logJson(<String, Object?>{
            'passed': true,
            'total': 0,
            'killed': 0,
            'excluded': 0,
            'survived': 0,
            'zeroMutantFiles': const <String>[],
            'survivors': const <Object?>[],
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
      for (final file in graded.zeroMutantFiles) {
        stderr.writeln('    $file');
      }
      return 1;
    }
    if (options.flag('require-cover') && graded.zeroMutantFiles.isNotEmpty) {
      stderr.writeln(
        'mutation_gate: FAIL — the report does not include every scoped '
        'source file:',
      );
      for (final file in graded.zeroMutantFiles) {
        stderr.writeln('    $file');
      }
      return 1;
    }
    if (options.flag('json')) {
      log(const JsonEncoder.withIndent('  ').convert(graded.toWire()));
    } else {
      for (final line in graded.describe(strict: options.flag('strict'))) {
        log(line);
      }
    }
    // A pass under the floor writes no artifact: a stale
    // mutation-survivors.json reads as a failure to scripts even though the
    // gate exited 0.
    if (!graded.passed && GateCommand.gradeKillRate(graded) < minKillRate) {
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
                'total': graded.mutants.length,
                'notKilled': graded.survivors.length,
                'survivors': <Map<String, Object?>>[
                  for (final survivor in graded.survivors)
                    _mutantJson(survivor),
                ],
              }),
            );
      if (!options.flag('json')) {
        for (final survivor in graded.survivors.take(20)) {
          log('survived  ${survivor.label}');
        }
        if (graded.survivors.length > 20) {
          log(
            '... ${graded.survivors.length - 20} more survivor(s) in '
            '${artifact.path}',
          );
        }
      }
    }
    // An empty structured report is not a green one: no mutant ran, so the
    // scope has no evidence (the same refusal the totals path makes).
    if (graded.mutants.isEmpty) {
      return 1;
    }
    return _exitCode(
      graded,
      strict: options.flag('strict'),
      minKillRate: minKillRate,
    );
  }
}
