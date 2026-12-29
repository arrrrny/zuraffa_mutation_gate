part of '../gate_command.dart';

/// Resolving a fresh worktree's dependencies is one `dart pub get` per shard;
/// the package cache is shared, so this is a metadata pass, bounded so a hung
/// network cannot hold the measurement.
const Duration _pubTimeout = Duration(minutes: 5);

/// Resolves [worktree]'s dependencies with [sdk], reporting any failure.
Future<int> _pubGet(String worktree, String sdk) async {
  final pub = await Process.run(sdk, <String>[
    'pub',
    'get',
  ], workingDirectory: worktree).timeout(_pubTimeout);
  if (pub.exitCode != 0) {
    stderr.writeln(
      'mutation_gate: measure — $sdk pub get failed in $worktree: '
      '${(pub.stderr as String).trim()}',
    );
  }
  return pub.exitCode;
}

/// The pub client [worktree]'s package needs: `flutter` when its pubspec
/// declares `sdk: flutter`, `dart` otherwise.
///
/// This is a line heuristic, not a YAML parse: an indented `sdk:` key whose
/// value is `flutter`, with an optional trailing comment. Indentation is
/// spaces or tabs (never a newline), so a bare column-0 `sdk: flutter` does not
/// match. A `sdk: flutter` line inside a block scalar still does; that is
/// accepted because the wrong answer fails closed: a Flutter-less host answers
/// exit 2 with a diagnostic instead of sweeping with the wrong SDK.
String _pubClient(String worktree) {
  final pubspec = File('$worktree/pubspec.yaml');
  final text = pubspec.existsSync() ? pubspec.readAsStringSync() : '';
  return RegExp(
        r'^[ \t]+sdk:[ \t]*flutter[ \t]*(?:#.*)?\r?$',
        multiLine: true,
      ).hasMatch(text)
      ? 'flutter'
      : 'dart';
}

extension _GateCommandMeasureWorktree on GateCommand {
  /// Creates or reuses [worktree] at [head], the commit being measured, and
  /// resolves its dependencies once.
  ///
  /// The worktree is added **from [packageDir]**, never from the current
  /// directory: a worktree belongs to the repository it was added from, and the
  /// wrong parent silently sweeps a different tree (the smoke test caught
  /// exactly that — a shard of `/tmp/mg-smoke` ran against this package's
  /// sources and answered `lib/smoke.dart not found`).
  ///
  /// A reused worktree is re-bound to [head] before it sweeps: a resume after
  /// new commits would otherwise sweep the tree it was created from and write
  /// the new head beside it, exactly the stale evidence `--aggregate-shards`'s
  /// freshness check exists to reject.
  Future<int> _prepareWorktree(
    String packageDir,
    String worktree,
    String head,
  ) async {
    var rebound = false;
    if (Directory(worktree).existsSync()) {
      // A leftover mutant would make the checkout below refuse to move.
      await _cleanWorktree(worktree);
      final current = await Process.run('git', <String>[
        'rev-parse',
        'HEAD',
      ], workingDirectory: worktree).timeout(_gitTimeout);
      final currentHead = current.exitCode == 0
          ? (current.stdout as String).trim()
          : null;
      if (currentHead != head) {
        final checkout = await Process.run('git', <String>[
          'checkout',
          '--detach',
          head,
        ], workingDirectory: worktree).timeout(_gitTimeout);
        if (checkout.exitCode != 0) {
          // A worktree left by another clone cannot be re-bound: its `.git`
          // points at that repository. Drop it and add a fresh one.
          await Process.run('git', <String>[
            'worktree',
            'remove',
            '--force',
            worktree,
          ], workingDirectory: packageDir).timeout(_gitTimeout);
          if (Directory(worktree).existsSync()) {
            Directory(worktree).deleteSync(recursive: true);
          }
          await Process.run('git', <String>[
            'worktree',
            'prune',
          ], workingDirectory: packageDir).timeout(_gitTimeout);
          final added = await _addWorktree(packageDir, worktree, head);
          if (added != 0) return added;
        }
        rebound = true;
      }
    } else {
      final added = await _addWorktree(packageDir, worktree, head);
      if (added != 0) return added;
    }
    await _cleanWorktree(worktree);
    final marker = File('$worktree/.dart_tool/package_config.json');
    // A re-bound tree may sit at a commit whose pubspec differs, so its
    // resolved config is re-derived instead of trusted.
    if (marker.existsSync() && !rebound) return 0;
    // A Flutter package's pubspec pulls the Flutter SDK in, and only
    // `flutter pub get` provides it; `dart pub get` fails on the first
    // `sdk: flutter` dependency.
    final sdk = _pubClient(worktree);
    final int resolved;
    try {
      resolved = await pubGetRunner(worktree, sdk);
    } on ProcessException catch (error) {
      // AGENTS.md rule 3: the selected SDK missing from PATH is a
      // configuration error with a name, never an uncaught exception that
      // reads as a crash (exit 255) instead of a failed gate.
      stderr.writeln(
        'mutation_gate: measure — cannot run $sdk pub get in $worktree: '
        '${error.message}',
      );
      return 2;
    } on TimeoutException {
      stderr.writeln(
        'mutation_gate: measure — $sdk pub get timed out after '
        '${_pubTimeout.inMinutes}m in $worktree',
      );
      return 2;
    }
    if (resolved != 0) return 2;
    return 0;
  }

  /// Adds a detached worktree of [packageDir] at [head].
  Future<int> _addWorktree(
    String packageDir,
    String worktree,
    String head,
  ) async {
    final add = await Process.run('git', <String>[
      'worktree',
      'add',
      '--detach',
      worktree,
      head,
    ], workingDirectory: packageDir).timeout(_gitTimeout);
    if (add.exitCode != 0) {
      stderr.writeln(
        'mutation_gate: measure — cannot create $worktree: '
        '${(add.stderr as String).trim()}',
      );
      return 2;
    }
    return 0;
  }

  /// Puts every tracked file in [worktree] back the way HEAD has it.
  ///
  /// The index is reset before the checkout: a mutation left staged by an
  /// earlier run would survive `git checkout -- .`, which restores the working
  /// tree from the index and so keeps the staged content.
  Future<void> _cleanWorktree(String worktree) async {
    try {
      await Process.run('git', <String>[
        'reset',
        '-q',
        '--',
        '.',
      ], workingDirectory: worktree).timeout(_gitTimeout);
      await Process.run('git', <String>[
        'checkout',
        '--',
        '.',
      ], workingDirectory: worktree).timeout(_gitTimeout);
    } on ProcessException {
      // A worktree that no longer exists has nothing to restore.
    } on TimeoutException {
      // Same: the next shard recreates it.
    }
  }

  Future<String?> _headShaIn(String packageDir) async {
    try {
      final result = await Process.run('git', <String>[
        'rev-parse',
        'HEAD',
      ], workingDirectory: packageDir).timeout(_gitTimeout);
      if (result.exitCode != 0) return null;
      return (result.stdout as String).trim();
    } on ProcessException {
      return null;
    } on TimeoutException {
      return null;
    }
  }
}
