import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

void main() {
  group('MeasurePlan.create', () {
    MeasurePlan build({int count = 4, int parallel = 4}) => MeasurePlan.create(
      packageDir: '/repos/zuraffa_core',
      name: 'zuraffa_core',
      artifactRoot: '/sweeps/zuraffa_core-measure',
      worktreeRoot: '/sweeps',
      count: count,
      parallel: parallel,
    );

    test('gives every shard its own worktree and artifact directory', () {
      final plan = build();
      expect(plan.shards, hasLength(4));
      expect(plan.shards.map((MeasureShard s) => s.worktree).toSet(), {
        '/sweeps/zuraffa_core-0',
        '/sweeps/zuraffa_core-1',
        '/sweeps/zuraffa_core-2',
        '/sweeps/zuraffa_core-3',
      });
      expect(plan.shards.map((MeasureShard s) => s.artifacts).toSet(), {
        '/sweeps/zuraffa_core-measure/mutation-shard-0',
        '/sweeps/zuraffa_core-measure/mutation-shard-1',
        '/sweeps/zuraffa_core-measure/mutation-shard-2',
        '/sweeps/zuraffa_core-measure/mutation-shard-3',
      });
    });

    test('names the three artifacts the gate aggregates by', () {
      final shard = build().shards[2];
      expect(
        shard.reportPath,
        '/sweeps/zuraffa_core-measure/mutation-shard-2/mutation-test.xunit.xml',
      );
      expect(
        shard.filesPath,
        '/sweeps/zuraffa_core-measure/mutation-shard-2/mutation-shard-files',
      );
      // Without the head marker a hand-run report is unbound and the gate
      // refuses to grade it.
      expect(
        shard.headPath,
        '/sweeps/zuraffa_core-measure/mutation-shard-2/mutation-run.head',
      );
      expect(
        shard.configPath,
        '/sweeps/zuraffa_core-measure/mutation-shard-2/shard-config.xml',
      );
    });

    test('never sweeps wider than the shard set', () {
      expect(build(count: 2, parallel: 8).parallel, 2);
      expect(build(count: 8, parallel: 4).parallel, 4);
    });

    test('rejects a shard count or width below one', () {
      expect(
        () => build(count: 0),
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
      expect(
        () => build(parallel: 0),
        throwsA(
          isA<ArgumentError>()
              .having((ArgumentError e) => e.name, 'name', 'parallel')
              .having(
                (ArgumentError e) => e.message,
                'message',
                'must be at least 1',
              ),
        ),
      );
    });
  });

  group('MeasurePlan.pending', () {
    final plan = MeasurePlan.create(
      packageDir: '/repos/zuraffa_core',
      name: 'zuraffa_core',
      artifactRoot: '/sweeps/zuraffa_core-measure',
      worktreeRoot: '/sweeps',
      count: 4,
      parallel: 4,
    );

    test('skips a shard whose JSON report is already on disk', () {
      final shard = plan.shards[1];
      final pending = plan.pending(
        exists: (String path) =>
            path == '${shard.artifacts}/mutation-test-report.json',
      );
      expect(pending.map((MeasureShard s) => s.index), [0, 2, 3]);
    });

    test('skips a shard whose report is already on disk', () {
      final done = plan.shards[1].reportPath;
      final pending = plan.pending(exists: (String path) => path == done);
      expect(pending.map((MeasureShard s) => s.index), [0, 2, 3]);
    });

    test('sweeps everything when nothing finished or when forced', () {
      expect(
        plan
            .pending(exists: (String _) => false)
            .map((MeasureShard s) => s.index),
        [0, 1, 2, 3],
      );
      expect(
        plan
            .pending(exists: (String _) => true, force: true)
            .map((MeasureShard s) => s.index),
        [0, 1, 2, 3],
      );
    });

    test('a finished measurement leaves nothing pending', () {
      expect(plan.pending(exists: (String _) => true), isEmpty);
    });
  });

  group('MeasureProgress.parse', () {
    test('reads the last progress the engine flushed, not the first', () {
      const log =
          'File [>   ]   3% Total [>   ]   0% (1/377) ~6h 5m 23s\r'
          'File [>   ]  10% Total [=>  ]   4% (15/377) ~5h 1m 2s\r';
      final progress = MeasureProgress.parse(log)!;
      expect(progress.done, 15);
      expect(progress.total, 377);
      expect(progress.percent, 3);
    });

    test('answers null when the log carries no progress line', () {
      expect(
        MeasureProgress.parse('Found 377 mutations in 11 source files!'),
        isNull,
      );
      expect(MeasureProgress.parse(''), isNull);
    });

    test('ignores a zero-total line, which is not a measurement', () {
      expect(MeasureProgress.parse('Total [>   ] 0% (0/0)'), isNull);
    });

    test(
      'truncates the percentage so a partial shard never reads complete',
      () {
        const progress = MeasureProgress(done: 376, total: 377);
        expect(progress.percent, 99);
        expect(const MeasureProgress(done: 377, total: 377).percent, 100);
        expect(const MeasureProgress(done: 0, total: 0).percent, 0);
      },
    );
  });

  group('MeasureShard.finished head check', () {
    final headPlan = MeasurePlan.create(
      packageDir: '/repos/zuraffa_core',
      name: 'zuraffa_core',
      artifactRoot: '/sweeps/zuraffa_core-measure',
      worktreeRoot: '/sweeps',
      count: 2,
      parallel: 2,
    );

    test('a report whose head differs from expectedHead is pending', () {
      final shard = headPlan.shards[0];
      final present = <String>{
        shard.reportPath,
        '${shard.artifacts}/mutation-test-report.json',
        shard.headPath,
      };
      final pending = headPlan.pending(
        exists: (String path) => present.contains(path),
        readText: (String path) => path == shard.headPath ? 'old-sha\n' : null,
        expectedHead: 'new-sha',
      );
      expect(pending.map((MeasureShard shard) => shard.index), [0, 1]);
    });

    test('a report whose head matches expectedHead is skipped', () {
      final shard = headPlan.shards[0];
      final present = <String>{
        shard.reportPath,
        '${shard.artifacts}/mutation-test-report.json',
        shard.headPath,
      };
      final pending = headPlan.pending(
        exists: (String path) => present.contains(path),
        readText: (String path) => path == shard.headPath ? 'new-sha\n' : null,
        expectedHead: 'new-sha',
      );
      expect(pending.map((MeasureShard shard) => shard.index), [1]);
    });

    test('a report with no mutation-run.head marker is pending when expectedHead is supplied', () {
      final shard = headPlan.shards[0];
      final present = <String>{
        shard.reportPath,
        '${shard.artifacts}/mutation-test-report.json',
      };
      final pending = headPlan.pending(
        exists: (String path) => present.contains(path),
        readText: (String path) => null,
        expectedHead: 'new-sha',
      );
      expect(pending.map((MeasureShard shard) => shard.index), contains(0));
    });

    test('without expectedHead the existence-only result is unchanged', () {
      final shard = headPlan.shards[0];
      final present = <String>{
        shard.reportPath,
        '${shard.artifacts}/mutation-test-report.json',
        shard.headPath,
      };
      final pending = headPlan.pending(
        exists: (String path) => present.contains(path),
      );
      expect(pending.map((MeasureShard shard) => shard.index), [1]);
    });
  });
}
