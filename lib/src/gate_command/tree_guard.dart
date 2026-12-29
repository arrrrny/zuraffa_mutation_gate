part of '../gate_command.dart';

/// The working tree a sweep mutates, as a standalone check.
///
///     zmutation_gate tree-guard                     # exit 3 when dirty
///     zmutation_gate tree-guard --restore           # put tracked files back
///     zmutation_gate tree-guard --path lib --exec -- dart run zuraffa_mutation_test …
///
/// `mutation_test` rewrites the source under test in place, so a sweep that
/// crashes or is interrupted can leave a mutated file behind, and a pre-existing
/// edit is indistinguishable from a mutant afterwards. This is the guard the
/// gate itself runs before every sweep, exposed so a consumer's shell script can
/// ask the same question without re-implementing `git status` + `git checkout`.
///
/// It is also the Dart twin of the fleet's `scripts/mutation_tree_guard.sh`, so
/// a repo can delete that 245-line script and call this instead: `--path` scopes
/// the guard to the swept slice (a change outside it is none of the sweep's
/// business), and `--exec` wraps a command with check- run- restore- so an
/// interrupted sweep still unwinds.
///
/// Exit codes, the same ones the shell guard used: `0` clean, `2` usage error,
/// `3` already dirty or "cannot tell", `4` could not restore. A guard that
/// cannot read the tree never calls it clean: an empty `git status` from a
/// broken git is indistinguishable from a clean tree, so it is reported as
/// "cannot tell" instead.
extension _GateCommandTreeGuard on GateCommand {
  Future<int> _treeGuard(ArgResults command, String root) async {
    final paths = command.multiOption('path');
    final restore = command.flag('restore');
    final exec = command.flag('exec');
    if (restore && exec) {
      return _usage('tree-guard takes --restore or --exec, never both');
    }
    final argv = command.rest;
    if (exec && argv.isEmpty) {
      return _usage('tree-guard --exec needs a command after --');
    }
    if (!exec && argv.isNotEmpty) {
      return _usage(
        'tree-guard takes no positional arguments: name the swept paths with '
        '--path, or wrap a command with --exec -- <command>',
      );
    }

    final guard = await _WorkingTreeGuard.begin(
      directory: root,
      paths: paths,
      includeUntracked: false,
    );
    if (guard == null) {
      log('mutation_gate: not a git work tree — nothing to guard');
      return 0;
    }
    if (!guard.known) return _treeGuardCannotTell(guard.root, 'whether');

    if (restore) {
      final restored = await guard.restore(log: log, paths: paths);
      return restored ? 0 : 4;
    }

    if (guard.dirty.isNotEmpty) {
      stderr.writeln(
        'mutation_gate: the swept tree at ${guard.root} is already modified, '
        'refusing to sweep:',
      );
      for (final entry in guard.dirty) {
        stderr.writeln('    $entry');
      }
      stderr.writeln(
        '  A leftover mutant reads as the ORIGINAL and the real source is then '
        'reported as a survivor. Restore it before sweeping:',
      );
      for (final path in paths.isEmpty ? const <String>['.'] : paths) {
        stderr.writeln('    git -C ${guard.root} checkout -- $path');
      }
      return 3;
    }

    if (!exec) {
      log('mutation_gate: the working tree is clean at ${guard.root}');
      return 0;
    }

    // The command runs where the caller stands, not at the work-tree root: a
    // wrapper must not move a sweep (or the `dart run` inside it) somewhere
    // else, and the shell guard this replaces inherited the caller's directory.
    final (executable, isolated) = _isolatedChildInvocation(
      argv.first,
      argv.skip(1).toList(growable: false),
    );
    final status = await GateCommand.runChildProcess(executable, isolated);
    final restored = await guard.restore(log: log, paths: paths);
    if (!restored) {
      stderr.writeln(
        'mutation_gate: the command exited $status before the swept tree was '
        'restored',
      );
      return 4;
    }
    return status;
  }

  int _treeGuardCannotTell(String root, String what) {
    stderr.writeln(
      'mutation_gate: FAIL — git status failed in $root; cannot tell $what '
      'the swept tree is clean',
    );
    return 3;
  }
}
