part of '../gate_command.dart';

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
    String root, {
    required bool hostedCi,
  }) async {
    final List<String> engineArgs;
    try {
      engineArgs = _sweepEngineArguments(global, hostedCi: hostedCi);
    } on FormatException catch (error) {
      return _usage(error.message);
    }
    // A measurement sweeps the whole scope of every package, shard by shard:
    // it is the local shard-fan-out entrypoint, so it needs the same explicit
    // consent a full local sweep does. --progress only reports on an existing
    // measurement and sweeps nothing.
    if (!command.flag('progress') &&
        !hostedCi &&
        !global.flag('allow-local-full') &&
        (engineArgs.isNotEmpty || !_injectedSweep)) {
      return _usage(_localFullRefusal);
    }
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
    // Every other path is absolute, and this one has to be too: the parent
    // creates the worktree and artifacts against the invocation directory while
    // the sweep child resolves the same relative paths against its worktree, so
    // a relative root reads a config that does not exist and writes artifacts
    // where the parent never looks.
    final worktreeRoot = _resolveFromInvocation(
      command.option('worktree-root') ?? '$home/sweeps',
      invocationDirectory(),
    );

    var status = 0;
    for (final package in packages) {
      final code = await _measurePackage(
        packageDir: package,
        root: root,
        scopeOption: scopeOption,
        command: command,
        global: global,
        shardCount: shardCount,
        parallel: parallel,
        worktreeRoot: worktreeRoot,
        progressOnly: command.flag('progress'),
        engineArgs: engineArgs,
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
    required String root,
    required String scopeOption,
    required ArgResults command,
    required ArgResults global,
    required int shardCount,
    required int parallel,
    required String worktreeRoot,
    required bool progressOnly,
    required List<String> engineArgs,
  }) async {
    final name = _measureNamespace(packageDir, root);
    if (name == null) {
      return _usage('cannot derive a measurement name from "$packageDir"');
    }
    final scopeFile = File(
      scopeOption.startsWith('/') ? scopeOption : '$packageDir/$scopeOption',
    );
    if (!scopeFile.existsSync()) {
      return _usage('no scope manifest at ${scopeFile.path}');
    }
    final MutationScope scope;
    try {
      scope = MutationScope.parse(scopeFile.readAsStringSync());
    } on FormatException catch (error) {
      // AGENTS.md rule 3: an unreadable manifest is a configuration error
      // (exit 2), never an uncaught exception that reads as a gate failure.
      return _usage(error.message);
    } on FileSystemException catch (error) {
      final where = error.path == null ? '' : ' (${error.path})';
      return _usage('${error.message}$where');
    }
    final scopeFiles = _resolvedScopeFiles(scope, scopeFile.path, packageDir);
    if (scopeFiles == null) return 2;
    if (scopeFiles.isEmpty) {
      return _usage('${scopeFile.path} names no scoped file');
    }
    final weights = global.option('weights') == null
        ? const MutationWeights(<String, int>{})
        : _weights(global.option('weights'), packageDir);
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

    final ShardPlan partition;
    try {
      partition = ShardPlan.partition(
        files: scopeFiles,
        count: shardCount,
        weights: weights.byPath,
        lineWeights: weights.linesByPath,
        lineSpans: weights.spansByPath,
        budget: _shardBudget(global),
      );
    } on FormatException catch (error) {
      return _usage(error.message);
    }
    final head = await _headShaIn(packageDir);
    if (head == null) {
      return _usage(
        'cannot read HEAD in $packageDir; a sweep must be bound to '
        'the commit it swept',
      );
    }

    // Concurrent local shards under contention are why this bound exists:
    // forward it into every emitted shard manifest.
    final int? commandTimeout;
    try {
      commandTimeout = _commandTimeout(global);
    } on FormatException catch (error) {
      return _usage(error.message);
    }

    final pending = plan.pending(
      exists: (String path) => File(path).existsSync(),
      force: command.flag('force'),
      expectedHead: head,
      readText: (String path) =>
          File(path).existsSync() ? File(path).readAsStringSync() : null,
    );
    final skipped = plan.shards.length - pending.length;
    log(
      'mutation_gate: measure — $name @ ${head.substring(0, head.length < 8 ? head.length : 8)}, '
      '${plan.shards.length} shard(s), ${pending.length} to sweep'
      '${skipped > 0 ? ' ($skipped already on disk)' : ''}, '
      '${plan.parallel} at a time, artifacts in $artifactRoot',
    );

    var failures = 0;
    var configurationError = false;
    var next = 0;
    // A bounded worker pool, not fixed waves: each worker pulls the next
    // shard as soon as its own finishes, so a slow shard cannot idle the rest.
    // `next++` never interleaves: no await sits between read and increment.
    Future<void> sweepNext() async {
      while (next < pending.length) {
        final shard = pending[next++];
        final code = await _sweepShard(
          packageDir,
          shard,
          scope,
          partition,
          head,
          commandTimeout,
          engineArgs,
        );
        if (code != 0) {
          failures += 1;
          // Exit 2 is a configuration error (AGENTS.md rule 3), not a gate
          // failure: it stays its own exit code instead of being folded into
          // the survivors' exit 1.
          if (code == 2) configurationError = true;
          stderr.writeln(
            'mutation_gate: measure — shard ${shard.index} exited '
            '$code (see ${shard.artifacts})',
          );
        }
      }
    }

    await Future.wait(<Future<void>>[
      for (var worker = 0; worker < plan.parallel; worker++) sweepNext(),
    ]);

    final (summaryCode, summary) = _measureSummary(plan, partition, scopeFiles);
    if (summary != null) log(summary);
    if (summaryCode != 0) return summaryCode;
    if (command.flag('grade')) {
      log(
        'mutation_gate: measure — grade these artifacts with '
        '`zmutation_gate --aggregate-shards $artifactRoot --shards '
        '${plan.shards.length}` (the verdict is the gate\'s, not this summary\'s)',
      );
    }
    if (configurationError) return 2;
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
    int? commandTimeout,
    List<String> engineArgs,
  ) async {
    final files = partition.shards[shard.index];
    if (files.isEmpty) {
      log('mutation_gate: measure — shard ${shard.index} owns no scope file');
      return 0;
    }
    Directory(shard.artifacts).createSync(recursive: true);
    // A report from an earlier run is not this run's evidence. With --force
    // (or a namespace collision) the shard already has one, and a sweep that
    // fails before writing a new one would otherwise leave the old report to
    // be re-stamped with the new head and file list -- and --aggregate-shards
    // grades by freshness, so stale evidence under a fresh head grades fresh.
    for (final path in <String>[
      shard.reportPath,
      '${shard.artifacts}/mutation-test-report.json',
      shard.filesPath,
      shard.headPath,
    ]) {
      final artifact = File(path);
      if (artifact.existsSync()) artifact.deleteSync();
    }

    final prepared = await _prepareWorktree(packageDir, shard.worktree, head);
    if (prepared != 0) return prepared;

    // The manifest is written after the worktree exists, because the namespace
    // is read against it: a manifest that reaches into a sibling package
    // (`../sibling/lib/a.dart`) must be re-rooted to a `..`-free spelling and
    // swept from that root, not from the worktree it cannot resolve from.
    final namespace = ScopeNamespace.of(shard.worktree, files);
    File(shard.configPath).writeAsStringSync(
      namespace.translateManifest(
        partition.emitConfig(
          scope: scope,
          shardIndex: shard.index,
          commandTimeout: commandTimeout,
        ),
      ),
    );

    log(
      'mutation_gate: measure — shard ${shard.index} '
      '(${files.length} file(s), ${partition.units[shard.index].length} '
      'entries) start',
    );
    final shardLog = File('${shard.artifacts}/shard.log').openWrite();
    final realStdout = stdout;
    final tee = _TeeStdout(realStdout, shardLog);
    final int code;
    try {
      // `--progress` reads this log while a shard sweeps, so the sweep's own
      // output is copied into it. The runner streams to `stdout` itself, so the
      // copy is a tee on the zone's stdout: every write the engine makes lands
      // in both places, and the runner's signature stays what tests fake.
      code = await IOOverrides.runZoned(
        () => engineArgs.isEmpty
            ? sweepRunner(
                shard.configPath,
                shard.artifacts,
                namespace.sweepRoot,
              )
            : _sweep(
                shard.configPath,
                shard.artifacts,
                namespace.sweepRoot,
                engineArgs: engineArgs,
              ),
        stdout: () => tee,
      );
    } finally {
      // The console copy is line-buffered: a last partial line must not die
      // with the shard. Closing the tee closes its log sink, so the explicit
      // close below is the idempotent second call that owns the resource.
      //
      // The sink shutdown gets its own try: `tee.close()` flushes the console
      // and can throw when the downstream reader is gone, and that throw must
      // not skip the worktree cleanup below.
      try {
        await tee.close();
        await shardLog.close();
      } finally {
        // A killed sweep leaves a mutant written into the tree, and the next
        // run's baseline fails on "unmodified" code. Clean it whatever the
        // exit was, a throw from the sweep included.
        await _cleanWorktree(shard.worktree);
      }
    }
    // Only a report this run produced is bound to this run's head and file
    // list: the summary counts a shard without one as missing, and
    // --aggregate-shards refuses to grade an unbound report.
    if (shard.finished((String path) => File(path).existsSync())) {
      final sorted = <String>[...files]..sort();
      File(shard.filesPath).writeAsStringSync('${sorted.join('\n')}\n');
      File(shard.headPath).writeAsStringSync('$head\n');
    }
    return code;
  }

  /// Reads each shard's log for the progress the engine flushed, and prints it.
  int _reportMeasureProgress(MeasurePlan plan) {
    var total = 0;
    var done = 0;
    for (final shard in plan.shards) {
      if (shard.finished((String path) => File(path).existsSync())) {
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

  /// The one-line per-shard summary a finished measurement prints, and the
  /// exit code its evidence implies. A report that is not valid XML is a
  /// configuration error (AGENTS.md rule 3): code 2, diagnostic on stderr.
  (int, String?) _measureSummary(
    MeasurePlan plan,
    ShardPlan partition,
    List<String> scopeFiles,
  ) {
    var mutants = 0;
    var survived = 0;
    var missing = 0;
    final rows = <String>[];
    for (final shard in plan.shards) {
      final report = File(
        File('${shard.artifacts}/mutation-test-report.json').existsSync()
            ? '${shard.artifacts}/mutation-test-report.json'
            : shard.reportPath,
      );
      if (!report.existsSync()) {
        missing += 1;
        continue;
      }
      final namespace = ScopeNamespace.of(
        shard.worktree,
        partition.shards[shard.index],
      );
      final MutationGrade grade;
      try {
        final source = report.readAsStringSync();
        grade = report.path.endsWith('.json')
            ? namespace
                  .mapReport(
                    JsonMutationReport.parse(source, origin: report.path),
                  )
                  .grade
            : namespace.mapGrade(MutationGrade.parse(source));
      } on FormatException catch (error) {
        stderr.writeln(
          'mutation_gate: measure — cannot grade ${report.path}: '
          '${error.message}',
        );
        return (2, null);
      } on FileSystemException catch (error) {
        // AGENTS.md rule 3: a report that exists but cannot be read is a
        // configuration error (exit 2), never an uncaught exception that
        // reads as a gate failure.
        final where = error.path == null ? '' : ' (${error.path})';
        stderr.writeln(
          'mutation_gate: measure — cannot grade ${report.path}: '
          '${error.message}$where',
        );
        return (2, null);
      }
      // Excluded mutants are proofs of equivalence, not misses: the gate
      // removes them from the denominator (gradeKillRate), so this summary has
      // to as well or it disagrees with the verdict the same artifacts produce.
      final judged = grade.mutants.length - grade.excludedCount;
      mutants += judged;
      survived += grade.survivors.length;
      rows.add(
        'shard ${shard.index}: $judged mutant(s), '
        '${grade.killedCount} killed, ${grade.survivors.length} undetected',
      );
    }
    if (rows.isEmpty) return (0, null);
    for (final row in rows) {
      log('mutation_gate: measure — $row');
    }
    final percent = mutants == 0 ? 0.0 : 100.0 * (mutants - survived) / mutants;
    return (
      0,
      'mutation_gate: measure — ${plan.name}: $mutants mutant(s), '
          '${mutants - survived} killed, $survived undetected '
          '(${percent.toStringAsFixed(2)}%), $missing shard(s) without a report, '
          '${scopeFiles.length} scoped file(s)',
    );
  }

  /// The unique, filesystem-safe namespace one package's worktrees and
  /// artifacts live under.
  ///
  /// The basename is not an identity: `apps/core` and `packages/core` would
  /// share a worktree set and an artifact root, so the second package would
  /// resume from the first's reports and summarize the wrong mutants under its
  /// own head. The root-relative path is unique within one root; a package
  /// outside it keeps its absolute path. Returns null when nothing is left to
  /// name the measurement with.
  String? _measureNamespace(String packageDir, String root) {
    final dir = packageDir
        .replaceAll(r'\', '/')
        .replaceAll(_measureTrailingSlashes, '');
    final prefix = root
        .replaceAll(r'\', '/')
        .replaceAll(_measureTrailingSlashes, '');
    var relative = dir;
    if (dir == prefix) {
      relative = '';
    } else if (prefix.isNotEmpty && dir.startsWith('$prefix/')) {
      relative = dir.substring(prefix.length + 1);
    }
    final slug = relative
        .replaceAll(_measureUnsafeChars, '-')
        .replaceAll(_measureEdgeDots, '');
    if (slug.isNotEmpty) return slug;
    final basename = dir.split('/').last;
    return basename.isEmpty ? null : basename;
  }
}

/// [_GateCommandMeasure._measureNamespace]'s patterns, compiled once instead
/// of on every call.
final RegExp _measureTrailingSlashes = RegExp(r'/+$');
final RegExp _measureUnsafeChars = RegExp(r'[^A-Za-z0-9._-]+');
final RegExp _measureEdgeDots = RegExp(r'^[-.]+|[-.]+$');

/// Resolves [path] against [from], so a relative `--worktree-root` means what
/// the caller typed it against rather than whatever the process cwd happens to
/// be when the command runs.
String _resolveFromInvocation(String path, Directory from) =>
    Directory(path).isAbsolute
    ? Directory(path).absolute.path
    : Directory('${from.path}${Platform.pathSeparator}$path').absolute.path;
