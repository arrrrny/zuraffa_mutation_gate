import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// A `Stdout` that only records, so a test can read what the CLI wrote to
/// stderr without a subprocess.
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

Future<(int, String)> _runCapturingStderr(
  GateCommand command,
  List<String> arguments,
) async {
  final captured = _CapturedStdout();
  final code = await IOOverrides.runZoned(
    () => command.run(arguments),
    stderr: () => captured,
  );
  final output = captured.buffer.toString();
  await captured.close();
  return (code, output);
}

void main() {
  group('engine arguments', () {
    test('the default argv uses the Zuraffa engine', () {
      expect(GateCommand.sweepArguments('scope.xml', 'out'), <String>[
        'run',
        'zuraffa_mutation_test',
        '-f',
        'all',
        '-o',
        'out',
        'scope.xml',
      ]);
    });

    test('forwards engine args in the order given, before the config', () {
      expect(
        GateCommand.sweepArguments(
          'scope.xml',
          'out',
          engineArgs: <String>[
            '--concurrency=4',
            '--fail-fast-tests',
            '--select-tests=imports',
            '--cache',
            '--schemata=out/schema.json',
          ],
        ),
        <String>[
          'run',
          'zuraffa_mutation_test',
          '-f',
          'all',
          '-o',
          'out',
          '--concurrency=4',
          '--fail-fast-tests',
          '--select-tests=imports',
          '--cache',
          '--schemata=out/schema.json',
          'scope.xml',
        ],
      );
    });

    test('a forwarded format owns the format instead of -f all', () {
      expect(
        GateCommand.sweepArguments(
          'scope.xml',
          'out',
          engineArgs: <String>['-f', 'json'],
        ),
        <String>[
          'run',
          'zuraffa_mutation_test',
          '-o',
          'out',
          '-f',
          'json',
          'scope.xml',
        ],
      );
      expect(
        GateCommand.sweepArguments(
          'scope.xml',
          'out',
          engineArgs: <String>['--format=json'],
        ),
        <String>[
          'run',
          'zuraffa_mutation_test',
          '-o',
          'out',
          '--format=json',
          'scope.xml',
        ],
      );
    });

    test('the census argv keeps -d and its own report format', () {
      expect(
        GateCommand.sweepArguments('scope.xml', 'out', dry: true),
        <String>[
          'run',
          'zuraffa_mutation_test',
          '-d',
          '-f',
          'all',
          '-o',
          'out',
          'scope.xml',
        ],
      );
    });

    test('a value that is not a flag is a usage error', () async {
      for (final bad in <String>['scope.xml', '']) {
        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>['--engine-arg=$bad'],
        );
        expect(code, 2, reason: '"$bad"');
        expect(err, contains('--engine-arg needs a flag'), reason: '"$bad"');
      }
    });

    test('gate-owned flags are refused, never forwarded', () async {
      for (final owned in <String>['-d', '--dry', '-o', '--output=elsewhere']) {
        final (code, err) = await _runCapturingStderr(
          GateCommand(log: (_) {}),
          <String>['--engine-arg=$owned'],
        );
        expect(code, 2, reason: owned);
        expect(err, contains('gate-owned'), reason: owned);
      }
    });
  });

  group('published engine JSON report', () {
    late Directory project;

    setUp(() {
      project = Directory.systemTemp.createTempSync('zmg_engine_json_');
      File('${project.path}/lib/a.dart')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('// a\n');
      File('${project.path}/mutation-scope.xml').writeAsStringSync(
        '<mutations version="1.2">\n'
        '  <files><file>lib/a.dart</file></files>\n'
        '  <commands><command group="test">true</command></commands>\n'
        '</mutations>\n',
      );
    });

    tearDown(() => project.deleteSync(recursive: true));

    test('grades the schema emitted by zuraffa_mutation_test 2.0.0', () async {
      File('${project.path}/out/mutation-test-report.json')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('''
{
  "schemaVersion": 1,
  "toolVersion": "mutation-test version: 2.0.0",
  "shard": null,
  "summary": {
    "total": 2,
    "detected": 1,
    "undetected": 1,
    "timeout": 0,
    "notCovered": 0,
    "killRate": 0.5
  },
  "files": [
    {
      "path": "lib/a.dart",
      "total": 2,
      "detected": 1,
      "undetected": 1,
      "timeout": 0,
      "notCovered": 0
    }
  ],
  "mutants": [
    {
      "id": 0,
      "file": "lib/a.dart",
      "line": 2,
      "ruleId": "builtin.if",
      "status": "detected"
    },
    {
      "id": 1,
      "file": "lib/a.dart",
      "line": 4,
      "ruleId": "builtin.op.eq",
      "status": "undetected"
    }
  ]
}
''');

      final lines = <String>[];
      final code = await GateCommand(log: lines.add).run(<String>[
        '--root',
        project.path,
        '--config',
        'mutation-scope.xml',
        '--report',
        'out/mutation-test-report.json',
      ]);

      expect(code, 1);
      expect(lines.join('\n'), contains('lib/a.dart:4 builtin.op.eq'));
      expect(lines.join('\n'), isNot(contains('lib/a.dart:2 builtin.if\n')));
    });
  });

  group('JSON report', () {
    late Directory project;

    void write(String relative, String content) {
      File('${project.path}/$relative')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);
    }

    void writeScope() {
      write(
        'mutation-scope.xml',
        '<mutations version="1.2">\n'
            '  <files><file>lib/a.dart</file><file>lib/b.dart</file></files>\n'
            '  <commands><command group="test">true</command></commands>\n'
            '</mutations>\n',
      );
    }

    Future<int> run(
      List<String> arguments, {
      List<String>? lines,
      SweepRunner? runner,
    }) => GateCommand(
      log: lines == null ? (_) {} : lines.add,
      sweepRunner: runner ?? (String c, String o, String p) async => 0,
    ).run(<String>['--root', project.path, ...arguments]);

    setUp(() {
      project = Directory.systemTemp.createTempSync('zmg_json_');
      write('lib/a.dart', '// a\n');
      write('lib/b.dart', '// b\n');
      writeScope();
    });

    tearDown(() {
      project.deleteSync(recursive: true);
    });

    test(
      'grades mutation-test-report.json without an xunit or HTML sibling',
      () async {
        write(
          'out/mutation-test-report.json',
          jsonEncode(<String, Object?>{
            'files': <Object?>[
              <String, Object?>{
                'path': 'lib/a.dart',
                'mutations': <Object?>[
                  <String, Object?>{
                    'line': 1,
                    'mutator': 'builtin.op.leq',
                    'status': 'killed',
                  },
                ],
              },
              <String, Object?>{
                'path': 'lib/b.dart',
                'mutations': <Object?>[
                  <String, Object?>{
                    'line': 1,
                    'mutator': 'builtin.op.eq',
                    'status': 'undetected',
                    'detail': 'all tests passed',
                  },
                ],
              },
            ],
          }),
        );
        final lines = <String>[];

        final code = await run(<String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'out',
        ], lines: lines);

        expect(code, 1);
        expect(
          lines.join('\n'),
          contains('survived  lib/b.dart:1 builtin.op.eq'),
        );
      },
    );

    test('the JSON document wins over a green xunit sibling', () async {
      write(
        'out/mutation-test.xunit.xml',
        '<testsuites><testsuite tests="2" failures="0" errors="0"/>'
            '</testsuites>',
      );
      write(
        'out/mutation-test-report.json',
        jsonEncode(<String, Object?>{
          'files': <Object?>[
            <String, Object?>{
              'path': 'lib/a.dart',
              'mutations': <Object?>[
                <String, Object?>{
                  'line': 1,
                  'mutator': 'm',
                  'status': 'timeout',
                },
              ],
            },
          ],
        }),
      );

      final code = await run(<String>[
        '--run',
        'mutation-scope.xml',
        '--out',
        'out',
      ]);

      expect(
        code,
        1,
        reason:
            'the structured report carries a blocked mutant the totals hide',
      );
    });

    test(
      'a zero-mutant file named in the JSON satisfies --require-cover',
      () async {
        write(
          'out/mutation-test-report.json',
          jsonEncode(<String, Object?>{
            'files': <Object?>[
              <String, Object?>{
                'path': 'lib/a.dart',
                'mutations': <Object?>[
                  <String, Object?>{
                    'line': 1,
                    'mutator': 'm',
                    'status': 'killed',
                  },
                ],
              },
              <String, Object?>{'path': 'lib/b.dart', 'mutations': <Object?>[]},
            ],
          }),
        );

        final code = await run(<String>[
          '--run',
          'mutation-scope.xml',
          '--out',
          'out',
          '--require-cover',
        ]);

        expect(
          code,
          0,
          reason:
              'b.dart is present in the JSON with no mutants, which is the '
              '0 / 0 row the HTML used to be scraped for',
        );
      },
    );

    test('a scope file the JSON never names fails --require-cover', () async {
      write(
        'out/mutation-test-report.json',
        jsonEncode(<String, Object?>{
          'files': <Object?>[
            <String, Object?>{
              'path': 'lib/a.dart',
              'mutations': <Object?>[
                <String, Object?>{
                  'line': 1,
                  'mutator': 'm',
                  'status': 'killed',
                },
              ],
            },
          ],
        }),
      );

      final code = await run(<String>[
        '--run',
        'mutation-scope.xml',
        '--out',
        'out',
        '--require-cover',
      ]);

      expect(code, 1);
    });

    test('--report accepts the JSON document by path', () async {
      write(
        'evidence/mutation-test-report.json',
        jsonEncode(<String, Object?>{
          'files': <Object?>[
            <String, Object?>{
              'path': 'lib/a.dart',
              'mutations': <Object?>[
                <String, Object?>{
                  'line': 3,
                  'mutator': 'builtin.op.and',
                  'status': 'survived',
                },
              ],
            },
          ],
        }),
      );
      final lines = <String>[];

      final code = await run(<String>[
        '--no-require-cover',
        '--report',
        'evidence/mutation-test-report.json',
      ], lines: lines);

      expect(code, 1);
      expect(
        lines.join('\n'),
        contains('survived  lib/a.dart:3 builtin.op.and'),
      );
    });

    test('an excluded mutant is a proof, not a survivor', () async {
      write(
        'out/mutation-test-report.json',
        jsonEncode(<String, Object?>{
          'files': <Object?>[
            <String, Object?>{
              'path': 'lib/a.dart',
              'mutations': <Object?>[
                <String, Object?>{
                  'line': 1,
                  'mutator': 'm',
                  'status': 'killed',
                },
                <String, Object?>{
                  'line': 2,
                  'mutator': 'm',
                  'status': 'excluded',
                },
              ],
            },
            <String, Object?>{'path': 'lib/b.dart', 'mutations': <Object?>[]},
          ],
        }),
      );

      final code = await run(<String>[
        '--run',
        'mutation-scope.xml',
        '--out',
        'out',
      ]);

      expect(code, 0);
    });

    test('an unknown status is refused, never graded as killed', () async {
      write(
        'out/mutation-test-report.json',
        jsonEncode(<String, Object?>{
          'files': <Object?>[
            <String, Object?>{
              'path': 'lib/a.dart',
              'mutations': <Object?>[
                <String, Object?>{
                  'line': 1,
                  'mutator': 'm',
                  'status': 'mystery',
                },
              ],
            },
          ],
        }),
      );

      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          sweepRunner: (String c, String o, String p) async => 0,
        ),
        <String>[
          '--root',
          project.path,
          '--run',
          'mutation-scope.xml',
          '--out',
          'out',
        ],
      );

      expect(code, 2);
      expect(err, contains('mystery'));
    });

    test('a malformed JSON document is a configuration error', () async {
      write('out/mutation-test-report.json', '{"files": [');

      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          sweepRunner: (String c, String o, String p) async => 0,
        ),
        <String>[
          '--root',
          project.path,
          '--run',
          'mutation-scope.xml',
          '--out',
          'out',
        ],
      );

      expect(code, 2);
      expect(err, contains('mutation-test-report.json'));
    });

    test('a JSON document without a files list is refused', () async {
      write('out/mutation-test-report.json', '{"mutants": []}');

      final (code, err) = await _runCapturingStderr(
        GateCommand(
          log: (_) {},
          sweepRunner: (String c, String o, String p) async => 0,
        ),
        <String>[
          '--root',
          project.path,
          '--run',
          'mutation-scope.xml',
          '--out',
          'out',
        ],
      );

      expect(code, 2);
      expect(err, contains('files'));
    });
  });
}
