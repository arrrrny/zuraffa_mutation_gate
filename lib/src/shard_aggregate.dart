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

/// The commit-status context a hosted full-scope certification posts.
///
/// One context for both scopes: the `scope=` field of the description is what
/// separates a full aggregate grade from a changed-slice one, so a newer diff
/// run can never shadow an earlier full grade by having its own context.
const String certificationContext = 'mutation/certification';

/// One hosted certification record.
///
/// It is what a full-scope aggregate leaves behind: the commit the shards were
/// swept at, the scope they covered, the run's conclusion, whether the report
/// was complete, how many shards of how many declared, and the kill rate. The
/// daily decision reads these and nothing else -- a run's mere existence is
/// not a grade.
final class CertificationEvidence {
  /// The scope value of a whole-manifest sweep.
  static const String fullScope = 'full';

  /// The conclusion of a passing run.
  static const String success = 'success';

  /// The commit the shards actually swept (`mutation-run.head`), never the
  /// commit the workflow merely ran on.
  final String head;

  /// `full` for a whole-scope aggregate grade, `changed` for a diff slice.
  final String scope;

  /// `success` only when the run's own verdict was a pass.
  final String conclusion;

  /// Whether the report itself was complete, not truncated or partial. An
  /// empty slice is skipped during a sweep, so a complete report may still
  /// grade fewer than [expectedShards] shards.
  final bool complete;

  /// Shard reports the aggregate actually graded.
  final int shards;

  /// Shards the matrix declared.
  final int expectedShards;

  /// Percentage of mutants killed, 0..100.
  final int killRate;

  /// When the run finished, or null when the record carries no time.
  final DateTime? completedAt;

  const CertificationEvidence({
    required this.head,
    required this.scope,
    required this.conclusion,
    required this.complete,
    required this.shards,
    required this.expectedShards,
    required this.killRate,
    required this.completedAt,
  });

  /// Reads one GitHub commit-status row.
  ///
  /// The description is the machine-readable record
  /// (`scope=full shards=6/6 kill=100 head=<sha> complete=true`), because a
  /// status has one state and the decision needs to tell a full aggregate
  /// grade from a changed slice, a partial report and a stale marker.
  factory CertificationEvidence.fromStatus(Map<String, Object?> status) {
    final fields = _descriptionFields(_text(status['description']));
    final (shards, expected) = _shardPair(fields['shards'] ?? '');
    final state = _text(status['state']);
    return CertificationEvidence(
      head: fields['head'] ?? '',
      scope: fields['scope'] ?? '',
      conclusion: state == success ? success : state,
      complete: fields['complete'] == 'true',
      shards: shards,
      expectedShards: expected,
      killRate: int.tryParse(fields['kill'] ?? '') ?? 0,
      completedAt: _time(status['created_at']),
    );
  }

  /// True when this record alone proves a full-scope grade at [head] with a
  /// kill rate at least [minKillRate].
  ///
  /// The shard count is one-sided, exactly as [ShardAggregate.problems] judges
  /// it: a slice that owns no file is skipped and uploads no artifact, so a
  /// complete sweep may deliver fewer reports than the matrix declared. Zero
  /// reports is still nothing, and more than the matrix declared is still
  /// suspicious.
  bool certifies({
    required String head,
    required DateTime now,
    required Duration maxAge,
    required int minKillRate,
  }) {
    if (this.head != head || scope != fullScope || conclusion != success) {
      return false;
    }
    if (!complete ||
        expectedShards < 1 ||
        shards < 1 ||
        shards > expectedShards) {
      return false;
    }
    if (killRate < minKillRate || completedAt == null) return false;
    final age = now.difference(completedAt!);
    return !age.isNegative && age < maxAge;
  }
}

/// The answer the daily caller branches on, with the reason it reached it.
final class CertificationDecision {
  /// True when a full sweep must run.
  final bool shouldRun;

  /// Why, in one line: which record proved freshness, or what is missing.
  final String reason;

  /// The record that justified a skip, or null when the sweep runs.
  final CertificationEvidence? certifying;

  const CertificationDecision({
    required this.shouldRun,
    required this.reason,
    this.certifying,
  });
}

/// The wire document for [evidence] -- the JSON a full-scope aggregate leaves
/// behind and the daily decision reads back.
Map<String, Object?> certificationEvidenceJson(
  CertificationEvidence evidence,
) => <String, Object?>{
  'head': evidence.head,
  'scope': evidence.scope,
  'conclusion': evidence.conclusion,
  'complete': evidence.complete,
  'shards': evidence.shards,
  'expectedShards': evidence.expectedShards,
  'killRate': evidence.killRate,
  if (evidence.completedAt != null)
    'completedAt': evidence.completedAt!.toIso8601String(),
};

/// Reads one structured evidence row from a JSON map.
///
/// Every unreadable or absent field takes the value that cannot certify --
/// an unknown scope, a non-success conclusion, an incomplete report, zero
/// shards, no time -- so a malformed row is a reason to run, never a skip.
/// Replaces the former `fromJson` factory (zfa `ZFA012`).
CertificationEvidence parseCertificationEvidence(Map<String, Object?> json) {
  final rawShards = json['shards'];
  final pair = rawShards is String ? _shardPair(rawShards) : null;
  return CertificationEvidence(
    head: _text(json['head']),
    scope: _text(json['scope']),
    conclusion: _text(json['conclusion'] ?? json['state']),
    complete: json['complete'] == true,
    shards: rawShards is int ? rawShards : pair?.$1 ?? 0,
    expectedShards: _integer(json['expectedShards']) ?? pair?.$2 ?? 0,
    killRate: _integer(json['killRate'] ?? json['kill']) ?? 0,
    completedAt: _time(json['completedAt'] ?? json['created_at']),
  );
}

/// The wire document for [decision] -- the JSON `--certify --json` emits.
Map<String, Object?> certificationDecisionJson(
  CertificationDecision decision,
) => <String, Object?>{
  'run': decision.shouldRun,
  'reason': decision.reason,
  if (decision.certifying != null)
    'evidence': certificationEvidenceJson(decision.certifying!),
};

/// Whether the daily sweep may skip: only a successful, complete, full-scope
/// aggregate grade for the exact [head], less than [maxAge] old.
///
/// The selection is per evidence kind, not "the newest run": a newer
/// changed-slice report is simply not a candidate, so it cannot erase an
/// earlier merge's full grade -- and when no full grade exists it cannot stand
/// in for one either. Canceled and failed runs never count, a partial shard set
/// never counts, and a record swept at another commit never counts.
CertificationDecision decideCertification({
  required String head,
  required DateTime now,
  required Iterable<CertificationEvidence> evidence,
  Duration maxAge = const Duration(hours: 24),
  int minKillRate = 100,
}) {
  final records = evidence.toList();
  final forHead = <CertificationEvidence>[
    for (final record in records)
      if (record.head == head) record,
  ];
  final fresh =
      <CertificationEvidence>[
        for (final record in forHead)
          if (record.certifies(
            head: head,
            now: now,
            maxAge: maxAge,
            minKillRate: minKillRate,
          ))
            record,
      ]..sort(
        (CertificationEvidence a, CertificationEvidence b) =>
            b.completedAt!.compareTo(a.completedAt!),
      );
  if (fresh.isNotEmpty) {
    final best = fresh.first;
    final age = now.difference(best.completedAt!).inMinutes;
    return CertificationDecision(
      shouldRun: false,
      reason:
          'fresh full-scope grade for $head completed ${age}m ago '
          '(kill rate ${best.killRate}%)',
      certifying: best,
    );
  }

  if (records.isEmpty) {
    return const CertificationDecision(
      shouldRun: true,
      reason: 'no certification evidence was provided',
    );
  }
  if (forHead.isEmpty) {
    return CertificationDecision(
      shouldRun: true,
      reason:
          'no certification evidence for $head (${records.length} record(s) '
          'name other commits)',
    );
  }
  final full =
      <CertificationEvidence>[
        for (final record in forHead)
          if (record.scope == CertificationEvidence.fullScope) record,
      ]..sort(
        (CertificationEvidence a, CertificationEvidence b) =>
            (b.completedAt ?? DateTime.utc(0)).compareTo(
              a.completedAt ?? DateTime.utc(0),
            ),
      );
  if (full.isEmpty) {
    return CertificationDecision(
      shouldRun: true,
      reason:
          'only changed-slice reports exist for $head; a full-scope '
          'aggregate grade is required',
    );
  }
  final latest = full.first;
  final at = latest.completedAt;
  if (latest.conclusion != CertificationEvidence.success) {
    return CertificationDecision(
      shouldRun: true,
      reason:
          'the latest full-scope grade for $head did not succeed '
          '(${latest.conclusion.isEmpty ? 'unknown' : latest.conclusion})',
    );
  }
  if (!latest.complete ||
      latest.expectedShards < 1 ||
      latest.shards < 1 ||
      latest.shards > latest.expectedShards) {
    return CertificationDecision(
      shouldRun: true,
      reason:
          'the full-scope grade for $head is partial '
          '(${latest.shards}/${latest.expectedShards} shards, '
          'complete=${latest.complete})',
    );
  }
  if (latest.killRate < minKillRate) {
    return CertificationDecision(
      shouldRun: true,
      reason:
          'the full-scope grade for $head has a ${latest.killRate}% kill '
          'rate, below $minKillRate%',
    );
  }
  if (at == null) {
    return CertificationDecision(
      shouldRun: true,
      reason: 'the full-scope grade for $head carries no completion time',
    );
  }
  final age = now.difference(at);
  if (age.isNegative) {
    return CertificationDecision(
      shouldRun: true,
      reason:
          'the full-scope grade for $head is dated after the evaluation time',
    );
  }
  return CertificationDecision(
    shouldRun: true,
    reason:
        'the latest full-scope grade for $head is ${age.inHours}h old, at or '
        'beyond the ${maxAge.inHours}h bound',
  );
}

String _text(Object? value) => value is String ? value.trim() : '';

int? _integer(Object? value) => switch (value) {
  int number => number,
  String text => int.tryParse(text.trim()),
  _ => null,
};

DateTime? _time(Object? value) {
  if (value is! String) return null;
  final parsed = DateTime.tryParse(value.trim());
  return parsed?.toUtc();
}

/// `6/6` -> (6, 6); anything else -> (0, 0).
(int, int) _shardPair(String raw) {
  final match = RegExp(r'^\s*(\d+)\s*/\s*(\d+)\s*$').firstMatch(raw);
  if (match == null) return (0, 0);
  return (int.parse(match.group(1)!), int.parse(match.group(2)!));
}

/// The `key=value` tokens of a status description.
Map<String, String> _descriptionFields(String description) {
  final fields = <String, String>{};
  for (final token in description.split(RegExp(r'\s+'))) {
    final at = token.indexOf('=');
    if (at <= 0 || at == token.length - 1) continue;
    fields[token.substring(0, at)] = token.substring(at + 1);
  }
  return fields;
}
