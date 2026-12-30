import 'package:test/test.dart';
import 'package:xml/xml.dart';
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

    test('duplicate spellings of one file collapse to a single entry', () {
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', './lib/a.dart'],
        count: 2,
      );

      final units = plan.units
          .expand((List<ShardUnit> shard) => shard)
          .map((ShardUnit unit) => unit.file)
          .toList();
      expect(units, <String>[
        'lib/a.dart',
      ], reason: 'one file spelled two ways is still one file to sweep');
      expect(plan.assigned, <String>['lib/a.dart']);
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

    test('a raw file entry carrying <lines> is filtered like a plain one', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart<lines begin="1" end="10"/></file>
    <file>lib/b.dart</file>
  </files>
</mutations>
''');
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart'],
        count: 2,
      );

      for (var index = 0; index < plan.count; index++) {
        final manifest = plan.emitConfig(scope: scope, shardIndex: index);
        for (final file in <String>['lib/a.dart', 'lib/b.dart']) {
          if (plan.shards[index].contains(file)) {
            expect(manifest, contains('<file>$file'));
          } else {
            expect(
              manifest,
              isNot(contains('<file>$file')),
              reason: 'shard $index must not leak $file',
            );
          }
        }
        expect(() => XmlDocument.parse(manifest), returnsNormally);
      }
    });

    test('a raw manifest keeps a commented <file> and <exclude><file>', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <!-- <file>lib/old.dart</file> -->
  </files>
  <exclude><file>lib/skip.dart</file></exclude>
</mutations>
''');
      final plan = ShardPlan.partition(files: <String>['lib/a.dart'], count: 1);

      final manifest = plan.emitConfig(scope: scope, shardIndex: 0);

      expect(manifest, contains('<!-- <file>lib/old.dart</file> -->'));
      expect(
        manifest,
        contains('<exclude><file>lib/skip.dart</file></exclude>'),
        reason: 'an excluded file is not a scoped target to filter',
      );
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

    test('a shard count below one is rejected, naming the count', () {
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

    test('every shard index outside 0..count-1 is rejected', () {
      final plan = ShardPlan.partition(files: files, count: 2);
      final scope = MutationScope.parse('<mutations><files/></mutations>');

      for (final index in <int>[-1, 2, 5]) {
        expect(
          () => plan.emitConfig(scope: scope, shardIndex: index),
          throwsA(
            isA<ArgumentError>()
                .having((ArgumentError e) => e.name, 'name', 'shardIndex')
                .having(
                  (ArgumentError e) => e.message,
                  'message',
                  'must be within 0..1',
                ),
          ),
          reason: 'shard index $index is outside 0..1',
        );
      }
    });

    test('mass order is weight-descending and fills the lightest shard', () {
      // c is the heaviest file, so it takes shard 0 alone; a then joins b
      // because shard 1's accumulated load (2) is below shard 0's (3).
      final plan = ShardPlan.partition(
        files: <String>['lib/c.dart', 'lib/b.dart', 'lib/a.dart'],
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

    test('a shard accumulates the mass of every file it carries', () {
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart', 'lib/d.dart'],
        count: 2,
        weights: <String, int>{
          'lib/a.dart': 5,
          'lib/b.dart': 3,
          'lib/c.dart': 2,
          'lib/d.dart': 4,
        },
      );

      // a(5) opens shard 0, d(4) shard 1, b(3) joins d (4 < 5), and c(2) joins
      // a (5 < 4+3). Overwriting the load instead of adding would send c to
      // shard 1, whose load would then read 2 instead of 7.
      expect(plan.shards, <List<String>>[
        <String>['lib/a.dart', 'lib/c.dart'],
        <String>['lib/b.dart', 'lib/d.dart'],
      ]);
    });

    test('a raw manifest keeps only this shard file entries', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/b.dart</file>
  </files>
</mutations>
''');
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart'],
        count: 2,
      );

      final manifest = plan.emitConfig(scope: scope, shardIndex: 0);

      expect(manifest, contains('<file>lib/a.dart</file>'));
      expect(
        manifest,
        isNot(contains('<file>lib/b.dart</file>')),
        reason: 'a file of another shard must not survive the filter',
      );
    });

    test('a raw manifest keeps a file whose entry is XML-escaped', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/a&amp;b.dart</file>
    <file>lib/c&#38;d.dart</file>
    <file>lib/drop.dart</file>
  </files>
</mutations>
''');
      final plan = ShardPlan.partition(
        files: <String>['lib/a&b.dart', 'lib/c&d.dart'],
        count: 1,
      );

      final manifest = plan.emitConfig(scope: scope, shardIndex: 0);

      expect(manifest, contains('<file>lib/a&amp;b.dart</file>'));
      expect(
        manifest,
        contains('<file>lib/c&#38;d.dart</file>'),
        reason: 'a numeric character reference names the same path',
      );
      expect(manifest, isNot(contains('lib/drop.dart')));
    });

    test('a manifest that already declares a version is not pinned twice', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
</mutations>
''');
      final plan = ShardPlan.partition(files: <String>['lib/a.dart'], count: 1);

      final manifest = plan.emitConfig(scope: scope, shardIndex: 0);

      expect(RegExp(r'version=').allMatches(manifest), hasLength(1));
    });

    test('a scope without raw source is rendered as a manifest', () {
      const scope = MutationScope(
        explicitFiles: <String>['lib/a.dart'],
        includePatterns: <String>[],
        exclusions: <ScopeExclusion>[
          ScopeExclusion(pattern: 'a&b<c', dotAll: true),
          ScopeExclusion(pattern: 'plain'),
        ],
      );
      final plan = ShardPlan.partition(files: <String>['lib/a.dart'], count: 1);

      final manifest = plan.emitConfig(scope: scope, shardIndex: 0);

      expect(manifest, startsWith('<?xml version="1.0" encoding="UTF-8"?>'));
      final document = XmlDocument.parse(manifest);
      final root = document.rootElement;
      expect(root.name.local, 'mutations');
      expect(root.getAttribute('version'), '1.2');
      expect(
        document.findAllElements('file').map((XmlElement e) => e.innerText),
        <String>['lib/a.dart'],
      );
      final regexes = document.findAllElements('regex').toList();
      expect(regexes, hasLength(2));
      expect(regexes[0].getAttribute('pattern'), 'a&b<c');
      expect(regexes[0].getAttribute('dotAll'), 'true');
      expect(regexes[1].getAttribute('pattern'), 'plain');
      expect(regexes[1].getAttribute('dotAll'), isNull);
      // package:xml accepts a raw & in an attribute, so the parsed value alone
      // cannot prove the escape: assert the emitted bytes.
      expect(manifest, contains('pattern="a&amp;b&lt;c"'));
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

    test('escapes a file name in a fresh manifest', () {
      const scope = MutationScope(
        explicitFiles: <String>['lib/a&b.dart'],
        includePatterns: <String>[],
        exclusions: <ScopeExclusion>[],
      );
      final plan = ShardPlan.partition(
        files: <String>['lib/a&b.dart'],
        count: 1,
      );

      expect(
        plan.emitConfig(scope: scope, shardIndex: 0),
        contains('<file>lib/a&amp;b.dart</file>'),
      );
    });
  });

  group('ShardPlan splitting a heavy file', () {
    // A 300-mutant file whose mutants sit on six lines, 50 each, plus a small
    // one. With a budget of 100 the heavy file cannot fit one shard.
    final heavyLines = <int, int>{
      10: 50,
      20: 50,
      30: 50,
      40: 50,
      50: 50,
      60: 50,
    };

    ShardPlan plan({
      int count = 4,
      int budget = 100,
      Map<int, int>? lines,
      Map<int, int>? spans,
      int? mass,
    }) {
      final census = lines ?? heavyLines;
      return ShardPlan.partition(
        files: <String>['lib/heavy.dart', 'lib/small.dart'],
        count: count,
        weights: <String, int>{
          'lib/heavy.dart':
              mass ?? census.values.fold<int>(0, (int sum, int n) => sum + n),
          'lib/small.dart': 10,
        },
        lineWeights: <String, Map<int, int>>{'lib/heavy.dart': census},
        // Every mutant is one line unless a test says it spans further.
        lineSpans: <String, Map<int, int>>{
          'lib/heavy.dart':
              spans ?? <int, int>{for (final line in census.keys) line: line},
        },
        budget: budget,
      );
    }

    List<ShardUnit> unitsOf(ShardPlan plan, String file) => plan.units
        .expand((List<ShardUnit> shard) => shard)
        .where((ShardUnit unit) => unit.file == file)
        .toList();

    test('assigns one file to several shards as line-range units', () {
      final split = plan();

      final heavy = unitsOf(split, 'lib/heavy.dart');
      expect(heavy, hasLength(3));
      expect(heavy.every((ShardUnit unit) => unit.isRange), isTrue);
      expect(
        heavy
            .map((ShardUnit unit) => (unit.begin, unit.end, unit.mass))
            .toList(),
        <(int?, int?, int)>[(10, 20, 100), (30, 40, 100), (50, 60, 100)],
      );
    });

    test('every shard carries at most the budget', () {
      final split = plan();

      for (final shard in split.units) {
        final mass = shard.fold<int>(
          0,
          (int sum, ShardUnit unit) => sum + unit.mass,
        );
        expect(
          mass,
          lessThanOrEqualTo(100),
          reason:
              'a shard over the budget is the job-cap failure this exists for',
        );
      }
    });

    test('the ranges cover every mutant line exactly once', () {
      final split = plan();

      final covered = <int>[];
      for (final unit in unitsOf(split, 'lib/heavy.dart')) {
        for (var line = unit.begin!; line <= unit.end!; line++) {
          if (heavyLines.containsKey(line)) covered.add(line);
        }
      }
      expect(covered..sort(), heavyLines.keys.toList()..sort());
    });

    test(
      'the emitted manifest narrows a split unit with a lines whitelist',
      () {
        final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/heavy.dart</file>
    <file>lib/small.dart</file>
  </files>
</mutations>
''');
        final split = plan();
        final manifest = split.emitConfig(scope: scope, shardIndex: 0);

        expect(
          manifest,
          contains('<file>lib/heavy.dart<lines begin="10" end="20"/></file>'),
        );
        // The unsplit entry is replaced, never kept beside the range.
        expect(manifest, isNot(contains('<file>lib/heavy.dart</file>')));
        expect(manifest, isNot(contains('<file>lib/small.dart</file>')));
      },
    );

    test('a fresh manifest renders a split unit with its lines child', () {
      const scope = MutationScope(
        explicitFiles: <String>['lib/heavy.dart'],
        includePatterns: <String>[],
        exclusions: <ScopeExclusion>[],
      );
      final split = plan();

      expect(
        split.emitConfig(scope: scope, shardIndex: 0),
        contains('<file>lib/heavy.dart<lines begin="10" end="20"/></file>'),
      );
    });

    test('a budget no file exceeds leaves the existing plan identical', () {
      final files = <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart'];
      final weights = <String, int>{
        'lib/a.dart': 3,
        'lib/b.dart': 2,
        'lib/c.dart': 1,
      };
      final plain = ShardPlan.partition(
        files: files,
        count: 2,
        weights: weights,
      );
      final budgeted = ShardPlan.partition(
        files: files,
        count: 2,
        weights: weights,
        lineWeights: <String, Map<int, int>>{
          'lib/a.dart': <int, int>{1: 3},
        },
        budget: 100,
      );

      expect(budgeted.shards, plain.shards);
      expect(
        budgeted.units
            .expand((List<ShardUnit> shard) => shard)
            .every((ShardUnit unit) => !unit.isRange),
        isTrue,
      );
    });

    test('a budget with no weights is refused, naming both remedies', () {
      expect(
        () => ShardPlan.partition(
          files: <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart'],
          count: 3,
          budget: 10,
        ),
        throwsA(
          isA<FormatException>().having(
            (FormatException error) => error.message,
            'message',
            allOf(contains('--weights'), contains('--measure-weights')),
          ),
        ),
      );
    });

    test('a packing LPT overshoots is still found by the retry', () {
      // 9, 8, 7, 6 under 15 with 2 shards: LPT puts 9+7 on one shard, while
      // {9, 6} and {8, 7} both fit. The plan must not refuse a meetable budget.
      final packed = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart', 'lib/d.dart'],
        count: 2,
        weights: <String, int>{
          'lib/a.dart': 9,
          'lib/b.dart': 8,
          'lib/c.dart': 7,
          'lib/d.dart': 6,
        },
        budget: 15,
      );

      final masses = packed.units
          .map(
            (List<ShardUnit> shard) => shard.fold<int>(
              0,
              (int sum, ShardUnit unit) => sum + unit.mass,
            ),
          )
          .toList();
      expect(masses, <int>[15, 15]);
    });

    test('a heavy file without per-line mass is refused, naming it', () {
      expect(
        () => ShardPlan.partition(
          files: <String>['lib/heavy.dart'],
          count: 2,
          weights: <String, int>{'lib/heavy.dart': 300},
          budget: 100,
        ),
        throwsA(
          isA<FormatException>().having(
            (FormatException error) => error.message,
            'message',
            allOf(contains('lib/heavy.dart'), contains('per-line')),
          ),
        ),
      );
    });

    test('per-line mass that disagrees with the file total is refused', () {
      expect(
        () => plan(mass: 300, lines: <int, int>{10: 50, 20: 50}),
        throwsA(
          isA<FormatException>().having(
            (FormatException error) => error.message,
            'message',
            contains('sum'),
          ),
        ),
      );
    });

    test('a single line heavier than the budget is refused', () {
      expect(
        () => plan(lines: <int, int>{10: 250, 20: 50}),
        throwsA(
          isA<FormatException>().having(
            (FormatException error) => error.message,
            'message',
            contains('lib/heavy.dart:10'),
          ),
        ),
      );
    });

    test('a budget the scope cannot meet is refused, naming the budget', () {
      expect(
        () => plan(count: 2, budget: 100),
        throwsA(
          isA<FormatException>().having(
            (FormatException error) => error.message,
            'message',
            contains('budget 100'),
          ),
        ),
      );
    });

    test('a span widens the range past the natural cut', () {
      // 50 mutants per line: the mutant at 10 ends at 20, so 10 and 20 belong
      // to one range even though 10+20 alone already fills the budget.
      final split = plan(
        count: 3,
        lines: <int, int>{10: 50, 20: 50, 30: 50, 40: 50},
        spans: <int, int>{10: 20},
      );

      expect(
        unitsOf(
          split,
          'lib/heavy.dart',
        ).map((ShardUnit unit) => (unit.begin, unit.end)).toList(),
        <(int?, int?)>[(10, 20), (30, 40)],
      );
    });

    test('a span ending strictly between census lines splits at its reach', () {
      // Issue #97 verbatim: the mutant at 10 reaches 15, which lands between
      // the census lines 12 and 18, so the boundary after 12 is clean at
      // end == reach (15) and the range [10..15] is emitted instead of the
      // whole file being refused.
      final plan = ShardPlan.partition(
        files: const <String>['lib/big.dart', 'lib/small.dart'],
        count: 3,
        weights: const <String, int>{'lib/big.dart': 20, 'lib/small.dart': 4},
        lineWeights: const <String, Map<int, int>>{
          'lib/big.dart': <int, int>{5: 6, 10: 4, 12: 4, 18: 6},
          'lib/small.dart': <int, int>{1: 4},
        },
        lineSpans: const <String, Map<int, int>>{
          'lib/big.dart': <int, int>{5: 5, 10: 15, 12: 12, 18: 18},
          'lib/small.dart': <int, int>{1: 1},
        },
        budget: 10,
      );

      final big =
          plan.units
              .expand((List<ShardUnit> shard) => shard)
              .where((ShardUnit unit) => unit.file == 'lib/big.dart')
              .toList()
            ..sort((ShardUnit a, ShardUnit b) => a.begin!.compareTo(b.begin!));
      expect(
        big.map((ShardUnit unit) => (unit.begin, unit.end, unit.mass)).toList(),
        <(int?, int?, int)>[(5, 5, 6), (10, 15, 8), (18, 18, 6)],
      );
    });

    test('a span reaching past lines[j+1] keeps the range open, not a cut', () {
      // The mutant at 10 reaches 35, past the census line 20 and 30, so the
      // range holding line 10 must extend to 35; cutting after 10, 20 or 30
      // would straddle that mutant and stays forbidden. (Current code throws
      // here; the fix extends the range instead.)
      final split = plan(
        count: 3,
        budget: 100,
        lines: <int, int>{10: 30, 20: 30, 30: 30, 40: 30},
        spans: <int, int>{10: 35},
      );

      expect(
        unitsOf(
          split,
          'lib/heavy.dart',
        ).map((ShardUnit unit) => (unit.begin, unit.end, unit.mass)).toList(),
        <(int?, int?, int)>[(10, 35, 90), (40, 40, 30)],
      );
    });

    test('a span no range can hold is refused, never cut', () {
      expect(
        () => plan(
          count: 2,
          lines: <int, int>{10: 50, 20: 50, 30: 50},
          spans: <int, int>{10: 30},
        ),
        throwsA(
          isA<FormatException>().having(
            (FormatException error) => error.message,
            'message',
            allOf(contains('lib/heavy.dart'), contains('multi-line')),
          ),
        ),
      );
    });

    test('per-line mass without spans is refused, never split blind', () {
      expect(
        () => ShardPlan.partition(
          files: <String>['lib/heavy.dart'],
          count: 2,
          weights: <String, int>{'lib/heavy.dart': 300},
          lineWeights: <String, Map<int, int>>{
            'lib/heavy.dart': <int, int>{10: 150, 20: 150},
          },
          budget: 100,
        ),
        throwsA(
          isA<FormatException>().having(
            (FormatException error) => error.message,
            'message',
            allOf(contains('lib/heavy.dart'), contains('spans')),
          ),
        ),
      );
    });

    test('one shard\'s ranges are one file entry with several lines children', () {
      // The whitelist is a union over the shard's ranges: two ranges of one
      // file in one shard must be one <file> entry, or each range gets its own
      // whitelist and rejects a mutant that starts in one and ends in the other.
      final split = ShardPlan(<List<ShardUnit>>[
        <ShardUnit>[
          const ShardUnit('lib/heavy.dart', 50, begin: 10, end: 20),
          const ShardUnit('lib/heavy.dart', 50, begin: 40, end: 50),
        ],
        <ShardUnit>[const ShardUnit('lib/heavy.dart', 100, begin: 25, end: 35)],
      ]);
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files>
    <file>lib/heavy.dart</file>
  </files>
</mutations>
''');

      expect(
        split.emitConfig(scope: scope, shardIndex: 0),
        contains(
          '<file>lib/heavy.dart<lines begin="10" end="20"/>'
          '<lines begin="40" end="50"/></file>',
        ),
      );
    });

    test('a budget below one is rejected, naming the budget', () {
      expect(
        () => plan(budget: 0),
        throwsA(
          isA<ArgumentError>().having(
            (ArgumentError error) => error.name,
            'name',
            'budget',
          ),
        ),
      );
    });
  });

  group('XML masking (issue #115)', () {
    test('emitConfig leaves comment/CDATA <mutations> intact and keeps the root pinned', () {
      final scope = MutationScope.parse('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/b.dart</file></files>
  <!-- <mutations> </mutations> -->
  <![CDATA[ <mutations> </mutations> ]]>
</mutations>
''');
      const comment = '<!-- <mutations> </mutations> -->';
      const cdata = '<![CDATA[ <mutations> </mutations> ]]>';
      final plan = ShardPlan.partition(
        files: <String>['lib/a.dart', 'lib/b.dart'],
        count: 2,
      );

      final manifest = plan.emitConfig(scope: scope, shardIndex: 0);

      expect(
        manifest,
        contains(comment),
        reason: 'the commented <mutations> must be byte-identical',
      );
      expect(
        manifest,
        contains(cdata),
        reason: 'the CDATA <mutations> must be byte-identical',
      );
      expect(manifest, contains('<mutations version="1.2">'));
    });

    test(
      'withCommandTimeout leaves a <command> in a comment/CDATA untouched',
      () {
        const xml = '''
<mutations>
  <commands>
    <command group="test">dart test</command>
    <!-- <command working-directory="ghost">kept</command> -->
    <![CDATA[ <command>cdata</command> ]]>
  </commands>
</mutations>
''';
        const comment =
            '<!-- <command working-directory="ghost">kept</command> -->';
        const cdata = '<![CDATA[ <command>cdata</command> ]]>';

        final out = ShardPlan.withCommandTimeout(xml, 30);

        expect(
          out,
          contains(comment),
          reason: 'the commented <command> must be untouched',
        );
        expect(
          out,
          contains(cdata),
          reason: 'the CDATA <command> must be untouched',
        );
        expect(
          out,
          contains('<command timeout="30" group="test">dart test</command>'),
        );
      },
    );
  });
}
