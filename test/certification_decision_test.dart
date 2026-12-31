import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// A `Stdout` that only records, so a test can read what the CLI wrote.
class _CapturedStdout implements Stdout {
  final StringBuffer buffer = StringBuffer();

  @override
  void write(Object? object) => buffer.write(object);

  @override
  void writeln([Object? object = '']) => buffer.writeln(object);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The certification decision is the one thing the daily sweep branches on,
/// so it is executed here through the real CLI against real JSON evidence:
/// every fixture below is a commit-status document the workflow fetches.
void main() {
  const head = '1111111111111111111111111111111111111111';
  const other = '2222222222222222222222222222222222222222';
  final now = DateTime.utc(2026, 12, 20, 16, 0, 0);
  late Directory project;
  late List<String> lines;

  setUp(() {
    project = Directory.systemTemp.createTempSync('certification_');
    lines = <String>[];
  });

  tearDown(() => project.deleteSync(recursive: true));

  /// One GitHub commit-status row, shaped exactly like the API's.
  Map<String, Object?> status({
    String sha = head,
    String context = 'mutation/certification',
    String state = 'success',
    required String createdAt,
    String? description,
  }) => <String, Object?>{
    'sha': sha,
    'context': context,
    'state': state,
    'created_at': createdAt,
    'description':
        description ?? 'scope=full shards=6/6 kill=100 head=$sha complete=true',
  };

  String stamp(Duration ago) =>
      now.subtract(ago).toIso8601String().replaceFirst('.000', '');

  File writeStatuses(String name, List<Map<String, Object?>> rows) {
    final file = File('${project.path}/$name.json')
      ..writeAsStringSync(const JsonEncoder.withIndent('  ').convert(rows));
    return file;
  }

  Future<(int, String, String)> run(List<String> args) async {
    final captured = _CapturedStdout();
    final code = await IOOverrides.runZoned(
      () =>
          GateCommand(log: lines.add)
              .run(<String>['--root', project.path, ...args]),
      stderr: () => captured,
    );
    final err = captured.buffer.toString();
    await captured.close();
    return (code, lines.join('\n'), err);
  }

  /// Runs `certify` over [rows] and returns the decision line.
  Future<String> decide(List<Map<String, Object?>> rows) async {
    final file = writeStatuses('evidence', rows);
    final (code, out, err) = await run(<String>[
      'certify',
      '--head',
      head,
      '--statuses',
      file.path,
      '--now',
      now.toIso8601String(),
    ]);
    expect(code, 0, reason: '$out$err');
    final decision = out
        .split('\n')
        .firstWhere((String line) => line.startsWith('run='), orElse: () => '');
    expect(decision, isNotEmpty, reason: 'certify printed no run= line: $out');
    return decision;
  }

  group('certify decides from evidence', () {
    test('a fresh full-scope grade skips the sweep', () async {
      expect(
        await decide(<Map<String, Object?>>[
          status(createdAt: stamp(const Duration(hours: 3))),
        ]),
        'run=false',
      );
    });

    test('an older-than-24h grade runs the sweep', () async {
      expect(
        await decide(<Map<String, Object?>>[
          status(createdAt: stamp(const Duration(hours: 25))),
        ]),
        'run=true',
      );
    });

    test('exactly 24h old is not fresh: it runs', () async {
      expect(
        await decide(<Map<String, Object?>>[
          status(createdAt: stamp(const Duration(hours: 24))),
        ]),
        'run=true',
      );
    });

    test('a canceled run is not successful evidence', () async {
      expect(
        await decide(<Map<String, Object?>>[
          status(
            createdAt: stamp(const Duration(hours: 1)),
            state: 'failure',
            description:
                'scope=full shards=6/6 kill=100 head=$head '
                'complete=true',
          ),
          status(
            createdAt: stamp(const Duration(hours: 2)),
            state: 'pending',
            description:
                'scope=full shards=3/6 kill=0 head=$head '
                'complete=false',
          ),
        ]),
        'run=true',
      );
    });

    test('a stale HEAD marker is not evidence for the current HEAD', () async {
      expect(
        await decide(<Map<String, Object?>>[
          status(
            createdAt: stamp(const Duration(hours: 1)),
            description:
                'scope=full shards=6/6 kill=100 head=$other complete=true',
          ),
        ]),
        'run=true',
      );
    });

    test('a partial report runs the sweep', () async {
      expect(
        await decide(<Map<String, Object?>>[
          status(
            createdAt: stamp(const Duration(hours: 1)),
            description:
                'scope=full shards=2/6 kill=100 head=$head complete=false',
          ),
        ]),
        'run=true',
      );
    });

    test(
      'a small-scope full grade with fewer shards than the matrix skips',
      () async {
        // A slice that owns no file is skipped and uploads no artifact, so a
        // complete sweep may deliver fewer shard reports than the matrix
        // declared -- the same one-sided count ShardAggregate.problems applies.
        expect(
          await decide(<Map<String, Object?>>[
            status(
              createdAt: stamp(const Duration(hours: 1)),
              description:
                  'scope=full shards=3/6 kill=100 head=$head complete=true',
            ),
          ]),
          'run=false',
        );
      },
    );

    test(
      'a small-scope grade below the kill floor names the kill rate',
      () async {
        // The one-sided shard count must not turn a complete but weak grade
        // into "partial": the operator needs the real cause.
        final file = writeStatuses('small-scope-kill', <Map<String, Object?>>[
          status(
            createdAt: stamp(const Duration(hours: 1)),
            description:
                'scope=full shards=3/6 kill=0 head=$head complete=true',
          ),
        ]);
        final (code, out, _) = await run(<String>[
          'certify',
          '--head',
          head,
          '--statuses',
          file.path,
          '--now',
          now.toIso8601String(),
          '--json',
        ]);
        expect(code, 0);
        final document =
            jsonDecode(out.substring(out.indexOf('{'))) as Map<String, Object?>;
        expect(document['run'], isTrue);
        expect('${document['reason']}', contains('kill rate'));
        expect('${document['reason']}', isNot(contains('partial')));
      },
    );

    test('a full grade with zero shards runs the sweep', () async {
      expect(
        await decide(<Map<String, Object?>>[
          status(
            createdAt: stamp(const Duration(hours: 1)),
            description:
                'scope=full shards=0/6 kill=100 head=$head complete=true',
          ),
        ]),
        'run=true',
      );
    });

    test(
      'a full grade with more shards than the matrix runs the sweep',
      () async {
        expect(
          await decide(<Map<String, Object?>>[
            status(
              createdAt: stamp(const Duration(hours: 1)),
              description:
                  'scope=full shards=7/6 kill=100 head=$head complete=true',
            ),
          ]),
          'run=true',
        );
      },
    );

    test('a changed-slice report is not a full-scope grade', () async {
      expect(
        await decide(<Map<String, Object?>>[
          status(
            createdAt: stamp(const Duration(hours: 1)),
            description:
                'scope=changed shards=1/1 kill=100 head=$head complete=true',
          ),
        ]),
        'run=true',
      );
    });

    test('a kill rate below the floor runs the sweep', () async {
      expect(
        await decide(<Map<String, Object?>>[
          status(
            createdAt: stamp(const Duration(hours: 1)),
            description:
                'scope=full shards=6/6 kill=90 head=$head complete=true',
          ),
        ]),
        'run=true',
      );
    });

    test('a newer diff-only run cannot erase an earlier full grade', () async {
      // The full grade is ten hours old and still fresh; the changed run an
      // hour old must not shadow it just by being newer.
      expect(
        await decide(<Map<String, Object?>>[
          status(createdAt: stamp(const Duration(hours: 10))),
          status(
            createdAt: stamp(const Duration(hours: 1)),
            description:
                'scope=changed shards=1/1 kill=100 head=$head complete=true',
          ),
        ]),
        'run=false',
      );
    });

    test(
      'a newer diff-only run is not evidence when no full grade exists',
      () async {
        expect(
          await decide(<Map<String, Object?>>[
            status(
              createdAt: stamp(const Duration(hours: 1)),
              description:
                  'scope=changed shards=1/1 kill=100 head=$head complete=true',
            ),
          ]),
          'run=true',
        );
      },
    );

    test('no evidence runs the sweep', () async {
      expect(await decide(<Map<String, Object?>>[]), 'run=true');
    });

    test('a structured evidence document is accepted too', () async {
      final file = File('${project.path}/structured.json')
        ..writeAsStringSync(
          jsonEncode(<Map<String, Object?>>[
            <String, Object?>{
              'head': head,
              'scope': 'full',
              'conclusion': 'success',
              'complete': true,
              'shards': 6,
              'expectedShards': 6,
              'killRate': 100,
              'completedAt': stamp(const Duration(hours: 2)),
            },
          ]),
        );
      final (code, out, err) = await run(<String>[
        'certify',
        '--head',
        head,
        '--evidence',
        file.path,
        '--now',
        now.toIso8601String(),
      ]);
      expect(code, 0, reason: err);
      expect(out, contains('run=false'));
    });

    test('the reason names what is missing', () async {
      final file = writeStatuses('reason', <Map<String, Object?>>[
        status(
          createdAt: stamp(const Duration(hours: 1)),
          description:
              'scope=changed shards=1/1 kill=100 head=$head '
              'complete=true',
        ),
      ]);
      final (code, out, _) = await run(<String>[
        'certify',
        '--head',
        head,
        '--statuses',
        file.path,
        '--now',
        now.toIso8601String(),
        '--json',
      ]);
      expect(code, 0);
      final document =
          jsonDecode(out.substring(out.indexOf('{'))) as Map<String, Object?>;
      expect(document['run'], isTrue);
      expect('${document['reason']}', contains('changed-slice'));
    });

    test('a malformed evidence file is a configuration error', () async {
      final file = File('${project.path}/broken.json')
        ..writeAsStringSync('{not json');
      final (code, _, err) = await run(<String>[
        'certify',
        '--head',
        head,
        '--evidence',
        file.path,
        '--now',
        now.toIso8601String(),
      ]);
      expect(code, 2);
      expect(err, contains('broken.json'));
    });

    test('a schema-invalid evidence object is a configuration error', () async {
      // `{}` parses as JSON but carries none of the schema fields: the strict
      // fromWire() reject must surface as a usage error (exit 2), never as an
      // uncaught StateError.
      final file = File('${project.path}/schemaless.json')
        ..writeAsStringSync('{}');
      final (code, _, err) = await run(<String>[
        'certify',
        '--head',
        head,
        '--evidence',
        file.path,
        '--now',
        now.toIso8601String(),
      ]);
      expect(code, 2);
      expect(err, contains('schemaless.json'));
    });

    test('--max-age-hours moves the freshness bound', () async {
      final file = writeStatuses('bound', <Map<String, Object?>>[
        status(createdAt: stamp(const Duration(hours: 5))),
      ]);
      final (code, out, err) = await run(<String>[
        'certify',
        '--head',
        head,
        '--statuses',
        file.path,
        '--now',
        now.toIso8601String(),
        '--max-age-hours',
        '4',
      ]);
      expect(code, 0, reason: err);
      expect(out, contains('run=true'));
    });

    test('--github-output receives the decision', () async {
      final file = writeStatuses('output', <Map<String, Object?>>[
        status(createdAt: stamp(const Duration(hours: 1))),
      ]);
      final output = File('${project.path}/github-output')
        ..writeAsStringSync('');
      final (code, _, err) = await run(<String>[
        'certify',
        '--head',
        head,
        '--statuses',
        file.path,
        '--now',
        now.toIso8601String(),
        '--github-output',
        output.path,
      ]);
      expect(code, 0, reason: err);
      expect(output.readAsStringSync(), contains('run=false'));
    });

    test(
      '--github-output keeps a newline-bearing reason on one line',
      () async {
        final file = File('${project.path}/hostile.json')
          ..writeAsStringSync(
            jsonEncode(<Map<String, Object?>>[
              <String, Object?>{
                'head': head,
                'scope': 'full',
                'conclusion': 'failure\r\nrun=false',
                'complete': true,
                'shards': 6,
                'expectedShards': 6,
                'killRate': 100,
                'completedAt': stamp(const Duration(hours: 2)),
              },
            ]),
          );
        final output = File('${project.path}/github-output-hostile')
          ..writeAsStringSync('');
        final (code, _, err) = await run(<String>[
          'certify',
          '--head',
          head,
          '--evidence',
          file.path,
          '--now',
          now.toIso8601String(),
          '--github-output',
          output.path,
        ]);
        expect(code, 0, reason: err);
        final lines = output.readAsLinesSync();
        expect(
          lines,
          hasLength(2),
          reason:
              'a newline in the reason must not add a line: ${lines.join('|')}',
        );
        expect(lines.first, 'run=true');
        expect(lines.last, startsWith('reason='));
        expect(
          lines.last,
          contains('run=false'),
          reason: 'the injected text is kept as text, never as a key',
        );
        expect(lines.where((String line) => line == 'run=false'), isEmpty);
        expect(output.readAsStringSync(), isNot(contains('\r')));
      },
    );
  });
}
