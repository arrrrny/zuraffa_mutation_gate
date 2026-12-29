part of '../gate_command.dart';

/// Runs the federated routing path of a sweep: every mutant runs its OWN
/// package's test command in that package's directory, grading each report and
/// aggregating one kill rate. The caller (`_sweepAndGrade`) invokes this only
/// when [scope] is federated and no `--report`/`--shard` slice applies; the
/// local-full consent refusal and the sweep itself live here so the
/// single-package grading path above stays uncluttered.
extension _GateCommandRunFederated on GateCommand {
  Future<int> _runFederated({
    required MutationScope scope,
    required String configPath,
    required List<String> shardFiles,
    required String outDir,
    required int minKillRate,
    required bool json,
    required bool failFast,
    required bool strict,
    required MutationWeights? weights,
    required int? commandTimeout,
    required String root,
    required SweepRunner sweep,
    required bool needsLocalConsent,
  }) async {
    if (needsLocalConsent) {
      stderr.writeln('mutation_gate: $_localFullRefusal');
      return 2;
    }
    return await _guarded(
          () => _runPackages(
            scope: scope,
            configPath: configPath,
            files: shardFiles,
            outDir: outDir,
            minKillRate: minKillRate,
            json: json,
            failFast: failFast,
            strict: strict,
            weights: weights,
            commandTimeout: commandTimeout,
            checkoutRoot: root,
            runner: sweep,
          ),
          root: root,
        ) ??
        2;
  }
}
