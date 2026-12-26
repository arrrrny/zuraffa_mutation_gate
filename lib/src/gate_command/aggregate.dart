part of '../gate_command.dart';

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
    MutationWeights? weights,
  ) async {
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
          grade = EvidenceGrade(
            tests: structured.mutants.length,
            failures: structured.survivors.length - parsed.blockedCount,
            errors: parsed.blockedCount,
          );
        } else {
          structured = null;
          grade = EvidenceGrade.parse(source);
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
    // Issue #93: INCOMPLETE (exit 3) when shards short the plan or left no report.
    final plannedAgg = plannedMutants(scopeFiles, weights);
    final code = aggregateIncomplete(entries, plannedAgg, aggregate);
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
            aggregate.undetected == 0 &&
            aggregate.blocked == 0,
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
    if (aggregate.undetected > 0 || aggregate.blocked > 0) {
      stderr.writeln('mutation_gate: FAIL — $totals');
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
    final graded = MutationGrade(
      mutants: report.grade.mutants,
      zeroMutantFiles: missing,
    );
    // Issue #93: a structured report short of planned is INCOMPLETE (exit 3).
    final incomplete = structuredGate(planned, graded);
    if (incomplete != 0) return incomplete;
    if (options.flag('allow-zero-mutants') && graded.mutants.isEmpty) {
      if (graded.zeroMutantFiles.isEmpty) {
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
      log(const JsonEncoder.withIndent('  ').convert(graded.toJson()));
    } else {
      for (final line in graded.describe(strict: options.flag('strict'))) {
        log(line);
      }
    }
    if (!graded.passed) {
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
          log('survived  $survivor');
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

/// The `certify` subcommand's argument surface.
///
/// It lives beside the handler that reads it, in the same part module, so the
/// CLI parser stays under its module ceiling and an option cannot drift from
/// the code that consumes it.
ArgParser _certifyParser() => ArgParser()
  ..addOption(
    'head',
    help:
        'The exact commit to certify. Defaults to the checkout HEAD, '
        'which is what a scheduled run on the default branch resolves.',
  )
  ..addMultiOption(
    'evidence',
    help:
        'A structured evidence file (or a directory of *.json files): '
        'one record per certification run with head, scope, conclusion, '
        'complete, shards, expectedShards, killRate and completedAt. '
        'Repeatable.',
  )
  ..addOption(
    'statuses',
    help:
        'A GitHub commit-statuses document for the exact HEAD. Only the '
        '`$certificationContext` context is read; its description carries '
        'the full/changed scope, shard count, kill rate and swept head.',
  )
  ..addOption(
    'max-age-hours',
    defaultsTo: '24',
    help:
        'How long a successful full-scope grade stays fresh. A grade at '
        'or beyond this age is not evidence and the sweep runs.',
  )
  ..addOption(
    'min-kill-rate',
    defaultsTo: '100',
    help: 'The kill rate a grade must reach to count as evidence.',
  )
  ..addOption(
    'now',
    help:
        'Evaluate the evidence as of this ISO-8601 instant instead of '
        'the clock, so a contract test is reproducible.',
  )
  ..addOption(
    'github-output',
    help:
        'Append `run=<bool>` and `reason=<text>` to this file (the '
        'workflow passes its GITHUB_OUTPUT path).',
  )
  ..addFlag(
    'json',
    negatable: false,
    help: 'Print the decision as one JSON document.',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

extension _GateCommandCertify on GateCommand {
  /// `zmutation_gate certify`: may the daily full sweep be skipped?
  ///
  ///     zmutation_gate certify --head <sha> --statuses <statuses.json>
  ///         [--evidence <file-or-dir> ...] [--max-age-hours 24]
  ///         [--min-kill-rate 100] [--now <iso8601>] [--github-output <file>]
  ///         [--json]
  ///
  /// Reads the commit-status document of the exact HEAD (or structured
  /// evidence files) and prints `run=true|false` with the reason. A decision
  /// of `run=true` is the safe default: no evidence, unreadable evidence,
  /// a canceled run, a changed slice, a partial shard set, a stale marker and
  /// an expired grade all fall into it.
  Future<int> _certify(ArgResults command, String root) async {
    final headOption = command.option('head');
    final String? head;
    if (headOption == null || headOption.trim().isEmpty) {
      head = await _headSha(root);
      if (head == null) return _usage('cannot read HEAD; pass --head <sha>');
    } else {
      head = headOption.trim();
    }
    final maxAgeHours = int.tryParse(command.option('max-age-hours') ?? '24');
    if (maxAgeHours == null || maxAgeHours < 1) {
      return _usage('--max-age-hours needs a positive whole number');
    }
    final minKillRate = int.tryParse(command.option('min-kill-rate') ?? '100');
    if (minKillRate == null || minKillRate < 0 || minKillRate > 100) {
      return _usage('--min-kill-rate needs a number between 0 and 100');
    }
    final nowOption = command.option('now');
    final DateTime now;
    if (nowOption == null || nowOption.trim().isEmpty) {
      now = DateTime.now().toUtc();
    } else {
      final parsed = DateTime.tryParse(nowOption.trim());
      if (parsed == null) return _usage('--now needs an ISO-8601 timestamp');
      now = parsed.toUtc();
    }

    final evidence = <CertificationEvidence>[];
    try {
      for (final path in command.multiOption('evidence')) {
        evidence.addAll(_readEvidence(_rooted(root, path)));
      }
      final statuses = command.option('statuses');
      if (statuses != null && statuses.trim().isNotEmpty) {
        evidence.addAll(_readStatuses(_rooted(root, statuses)));
      }
    } on FormatException catch (error) {
      return _usage(error.message);
    } on FileSystemException catch (error) {
      final where = error.path == null ? '' : ' (${error.path})';
      return _usage('${error.message}$where');
    }

    final decision = decideCertification(
      head: head,
      now: now,
      evidence: evidence,
      maxAge: Duration(hours: maxAgeHours),
      minKillRate: minKillRate,
    );
    if (command.flag('json')) {
      _logJson(decision.toJson());
    } else {
      log('run=${decision.shouldRun}');
      log('reason=${decision.reason}');
    }
    final output = command.option('github-output');
    if (output != null && output.trim().isNotEmpty) {
      File(_rooted(root, output.trim())).writeAsStringSync(
        'run=${decision.shouldRun}\n'
        'reason=${_outputValue(decision.reason)}\n',
        mode: FileMode.append,
      );
    }
    return 0;
  }
}

/// Every structured evidence record under [path]: a JSON file, or a directory
/// of `*.json` files read in sorted order.
List<CertificationEvidence> _readEvidence(String path) {
  final file = File(path);
  final inputs = <File>[
    if (file.existsSync())
      file
    else if (Directory(path).existsSync())
      for (final entity in Directory(path).listSync())
        if (entity is File && entity.path.endsWith('.json')) entity,
  ]..sort((File a, File b) => a.path.compareTo(b.path));
  if (inputs.isEmpty) {
    throw FormatException('no evidence at $path');
  }
  return <CertificationEvidence>[
    for (final input in inputs) ..._evidenceRows(input),
  ];
}

List<CertificationEvidence> _evidenceRows(File file) {
  final Object? decoded;
  try {
    decoded = jsonDecode(file.readAsStringSync());
  } on FormatException catch (error) {
    throw FormatException('${file.path}: ${error.message}');
  }
  final rows = switch (decoded) {
    List<Object?> list => list,
    Map<String, Object?> map when map['records'] is List<Object?> =>
      map['records']! as List<Object?>,
    Map<String, Object?> map => <Object?>[map],
    _ => throw FormatException(
      '${file.path} is not a certification evidence document',
    ),
  };
  return <CertificationEvidence>[
    for (final row in rows)
      if (row is Map<String, Object?>)
        CertificationEvidence.fromJson(row)
      else
        throw FormatException('${file.path} carries a non-object evidence row'),
  ];
}

/// The certification statuses of [path], a GitHub commit-statuses document.
///
/// Statuses with another context are ignored: the decision is about the full
/// mutation certification, and a repository's other statuses (a lint, a
/// deploy) say nothing about it.
List<CertificationEvidence> _readStatuses(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw FormatException('no statuses document at $path');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(file.readAsStringSync());
  } on FormatException catch (error) {
    throw FormatException('$path: ${error.message}');
  }
  if (decoded is! List<Object?>) {
    throw FormatException('$path is not a commit-statuses document');
  }
  return <CertificationEvidence>[
    for (final row in decoded)
      if (row is Map<String, Object?> && row['context'] == certificationContext)
        CertificationEvidence.fromStatus(row),
  ];
}

/// One `GITHUB_OUTPUT` value on one line.
///
/// The file is `key=value` lines, so a reason carrying a newline would end its
/// line early and the rest would be read as a key of its own -- a run reason
/// that could inject `run=false` and skip the sweep. Every CR/LF run collapses
/// to one space; the text itself is kept.
String _outputValue(String value) =>
    value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
