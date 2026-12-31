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
    String? root,
  }) async {
    if (allowDirty) return body();
    // Tracked changes only: the sweep writes its own untracked output (the
    // report under <root>/mutation-out and friends) and the restore leaves it
    // alone, so an untracked file is neither a pre-existing edit nor something
    // the restore clobbers — whole-tree mode must pass false, matching
    // ratchet.dart:263 / tree_guard.dart:48 and the issue-122 contract. The
    // default is true so a caller that wants untracked counted opts in
    // deliberately; the sweep path does not.
    final guard = await _WorkingTreeGuard.begin(
      directory: root,
      includeUntracked: false,
    );
    if (guard == null) return body();
    if (!guard.known) {
      // An unreadable `git status` is not an empty one: proceeding would sweep
      // a tree nobody verified, and a pre-existing edit would survive the
      // restore as if it were the original.
      stderr.writeln(
        'mutation_gate: refusing to sweep ${guard.root} — git status failed, '
        'so the working tree cannot be read as clean',
      );
      return null;
    }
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
    int? sweepExit;
    try {
      sweepExit = await body();
    } finally {
      // The restore is the last half of the guard: a sweep whose mutants are
      // still on disk has no trustworthy exit code, so a failed restore erases
      // it instead of letting a 0 through.
      final restored = await guard.restore(log: log);
      if (!restored) {
        stderr.writeln(
          'mutation_gate: FAIL — the sweep left tracked files modified at '
          '${guard.root} and they could not be restored; its exit code is '
          'discarded',
        );
        sweepExit = null;
      }
    }
    return sweepExit;
  }
}

/// The git working tree a sweep mutates: checked before it runs, restored
/// after it, however it ends.
///
/// The body lives in `gate_command/working_tree_guard.dart` with the rest of
/// the guard; `tree-guard` runs the same class scoped to a swept slice.
final class _WorkingTreeGuard {
  /// The work tree's root, so restore is never run against a subdirectory.
  final String root;

  /// Tracked files that already differ from HEAD.
  final List<String> dirty;

  /// Whether [dirty] is a measurement (`git status` answered) or a guess (it
  /// did not). A guard that cannot read the tree must never be read as "clean".
  final bool known;

  /// Whether [dirty] counts untracked files, as passed to [begin];
  /// the restore uses the same setting so it never mistakes an untracked
  /// file for a leftover tracked mutation.
  final bool includeUntracked;

  const _WorkingTreeGuard(
    this.root,
    this.dirty, {
    this.known = true,
    this.includeUntracked = true,
  });

  /// The guard for the checkout at [directory] (default: the process working
  /// directory), or null when it is not a git work tree (or git is not
  /// installed).
  ///
  /// [paths] scopes the guard to the slice a sweep mutates, repo-relative;
  /// empty guards the whole tree. [includeUntracked] counts untracked files
  /// as dirty (the tree-guard's contract); the ratchet passes false, because
  /// it sweeps only tracked batch files and restores only tracked paths — an
  /// untracked file is neither a pre-existing edit nor something the restore
  /// clobbers. Returns a guard with `known: false` when git could not answer,
  /// so the caller can say "cannot tell" instead of "clean".
  static Future<_WorkingTreeGuard?> begin({
    String? directory,
    List<String> paths = const <String>[],
    bool includeUntracked = true,
  }) async {
    final root = await _git(<String>[
      'rev-parse',
      '--show-toplevel',
    ], directory: directory);
    if (root == null || root.trim().isEmpty) return null;
    final trimmed = root.trim();
    final dirty = await _dirty(
      trimmed,
      paths,
      includeUntracked: includeUntracked,
    );
    if (dirty == null) {
      return _WorkingTreeGuard(
        trimmed,
        const <String>[],
        known: false,
        includeUntracked: includeUntracked,
      );
    }
    return _WorkingTreeGuard(
      trimmed,
      dirty,
      includeUntracked: includeUntracked,
    );
  }

  /// Puts every tracked file back the way HEAD has it, returning whether the
  /// tree is clean afterwards.
  ///
  /// Untracked files are left alone: the sweep's own output directory lives
  /// there, and a guard that deleted it would destroy the report it exists to
  /// protect. The index is reset first: `checkout -- .` copies the INDEX over
  /// the work tree, so a sweep that staged a mutated file would otherwise be
  /// "restored" to the mutation.
  ///
  /// A restore that leaves a modified file behind is the one lie this must
  /// never tell, so it reports false: `tree-guard` exits 4 on it, while a
  /// guarded sweep discards its exit code (exit 2).
  Future<bool> restore({
    required void Function(String line) log,
    List<String> paths = const <String>[],
  }) async {
    final changed = await _dirty(
      root,
      paths,
      includeUntracked: includeUntracked,
    );
    if (changed == null) {
      stderr.writeln(
        'mutation_gate: could not read the tree at $root; a sweep there '
        'cannot be undone',
      );
      return false;
    }
    if (changed.isEmpty) return true;
    final scoped = paths.isEmpty ? const <String>['.'] : paths;
    await _git(<String>['reset', '-q', '--', ...scoped], directory: root);
    if (paths.isEmpty) {
      await _git(<String>['checkout', '--', '.'], directory: root);
    } else {
      for (final path in paths) {
        await _git(<String>['checkout', '--', path], directory: root);
      }
    }
    final left = await _dirty(root, paths, includeUntracked: includeUntracked);
    if (left == null || left.isNotEmpty) {
      log(
        'mutation_gate: could not restore ${left?.length ?? 0} tracked '
        'file(s) the sweep left modified: ${left?.join(', ') ?? '(cannot tell)'}',
      );
      return false;
    }
    log(
      'mutation_gate: restored ${changed.length} tracked file(s) the sweep '
      'left modified',
    );
    return true;
  }

  /// The modified entries under [paths], or null when git could not answer.
  ///
  /// Scoped mode runs `git status -z`, because the quoted listing octal-escapes
  /// a non-ASCII path and the escaped spelling is not the file `git checkout`
  /// needs back; `-z` also separates the two fields of a rename/copy entry,
  /// which are consumed as one. Whole-tree mode keeps the plainer list it always
  /// printed.
  static Future<List<String>?> _dirty(
    String root,
    List<String> paths, {
    bool includeUntracked = true,
  }) async {
    if (paths.isEmpty) {
      // Whole-tree mode honours [includeUntracked] exactly like the scoped
      // mode below it: the flag, not the mode, decides whether an untracked
      // file counts as dirty. Every whole-tree caller passes false (tracked
      // edits only, issue 122 contract); a default-true caller must not have
      // its untracked files silently ignored.
      final args = <String>['status', '--porcelain'];
      if (!includeUntracked) args.add('--untracked-files=no');
      final status = await _git(args, directory: root);
      if (status == null) return null;
      return <String>[
        for (final line in status.split('\n'))
          if (line.trim().isNotEmpty) line.trim(),
      ];
    }
    final args = <String>['status', '--porcelain', '-z'];
    if (!includeUntracked) args.add('--untracked-files=no');
    args.addAll(<String>['--', ...paths]);
    final status = await _git(args, directory: root);
    if (status == null) return null;
    final fields = status.split('\u0000');
    final entries = <String>[];
    for (var index = 0; index < fields.length; index += 1) {
      final entry = fields[index];
      if (entry.length < 4) continue;
      entries.add(entry.substring(3));
      final code = entry.substring(0, 2);
      // A rename/copy entry carries its source as the next field.
      if (code.startsWith('R') || code.startsWith('C')) index += 1;
    }
    entries.sort();
    return entries;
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
