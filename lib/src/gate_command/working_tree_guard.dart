part of '../gate_command.dart';

extension _GateCommandWorkingTreeGuard1 on GateCommand {
  /// Runs [body] with the working tree protected, or returns null when the
  /// tree is not clean enough to sweep.
  ///
  /// `mutation_test` rewrites the source under test in place, so a sweep that
  /// crashes, times out or is interrupted can leave a mutated file behind. The
  /// guard refuses to start on a tree that already carries tracked changes (a
  /// pre-existing edit is indistinguishable from a mutant afterwards), and puts
  /// every tracked file back when [body] finishes for ANY reason.
  ///
  /// Outside a git checkout there is neither a tree to check nor one to
  /// restore, so [body] runs unguarded: the gate is not a git-only tool.
  ///
  /// [allowDirty] skips the guard entirely, refusal and restore alike. It is
  /// for a caller whose tree is dirty on purpose and whose [body] writes no
  /// source: the ratchet promotes scope entries and then re-measures, and a
  /// restore there would revert the promotion and the table just measured.
  Future<int?> _guarded(
    Future<int> Function() body, {
    bool allowDirty = false,
  }) async {
    if (allowDirty) return body();
    final guard = await _WorkingTreeGuard.begin();
    if (guard == null) return body();
    if (guard.dirty.isNotEmpty) {
      stderr.writeln(
        'mutation_gate: refusing to sweep a dirty working tree — '
        'mutation_test rewrites sources in place, so these changes cannot be '
        'told apart from mutants afterwards:',
      );
      for (final entry in guard.dirty) {
        stderr.writeln('    $entry');
      }
      return null;
    }
    try {
      return await body();
    } finally {
      await guard.restore(log: log);
    }
  }
}

/// The git working tree a sweep mutates: checked before it runs, restored
/// after it, however it ends.
final class _WorkingTreeGuard {
  /// The work tree's root, so restore is never run against a subdirectory.
  final String root;

  /// Tracked files that already differ from HEAD (`XY path`, porcelain).
  final List<String> dirty;

  const _WorkingTreeGuard(this.root, this.dirty);

  /// The guard for the checkout at [directory] (default: the process working
  /// directory), or null when it is not a git work tree (or git is not
  /// installed).
  static Future<_WorkingTreeGuard?> begin({String? directory}) async {
    final root = await _git(<String>[
      'rev-parse',
      '--show-toplevel',
    ], directory: directory);
    if (root == null || root.trim().isEmpty) return null;
    final trimmed = root.trim();
    return _WorkingTreeGuard(trimmed, await _dirty(trimmed));
  }

  /// Puts every tracked file back the way HEAD has it.
  ///
  /// Untracked files are left alone: the sweep's own output directory lives
  /// there, and a guard that deleted it would destroy the report it exists to
  /// protect. The index is reset first: `checkout -- .` copies the INDEX over
  /// the work tree, so a sweep that staged a mutated file would otherwise be
  /// "restored" to the mutation.
  Future<void> restore({required void Function(String line) log}) async {
    final changed = await _dirty(root);
    if (changed.isEmpty) return;
    await _git(<String>['reset', '-q', '--', '.'], directory: root);
    await _git(<String>['checkout', '--', '.'], directory: root);
    final left = await _dirty(root);
    if (left.isNotEmpty) {
      // The restore is the safety net: a failure here leaves mutants in the
      // tree, and a success message over that would be the one lie it must
      // never tell.
      log(
        'mutation_gate: could not restore ${left.length} tracked file(s): '
        '${left.join(', ')}',
      );
      return;
    }
    log(
      'mutation_gate: restored ${changed.length} tracked file(s) the sweep '
      'left modified',
    );
  }

  static Future<List<String>> _dirty(String root) async {
    final status = await _git(<String>[
      'status',
      '--porcelain',
      '--untracked-files=no',
    ], directory: root);
    if (status == null) return const <String>[];
    return <String>[
      for (final line in status.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
  }

  /// One git invocation, or null when git is absent, answers non-zero, or
  /// outlives [_gitTimeout].
  ///
  /// Bounded like every other git call the gate makes: `begin()` runs before
  /// every guarded sweep and `restore()` after it, so a wedged git (a network
  /// filesystem, an index lock held by a hung process) must not hang the gate
  /// exactly where the guard is making it safer.
  static Future<String?> _git(List<String> args, {String? directory}) async {
    try {
      final result = await Process.run(
        'git',
        args,
        workingDirectory: directory,
      ).timeout(_gitTimeout);
      if (result.exitCode != 0) return null;
      return result.stdout as String;
    } on ProcessException {
      return null;
    } on TimeoutException {
      return null;
    }
  }
}
