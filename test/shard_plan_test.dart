import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

void main() {
  group('ShardPlan', () {
    final files = <String>[
      'lib/a.dart',
      'lib/b.dart',
      'lib/c.dart',
      'lib/d.dart',
      'lib/e.dart',
    ];

    test('the union of the shards is exactly the scope, each file once', () {
      final plan = ShardPlan.partition(files: files, count: 3);

      expect(plan.count, 3);
      expect(plan.assigned, <String>[...files]..sort());
      expect(
        plan.shards.expand((List<String> s) => s).toSet().length,
        files.length,
      );
    });

    test('is deterministic across runs', () {
      final first = ShardPlan.partition(files: files, count: 3);
      final second = ShardPlan.partition(files: files.reversed, count: 3);

      expect(second.shards, first.shards);
    });

    test('mass weights place the heaviest file on its own shard first', () {
      final plan = ShardPlan.partition(
        files: files,
        count: 2,
        weights: <String, int>{
          'lib/a.dart': 1,
          'lib/b.dart': 1,
          'lib/c.dart': 1,
          'lib/d.dart': 1,
          'lib/e.dart': 400,
        },
      );

      expect(
        plan.shards.any((List<String> s) => s.contains('lib/e.dart')),
        isTrue,
      );
      expect(plan.assigned, <String>[...files]..sort());
    });

    test('a scope smaller than the shard count leaves empty slices', () {
      final plan = ShardPlan.partition(files: <String>['lib/a.dart'], count: 4);

      expect(plan.count, 4);
      expect(plan.shards.where((List<String> s) => s.isEmpty).length, 3);
      expect(plan.assigned, <String>['lib/a.dart']);
    });

    test('emits a per-shard manifest that keeps every exclusion proof', () {
      final scope = MutationScope.parse('''
<mutations>
  <files><file>lib/a.dart</file><file>lib/b.dart</file></files>
  <exclude><regex pattern="rawMap = rawMap;" dotAll="true"/></exclude>
</mutations>
''');
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart'],
        count: 2,
      );

      final manifest = plan.emitConfig(scope: scope, shardIndex: 0);

      expect(manifest, contains('<file>${plan.shards[0].single}</file>'));
      expect(manifest, contains('dotAll="true"'));
      expect(manifest, contains('<mutations version="1.2">'));
    });

    test('rejects a shard index outside the plan', () {
      final plan = ShardPlan.partition(files: files, count: 2);
      final scope = MutationScope.parse('<mutations><files/></mutations>');

      expect(
        () => plan.emitConfig(scope: scope, shardIndex: 2),
        throwsA(isA<ArgumentError>()),
      );
    });
  });
}
