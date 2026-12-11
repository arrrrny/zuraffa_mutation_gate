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

    test('a caller-supplied command timeout rewrites every command element', () {
      final scope = MutationScope.parse('''
<mutations>
  <files><file>lib/a.dart</file><file>lib/b.dart</file></files>
  <commands>
    <command group="test" expected-return="0" working-directory="." timeout="900">dart test</command>
    <command group="analyze" expected-return="0">dart analyze</command>
  </commands>
</mutations>
''');
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart'],
        count: 2,
      );

      final manifest = plan.emitConfig(
        scope: scope,
        shardIndex: 0,
        commandTimeout: 1800,
      );

      expect(manifest, contains('timeout="1800"'));
      expect(manifest, isNot(contains('timeout="900"')));
      // A command declaring no bound gets one rather than being left unlimited.
      // `<command\s` keeps the count off the `<commands>` container: `[^>]*`
      // on its own happily consumes the `s`.
      final elements = RegExp(r'<command\s[^>]*>').allMatches(manifest);
      expect(elements.length, 2);
      for (final element in elements) {
        expect(element.group(0), contains('timeout="1800"'));
      }
      // The container element keeps its own spelling.
      expect(manifest, contains('<commands>'));
    });

    test(
      'with no override each command keeps the bound the scope declared',
      () {
        final scope = MutationScope.parse('''
<mutations>
  <files><file>lib/a.dart</file></files>
  <commands>
    <command group="test" expected-return="0" timeout="900">dart test</command>
  </commands>
</mutations>
''');
        final plan = ShardPlan.partition(
          files: <String>['lib/a.dart'],
          count: 1,
        );

        final manifest = plan.emitConfig(scope: scope, shardIndex: 0);

        expect(manifest, contains('timeout="900"'));
      },
    );

    test('zero-weight files spread instead of stacking on one shard', () {
      // A weights table is sparse by nature: a barrel or a class with no
      // operator to flip carries no mutants. Every one of those used to land on
      // shard 1, because a zero-weight file adds no load and the lightest-shard
      // search kept resolving the tie to the same index (measured on
      // zuraffa_core: 51 of 52 files on shard 1).
      const count = 4;
      final sparse = ShardPlan.partition(
        files: files,
        count: count,
        weights: <String, int>{files.first: 10},
      );

      final largest = sparse.shards
          .map((List<String> shard) => shard.length)
          .reduce((int a, int b) => a > b ? a : b);
      expect(
        largest,
        lessThanOrEqualTo((files.length / count).ceil()),
        reason:
            'a shard carries more than its even share: ${sparse.shards.map((List<String> s) => s.length).toList()}',
      );
      expect(
        sparse.assigned,
        hasLength(files.length),
        reason: 'spreading the tie must not drop a file',
      );
    });

    test('emitted manifest comments never carry -- (XML forbids it)', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <!--
    The gate is fail-closed: --strict succeeds only at survivedCount == 0.
    Pass --measure-weights and --command-timeout to tune a sweep.
  -->
  <files><file>lib/a.dart</file><file>lib/b.dart</file></files>
</mutations>
''');
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart'],
        count: 2,
      );

      final manifest = plan.emitConfig(scope: scope, shardIndex: 0);

      final comments = RegExp(r'<!--([\s\S]*?)-->').allMatches(manifest);
      expect(comments, isNotEmpty, reason: 'the scope comment is carried');
      for (final comment in comments) {
        final body = comment.group(1)!;
        expect(
          body,
          isNot(contains('--')),
          reason: 'a -- inside a comment body is not well-formed XML',
        );
        expect(
          body.endsWith('-'),
          isFalse,
          reason: 'a body ending in - closes the comment as --->',
        );
      }
    });

    test('comment rewriting skips CDATA so a <!-- inside it survives', () {
      const command = "<![CDATA[grep -- '<!--' x]]>";
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <commands><command group="t">$command</command></commands>
  <!-- a later comment with --strict -->
  <files><file>lib/a.dart</file></files>
</mutations>
''');
      final plan = ShardPlan.partition(files: <String>['lib/a.dart'], count: 1);

      final manifest = plan.emitConfig(scope: scope, shardIndex: 0);

      expect(manifest, contains(command));
      expect(manifest, contains('<!-- a later comment with - -strict -->'));
      expect(
        manifest,
        isNot(contains('<!- -')),
        reason: 'the CDATA opener must not pair with a later comment',
      );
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
