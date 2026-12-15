part of '../gate_command.dart';

/// The working tree a sweep mutates, as a standalone check.
///
///     zmutation_gate tree-guard            # exit 1 when the tree is dirty
///     zmutation_gate tree-guard --restore  # put tracked files back
///
/// `mutation_test` rewrites the source under test in place, so a sweep that
/// crashes or is interrupted can leave a mutated file behind, and a pre-existing
/// edit is indistinguishable from a mutant afterwards. This is the guard the
/// gate itself runs before every sweep, exposed so a consumer's shell script can
/// ask the same question without re-implementing `git status` + `git checkout`.
extension _GateCommandTreeGuard on GateCommand {
  Future<int> _treeGuard(ArgResults command, String root) async {
    final guard = await _WorkingTreeGuard.begin(directory: root);
    if (guard == null) {
      log('mutation_gate: not a git work tree — nothing to guard');
      return 0;
    }
    if (command.flag('restore')) {
      await guard.restore(log: log);
      return 0;
    }
    if (guard.dirty.isEmpty) {
      log('mutation_gate: the working tree is clean at ${guard.root}');
      return 0;
    }
    stderr.writeln(
      'mutation_gate: the working tree at ${guard.root} carries changes:',
    );
    for (final entry in guard.dirty) {
      stderr.writeln('    $entry');
    }
    return 1;
  }
}
