part of '../gate_command.dart';

/// One mutant as the JSON documents spell it.
Map<String, Object?> _mutantJson(MutantResult mutant) => <String, Object?>{
  'file': mutant.file,
  'line': mutant.line,
  'mutator': mutant.mutator,
  'detail': mutant.detail,
};

/// The grade of a run that swept no file: a measured zero-mutant run, not an
/// unmeasured one.
final MutationGrade _zeroGrade = MutationGrade.fromTrusted(
  mutants: const <MutantResult>[],
  zeroMutantFiles: const <String>[],
);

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
  ///
  /// A skipped sweep measured zero mutants, and consumers parse the aggregate
  /// tally (`N killed` / `N survived`) out of the output: a bare skip line
  /// records the run as unmeasured (issue #80). Both shapes therefore carry
  /// the zero grade beside the skip.
  void _logSkip(ArgResults options, String reason) {
    if (options.flag('json')) {
      _logJson(<String, Object?>{
        'skipped': true,
        'reason': reason,
        ..._zeroGrade.toWire(),
      });
    } else {
      log('mutation_gate: SKIPPED: $reason');
      log(_zeroGrade.tally);
    }
  }
}
