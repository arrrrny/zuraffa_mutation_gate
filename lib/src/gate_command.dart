import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';

import 'mutation_grade.dart';
import 'mutation_scope.dart';
import 'mutation_weights.dart';
import 'shard_plan.dart';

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
  final void Function(String line) log;

  GateCommand({SweepRunner? sweepRunner, void Function(String line)? log})
    : sweepRunner = sweepRunner ?? _runMutationTest,
      log = log ?? stdout.writeln;

  static Future<int> _runMutationTest(
    String configPath,
    String outputDir,
    String packageDir,
  ) async {
    final result = await Process.run(Platform.resolvedExecutable, <String>[
      'run',
      'mutation_test',
      '-f',
      'all',
      '-o',
      outputDir,
      configPath,
    ], workingDirectory: packageDir);
    stdout.write(result.stdout);
    stderr.write(result.stderr);
    return result.exitCode;
  }

  ArgParser buildParser() => ArgParser()
    ..addOption(
      'config',
      defaultsTo: 'mutation-scope.xml',
      help: 'The scope manifest to sweep or partition.',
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
    ..addOption('shard', help: 'Gate one slice only, as `<index>/<count>`.')
    ..addOption(
      'emit-shard-config',
      help:
          'Write the manifest for one slice, as `<index>/<count>`, to stdout.',
    )
    ..addOption(
      'weights',
      help: 'Mass-weight manifest used to partition the scope.',
    )
    ..addFlag(
      'strict',
      negatable: false,
      help: 'Fail on a scoped file that produced no mutant.',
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
      stderr.writeln('zmutation_gate: ${error.message}');
      stderr.writeln(buildParser().usage);
      return 2;
    }
    if (options.flag('help')) {
      log(buildParser().usage);
      return 0;
    }

    final configPath = options.option('config')!;
    final scopeFile = File(configPath);
    if (!scopeFile.existsSync()) {
      stderr.writeln('zmutation_gate: no scope manifest at $configPath');
      return 2;
    }

    final MutationScope scope;
    try {
      scope = MutationScope.parse(scopeFile.readAsStringSync());
    } on FormatException catch (error) {
      stderr.writeln('zmutation_gate: $error');
      return 2;
    }

    final scopeFiles = scope.resolve(_candidateFiles());
    if (scopeFiles.isEmpty) {
      stderr.writeln(
        'zmutation_gate: $configPath resolves to zero files — refusing to '
        'report green over an empty scope',
      );
      return 2;
    }

    final weights = _weights(options.option('weights'));
    final shardSpec = options.option('shard');
    final plan = ShardPlan.partition(
      files: scopeFiles,
      count: shardSpec == null ? 1 : _parseShardSpec(shardSpec).$2,
      weights: weights.byPath,
    );

    final emitSpec = options.option('emit-shard-config');
    if (emitSpec != null) {
      final (index, count) = _parseShardSpec(emitSpec);
      final emitPlan = ShardPlan.partition(
        files: scopeFiles,
        count: count,
        weights: weights.byPath,
      );
      log(emitPlan.emitConfig(scope: scope, shardIndex: index));
      return 0;
    }

    var shardFiles = scopeFiles;
    var effectiveConfig = configPath;
    if (shardSpec != null) {
      final (index, _) = _parseShardSpec(shardSpec);
      shardFiles = plan.shards[index];
      if (shardFiles.isEmpty) {
        // A slice can legitimately own nothing when the scope is smaller than
        // the shard count: it passes with zero evidence, loudly.
        log('zmutation_gate: shard $shardSpec owns no files — 0/0 evidence');
        return 0;
      }
      final shardDir = Directory(options.option('out')!)
        ..createSync(recursive: true);
      final shardConfig = File('${shardDir.path}/shard-scope.xml')
        ..writeAsStringSync(plan.emitConfig(scope: scope, shardIndex: index));
      effectiveConfig = shardConfig.path;
    }

    final MutationGrade grade;
    final reportPath = options.option('report');
    if (reportPath != null) {
      final report = File(reportPath);
      if (!report.existsSync()) {
        stderr.writeln('zmutation_gate: no report at $reportPath');
        return 2;
      }
      final parsed = _parseReport(report);
      if (parsed == null) {
        return 2;
      }
      grade = parsed;
    } else {
      final outDir = options.option('out')!;
      final exitCode = await sweepRunner(effectiveConfig, outDir, '.');
      final report = File('$outDir/mutation-test.xunit.xml');
      if (!report.existsSync()) {
        stderr.writeln(
          'zmutation_gate: the sweep exited $exitCode and wrote no report at '
          '${report.path}',
        );
        return 2;
      }
      final parsed = _parseReport(report);
      if (parsed == null) {
        return 2;
      }
      grade = parsed;
    }

    final graded = grade.withScope(shardFiles);
    if (options.flag('json')) {
      log(const JsonEncoder.withIndent('  ').convert(graded.toJson()));
    } else {
      for (final line in graded.describe(strict: options.flag('strict'))) {
        log(line);
      }
    }
    return _exitCode(graded, strict: options.flag('strict'));
  }

  /// Parses a report, or reports the configuration error and returns null.
  ///
  /// A truncated or unreadable report must exit 2 (config error), never 1
  /// (a gate failure with survivors) and never 0.
  MutationGrade? _parseReport(File report) {
    try {
      return MutationGrade.parse(report.readAsStringSync());
    } on FormatException catch (error) {
      stderr.writeln('zmutation_gate: ${report.path}: ${error.message}');
      return null;
    }
  }

  static int _exitCode(MutationGrade grade, {required bool strict}) {
    if (!grade.passed) {
      if (grade.survivors.isNotEmpty) {
        return 1;
      }
      if (strict && grade.zeroMutantFiles.isNotEmpty) {
        return 1;
      }
    }
    return 0;
  }

  MutationWeights _weights(String? path) {
    if (path == null || !File(path).existsSync()) {
      return const MutationWeights(<String, int>{});
    }
    return MutationWeights.parse(File(path).readAsStringSync());
  }

  static (int, int) _parseShardSpec(String spec) {
    final parts = spec.split('/');
    final index = parts.length == 2 ? int.tryParse(parts[0]) : null;
    final count = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (index == null ||
        count == null ||
        count < 1 ||
        index < 0 ||
        index >= count) {
      throw FormatException(
        '`$spec` is not a valid `<index>/<count>` shard spec',
      );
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
