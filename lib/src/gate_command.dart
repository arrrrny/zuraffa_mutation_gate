import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';

import 'evidence_grade.dart';
import 'mutation_grade.dart';
import 'mutation_scope.dart';
import 'mutation_survey.dart';
import 'mutation_weights.dart';
import 'shard_aggregate.dart';
import 'shard_plan.dart';
import 'workspace.dart';

/// Runs `mutation_test` and returns its exit code.
typedef SweepRunner = Future<int> Function(
  String configPath,
  String outputDir,
  String packageDir,
);

/// The one gate every Zuraffa repo runs.
///
/// It owns four jobs, and nothing else: read the scope, partition it
/// deterministically, run (or read) the sweep, and grade the report as 100%.
/// The repos differ only in their manifest and their shard count, which is why
/// this lives in one published package instead of three forked scripts.
final class GateCommand {
  final SweepRunner sweepRunner;

  /// The census sweep: `mutation_test -d/--dry`, which counts every mutant
  /// without running a test command or writing a mutated source.
  ///
  /// A separate seam from [sweepRunner] on purpose — a counting run that graded
  /// would be a gate with no verdict, and a gate that counted would grade
  /// nothing, so the two invocations are never interchangeable.
  final SweepRunner drySweepRunner;
  final void Function(String line) log;

  GateCommand({
    SweepRunner? sweepRunner,
    SweepRunner? drySweepRunner,
    void Function(String line)? log,
  }) : sweepRunner = sweepRunner ?? _runMutationTest,
       drySweepRunner = drySweepRunner ?? _runDryMutationTest,
       log = log ?? stdout.writeln;

  static Future<int> _runMutationTest(
    String configPath,
    String outputDir,
    String packageDir,
  ) => _sweep(configPath, outputDir, packageDir);

  static Future<int> _runDryMutationTest(
    String configPath,
    String outputDir,
    String packageDir,
  ) => _sweep(configPath, outputDir, packageDir, dry: true);

  static Future<int> _sweep(
    String configPath,
    String outputDir,
    String packageDir, {
    bool dry = false,
  }) async {
    final result = await Process.run(Platform.resolvedExecutable, <String>[
      ...sweepArguments(configPath, outputDir, dry: dry),
    ], workingDirectory: packageDir);
    stdout.write(result.stdout);
    stderr.write(result.stderr);
    return result.exitCode;
  }

  /// The `mutation_test` argv a sweep runs, with `-d` for the census.
  ///
  /// Named and separate so the one thing that makes a census a census — the
  /// flag, not a substituted command — is asserted by a test rather than only
  /// reached through a real process.
  static List<String> sweepArguments(
    String configPath,
    String outputDir, {
    bool dry = false,
  }) => <String>[
    'run',
    'mutation_test',
    if (dry) '-d',
    '-f',
    'all',
    '-o',
    outputDir,
    configPath,
  ];

  ArgParser buildParser() => ArgParser()
    ..addOption(
      'root',
      help:
          'Repository root every path is resolved against. Lets a package run '
          'this gate against another checkout (its own pubspec supplies it).',
    )
    ..addOption(
      'config',
      defaultsTo: 'mutation-scope.xml',
      help: 'The scope manifest to sweep or partition.',
    )
    ..addOption(
      'scope',
      help: 'Alias for --config (the zorphy/zuraffa_core spelling).',
    )
    ..addOption(
      'base',
      help: 'Diff base ref. Gates only when the diff touches the scope.',
    )
    ..addOption('head', defaultsTo: 'HEAD', help: 'Diff head ref.')
    ..addMultiOption(
      'lib-path',
      help:
          'Library tree a change must fall under to fire the gate. Repeatable. '
          'When none is given the diff gate defaults to lib/, while a manifest '
          'promotion is unbounded: with no declaration there is no namespace '
          'to bound it to.',
    )
    ..addMultiOption(
      'exclude',
      help:
          'Repo-relative glob a changed path must not match to fire the gate. '
          'Repeatable. This is the diff-side counterpart of the manifest: it '
          'names the trees a change is exempt from, never the files swept.',
    )
    ..addFlag(
      'require-cover',
      negatable: false,
      help: 'Every scoped file must appear in the report.',
    )
    ..addFlag(
      'allow-zero-mutants',
      negatable: false,
      help:
          'A sweep that produced no mutants may pass when the evidence file '
          'lists every scoped file (a shard of pure barrels).',
    )
    ..addOption(
      'zero-mutant-evidence',
      help: 'HTML completeness report backing --allow-zero-mutants.',
    )
    ..addOption(
      'head-marker',
      help: 'File whose contents must equal the current HEAD sha.',
    )
    ..addFlag(
      'require-report',
      negatable: false,
      help: 'A report is mandatory evidence; a missing one fails the gate.',
    )
    ..addOption(
      'report',
      help: 'Grade an existing mutation_test xunit report instead of sweeping.',
    )
    ..addOption(
      'out',
      defaultsTo: 'mutation-out',
      help: 'Directory for the sweep output and the emitted shard manifest.',
    )
    ..addOption(
      'shard',
      help:
          'Gate one slice only, as `<index>/<count>`. A slice that owns no '
          'files sweeps with 0/0 evidence and exits 0.',
    )
    ..addOption(
      'command-timeout',
      help:
          'Bound the test command a mutant runs to this many seconds in the '
          'manifest this run emits. Defaults to the timeout the scope manifest '
          'itself declares, and falls back to \$MUTATION_COMMAND_TIMEOUT when '
          'the flag is absent.',
    )
    ..addOption(
      'emit-shard-config',
      help:
          'Emit the manifest for one slice, as `<index>/<count>`. Exits 2 when '
          'the slice owns no files.',
    )
    ..addOption(
      'emit-out',
      help: 'Write the emitted shard manifest here instead of to stdout.',
    )
    ..addOption(
      'weights',
      help: 'Mass-weight manifest used to partition the scope.',
    )
    ..addFlag(
      'auto-workspace',
      negatable: false,
      help:
          'Discover the root package and every federated sub-package '
          '(`workspace:` entries and `packages/*` with a `pubspec.yaml`) and '
          'route each changed file to its nearest enclosing package test '
          'command. Explicit `<package>` blocks in the scope manifest win per '
          'root.',
    )
    ..addOption(
      'min-kill-rate',
      defaultsTo: '100',
      help:
          'Minimum percentage of mutants that must be killed for the gate to '
          'pass, 0..100. Defaults to 100 (the Tier 1 gate); a diff-only Tier '
          '2/3 PR gate may pass a lower floor.',
    )
    ..addFlag(
      'include-generated',
      negatable: false,
      help:
          'Sweep generated outputs too (default: `*.zorphy.dart`, `*.g.dart`, '
          '`*.zfa.dart` are excluded — a survivor there is a generator defect '
          'and the contract suites cover them).',
    )
    ..addOption(
      'measure-weights',
      help:
          'Count the mutants each scoped file contributes and write the '
          '`<path> <count>` table `--weights` reads. Sweeps with '
          '`mutation_test --dry`, so it counts instead of grading: no test '
          'process runs and no mutated source is written.',
    )
    ..addOption(
      'emit-shard-plan',
      help:
          'Print the files and mutant mass of one slice, as `<index>/<count>`. '
          'Run against the same `--weights` table the shards use. Exits 2 when '
          'the slice owns no files.',
    )
    ..addFlag(
      'list-scope',
      negatable: false,
      help: 'Print the resolved scope files, one per line, and exit.',
    )
    ..addOption(
      'run',
      help:
          'Run `mutation_test` against this config and grade the report it '
          'writes. The package owns the sweep, so a repo does not need its own '
          'runner.',
    )
    ..addOption(
      'emit-changed-config',
      help:
          'Write a manifest of the scoped files the `--base`/`--head` diff '
          'touches, and exit. A push sweep then costs the diff, not the scope.',
    )
    ..addFlag(
      'survey',
      negatable: false,
      help:
          'Report the survivors in `--file` (or the whole scope) with the text '
          'each mutant changed, and grade nothing. Exits 1 when any survive.',
    )
    ..addMultiOption(
      'file',
      help:
          'A source to survey. Repeatable. Defaults to every file the scope '
          'manifest lists.',
    )
    ..addMultiOption(
      'command',
      help:
          'Test command the survey runs for each mutant. Repeatable, and run in '
          'the order given. Defaults to every `<command>` the scope manifest '
          'declares, in the same order.',
    )
    ..addFlag(
      'strict',
      negatable: false,
      help:
          'Fail on a scoped file that produced no mutant. With '
          '--aggregate-shards, judged from each shard report\'s per-mutant '
          'rows intersected with the files that shard swept.',
    )
    ..addOption(
      'aggregate-shards',
      help:
          'Grade a sharded sweep: the directory holding every shard artifact '
          '(`mutation-test.xunit.xml`, `mutation-shard-files` and '
          '`mutation-run.head` per subdirectory). Prints one row per shard, '
          'then the totals, and fails on a missing shard, a stale one, a union '
          'that is not the scope manifest, or any surviving mutant.',
    )
    ..addOption(
      'shards',
      help:
          'Shard count the matrix declared. Read with --aggregate-shards: '
          'more artifacts than N is suspicious, while fewer is fine when the '
          'union covers the manifest (a slice that owns no file uploads '
          'nothing) and every file it missed is named.',
    )
    ..addOption(
      'expect-head',
      help:
          'The commit the shard reports must have been swept at. Defaults to '
          'HEAD. Read with --aggregate-shards.',
    )
    ..addFlag('json', negatable: false, help: 'Print the verdict as JSON.')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

  /// Executes the gate. Returns the process exit code: 0 pass, 1 gate failure,
  /// 2 usage or config error.
  Future<int> run(List<String> arguments) async {
    final ArgResults options;
    try {
      options = buildParser().parse(arguments);
    } on FormatException catch (error) {
      stderr.writeln('mutation_gate: ${error.message}');
      stderr.writeln(buildParser().usage);
      return 2;
    }
    if (options.flag('help')) {
      log(buildParser().usage);
      return 0;
    }

    final root = options.option('root');
    if (root != null) {
      final dir = Directory(root);
      if (!dir.existsSync()) {
        stderr.writeln('mutation_gate: no such root: $root');
        return 2;
      }
      Directory.current = dir.absolute.path;
    }

    final configPath = options.option('config')!;
    final scopeFile = File(configPath);
    if (!scopeFile.existsSync()) {
      stderr.writeln('mutation_gate: no scope manifest at $configPath');
      return 2;
    }

    final MutationScope parsed;
    try {
      parsed = MutationScope.parse(scopeFile.readAsStringSync());
    } on FormatException catch (error) {
      stderr.writeln('mutation_gate: $error');
      return 2;
    }
    final scope = _withWorkspace(
      parsed.withGenerated(include: options.flag('include-generated')),
      options.flag('auto-workspace'),
    );

    final killRateRaw = options.option('min-kill-rate')!;
    final minKillRate = int.tryParse(killRateRaw.trim());
    if (minKillRate == null || minKillRate < 0 || minKillRate > 100) {
      return _usage(
        '--min-kill-rate needs a number between 0 and 100, not "$killRateRaw"',
      );
    }

    // The manifest is the REPORT's namespace, not the diff's: `mutation_test`
    // writes each file's `classname` exactly as the manifest spells it, so the
    // entries are taken verbatim and never re-rooted. A repo whose manifest
    // names paths from the repo root (`zorphy/lib/...`) says so through
    // `--lib-path`/`--exclude` — the diff side — and keeps the manifest in its
    // package's own spelling. Prefixing the manifest would break the
    // completeness pass against a report that never used the prefix.
    final scopeFiles = scope.explicitFiles.isNotEmpty
        ? (<String>[
            for (final file in scope.explicitFiles)
              if (scope.admits(file)) MutationScope.normalizePath(file),
          ]..sort())
        : scope.resolve(_candidateFiles());
    if (scopeFiles.isEmpty) {
      stderr.writeln(
        'mutation_gate: $configPath resolves to zero files — refusing to '
        'report green over an empty scope',
      );
      return 2;
    }

    // The scope manifest owns the default: with neither the flag nor the
    // variable set, nothing is rewritten and each `<command>` keeps its own
    // `timeout` (zuraffa_core ships 900). Overriding it is what a machine
    // running several sweeps at once needs, because one mutant under contention
    // is not one mutant on an idle box.
    final timeoutRaw =
        options.option('command-timeout') ??
        Platform.environment['MUTATION_COMMAND_TIMEOUT'];
    int? commandTimeout;
    if (timeoutRaw != null && timeoutRaw.trim().isNotEmpty) {
      commandTimeout = int.tryParse(timeoutRaw.trim());
      if (commandTimeout == null || commandTimeout < 1) {
        return _usage(
          '--command-timeout needs a positive number of seconds, not '
          '"$timeoutRaw"',
        );
      }
    }

    if (options.flag('list-scope')) {
      for (final file in scopeFiles) {
        log(file);
      }
      return 0;
    }

    final aggregateDir = options.option('aggregate-shards');
    if (aggregateDir != null) {
      return _aggregateShards(aggregateDir, options, scopeFiles);
    }

    final changedOut = options.option('emit-changed-config');
    if (changedOut != null) {
      final base = options.option('base');
      if (base == null) {
        return _usage('--emit-changed-config needs --base (and --head)');
      }
      final head = options.option('head')!;
      final changed = await _changedFiles(base, head);
      if (changed == null) {
        stderr.writeln(
          'mutation_gate: FAIL — git diff $base..$head failed (invalid base '
          'ref?), so the slice is unknown',
        );
        return 2;
      }
      final changedSet = changed.map(MutationScope.normalizePath).toSet();
      final libPaths = _normalizeLibPaths(options.multiOption('lib-path'));
      final names = _diffNames(configPath, scopeFiles);
      final touched = <String>{
        // The declared trees bound BOTH sources of the slice. Filtering only
        // the promotions left the invariant "slice ⊆ declared lib-paths"
        // false whenever a sibling file outside them changed: the diff
        // intersection kept it because the manifest names it.
        for (final entry in names.entries)
          if (changedSet.contains(entry.key) &&
              _underLibPaths(entry.key, libPaths))
            entry.value,
        // A promotion edits the MANIFEST, never a source: #978 added
        // `zorphy_migrator/lib/src/freezed_detector.dart` to the migrator
        // scope, the diff touched no scoped path, and this command answered
        // "touches no scoped file — nothing to sweep". The push twin then
        // skipped, the PR's shards were never assigned a runner, and those 61
        // mutants were graded by nobody (arrrrny/zorphy#981). A newly scoped
        // file's FIRST sweep is the one that decides whether its assertions
        // exist at all, so it is part of what this diff asks for.
        ...await _addedEntries(
          base,
          configPath,
          scopeFiles,
          libPaths: libPaths,
        ),
      }.toList()..sort();
      if (touched.isEmpty) {
        log(
          'mutation_gate: $base..$head touches no scoped file — nothing to '
          'sweep',
        );
        return 0;
      }
      final out = File(changedOut)..parent.createSync(recursive: true);
      out.writeAsStringSync(scope.emitSubset(touched));
      log(
        'mutation_gate: ${touched.length}/${scopeFiles.length} scoped file(s) '
        'touched by $base..$head -> $changedOut',
      );
      return 0;
    }

    if (options.flag('survey')) {
      return _survey(
        options.multiOption('file'),
        options.multiOption('command'),
        options.option('out')!,
        configPath,
        scopeFiles,
      );
    }

    final measure = options.option('measure-weights');
    if (measure != null) {
      return _measureWeights(
        scopeFiles,
        measure,
        options.option('out')!,
        configPath,
      );
    }

    final weights = _weights(options.option('weights'));
    final shardSpec = options.option('shard');
    final shardIndexCount = shardSpec == null ? null : _tryShardSpec(shardSpec);
    if (shardSpec != null && shardIndexCount == null) {
      return _usage('`$shardSpec` is not a valid `<index>/<count>` shard spec');
    }
    // One scope, one partition. `--shard` re-derives the slice from the scope
    // while a sweep partitions by the measured mass table, so the two disagree
    // as soon as `--weights` is in play — and the gate then demands a report for
    // files another shard swept (2026-12-07: every shard of a downstream repo
    // red with "the report does not include every scoped source file").
    // Grading therefore takes the config that was actually swept; `--shard`
    // stays for sweeping a slice (`--run`) and for planning/emitting.
    if (shardSpec != null && options.option('report') != null) {
      return _usage(
        '`--shard $shardSpec` cannot grade an existing report: the slice must be '
        'the config that was swept. Pass `--scope <shard-config.xml>` — the file '
        '`--emit-shard-config $shardSpec …` wrote — instead of re-deriving the '
        'partition here.',
      );
    }
    final plan = ShardPlan.partition(
      files: scopeFiles,
      count: shardIndexCount?.$2 ?? 1,
      weights: weights.byPath,
    );

    final planSpec = options.option('emit-shard-plan');
    if (planSpec != null) {
      final parsed = _tryShardSpec(planSpec);
      if (parsed == null) {
        return _usage(
          '`$planSpec` is not a valid `<index>/<count>` shard spec',
        );
      }
      final (index, count) = parsed;
      final plan = ShardPlan.partition(
        files: scopeFiles,
        count: count,
        weights: weights.byPath,
      );
      if (index >= plan.count || plan.shards[index].isEmpty) {
        return _usage('shard $planSpec owns no scope files');
      }
      var mass = 0;
      for (final file in plan.shards[index]) {
        final weight = weights.byPath[file] ?? 0;
        mass += weight;
        log('$weight\t$file');
      }
      log(
        'mutation_gate: shard $planSpec mass $mass across '
        '${plan.shards[index].length} file(s)',
      );
      return 0;
    }

    final emitSpec = options.option('emit-shard-config');
    if (emitSpec != null) {
      final parts = emitSpec.split(RegExp(r'\s+'));
      final parsed = _tryShardSpec(parts.first);
      if (parsed == null) {
        return _usage(
          '`${parts.first}` is not a valid `<index>/<count>` shard spec',
        );
      }
      final (index, count) = parsed;
      final emitPlan = ShardPlan.partition(
        files: scopeFiles,
        count: count,
        weights: weights.byPath,
      );
      if (emitPlan.shards[index].isEmpty) {
        return _usage('shard $index/$count owns no scope files');
      }
      final manifest = emitPlan.emitConfig(
        scope: scope,
        shardIndex: index,
        commandTimeout: commandTimeout,
      );
      final outPath = parts.length > 1 ? parts[1] : options.option('emit-out');
      if (outPath != null) {
        File(outPath).writeAsStringSync(manifest);
        log(
          'mutation_gate: shard $index/$count config written to $outPath '
          '(${emitPlan.shards[index].length} files)',
        );
      } else {
        log(manifest);
      }
      return 0;
    }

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
      return _runPackages(
        scope: scope,
        configPath: effectiveConfig,
        files: shardFiles,
        outDir: options.option('out')!,
        minKillRate: minKillRate,
        json: options.flag('json'),
      );
    }
    if (reportPath == null && requireReport) {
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
      final exitCode = await sweepRunner(effectiveConfig, outDir, '.');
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
      final rate = killRate(evidence.tests, evidence.notKilled);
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

  /// Parses mutant rows, or null when the document is not a report at all.
  MutationGrade? _tryRows(String source) {
    try {
      return MutationGrade.parse(source);
    } on FormatException {
      return null;
    }
  }

  /// The library trees a change must fall under to fire the gate.
  List<String> _gatedLibPaths(List<String> overrides) {
    final declared = _normalizeLibPaths(overrides);
    return declared.isEmpty ? <String>['lib/'] : declared;
  }

  /// The declared trees in the form the comparisons use.
  ///
  /// `startsWith` is a plain prefix, so an unnormalized declaration is wrong in
  /// two directions: `--lib-path lib` keeps `library/l.dart`, and
  /// `--lib-path ./lib/` matches nothing at all (the `./` stays in the prefix,
  /// and the slice silently reports "touches no scoped file"). Both sides of
  /// the gate compare against these, so normalization happens once here.
  static List<String> _normalizeLibPaths(List<String> paths) {
    final normalized = <String>[];
    for (final path in paths) {
      final tree = MutationScope.normalizePath(path);
      if (tree.isEmpty) continue;
      normalized.add(tree.endsWith('/') ? tree : '$tree/');
    }
    return normalized;
  }

  /// Whether [path] falls under one of [libPaths].
  ///
  /// An empty declaration owns no particular tree, so nothing is filtered.
  static bool _underLibPaths(String path, List<String> libPaths) =>
      libPaths.isEmpty || libPaths.any(path.startsWith);

  /// `git diff --name-only merge-base(base, head)..head`, or null when git
  /// refuses the range.
  ///
  /// The range starts at the MERGE BASE, never at the base ref's tip. Two-dot
  /// against a branch tip makes the PR look like it reverted everything that
  /// landed on the base branch since it forked: a gated file the base branch
  /// changed appears in the diff even though this change never touched it, so
  /// the gate demands evidence for someone else's work. A docs-only PR open
  /// across a mainline lib change is the shape that breaks.
  ///
  /// A base that cannot be merged (no common ancestor, a shallow clone) falls
  /// back to the ref as given — the caller named it, and refusing to diff would
  /// trade a false positive for a silent pass.
  Future<List<String>?> _changedFiles(String base, String head) async {
    try {
      final merged = await Process.run('git', <String>[
        'merge-base',
        base,
        head,
      ]);
      final from =
          merged.exitCode == 0 && (merged.stdout as String).trim().isNotEmpty
          ? (merged.stdout as String).trim()
          : base;
      final result = await Process.run('git', <String>[
        'diff',
        '--name-only',
        '$from..$head',
      ]);
      if (result.exitCode != 0) {
        return null;
      }
      return <String>[
        for (final line in (result.stdout as String).split('\n'))
          if (line.trim().isNotEmpty) MutationScope.normalizePath(line.trim()),
      ];
    } on ProcessException {
      return null;
    }
  }

  /// The scoped entries [scopeFiles] carries that the manifest at [ref] did
  /// not — the files a promotion just put into scope.
  ///
  /// Empty when the manifest cannot be read at [ref]: a manifest that did not
  /// exist yet is a NEW scope rather than a promotion, and sweeping the whole
  /// tree because somebody created the file is not what this gate is for.
  ///
  /// Entries are compared manifest-relative and normalized, which is the form
  /// both sides are in: the parsed base manifest and [scopeFiles] name the same
  /// document, so no repository-relative conversion is due here.
  ///
  /// [libPaths] is the caller's declaration of the trees its sweep owns. When
  /// non-empty, a promoted entry is kept only if it resolves under one of
  /// them: the manifest may name a sibling repository's tree, and widening the
  /// slice with it hands the sweep a path outside its write namespace. The
  /// entry is resolved the way the diff side resolves it ([_diffNames]), so
  /// the filter compares repository-relative paths.
  Future<List<String>> _addedEntries(
    String ref,
    String manifestPath,
    List<String> scopeFiles, {
    List<String> libPaths = const <String>[],
  }) async {
    final String baseManifest;
    try {
      final result = await Process.run('git', <String>[
        'show',
        '$ref:$manifestPath',
      ]);
      if (result.exitCode != 0) return const <String>[];
      baseManifest = result.stdout as String;
    } on ProcessException {
      return const <String>[];
    }
    final before = MutationScope.parse(baseManifest).explicitFiles
        .map(MutationScope.normalizePath)
        .toSet();
    final directory = _dirOf(MutationScope.normalizePath(manifestPath));
    return <String>[
      for (final entry in scopeFiles)
        if (!before.contains(MutationScope.normalizePath(entry)) &&
            _underLibPaths(_resolveUnder(directory, entry), libPaths))
          entry,
    ];
  }

  /// The xunit report a sweep left in [outDir], preferring a name that says so.
  ///
  /// `mutation_test` names its output after the requested format and the tool
  /// version has moved that name before, so the gate finds the report rather
  /// than pinning a filename it does not own.
  ///
  /// The gate writes its own manifests into the directory it sweeps into, so a
  /// manifest is never a report: without this skip, a sweep that wrote nothing
  /// "finds" the manifest, parses it to an empty grade, and passes.
  static File? _findReport(String outDir) {
    final dir = Directory(outDir);
    if (!dir.existsSync()) return null;
    const manifests = <String>{'scope.xml', 'shard-scope.xml'};
    final reports = <File>[
      for (final entity in dir.listSync())
        if (entity is File &&
            entity.path.endsWith('.xml') &&
            !manifests.contains(entity.uri.pathSegments.last))
          entity,
    ]..sort((File a, File b) => a.path.compareTo(b.path));
    if (reports.isEmpty) return null;
    for (final report in reports) {
      if (report.path.contains('xunit')) return report;
    }
    return reports.first;
  }

  /// Each scoped file under the name the DIFF uses.
  ///
  /// The manifest is written in its package's spelling (`lib/src/a.dart`, or
  /// `../zorphy_annotation/lib/src/a.dart` from a sibling package), while a diff
  /// is repo-relative. Re-rooting each entry through the config's own directory
  /// is what makes the two comparable; without it the intersection is empty and
  /// a push silently sweeps nothing.
  Map<String, String> _diffNames(String configPath, List<String> scopeFiles) {
    final directory = _dirOf(MutationScope.normalizePath(configPath));
    return <String, String>{
      for (final file in scopeFiles) _resolveUnder(directory, file): file,
    };
  }

  static String _dirOf(String path) {
    final cut = path.lastIndexOf('/');
    return cut < 0 ? '' : path.substring(0, cut);
  }

  /// `..`-folding join of [directory] and [file], posix-only.
  ///
  /// Written out rather than taken from `package:path`: this is the one place
  /// the gate needs it, and the package has exactly two dependencies by
  /// design.
  static String _resolveUnder(String directory, String file) {
    final parts = <String>[];
    for (final segment in '$directory/$file'.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        if (parts.isNotEmpty) parts.removeLast();
        continue;
      }
      parts.add(segment);
    }
    return parts.join('/');
  }

  /// Sweeps [requested] (or the whole scope) and prints every survivor.
  ///
  /// Returns 0 when nothing survived, 1 when something did, 2 when the question
  /// cannot be asked (no files, no command, no report) — the same exit
  /// vocabulary the gate uses, so a script can tell "clean", "survivors" and
  /// "misconfigured" apart.
  Future<int> _survey(
    List<String> requested,
    List<String> requestedCommands,
    String sweepDir,
    String configPath,
    List<String> scopeFiles,
  ) async {
    final files = requested.isEmpty ? scopeFiles : requested;
    if (files.isEmpty) {
      return _usage(
        '--survey has nothing to sweep: pass --file, or a --config that lists '
        'files',
      );
    }
    final resolved = requestedCommands.isNotEmpty
        ? requestedCommands
        : _scopeCommands(configPath);
    if (resolved.isEmpty) {
      return _usage(
        '--survey needs a test command: pass --command, or a --config whose '
        '<commands> block names one',
      );
    }
    final survey = MutationSurvey(files: files, commands: resolved);
    final config = File('$sweepDir/survey-scope.xml');
    config.parent.createSync(recursive: true);
    config.writeAsStringSync(survey.manifest);

    final exit = await sweepRunner(config.path, sweepDir, '.');
    final report = _findReport(sweepDir);
    if (report == null) {
      stderr.writeln(
        'mutation_gate: the survey sweep exited $exit and wrote no report '
        'under \$sweepDir',
      );
      return 2;
    }
    final grade = _tryRows(report.readAsStringSync());
    if (grade == null) {
      stderr.writeln(
        'mutation_gate: ${report.path} is not a mutation_test report, so no '
        'survivor can be named',
      );
      return 2;
    }
    // A sweep that produced no mutant at all is not a clean survey: either
    // `mutation_test` never ran (it is a dependency of the CONSUMER, not of this
    // package) or the question was asked of files that carry none. Reporting
    // green here is the silent pass the gate exists to refuse.
    if (grade.mutants.isEmpty) {
      stderr.writeln(
        'mutation_gate: the survey produced no mutants at all, so nothing was '
        'probed — is `mutation_test` a dev_dependency of this package, and do '
        'these files carry any mutable operator? (${survey.files.join(', ')})',
      );
      return 2;
    }
    final survivors = survey.render(grade);
    final reported = grade.mutants
        .map((MutantResult m) => MutationScope.normalizePath(m.file))
        .toSet();
    final unmuted = <String>[
      for (final file in survey.files)
        if (!reported.contains(MutationScope.normalizePath(file))) file,
    ];
    log(
      'mutation_gate: surveyed ${survey.files.length} file(s) — '
      '${grade.mutants.length} mutant(s), ${survivors.length} survivor(s)',
    );
    if (unmuted.isNotEmpty) {
      log('mutation_gate: no mutants in ${unmuted.join(', ')}');
    }
    for (final line in survivors) {
      log(line);
    }
    if (survivors.isEmpty) {
      log('mutation_gate: pass — every surveyed mutant was killed');
      return 0;
    }
    return 1;
  }

  /// The first `<command>` text a scope manifest declares, or null when it
  /// declares none.
  /// Every `<command>` the scope manifest declares, in document order.
  ///
  /// Read as a list, not as "the" command: a manifest may ladder a cheap suite
  /// ahead of the expensive ones, and `mutation_test` grades a mutant against
  /// each leg in turn until one fails. Taking only the first match grades the
  /// ladder's cheapest leg and calls every mutant it misses a survivor — a
  /// false finding about the tests, which rule 14 says is never the answer.
  static List<String> _scopeCommands(String configPath) {
    final file = File(configPath);
    if (!file.existsSync()) return const <String>[];
    return <String>[
      for (final match in RegExp(
        r'<command\b[^>]*>([\s\S]*?)</command>',
      ).allMatches(file.readAsStringSync()))
        if (match.group(1)!.trim().isNotEmpty)
          match.group(1)!.trim().split(RegExp(r'\s*\n\s*')).join(' ').trim(),
    ];
  }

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
    String configPath,
  ) async {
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
    final exit = await drySweepRunner(configPath, sweepDir, '.');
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
    for (final mutant in grade.mutants) {
      final file = MutationScope.normalizePath(mutant.file);
      counts[file] = (counts[file] ?? 0) + 1;
    }
    // A scoped file that produced no mutant is written as `0`, so an
    // incomplete table cannot hide behind the files that did mutate.
    for (final file in scopeFiles) {
      counts.putIfAbsent(file, () => 0);
    }
    final table = MutationWeights(counts);
    File(outPath).writeAsStringSync(table.encode());
    final total = counts.values.fold<int>(0, (int sum, int n) => sum + n);
    log(
      'mutation_gate: measured $total mutants across ${counts.length} '
      'file(s) -> $outPath',
    );
    return 0;
  }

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
    String root,
    ArgResults options,
    List<String> scopeFiles,
  ) async {
    final directory = Directory(root);
    if (!directory.existsSync()) {
      return _usage('no shard report directory at $root');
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
        ? await _headSha()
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
      final report = _findReport(path);
      if (report == null) {
        stderr.writeln('mutation_gate: FAIL — $name carries no xunit report');
        return 1;
      }
      final source = report.readAsStringSync();
      final EvidenceGrade grade;
      try {
        grade = EvidenceGrade.parse(source);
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
        final rows = _tryRows(source);
        if (rows == null || rows.mutants.length != grade.tests) {
          stderr.writeln(
            'mutation_gate: FAIL — $name reports ${grade.tests} mutant(s) but '
            'no per-mutant rows, so --strict cannot tell which files produced '
            'no mutant',
          );
          return 1;
        }
        strictMissing.addAll(rows.withScope(shardFiles).zeroMutantFiles);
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

    final aggregate = ShardAggregate(shards);
    for (final shard in aggregate.shards) {
      log(
        'mutation_gate: ${shard.shard} — ${shard.mutants} mutants, '
        '${shard.undetected} undetected, ${shard.blocked} blocked',
      );
    }
    final totals =
        '${aggregate.mutants} mutants, ${aggregate.undetected} undetected, '
        '${aggregate.blocked} blocked';
    final problems = aggregate.problems(
      expectedShards: expectedShards,
      expectedHead: expectedHead,
      scopeFiles: scopeFiles,
    );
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
    // Suite totals of zero are not a green sweep: an empty report is how a
    // shard that swept nothing reads as clean. Judge every shard, not only the
    // total: one empty shard among healthy ones would otherwise pass with its
    // slice covered. The single-report path refuses it too, and only a human
    // override with evidence may pass it.
    if (!options.flag('allow-zero-mutants')) {
      final empty = <String>[
        for (final shard in aggregate.shards)
          if (shard.mutants == 0) shard.shard,
      ];
      if (empty.isNotEmpty || aggregate.mutants == 0) {
        final named = empty.isEmpty
            ? 'no shard report produced a mutant'
            : '${empty.join(', ')} swept no mutant';
        stderr.writeln(
          'mutation_gate: FAIL — $totals: $named; a sweep of empty reports is '
          'not a pass; pass --allow-zero-mutants when the scope is all barrels',
        );
        return 1;
      }
    }
    if (aggregate.undetected > 0 || aggregate.blocked > 0) {
      stderr.writeln('mutation_gate: FAIL — $totals');
      return 1;
    }
    if (aggregate.mutants == 0) {
      log(
        'mutation_gate: pass — ${aggregate.shards.length} shard reports, '
        '$totals, with the shard file lists covering the scope',
      );
      return 0;
    }
    log(
      'mutation_gate: pass — ${aggregate.shards.length} shard reports, $totals',
    );
    return 0;
  }

  /// Reports a usage error and returns the CLI's exit code for one.
  int _usage(String message) {
    stderr.writeln('mutation_gate: $message');
    return 2;
  }

  /// The HTML completeness report a sweep writes beside its xunit sibling.
  static String? _siblingHtmlReport(String? reportPath) => reportPath == null
      ? null
      : '${File(reportPath).parent.path}/mutation-test-report.html';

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

  /// The file rows of a `mutation_test` HTML report that record `0 / 0`.
  ///
  /// Each file row spans several lines and nests its own detection-rate table,
  /// so row depth is tracked: the nested `</tr>` must not end the file row
  /// before its counts are read.
  static Set<String> _zeroMutantRows(String html) {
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

  /// The current HEAD sha, or null when git cannot answer.
  Future<String?> _headSha() async {
    try {
      final result = await Process.run('git', <String>['rev-parse', 'HEAD']);
      if (result.exitCode != 0) {
        return null;
      }
      return (result.stdout as String).trim();
    } on ProcessException {
      return null;
    }
  }

  static int _exitCode(
    MutationGrade grade, {
    required bool strict,
    int minKillRate = 100,
  }) {
    if (gradeKillRate(grade) < minKillRate) {
      return 1;
    }
    if (strict && grade.zeroMutantFiles.isNotEmpty) {
      return 1;
    }
    return 0;
  }

  /// The percentage of judged mutants [grade] killed.
  ///
  /// Excluded mutants are proofs of equivalence, not misses: they leave the
  /// denominator instead of counting as survivors.
  static int gradeKillRate(MutationGrade grade) => killRate(
    grade.mutants.length - grade.excludedCount,
    grade.survivors.length,
  );

  /// `(total - notKilled) / total` as a whole percentage.
  ///
  /// An empty sweep is 100: the floor is a verdict about mutants that ran,
  /// and the empty-report failure is decided before this is ever consulted.
  static int killRate(int total, int notKilled) =>
      total <= 0 ? 100 : ((total - notKilled) * 100) ~/ total;

  MutationWeights _weights(String? path) {
    if (path == null || !File(path).existsSync()) {
      return const MutationWeights(<String, int>{});
    }
    return MutationWeights.parse(File(path).readAsStringSync());
  }

  /// [scope] with the workspace routing table discovered from the tree.
  ///
  /// Explicit `<package>` blocks win per root: a manifest that pins a package's
  /// command is a decision, and discovery only fills the roots it did not.
  MutationScope _withWorkspace(MutationScope scope, bool discover) {
    if (!discover) {
      return scope;
    }
    final discovered = Workspace.discover().packages;
    return scope.withPackages(<WorkspacePackage>[
      ...scope.packages,
      for (final package in discovered)
        if (!scope.packages.any(
          (WorkspacePackage declared) => declared.root == package.root,
        ))
          package,
    ]);
  }

  /// Sweeps each package's files with that package's own command and grades
  /// every report, aggregating one kill rate.
  ///
  /// A root sweep of a federated workspace imports no sub-package, so every
  /// sub-package mutant survives a suite that never ran its tests. Routing the
  /// files to their owner is the difference between a real verdict and a false
  /// red.
  Future<int> _runPackages({
    required MutationScope scope,
    required String configPath,
    required List<String> files,
    required String outDir,
    required int minKillRate,
    required bool json,
  }) async {
    final fallback = WorkspacePackage(
      root: '.',
      testCommand: _scopeCommands(configPath).firstOrNull ?? 'dart test -j 2',
    );
    final owners = <String, WorkspacePackage>{};
    final groups = <String, List<String>>{};
    for (final file in files) {
      final owner = scope.packageFor(file) ?? fallback;
      owners[owner.root] = owner;
      groups.putIfAbsent(owner.root, () => <String>[]).add(file);
    }
    final roots = groups.keys.toList()..sort();
    var judged = 0;
    var notKilled = 0;
    for (final root in roots) {
      final package = owners[root]!;
      final packageFiles = groups[root]!;
      final dir = '$outDir/${root == '.' ? 'root' : root.replaceAll('/', '_')}';
      final config = File('$dir/scope.xml')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(_packageManifest(package, packageFiles));
      final exit = await sweepRunner(config.path, dir, root);
      final report = _findReport(dir);
      if (report == null) {
        stderr.writeln(
          'mutation_gate: ${package.root} sweep exited $exit and wrote no '
          'xunit report under $dir',
        );
        return 2;
      }
      final grade = _tryRows(report.readAsStringSync());
      if (grade == null) {
        stderr.writeln(
          'mutation_gate: ${report.path} is not a mutation_test report',
        );
        return 2;
      }
      final graded = grade.withScope(<String>[
        for (final file in packageFiles) _under(package.root, file),
      ]);
      if (graded.mutants.isEmpty) {
        // An empty report is not a 100% pass: no mutant ran, so the package has
        // no evidence. The non-package path decides the same case through
        // EvidenceGrade; this path has only rows, so it guards them directly.
        stderr.writeln(
          'mutation_gate: FAIL — ${package.root} sweep exited $exit and '
          'recorded 0 mutants under $dir',
        );
        return 1;
      }
      judged += graded.mutants.length - graded.excludedCount;
      notKilled += graded.survivors.length;
      if (json) {
        log(const JsonEncoder.withIndent('  ').convert(graded.toJson()));
      } else {
        for (final line in graded.describe()) {
          log('${package.root}: $line');
        }
      }
    }
    // One verdict: the floor is a property of the aggregate kill rate, not of
    // any single package. A package below the floor with no survivors (every
    // mutant excluded, say) prints `pass` and would fail the run silently, and
    // a low package beside a high one can still meet the documented floor.
    final rate = killRate(judged, notKilled);
    if (rate < minKillRate) {
      stderr.writeln(
        'mutation_gate: FAIL — kill rate $rate% is below the --min-kill-rate '
        'floor of $minKillRate%',
      );
      return 1;
    }
    log('mutation_gate: pass — ${roots.length} package(s), kill rate $rate%');
    return 0;
  }

  /// The one-package manifest a routed sweep runs: this package's files, this
  /// package's command.
  static String _packageManifest(WorkspacePackage package, List<String> files) {
    final buffer = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<mutations version="1.2">')
      ..writeln('  <files>');
    for (final file in files) {
      buffer.writeln('    <file>${_under(package.root, file)}</file>');
    }
    buffer
      ..writeln('  </files>')
      ..writeln('  <commands>')
      ..writeln(
        '    <command group="test" expected-return="0" working-directory="." '
        'timeout="900">${_escapeText(package.testCommand)}</command>',
      )
      ..writeln('  </commands>')
      ..writeln('</mutations>');
    return buffer.toString();
  }

  /// [file] relative to [root]: the spelling a package's own sweep resolves.
  static String _under(String root, String file) =>
      root == '.' || !file.startsWith('$root/')
      ? file
      : file.substring(root.length + 1);

  /// [value] escaped for XML element text.
  static String _escapeText(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  /// Parses `<index>/<count>`, or null when the spec is malformed. A usage
  /// error is the caller's to report and must exit 2 — never an unhandled
  /// exception, which would surface as exit 255 and read as a gate failure.
  static (int, int)? _tryShardSpec(String spec) {
    final parts = spec.split('/');
    final index = parts.length == 2 ? int.tryParse(parts[0]) : null;
    final count = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (index == null ||
        count == null ||
        count < 1 ||
        index < 0 ||
        index >= count) {
      return null;
    }
    return (index, count);
  }

  /// Every Dart source under `lib/`, normalized — the candidate set the
  /// manifest narrows down. A repo that scopes other trees can override this
  /// by passing an explicit `<file>` list that names them.
  List<String> _candidateFiles() {
    final root = Directory('lib');
    if (!root.existsSync()) {
      return const <String>[];
    }
    return <String>[
      for (final entity in root.listSync(recursive: true))
        if (entity is File && entity.path.endsWith('.dart'))
          MutationScope.normalizePath(entity.path),
    ];
  }
}
