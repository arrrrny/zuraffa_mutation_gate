part of '../gate_command.dart';

/// Resolving a fresh worktree's dependencies is one `dart pub get` per shard;
/// the package cache is shared, so this is a metadata pass, bounded so a hung
/// network cannot hold the measurement.
const Duration _pubTimeout = Duration(minutes: 5);

extension _GateCommandMeasure on GateCommand {
  /// `zmutation_gate measure`: sweep a package's whole scope locally, shard by
  /// shard, resumably.
  ///
  ///     zmutation_gate measure [--package DIR ...] [--shards N] [--parallel P]
  ///                            [--worktree-root DIR] [--force] [--progress]
  ///
  /// This is the local half of the gate that the fleet used to keep in four
  /// scripts (`run-core-shards.sh`, `grade-core-shards.sh`, `progress.sh`,
  /// `chain.sh`). It owns exactly what they owned — one private worktree per
  /// shard, a tree cleaned before and after a shard, a finished shard skipped on
  /// the next run, and several packages measured strictly one after another —
  /// and it learns nothing new: the partition is [ShardPlan], the manifest is
  /// `ShardPlan.emitConfig`, and the verdict stays `--aggregate-shards`, which
  /// grades these artifacts with the model CI is graded by.
  ///
  /// The per-shard evidence is written where `--aggregate-shards` looks for it
  /// (`mutation-test.xunit.xml`, `mutation-shard-files`, `mutation-run.head`), so
  /// a hand-run measurement is a bound report rather than the unbound one the
  /// old `grade-core-shards.sh` had to read itself.
  Future<int> _measure(
    ArgResults command,
    ArgResults global,
    String root,
  ) async {
    final scopeOption = global.option('config')!;
    final requested = command.multiOption('package');
    final packages = requested.isEmpty
        ? <String>[Directory(root).absolute.path]
        : <String>[
            for (final package in requested) Directory(package).absolute.path,
          ];

    final shardCount = int.tryParse(command.option('shards') ?? '4');
    if (shardCount == null || shardCount < 1) {
      return _usage('--shards needs a positive number');
    }
    final parallel = int.tryParse(command.option('parallel') ?? '4');
    if (parallel == null || parallel < 1) {
      return _usage('--parallel needs a positive number');
    }
    final home = Platform.environment['HOME'] ?? Directory.current.path;
    final worktreeRoot = command.option('worktree-root') ?? '$home/sweeps';

    var status = 0;
    for (final package in packages) {
      final code = await _measurePackage(
        packageDir: package,
        scopeOption: scopeOption,
        command: command,
        global: global,
        shardCount: shardCount,
        parallel: parallel,
        worktreeRoot: worktreeRoot,
        progressOnly: command.flag('progress'),
      );
      if (code != 0) status = code;
    }
    if (packages.length > 1) {
      // One package finished before the next started: two sweeps beside each
      // other split the box's cores and double every mutant's wall clock.
      log('mutation_gate: measure — ${packages.length} package(s) done');
    }
    return status;
  }

  /// Sweeps (or reports on) one package's shards and returns the exit code.
  Future<int> _measurePackage({
    required String packageDir,
    required String scopeOption,
    required ArgResults command,
    required ArgResults global,
    required int shardCount,
    required int parallel,
    required String worktreeRoot,
    required bool progressOnly,
  }) async {
    final name = packageDir.split(Platform.pathSeparator).last;
    final scopeFile = File(
      scopeOption.startsWith('/') ? scopeOption : '$packageDir/$scopeOption',
    );
    if (!scopeFile.existsSync()) {
      return _usage('no scope manifest at ${scopeFile.path}');
    }
    final scope = MutationScope.parse(scopeFile.readAsStringSync());
    final scopeFiles = _resolvedScopeFiles(scope, scopeFile.path);
    if (scopeFiles == null) return 2;
    if (scopeFiles.isEmpty) {
      return _usage('${scopeFile.path} names no scoped file');
    }
    final weights = global.option('weights') == null
        ? const MutationWeights(<String, int>{})
        : _weights(global.option('weights'));
    final artifactRoot = '$worktreeRoot/$name-measure';
    final plan = MeasurePlan.create(
      packageDir: packageDir,
      name: name,
      artifactRoot: artifactRoot,
      worktreeRoot: worktreeRoot,
      count: shardCount,
      parallel: parallel,
    );

    if (progressOnly) {
      return _reportMeasureProgress(plan);
    }

    final partition = ShardPlan.partition(
      files: scopeFiles,
      count: shardCount,
      weights: weights.byPath,
    );
    final head = await _headShaIn(packageDir);
    if (head == null) {
      return _usage(
        'cannot read HEAD in $packageDir; a sweep must be bound to '
        'the commit it swept',
      );
    }

    final pending = plan.pending(
      exists: (String path) => File(path).existsSync(),
      force: command.flag('force'),
    );
    final skipped = plan.shards.length - pending.length;
    log(
      'mutation_gate: measure — $name @ ${head.substring(0, head.length < 8 ? head.length : 8)}, '
      '${plan.shards.length} shard(s), ${pending.length} to sweep'
      '${skipped > 0 ? ' ($skipped already on disk)' : ''}, '
      '${plan.parallel} at a time, artifacts in $artifactRoot',
    );

    var failures = 0;
    for (var start = 0; start < pending.length; start += plan.parallel) {
      final batch = pending.skip(start).take(plan.parallel).toList();
      final codes = await Future.wait(<Future<int>>[
        for (final shard in batch)
          _sweepShard(packageDir, shard, scope, partition, head),
      ]);
      for (var index = 0; index < codes.length; index++) {
        if (codes[index] != 0) {
          failures += 1;
          stderr.writeln(
            'mutation_gate: measure — shard ${batch[index].index} exited '
            '${codes[index]} (see ${batch[index].artifacts})',
          );
        }
      }
    }

    final summary = _measureSummary(plan, scopeFiles);
    if (summary != null) log(summary);
    if (command.flag('grade')) {
      log(
        'mutation_gate: measure — grade these artifacts with '
        '`zmutation_gate --aggregate-shards $artifactRoot --shards '
        '${plan.shards.length}` (the verdict is the gate\'s, not this summary\'s)',
      );
    }
    return failures == 0 ? 0 : 1;
  }

  /// Prepares one shard's worktree and sweeps it, writing the three artifacts
  /// `--aggregate-shards` reads.
  Future<int> _sweepShard(
    String packageDir,
    MeasureShard shard,
    MutationScope scope,
    ShardPlan partition,
    String head,
  ) async {
    final files = partition.shards[shard.index];
    if (files.isEmpty) {
      log('mutation_gate: measure — shard ${shard.index} owns no scope file');
      return 0;
    }
    Directory(shard.artifacts).createSync(recursive: true);
    File(shard.configPath).writeAsStringSync(
      partition.emitConfig(scope: scope, shardIndex: shard.index),
    );

    final prepared = await _prepareWorktree(packageDir, shard.worktree);
    if (prepared != 0) return prepared;

    log(
      'mutation_gate: measure — shard ${shard.index} '
      '(${files.length} file(s), ${partition.shards[shard.index].length} '
      'entries) start',
    );
    final code = await sweepRunner(
      shard.configPath,
      shard.artifacts,
      shard.worktree,
    );

    // A killed sweep leaves a mutant written into the tree, and the next run's
    // baseline then fails on "unmodified" code. Clean it whatever the exit was.
    await _cleanWorktree(shard.worktree);

    if (code == 0 || File(shard.reportPath).existsSync()) {
      final sorted = <String>[...files]..sort();
      File(shard.filesPath).writeAsStringSync('${sorted.join('\n')}\n');
      File(shard.headPath).writeAsStringSync('$head\n');
    }
    return code;
  }

  /// Creates or reuses [worktree] at the measured package's HEAD and resolves
  /// its dependencies once.
  ///
  /// The worktree is added **from [packageDir]**, never from the current
  /// directory: a worktree belongs to the repository it was added from, and the
  /// wrong parent silently sweeps a different tree (the smoke test caught
  /// exactly that — a shard of `/tmp/mg-smoke` ran against this package's
  /// sources and answered `lib/smoke.dart not found`).
  Future<int> _prepareWorktree(String packageDir, String worktree) async {
    final exists = Directory(worktree).existsSync();
    if (!exists) {
      final add = await Process.run('git', <String>[
        'worktree',
        'add',
        '--detach',
        worktree,
        'HEAD',
      ], workingDirectory: packageDir).timeout(_gitTimeout);
      if (add.exitCode != 0) {
        stderr.writeln(
          'mutation_gate: measure — cannot create $worktree: '
          '${(add.stderr as String).trim()}',
        );
        return 2;
      }
    }
    await _cleanWorktree(worktree);
    final marker = File('$worktree/.dart_tool/package_config.json');
    if (marker.existsSync()) return 0;
    final pub = await Process.run('dart', <String>[
      'pub',
      'get',
    ], workingDirectory: worktree).timeout(_pubTimeout);
    if (pub.exitCode != 0) {
      stderr.writeln(
        'mutation_gate: measure — dart pub get failed in $worktree: '
        '${(pub.stderr as String).trim()}',
      );
      return 2;
    }
    return 0;
  }

  /// Puts every tracked file in [worktree] back the way HEAD has it.
  Future<void> _cleanWorktree(String worktree) async {
    try {
      await Process.run('git', <String>[
        'checkout',
        '--',
        '.',
      ], workingDirectory: worktree).timeout(_gitTimeout);
    } on ProcessException {
      // A worktree that no longer exists has nothing to restore.
    } on TimeoutException {
      // Same: the next shard recreates it.
    }
  }

  Future<String?> _headShaIn(String packageDir) async {
    try {
      final result = await Process.run('git', <String>[
        'rev-parse',
        'HEAD',
      ], workingDirectory: packageDir).timeout(_gitTimeout);
      if (result.exitCode != 0) return null;
      return (result.stdout as String).trim();
    } on ProcessException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  /// Reads each shard's log for the progress the engine flushed, and prints it.
  int _reportMeasureProgress(MeasurePlan plan) {
    var total = 0;
    var done = 0;
    for (final shard in plan.shards) {
      final report = File(shard.reportPath);
      if (report.existsSync()) {
        log(
          'mutation_gate: measure — shard ${shard.index}: report on disk — '
          'skipped (resume)',
        );
        continue;
      }
      final logFile = File('${shard.artifacts}/shard.log');
      final progress = logFile.existsSync()
          ? MeasureProgress.parse(logFile.readAsStringSync())
          : null;
      if (progress == null) {
        log(
          'mutation_gate: measure — shard ${shard.index}: no progress line yet',
        );
        continue;
      }
      total += progress.total;
      done += progress.done;
      log(
        'mutation_gate: measure — shard ${shard.index}: '
        '${progress.done}/${progress.total} (${progress.percent}%)',
      );
    }
    if (total > 0) {
      log(
        'mutation_gate: measure — total $done/$total mutants'
        ' (${(100 * done) ~/ total}%)',
      );
    }
    return 0;
  }

  /// The one-line per-shard summary a finished measurement prints, or null when
  /// no report was written (nothing was swept).
  String? _measureSummary(MeasurePlan plan, List<String> scopeFiles) {
    var mutants = 0;
    var survived = 0;
    var missing = 0;
    final rows = <String>[];
    for (final shard in plan.shards) {
      final report = File(shard.reportPath);
      if (!report.existsSync()) {
        missing += 1;
        continue;
      }
      final grade = MutationGrade.parse(report.readAsStringSync());
      final killed = grade.mutants.where((MutantResult m) => m.killed).length;
      mutants += grade.mutants.length;
      survived += grade.mutants.length - killed;
      rows.add(
        'shard ${shard.index}: ${grade.mutants.length} mutant(s), '
        '$killed killed, ${grade.mutants.length - killed} undetected',
      );
    }
    if (rows.isEmpty) return null;
    for (final row in rows) {
      log('mutation_gate: measure — $row');
    }
    final percent = mutants == 0 ? 0.0 : 100.0 * (mutants - survived) / mutants;
    return 'mutation_gate: measure — ${plan.name}: $mutants mutant(s), '
        '${mutants - survived} killed, $survived undetected '
        '(${percent.toStringAsFixed(2)}%), $missing shard(s) without a report, '
        '${scopeFiles.length} scoped file(s)';
  }
}
