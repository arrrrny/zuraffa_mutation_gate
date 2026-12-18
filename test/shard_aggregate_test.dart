import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

ShardEvidence _shard(
  String name, {
  int mutants = 10,
  int undetected = 0,
  int blocked = 0,
  String head = 'abc123',
  List<String> files = const <String>['lib/a.dart'],
}) => ShardEvidence(
  shard: name,
  mutants: mutants,
  undetected: undetected,
  blocked: blocked,
  head: head,
  files: files,
);

void main() {
  group('ShardEvidence', () {
    test('a shard swept at the commit under test has no problems', () {
      expect(
        _shard('mutation-shard-0').problems(expectedHead: 'abc123'),
        isEmpty,
      );
    });

    test('a shard swept at another commit is named with both commits', () {
      expect(
        _shard(
          'mutation-shard-7',
          head: 'older',
        ).problems(expectedHead: 'abc123'),
        <String>[
          'mutation-shard-7: swept older, but the commit under test is abc123',
        ],
      );
    });

    test('a shard with no head marker is named as missing', () {
      expect(
        _shard('mutation-shard-7', head: '').problems(expectedHead: 'abc123'),
        <String>['mutation-shard-7: carries no mutation-run.head'],
      );
    });
  });

  group('ShardAggregate totals', () {
    test('sums every shard rather than reading the first', () {
      final aggregate = ShardAggregate(<ShardEvidence>[
        _shard('s0', mutants: 5, undetected: 1, blocked: 2),
        _shard('s1', mutants: 7, undetected: 3, blocked: 4),
      ]);

      expect(aggregate.mutants, 12);
      expect(aggregate.undetected, 4);
      expect(aggregate.blocked, 6);
    });

    test('an empty aggregate is zero, not a silent pass', () {
      final aggregate = ShardAggregate(<ShardEvidence>[]);

      expect(aggregate.mutants, 0);
      expect(aggregate.undetected, 0);
      expect(aggregate.blocked, 0);
      expect(aggregate.unionOfFiles, isEmpty);
    });

    test('the union is deduplicated and sorted', () {
      final aggregate = ShardAggregate(<ShardEvidence>[
        _shard('s0', files: const <String>['lib/b.dart', 'lib/a.dart']),
        _shard('s1', files: const <String>['lib/c.dart', 'lib/a.dart']),
      ]);

      expect(aggregate.unionOfFiles, <String>[
        'lib/a.dart',
        'lib/b.dart',
        'lib/c.dart',
      ]);
    });
  });

  group('ShardAggregate consistency', () {
    List<String> problems(
      ShardAggregate aggregate, {
      int expectedShards = 2,
      List<String> scopeFiles = const <String>['lib/a.dart', 'lib/b.dart'],
    }) => aggregate.problems(
      expectedShards: expectedShards,
      expectedHead: 'abc123',
      scopeFiles: scopeFiles,
    );

    ShardAggregate consistent() => ShardAggregate(<ShardEvidence>[
      _shard('s0', files: const <String>['lib/a.dart']),
      _shard('s1', files: const <String>['lib/b.dart']),
    ]);

    test('shards whose union is the scope have no problems', () {
      expect(problems(consistent()), isEmpty);
    });

    test('fewer shards is fine when the union covers the manifest', () {
      // A slice that owns no file is skipped and uploads no artifact, so a
      // complete sweep can deliver fewer artifacts than the matrix scheduled.
      expect(problems(consistent(), expectedShards: 3), isEmpty);
    });

    test('more shards than the matrix declared is named', () {
      final aggregate = ShardAggregate(<ShardEvidence>[
        _shard('s0', files: const <String>['lib/a.dart']),
        _shard('s1', files: const <String>['lib/b.dart']),
        _shard('s2', files: const <String>[]),
      ]);

      expect(problems(aggregate, expectedShards: 2), <String>[
        'expected at most 2 shard artifacts, found 3',
      ]);
    });

    test('a stale shard is reported, not merged into a green verdict', () {
      final aggregate = ShardAggregate(<ShardEvidence>[
        _shard('s0', files: const <String>['lib/a.dart']),
        _shard('s1', files: const <String>['lib/b.dart'], head: 'older'),
      ]);

      expect(problems(aggregate), <String>[
        's1: swept older, but the commit under test is abc123',
      ]);
    });

    test('a scoped file no shard swept is named', () {
      expect(
        problems(
          consistent(),
          scopeFiles: const <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart'],
        ),
        <String>['no shard swept lib/c.dart'],
      );
    });

    test('a swept file the manifest does not govern is named', () {
      final aggregate = ShardAggregate(<ShardEvidence>[
        _shard('s0', files: const <String>['lib/a.dart', 'lib/extra.dart']),
        _shard('s1', files: const <String>['lib/b.dart']),
      ]);

      expect(problems(aggregate), <String>[
        'lib/extra.dart was swept but is not in the scope manifest',
      ]);
    });

    test('every problem is reported, in a stable order', () {
      final aggregate = ShardAggregate(<ShardEvidence>[
        _shard('s0', files: const <String>['lib/extra.dart'], head: 'older'),
      ]);

      expect(problems(aggregate), <String>[
        's0: swept older, but the commit under test is abc123',
        'no shard swept lib/a.dart',
        'no shard swept lib/b.dart',
        'lib/extra.dart was swept but is not in the scope manifest',
      ]);
    });

    test('a file split across shards still covers the scope exactly', () {
      // A heavy file assigned to two shards appears in both file lists; the
      // union is still the manifest, and no file is missing or ungoverned.
      final aggregate = ShardAggregate(<ShardEvidence>[
        _shard('s0', files: const <String>['lib/a.dart', 'lib/heavy.dart']),
        _shard('s1', files: const <String>['lib/b.dart', 'lib/heavy.dart']),
      ]);

      expect(
        problems(
          aggregate,
          scopeFiles: const <String>[
            'lib/a.dart',
            'lib/b.dart',
            'lib/heavy.dart',
          ],
        ),
        isEmpty,
      );
    });
  });
}
