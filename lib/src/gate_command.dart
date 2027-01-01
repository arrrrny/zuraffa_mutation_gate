import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:xml/xml.dart';
import 'package:zorphy_annotation/zorphy_annotation.dart';

import 'evidence_grade.dart';
import 'measure_plan.dart';
import 'mutation_exclusions.dart';
import 'mutation_grade.dart';
import 'mutation_scope.dart';
import 'mutation_survey.dart';
import 'mutation_weights.dart';
import 'scope_namespace.dart';
import 'shard_aggregate.dart';
import 'shard_plan.dart';
import 'survivor_issues.dart';
import 'workspace.dart';

part 'gate_command/parser.dart';
part 'gate_command/run_command.dart';
part 'gate_command/run_command_output.dart';
part 'gate_command/run_federated.dart';
part 'gate_command/shard_plan.dart';
part 'gate_command/aggregate.dart';
part 'gate_command/certify.dart';
part 'gate_command/survey.dart';
part 'gate_command/measure_weights.dart';
part 'gate_command/packages.dart';
part 'gate_command/packages_manifest.dart';
part 'gate_command/working_tree_guard.dart';
part 'gate_command/delta.dart';
part 'gate_command/tree_guard.dart';
part 'gate_command/ratchet.dart';
part 'gate_command/ratchet_helpers.dart';
part 'gate_command/auto_scope.dart';
part 'gate_command/init.dart';
part 'gate_command/sync.dart';
part 'gate_command/measure.dart';
part 'gate_command/measure_worktree.dart';
part 'gate_command/measure_tee.dart';
part 'gate_command/process.dart';
part 'gate_command/issues.dart';
part 'gate_command/exclusions.dart';
part 'gate_command/incomplete.dart';

/// The gate's version, held in lockstep with `version:` in pubspec.yaml by
/// test/version_test.dart — a release-prep bump must move both (PUBLISH.md).
/// `zmutation_gate --version` prints it and exits 0 before any manifest or
/// root validation, the same slot `--help` takes, so a script can always ask.
const String gateVersion = '0.20.5';

/// Runs `mutation_test` and returns its exit code.
typedef SweepRunner = Future<int> Function(
  String configPath,
  String outputDir,
  String packageDir,
);

/// Resolves one worktree's dependencies with `sdk` (`dart` or `flutter`) and
/// returns the exit code.
///
/// A separate seam like [SweepRunner]: which SDK a package's pubspec selects is
/// asserted here without a Flutter install on the host.
typedef PubGetRunner = Future<int> Function(String worktree, String sdk);

/// [path] resolved against [root], the checkout the command was pointed at.
///
/// Nothing here moves the process-wide working directory — it is shared with
/// every concurrent suite and lane — so every relative path read or written is
/// resolved through here instead. [root] is `.` when no `--root` was given
/// (the invocation directory), in which case [path] is kept exactly as the
/// caller spelled it; an absolute [path] is already rooted and is returned
/// unchanged.
String _rooted(String root, String path) {
  if (root == '.' || path.isEmpty || Directory(path).isAbsolute) return path;
  return '$root/$path';
}

/// The `--command-timeout` bound (the flag, then `$MUTATION_COMMAND_TIMEOUT`),
/// or null when neither sets one.
///
/// Throws [FormatException] when the value is not a positive number of
/// seconds; every caller reports that as a usage error (exit 2).
int? _commandTimeout(ArgResults options) {
  final raw =
      options.option('command-timeout') ??
      Platform.environment['MUTATION_COMMAND_TIMEOUT'];
  if (raw == null || raw.trim().isEmpty) return null;
  final seconds = int.tryParse(raw.trim());
  if (seconds == null || seconds < 1) {
    throw FormatException(
      '--command-timeout needs a positive number of seconds, not "$raw"',
    );
  }
  return seconds;
}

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

  /// Resolves one shard worktree's dependencies with the SDK its pubspec
  /// selects: `flutter pub get` for a Flutter package, `dart pub get` else.
  final PubGetRunner pubGetRunner;
  final void Function(String line) log;

  /// Where `issues` reads and writes survivor issues.
  ///
  /// Injected like the sweep runners so a test can assert every filing decision
  /// without opening an issue anywhere.
  final SurvivorIssueBackend issueBackend;

  /// Where a relative path on the command line is resolved from.
  ///
  /// `Directory.current` in production. A test injects a directory instead of
  /// assigning `Directory.current`, which is process-wide state: a file that
  /// changes it silently re-roots every other file `dart test` runs beside it,
  /// and that is exactly how `--emit-changed-config` came to fail on a tree it
  /// never touched.
  final Directory Function() invocationDirectory;

  /// How a probe sweeps one file, bounded by the probe's own timeout.
  final ProbeRunner probeRunner;

  /// Whether this process runs as hosted CI, where a full sweep needs no
  /// local consent.
  ///
  /// Derived from the environment in production ([_hostedCi], the same signal
  /// the mutation engine reads). Injected so a test can prove the local
  /// refusal on a hosted runner too, where the environment would exempt it.
  final bool hostedCi;

  /// Whether the sweep was injected by a test instead of being the real
  /// local process.
  ///
  /// The local-scope guard exists to stop a real local full sweep before it
  /// mutates anything; a test's fake runner mutates nothing, so it is exempt.
  /// A production `GateCommand` never sets these.
  final bool _injectedSweep;

  GateCommand({
    SweepRunner? sweepRunner,
    SweepRunner? drySweepRunner,
    PubGetRunner? pubGetRunner,
    void Function(String line)? log,
    SurvivorIssueBackend? issueBackend,
    Directory Function()? invocationDirectory,
    ProbeRunner? probeRunner,
    bool? hostedCi,
  }) : sweepRunner = sweepRunner ?? _runMutationTest,
       drySweepRunner = drySweepRunner ?? _runDryMutationTest,
       pubGetRunner = pubGetRunner ?? _pubGet,
       log = log ?? stdout.writeln,
       issueBackend = issueBackend ?? const GhSurvivorIssueBackend(),
       invocationDirectory = invocationDirectory ?? _currentDirectory,
       probeRunner = probeRunner ?? _probeSweep,
       hostedCi = hostedCi ?? _hostedCi,
       _injectedSweep = sweepRunner != null;

  static Directory _currentDirectory() => Directory.current;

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

  /// The `mutation_test` argv a sweep runs, with `-d` for the census.
  ///
  /// The body lives in `gate_command/process.dart` with the rest of the child
  /// process plumbing; this stays a public static because it is the seam a
  /// test asserts a census by.
  static List<String> sweepArguments(
    String configPath,
    String outputDir, {
    bool dry = false,
    List<String> engineArgs = const <String>[],
  }) =>
      _sweepArguments(configPath, outputDir, dry: dry, engineArgs: engineArgs);

  /// Runs [executable] and streams its output instead of buffering it.
  ///
  /// The body lives in `gate_command/process.dart` with the rest of the child
  /// process plumbing; this stays a public static because the signal, timeout
  /// and descendant suites drive it directly.
  static Future<int> runChildProcess(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Duration? timeout,
  }) => _runChildProcess(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    timeout: timeout,
  );

  ArgParser buildParser() => _buildParser();

  /// The resolved child engine arguments for [options], exposed for hermetic
  /// unit testing without spawning a subprocess.
  static List<String> resolveSweepEngineArguments(
    ArgResults options, {
    required bool hostedCi,
  }) => _sweepEngineArguments(options, hostedCi: hostedCi);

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
    if (options.flag('version')) {
      log(gateVersion);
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
    // The checkout every path is resolved against. `--root` names it; without
    // it `.` is the invocation directory, and every path keeps the spelling
    // the caller gave it.
    final root = rootOption == null ? '.' : Directory(rootOption).absolute.path;
    if (command != null) {
      // The subcommands resolve every path against `--root` explicitly instead
      // of moving the process-wide working directory: `Directory.current` is
      // shared by every isolate in the process, so a chdir here races any
      // concurrent suite or lane that reads a relative path.
      return await _runSubcommand(options, command, root);
    }

    // The top-level flags resolve their paths against [root] too, and never by
    // assigning `Directory.current`: it is process-wide state shared by every
    // concurrent suite and lane in this process, and a gate that moves it
    // re-roots them all until it happens to restore it.
    try {
      return await _execute(options, root);
    } on FormatException catch (error) {
      // A malformed manifest, weights table or regex is a configuration error
      // (exit 2), never an uncaught exception that surfaces as 255 and reads as
      // a gate failure. AGENTS.md: fails closed, with the reason named.
      return _usage(error.message);
    } on FileSystemException catch (error) {
      final where = error.path == null ? '' : ' (${error.path})';
      return _usage('${error.message}$where');
    }
  }

  /// Routes a `zmutation_gate <command>` invocation to its handler.
  ///
  /// The subcommands are the fleet's shell/Python glue as first-class Dart:
  /// each one is a thin invocation a consumer repo can call instead of keeping
  /// its own forked copy.
  Future<int> _runSubcommand(
    ArgResults options,
    ArgResults command,
    String root,
  ) async {
    if (command.flag('help')) {
      log(buildParser().commands[command.name]!.usage);
      return 0;
    }
    return switch (command.name) {
      'delta' => _delta(command, root),
      'tree-guard' => _treeGuard(command, root),
      'ratchet' => _ratchet(command, options, root),
      'init' => _init(command, options, root),
      'sync' => _sync(command, options, root),
      'measure' => _measure(command, options, root, hostedCi: hostedCi),
      'issues' => _fileIssues(command, root),
      'exclusions' => _exclusions(command, options, root),
      'certify' => _certify(command, root),
      _ => _usage('unknown command ${command.name}'),
    };
  }

  /// Everything after option parsing, with [root] the checkout every path is
  /// resolved against.
  Future<int> _execute(ArgResults options, String root) async {
    final engineArgs = _sweepEngineArguments(options, hostedCi: hostedCi);
    if (options.option('changed-since') != null &&
        options.option('base') != null) {
      return _usage(
        '--changed-since and --base select the same diff; pass one',
      );
    }
    final autoScope = options.flag('auto-scope');
    var configPath = options.option('config')!;
    String? autoManifest;
    final MutationScope parsed;
    if (autoScope) {
      final scope = _resolveAutoScope(options, root);
      if (scope == null) return 2;
      (parsed, autoManifest) = scope;
    } else {
      final scopeFile = File(_rooted(root, configPath));
      if (!scopeFile.existsSync()) {
        stderr.writeln('mutation_gate: no scope manifest at $configPath');
        return 2;
      }
      try {
        parsed = MutationScope.parse(scopeFile.readAsStringSync());
      } on FormatException catch (error) {
        stderr.writeln('mutation_gate: $error');
        return 2;
      }
    }
    final scope = _withWorkspace(
      parsed.withGenerated(include: options.flag('include-generated')),
      options.flag('auto-workspace'),
      root,
    );

    final killRateRaw = options.option('min-kill-rate')!;
    final minKillRate = int.tryParse(killRateRaw.trim());
    if (minKillRate == null || minKillRate < 0 || minKillRate > 100) {
      return _usage(
        '--min-kill-rate needs a number between 0 and 100, not "$killRateRaw"',
      );
    }

    var scopeFiles = _resolvedScopeFiles(scope, configPath, root);
    if (scopeFiles == null) return 2;

    final (changedExit, changedFiles) = await _applyChangedOnly(
      options,
      configPath,
      scopeFiles,
      root,
    );
    if (changedExit != null) return changedExit;
    scopeFiles = changedFiles;

    // The scope manifest owns the default: with neither the flag nor the
    // variable set, nothing is rewritten and each `<command>` keeps its own
    // `timeout` (zuraffa_core ships 900). Overriding it is what a machine
    // running several sweeps at once needs, because one mutant under contention
    // is not one mutant on an idle box.
    final int? commandTimeout;
    try {
      commandTimeout = _commandTimeout(options);
    } on FormatException catch (error) {
      return _usage(error.message);
    }

    if (options.flag('list-scope')) {
      if (options.flag('json')) {
        _logJson(<String, Object?>{'files': scopeFiles});
      } else {
        for (final file in scopeFiles) {
          log(file);
        }
      }
      return 0;
    }

    if (options.flag('inert-exclusions')) {
      return _inertExclusions(options, scope, scopeFiles, root);
    }

    // The census is read once, before the aggregate branch, so both the shard
    // aggregate and a swept/reported grade can compute the planned mutant
    // count (issue #93: planned != completed is INCOMPLETE, not a kill-rate
    // failure). An absent or partial table yields an empty/partial weights
    // object and plannedMutants then returns null — no verdict invented.
    final weights = _weights(options.option('weights'), root);

    final aggregateDir = options.option('aggregate-shards');
    if (aggregateDir != null) {
      return _aggregateShards(
        aggregateDir,
        options,
        scopeFiles,
        root,
        weights,
        minKillRate: minKillRate,
      );
    }

    final changedOut = options.option('emit-changed-config');
    if (changedOut != null) {
      return _emitChangedConfig(
        options,
        changedOut,
        configPath,
        scope,
        scopeFiles,
        commandTimeout,
        root,
      );
    }

    // An explicit file set: the caller names the exact files to sweep, so the
    // emitted manifest holds those and nothing else — no diff, no shard
    // partition. A bounded set a diff or a weight shard does not describe.
    final filesOut = options.option('emit-files-config');
    if (filesOut != null) {
      return _emitFilesConfig(
        options,
        filesOut,
        configPath,
        scope,
        scopeFiles,
        commandTimeout,
        root,
      );
    }

    // The sweep needs a manifest on disk, and an auto scope only exists in
    // memory: write it under the out directory before anything reads the
    // config path. A report-only run reads no manifest, so it writes none.
    if (autoScope && options.option('report') == null) {
      configPath = _materializeAutoScope(
        options.option('out')!,
        autoManifest!,
        root,
      );
    }

    final measure = options.option('measure-weights');
    if (options.flag('allow-dirty') && measure == null) {
      return _usage('--allow-dirty applies to --measure-weights only');
    }
    if (options.flag('survey')) {
      if (options.multiOption('file').isEmpty &&
          !hostedCi &&
          !options.flag('allow-local-full') &&
          !_injectedSweep) {
        return _usage(_localFullRefusal);
      }
      return _survey(
        options.multiOption('file'),
        options.multiOption('command'),
        options.option('out')!,
        configPath,
        scopeFiles,
        engineArgs: engineArgs,
        json: options.flag('json'),
        root: root,
      );
    }

    if (measure != null) {
      return _measureWeights(
        scopeFiles,
        _rooted(root, measure),
        _rooted(root, options.option('out')!),
        configPath,
        engineArgs: engineArgs,
        allowDirty: options.flag('allow-dirty'),
        packageDir: root,
        root: root,
      );
    }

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
    final planSpec = options.option('emit-shard-plan');
    if (planSpec != null) {
      return _emitShardPlan(
        planSpec,
        scopeFiles,
        weights,
        options,
        json: options.flag('json'),
      );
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
        configPath,
        root,
      );
    }
    final plan = _partition(
      options,
      scopeFiles,
      weights,
      shardIndexCount?.$2 ?? 1,
    );
    return _sweepAndGrade(
      options,
      scope,
      configPath,
      scopeFiles,
      plan,
      shardSpec,
      minKillRate,
      commandTimeout,
      root,
      engineArgs,
      weights,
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
}
