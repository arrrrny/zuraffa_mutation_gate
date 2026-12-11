/// The evidence one sweep produces when it is split across shard artifacts.
///
/// A sharded sweep runs the same gate once per shard, so no single report is
/// the verdict: each shard writes `mutation-test.xunit.xml` for its slice,
/// `mutation-shard-files` naming the files it swept, and `mutation-run.head`
/// recording the commit it swept. A green gate is the union of those slices
/// covering the manifest exactly, every report fresh, and no mutant surviving
/// anywhere.
///
/// Every repo used to hand-roll that aggregation in CI shell — a `for` loop over
/// artifact directories, a count comparison, a `sort`/`diff` of the union, and
/// a `cat` of the head markers. Three copies of that is how one repo ends up
/// accepting a stale shard or a shard short. This is the one model, and like
/// the rest of the gate it is pure: the caller reads the files, this decides.
library;

/// One shard artifact directory's evidence.
final class ShardEvidence {
  /// The artifact directory's name, e.g. `mutation-shard-3`.
  final String shard;

  /// Mutants the shard swept.
  final int mutants;

  /// Mutants that survived the suite.
  final int undetected;

  /// Mutants that were blocked: a timeout or a file no test covered.
  final int blocked;

  /// The commit recorded in the shard's `mutation-run.head`, trimmed.
  final String head;

  /// The files the shard swept, as its `mutation-shard-files` names them.
  final List<String> files;

  const ShardEvidence({
    required this.shard,
    required this.mutants,
    required this.undetected,
    required this.blocked,
    required this.head,
    required this.files,
  });

  /// Why this shard cannot count as evidence at [expectedHead], if it cannot.
  ///
  /// A report is evidence for one commit. A shard swept before the commit under
  /// review describes a tree that no longer exists, so a survivor it never had
  /// and a mutant the commit added are both invisible — it is a hold, and a
  /// hold is never a pass. A missing `mutation-run.head` is named as missing,
  /// never rendered as an empty commit that is "stale".
  List<String> problems({required String expectedHead}) => <String>[
    if (head.isEmpty)
      '$shard: carries no mutation-run.head'
    else if (head != expectedHead)
      '$shard: swept $head, but the commit under test is $expectedHead',
  ];
}

/// Every shard's evidence, aggregated.
final class ShardAggregate {
  /// The shards, in the order the caller listed them.
  final List<ShardEvidence> shards;

  ShardAggregate(this.shards);

  /// Mutants swept across every shard.
  int get mutants {
    var total = 0;
    for (final shard in shards) {
      total += shard.mutants;
    }
    return total;
  }

  /// Mutants that survived anywhere.
  int get undetected {
    var total = 0;
    for (final shard in shards) {
      total += shard.undetected;
    }
    return total;
  }

  /// Mutants blocked anywhere.
  int get blocked {
    var total = 0;
    for (final shard in shards) {
      total += shard.blocked;
    }
    return total;
  }

  /// The files every shard swept, deduplicated and sorted.
  ///
  /// Sorted because the union is compared against the manifest's own `LC_ALL=C`
  /// sort: an unsorted union would make the comparison depend on the order the
  /// artifact directories happened to be listed in.
  List<String> get unionOfFiles {
    final union = <String>{};
    for (final shard in shards) {
      union.addAll(shard.files);
    }
    return union.toList()..sort();
  }

  /// Why this aggregate cannot be the verdict, if it cannot.
  ///
  /// [expectedShards] is the count the matrix declared. The count check is
  /// one-sided: a slice that owns no file is skipped and uploads no artifact,
  /// so a complete sweep may deliver fewer than the matrix scheduled. Whether
  /// a missing artifact lost anything is decided by the union check, never by
  /// the count. More artifacts than the matrix declared is suspicious and
  /// named. [expectedHead] is the commit under test, checked on every shard.
  /// [scopeFiles] is the manifest's file list, and the union of the shards'
  /// must equal it exactly — a missing file is a slice nobody swept, and an
  /// extra file is a slice the manifest does not govern.
  List<String> problems({
    required int expectedShards,
    required String expectedHead,
    required List<String> scopeFiles,
  }) {
    final problems = <String>[];
    if (shards.length > expectedShards) {
      problems.add(
        'expected at most $expectedShards shard artifacts, '
        'found ${shards.length}',
      );
    }
    for (final shard in shards) {
      problems.addAll(shard.problems(expectedHead: expectedHead));
    }
    final union = unionOfFiles;
    final expected = <String>[...scopeFiles]..sort();
    for (final file in expected) {
      if (!union.contains(file)) {
        problems.add('no shard swept $file');
      }
    }
    for (final file in union) {
      if (!expected.contains(file)) {
        problems.add('$file was swept but is not in the scope manifest');
      }
    }
    return problems;
  }
}
