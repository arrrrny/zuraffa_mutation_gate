/// The local whole-scope measurement: N shards, each in its own worktree.
///
/// This is the model three fleet scripts used to spell out in bash
/// (`~/sweeps/run-core-shards.sh`, `grade-core-shards.sh`, `progress.sh` and the
/// `chain.sh` around them), and the reason it belongs here is in their own
/// comments: the two rules that make a local number mean anything were written
/// down only as prose.
///
/// * **One working tree per shard.** `mutation_test` mutates the sources IN
///   PLACE and runs the test command against the mutated tree, so N shards
///   sharing one checkout grade each other's mutants: a sibling's mutant fails a
///   baseline (`Running the test commands failed with unmodified code`) or kills
///   a survivor it never caused. The measured score is not weaker, it is
///   meaningless. CI never sees this because every shard gets its own runner; a
///   local measurement gives each shard its own `git worktree`.
/// * **The shard is the resume unit.** A shard whose xunit report is on disk is
///   done; a shard with no report re-runs from source. The engine has no
///   mid-sweep resume, and a killed shard keeps nothing it had already proved,
///   so the shard is the smallest unit that can survive an interruption.
///
/// The plan is pure: it computes paths and decides what is left to run from a
/// caller-supplied "does this report exist" predicate, so the rules above are
/// asserted on a fixture instead of only through a live sweep.
library;

/// One shard of a measurement: where it sweeps, and where its evidence lands.
final class MeasureShard {
  const MeasureShard({
    required this.index,
    required this.worktree,
    required this.artifacts,
    required this.configPath,
  });

  /// Zero-based shard index, the same number the shard manifest is emitted for.
  final int index;

  /// The private checkout this shard mutates (`git worktree add --detach`).
  final String worktree;

  /// The artifact directory handed to `--aggregate-shards`, so the gate grades
  /// a measurement with the model it grades CI with.
  final String artifacts;

  /// The per-shard manifest written from the package's own scope document.
  final String configPath;

  String get reportPath => '$artifacts/mutation-test.xunit.xml';

  /// The files this shard swept, as `--aggregate-shards` reads them.
  String get filesPath => '$artifacts/mutation-shard-files';

  /// The commit this shard swept, as `--aggregate-shards` reads it. Without it
  /// a hand-run report is unbound and the gate refuses to grade it.
  String get headPath => '$artifacts/mutation-run.head';

  /// Whether a previous run already finished this shard.
  ///
  /// With [expectedHead] and [readText], a report counts as finished only when
  /// its `mutation-run.head` marker equals [expectedHead]: a report from an
  /// older commit, or one with no marker, is not this run's evidence and the
  /// shard has to be swept again. Without them the existence-only behaviour is
  /// kept, so every existing caller stays valid.
  bool finished(
    bool Function(String path) exists, {
    String? expectedHead,
    String? Function(String path)? readText,
  }) {
    if (!exists(reportPath) &&
        !exists('$artifacts/mutation-test-report.json')) {
      return false;
    }
    if (expectedHead == null || readText == null) return true;
    if (!exists(headPath)) return false;
    return readText(headPath)?.trim() == expectedHead;
  }
}

/// One package's measurement: the shard set plus the width it runs at.
final class MeasurePlan {
  const MeasurePlan({
    required this.packageDir,
    required this.name,
    required this.artifactRoot,
    required this.worktreeRoot,
    required this.shards,
    required this.parallel,
  });

  /// The checkout the shards are created from and the scope is read from.
  final String packageDir;

  /// The measurement's namespace, which prefixes every worktree and, through
  /// [artifactRoot], every artifact directory. Unique per package: a basename
  /// alone would let `apps/core` and `packages/core` resume from each other's
  /// reports.
  final String name;

  /// Where the shard artifact directories live (`<artifactRoot>/mutation-shard-N`).
  final String artifactRoot;

  /// Where the worktrees live. A durable path, never `/tmp`: this host reaps
  /// `/tmp` mid-sweep, and a vanished source file answers `PathNotFoundException`
  /// instead of a verdict.
  final String worktreeRoot;

  final List<MeasureShard> shards;

  /// How many shards may sweep at once. Four is the documented ceiling on a
  /// twelve-core box: eight saturated it hard enough to reboot, and the reboot
  /// left a mutant written into every worktree.
  final int parallel;

  static MeasurePlan create({
    required String packageDir,
    required String name,
    required String artifactRoot,
    required String worktreeRoot,
    required int count,
    required int parallel,
  }) {
    if (count < 1) {
      throw ArgumentError.value(count, 'count', 'must be at least 1');
    }
    if (parallel < 1) {
      throw ArgumentError.value(parallel, 'parallel', 'must be at least 1');
    }
    return MeasurePlan(
      packageDir: packageDir,
      name: name,
      artifactRoot: artifactRoot,
      worktreeRoot: worktreeRoot,
      parallel: parallel > count ? count : parallel,
      shards: <MeasureShard>[
        for (var index = 0; index < count; index++)
          MeasureShard(
            index: index,
            worktree: '$worktreeRoot/$name-$index',
            artifacts: '$artifactRoot/mutation-shard-$index',
            configPath: '$artifactRoot/mutation-shard-$index/shard-config.xml',
          ),
      ],
    );
  }

  /// The shards this run has to sweep.
  ///
  /// [force] re-sweeps everything, which is what a suspect number needs; the
  /// default keeps every finished shard and re-runs only what is missing, which
  /// is what an interrupted measurement needs.
  List<MeasureShard> pending({
    required bool Function(String path) exists,
    bool force = false,
    String? expectedHead,
    String? Function(String path)? readText,
  }) => <MeasureShard>[
    for (final shard in shards)
      if (force ||
          !shard.finished(
            exists,
            expectedHead: expectedHead,
            readText: readText,
          ))
        shard,
  ];
}

/// The line `mutation_test` rewrites in place while a shard sweeps.
///
/// Read from a shard log, it is the only progress a file-redirected sweep
/// reports: the engine draws a carriage-return bar and flushes it in blocks.
final class MeasureProgress {
  const MeasureProgress({required this.done, required this.total});

  final int done;
  final int total;

  static final RegExp _pattern = RegExp(r'\((\d+)/(\d+)\)');

  /// The last progress the log carries, or null when it carries none.
  static MeasureProgress? parse(String log) {
    MeasureProgress? latest;
    for (final match in _pattern.allMatches(log)) {
      final done = int.tryParse(match.group(1) ?? '');
      final total = int.tryParse(match.group(2) ?? '');
      if (done == null || total == null || total == 0) continue;
      latest = MeasureProgress(done: done, total: total);
    }
    return latest;
  }

  /// `42%` of the shard, truncated, so 0/0 never reads as complete.
  int get percent => total == 0 ? 0 : (100 * done) ~/ total;
}
