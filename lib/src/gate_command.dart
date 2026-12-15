import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:xml/xml.dart';

import 'evidence_grade.dart';
import 'mutation_grade.dart';
import 'mutation_scope.dart';
import 'mutation_survey.dart';
import 'mutation_weights.dart';
import 'shard_aggregate.dart';
import 'shard_plan.dart';
import 'workspace.dart';

part 'gate_command/parser.dart';
part 'gate_command/run_command.dart';
part 'gate_command/shard_plan.dart';
part 'gate_command/aggregate.dart';
part 'gate_command/survey.dart';
part 'gate_command/measure_weights.dart';
part 'gate_command/packages.dart';
part 'gate_command/working_tree_guard.dart';
part 'gate_command/delta.dart';
part 'gate_command/tree_guard.dart';
part 'gate_command/ratchet.dart';

/// Runs `mutation_test` and returns its exit code.
typedef SweepRunner = Future<int> Function(
  String configPath,
  String outputDir,
  String packageDir,
);

/// [path] resolved against [root], the checkout a subcommand was pointed at.
///
/// Subcommands never move the process-wide working directory — it is shared
/// with every concurrent suite and lane — so every relative path they read or
/// write is resolved through here instead.
String _rooted(String root, String path) => '$root/$path';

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
  }) => runChildProcess(
    Platform.resolvedExecutable,
    sweepArguments(configPath, outputDir, dry: dry),
    workingDirectory: packageDir,
    timeout: _sweepTimeout(),
  );

  /// The hard bound on one sweep, from `MUTATION_SWEEP_TIMEOUT_SECONDS`.
  ///
  /// Unset means unbounded, which is what every sweep did before the bound
  /// existed: a legitimately long shard must not be killed by a default nobody
  /// asked for. CI (or a dispatcher sharing the host) sets it so an orphaned
  /// sweep cannot hold a lane forever.
  static Duration? _sweepTimeout() {
    final raw = Platform.environment['MUTATION_SWEEP_TIMEOUT_SECONDS'];
    final seconds = raw == null ? null : int.tryParse(raw.trim());
    return seconds == null || seconds < 1 ? null : Duration(seconds: seconds);
  }

  /// Runs [executable] and streams its output, instead of buffering it.
  ///
  /// The sweep is a long mutation run: `Process.run` held every line in RAM
  /// until it exited, so a hung sweep printed nothing, could not be bounded,
  /// and a killed gate left `mutation_test` and its `dart test` workers running
  /// against a half-mutated tree. This starts the child, forwards
  /// `SIGINT`/`SIGTERM` to it and its descendants, and bounds it with
  /// [timeout] when one is given.
  ///
  /// Returns the child's exit code, `2` when the sweep timed out (a
  /// configuration failure: no verdict was produced), or the conventional
  /// `130`/`143` when a signal cut it short.
  static Future<int> runChildProcess(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Duration? timeout,
  }) async {
    final Process process;
    try {
      process = await Process.start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
      );
    } on ProcessException catch (error) {
      stderr.writeln(
        'mutation_gate: cannot start $executable: ${error.message}',
      );
      return 2;
    }
    // Malformed bytes are replaced, not thrown: a child that prints binary
    // output must still answer with its exit code, which is the verdict.
    final stdoutDone = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(stdout.write)
        .asFuture<void>();
    final stderrDone = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(stderr.write)
        .asFuture<void>();

    var timedOut = false;
    Timer? killTimer;
    final timeoutTimer = timeout == null
        ? null
        : Timer(timeout, () {
            timedOut = true;
            _signalTree(process.pid, ProcessSignal.sigterm);
            // A child that ignores SIGTERM must not outlive the bound.
            killTimer = Timer(const Duration(seconds: 5), () {
              _signalTree(process.pid, ProcessSignal.sigkill);
            });
          });

    ProcessSignal? received;
    final signals = <StreamSubscription<ProcessSignal>>[];
    if (!Platform.isWindows) {
      for (final signal in <ProcessSignal>[
        ProcessSignal.sigint,
        ProcessSignal.sigterm,
      ]) {
        try {
          signals.add(
            signal.watch().listen((ProcessSignal delivered) {
              received ??= delivered;
              _signalTree(process.pid, delivered);
            }),
          );
        } on SignalException {
          // A host that cannot watch this signal keeps the default
          // disposition: the sweep still dies with the gate.
        }
      }
    }

    final int code;
    try {
      code = await process.exitCode;
    } finally {
      timeoutTimer?.cancel();
      killTimer?.cancel();
      for (final subscription in signals) {
        await subscription.cancel();
      }
      // Concurrently: two pipes held by the same descendant cost one bound,
      // not two.
      await Future.wait(<Future<void>>[_drain(stdoutDone), _drain(stderrDone)]);
    }

    if (timedOut) {
      stderr.writeln(
        'mutation_gate: the sweep timed out after ${timeout!.inSeconds}s and '
        'was killed',
      );
      return 2;
    }
    if (received == ProcessSignal.sigint) return 130;
    if (received == ProcessSignal.sigterm) return 143;
    return code;
  }

  /// How long the pipes of an exited child may take to close.
  ///
  /// A pipe closes only when every writer closes it, and a descendant that
  /// inherited stdout can outlive the child that spawned it (an orphaned
  /// `dart test` worker after a crashed `mutation_test`, or one that ignored
  /// the SIGTERM sent on timeout). Awaiting such a pipe forever would undo the
  /// bound the sweep just enforced.
  static const Duration _drainTimeout = Duration(seconds: 5);

  /// Waits for one pipe to close, but never past [_drainTimeout].
  ///
  /// Abandoning the pipe is not a failure: the child is gone and its exit code
  /// is the verdict, so a descendant still holding the write end must not hold
  /// the gate.
  static Future<void> _drain(Future<void> done) async {
    await done.timeout(_drainTimeout, onTimeout: () {});
  }

  /// Sends [signal] to [pid], its process group when it owns one, and every
  /// descendant.
  ///
  /// The group is tried first (`kill(-pid)`), which reaches the whole tree at
  /// once when the host started the sweep as a group leader; when it does not
  /// own a group that call answers ESRCH and the walk covers the tree instead.
  /// `mutation_test` spawns `dart test` workers as children, so killing only
  /// the direct child is what orphans them.
  static void _signalTree(int pid, ProcessSignal signal) {
    Process.killPid(-pid, signal);
    for (final child in _descendants(pid)) {
      Process.killPid(child, signal);
    }
    Process.killPid(pid, signal);
  }

  /// Every descendant of [pid], deepest first, via `pgrep -P`.
  static List<int> _descendants(int pid) {
    final found = <int>[];
    void walk(int parent) {
      final List<String> lines;
      try {
        final result = Process.runSync('pgrep', <String>['-P', '$parent']);
        if (result.exitCode != 0) return;
        lines = (result.stdout as String).split('\n');
      } on ProcessException {
        return;
      }
      for (final line in lines) {
        final child = int.tryParse(line.trim());
        if (child == null) continue;
        walk(child);
        found.add(child);
      }
    }

    walk(pid);
    return found;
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

  ArgParser buildParser() => _buildParser();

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
    final command = options.command;
    final rootOption = options.option('root');
    if (rootOption != null) {
      final dir = Directory(rootOption);
      if (!dir.existsSync()) {
        stderr.writeln('mutation_gate: no such root: $rootOption');
        return 2;
      }
    }
    if (command != null) {
      // The subcommands resolve every path against `--root` explicitly instead
      // of moving the process-wide working directory: `Directory.current` is
      // shared by every isolate in the process, so a chdir here races any
      // concurrent suite or lane that reads a relative path.
      return await _runSubcommand(
        command,
        rootOption == null
            ? Directory.current.path
            : Directory(rootOption).absolute.path,
      );
    }

    // `--root` moves the process-wide working directory, and every relative
    // path below (the manifest, the diff, the reports) is read against it. It is
    // restored in a `finally`: a caller that runs the gate in-process (a test,
    // the dispatcher, another lane's task) must not inherit the root this run
    // needed, and a throw mid-gate must not leave the process somewhere else.
    final previous = Directory.current.path;
    if (rootOption != null) {
      Directory.current = Directory(rootOption).absolute.path;
    }
    try {
      return await _execute(options);
    } on FormatException catch (error) {
      // A malformed manifest, weights table or regex is a configuration error
      // (exit 2), never an uncaught exception that surfaces as 255 and reads as
      // a gate failure. AGENTS.md: fails closed, with the reason named.
      return _usage(error.message);
    } on FileSystemException catch (error) {
      final where = error.path == null ? '' : ' (${error.path})';
      return _usage('${error.message}$where');
    } finally {
      Directory.current = previous;
    }
  }

  /// Routes a `zmutation_gate <command>` invocation to its handler.
  ///
  /// The subcommands are the fleet's shell/Python glue as first-class Dart:
  /// each one is a thin invocation a consumer repo can call instead of keeping
  /// its own forked copy.
  Future<int> _runSubcommand(ArgResults command, String root) async {
    if (command.flag('help')) {
      log(buildParser().commands[command.name]!.usage);
      return 0;
    }
    return switch (command.name) {
      'delta' => _delta(command, root),
      'tree-guard' => _treeGuard(command, root),
      'ratchet' => _ratchet(command, root),
      _ => _usage('unknown command ${command.name}'),
    };
  }

  /// Everything after option parsing, with `--root` already in effect.
  Future<int> _execute(ArgResults options) async {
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
      return _emitChangedConfig(
        options,
        changedOut,
        configPath,
        scope,
        scopeFiles,
      );
    }

    final measure = options.option('measure-weights');
    if (options.flag('allow-dirty') && measure == null) {
      return _usage('--allow-dirty applies to --measure-weights only');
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

    if (measure != null) {
      return _measureWeights(
        scopeFiles,
        measure,
        options.option('out')!,
        configPath,
        allowDirty: options.flag('allow-dirty'),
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
      return _emitShardPlan(planSpec, scopeFiles, weights);
    }

    final emitSpec = options.option('emit-shard-config');
    if (emitSpec != null) {
      return _emitShardConfig(
        emitSpec,
        options,
        scope,
        scopeFiles,
        weights,
        commandTimeout,
      );
    }
    return _sweepAndGrade(
      options,
      scope,
      configPath,
      scopeFiles,
      plan,
      shardSpec,
      minKillRate,
      commandTimeout,
    );
  }

  /// Reports a usage error and returns the CLI's exit code for one.
  int _usage(String message) {
    stderr.writeln('mutation_gate: $message');
    return 2;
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
