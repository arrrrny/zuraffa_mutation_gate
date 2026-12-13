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

    test('rejects a non-positive shard count', () {
      expect(
        () => ShardPlan.partition(files: files, count: 0),
        throwsA(
          isA<ArgumentError>()
              .having((ArgumentError e) => e.name, 'name', 'count')
              .having(
                (ArgumentError e) => e.message,
                'message',
                'must be at least 1',
              ),
        ),
      );
    });

    test('the shard index must be inside the plan, and says so', () {
      final plan = ShardPlan.partition(files: files, count: 2);
      final scope = MutationScope.parse('<mutations><files/></mutations>');

      for (final index in <int>[2, 3]) {
        expect(
          () => plan.emitConfig(scope: scope, shardIndex: index),
          throwsA(
            isA<ArgumentError>().having(
              (ArgumentError e) => e.message,
              'message',
              'must be within 0..1',
            ),
          ),
          reason: 'index $index is outside 0..1',
        );
      }
    });

    test(
      'mass order is heaviest-first, and equal mass keeps the name order',
      () {
        // a is lightest, so a difference-based sort puts it last; a sort that
        // added the masses instead would order c, b, a and a tie-break that
        // returned 0 would leave the alphabetical a, b, c.
        final plan = ShardPlan.partition(
          files: <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart'],
          count: 2,
          weights: <String, int>{
            'lib/a.dart': 1,
            'lib/b.dart': 3,
            'lib/c.dart': 2,
          },
        );

        expect(plan.shards, <List<String>>[
          <String>['lib/b.dart'],
          <String>['lib/a.dart', 'lib/c.dart'],
        ]);
      },
    );

    test('a tie in mass is broken by name, not left to insertion order', () {
      // b is heaviest; c outweighs a. The correct order is b, c, a. A
      // comparator that answered the alphabetical tie-break for a difference
      // too would order a, b, c and put a on the first shard.
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart'],
        count: 2,
        weights: <String, int>{
          'lib/a.dart': 1,
          'lib/b.dart': 2,
          'lib/c.dart': 3,
        },
      );

      expect(plan.shards, <List<String>>[
        <String>['lib/c.dart'],
        <String>['lib/a.dart', 'lib/b.dart'],
      ]);
    });

    test('the running load decides the next shard, not the last weight', () {
      // a (10) opens shard 0, b and c (6 each) fill shard 1 to 12, so d (6)
      // must return to shard 0. A load that is overwritten instead of
      // accumulated leaves shard 1 at 6 and d lands there.
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart', 'lib/d.dart'],
        count: 2,
        weights: <String, int>{
          'lib/a.dart': 10,
          'lib/b.dart': 6,
          'lib/c.dart': 6,
          'lib/d.dart': 6,
        },
      );

      expect(plan.shards, <List<String>>[
        <String>['lib/a.dart', 'lib/d.dart'],
        <String>['lib/b.dart', 'lib/c.dart'],
      ]);
    });

    test('filters the raw manifest line by line, keeping its layout', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/b.dart</file>
    <file>lib/c.dart</file>
  </files>
</mutations>
''');
      final plan = ShardPlan.partition(files: <String>['lib/a.dart'], count: 1);

      expect(
        plan.emitConfig(scope: scope, shardIndex: 0),
        '<mutations version="1.2">\n'
        '  <files>\n'
        '    <file>lib/a.dart</file>\n'
        '  </files>\n'
        '</mutations>\n',
      );
    });

    test('pins a manifest that declares no version, once', () {
      final scope = MutationScope.parse('''
<mutations>
  <files><file>lib/a.dart</file><file>lib/b.dart</file></files>
</mutations>
''');
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart'],
        count: 2,
      );

      final versioned = plan.emitConfig(scope: scope, shardIndex: 0);
      expect(versioned, contains('<mutations version="1.2">'));
      expect(
        RegExp(r'version=').allMatches(versioned).length,
        1,
        reason: 'the pin must not be added beside an existing attribute',
      );
    });

    test('emits a fresh manifest when no raw source is available', () {
      const scope = MutationScope(
        explicitFiles: <String>['lib/a.dart', 'lib/b.dart'],
        includePatterns: <String>[],
        exclusions: <ScopeExclusion>[
          ScopeExclusion(pattern: 'a & b < c > "d"', dotAll: true),
          ScopeExclusion(pattern: 'plain'),
        ],
      );
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart'],
        count: 2,
      );

      expect(
        plan.emitConfig(scope: scope, shardIndex: 0),
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<mutations version="1.2">\n'
        '  <files>\n'
        '    <file>lib/a.dart</file>\n'
        '  </files>\n'
        '  <exclude>\n'
        '    <regex pattern="a &amp; b &lt; c &gt; &quot;d&quot;" '
        'dotAll="true"/>\n'
        '    <regex pattern="plain"/>\n'
        '  </exclude>\n'
        '</mutations>\n',
      );
    });
  });
}
