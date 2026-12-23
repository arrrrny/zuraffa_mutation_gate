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

/// Local automation is changed-scope by default.
///
/// A full local sweep is refused before any source is mutated or test
/// starts, and the refusal names both ways out: a Git-proven changed slice
/// (`--changed-since`) or an explicit per-invocation `--allow-local-full`.
/// The fixture engine below is a real executable, so the refusal is proven by
/// the engine never running -- not by the absence of a log line.
void main() {
  late Directory project;
  late List<String> lines;
  late _CapturedStdout captured;

  const engine = r'''
import 'dart:io';

void main(List<String> args) {
  final outAt = args.indexOf('-o');
  final out = outAt >= 0 ? args[outAt + 1] : 'mutation-out';
  Directory(out).createSync(recursive: true);
  File('engine-ran').writeAsStringSync(args.join(' '));
  File('$out/mutation-test.xunit.xml').writeAsStringSync(
    '<testsuites><testsuite tests="1" failures="0" errors="0"/></testsuites>',
  );
}
''';

  void write(String path, String content) {
    File('${project.path}/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  void git(List<String> args) {
    final result = Process.runSync('git', <String>[
      '-c',
      'user.email=t@t',
      '-c',
      'user.name=t',
      ...args,
    ], workingDirectory: project.path);
    if (result.exitCode != 0) {
      throw StateError('git ${args.join(' ')}: ${result.stderr}');
    }
  }

  setUp(() {
    project = Directory.systemTemp.createTempSync('local_scope_');
    lines = <String>[];
    captured = _CapturedStdout();
    write(
      'pubspec.yaml',
      'name: fixture\nenvironment:\n  sdk: ^3.13.0\n'
          'dependencies:\n  zuraffa_mutation_test:\n    path: fake_engine\n',
    );
    write(
      'fake_engine/pubspec.yaml',
      'name: zuraffa_mutation_test\nenvironment:\n  sdk: ^3.13.0\n',
    );
    write('fake_engine/bin/zuraffa_mutation_test.dart', engine);
    write('lib/src/a.dart', 'int a() => 1;\n');
    write(
      'mutation-scope.xml',
      '<mutations version="1.2">\n'
          '  <files>\n'
          '    <file>lib/src/a.dart</file>\n'
          '  </files>\n'
          '  <commands>\n'
          '    <command group="test" expected-return="0">dart test -j 2</command>\n'
          '  </commands>\n'
          '</mutations>\n',
    );
    git(<String>['init', '-q']);
    git(<String>['add', '-A']);
    git(<String>['commit', '-qm', 'fixture']);
    final resolved = Process.runSync('dart', <String>[
      'pub',
      'get',
    ], workingDirectory: project.path);
    if (resolved.exitCode != 0) {
      throw StateError('pub get: ${resolved.stderr}');
    }
  });

  tearDown(() async {
    await captured.close();
    project.deleteSync(recursive: true);
  });

  Future<int> run(List<String> args, {GateCommand? command}) async {
    final code = await IOOverrides.runZoned(
      () => (command ?? GateCommand(log: lines.add, hostedCi: false)).run(
        <String>['--root', project.path, ...args],
      ),
      stderr: () => captured,
    );
    return code;
  }

  bool engineRan() => File('${project.path}/engine-ran').existsSync();

  group('local full-scope mutation needs explicit consent', () {
    test('a full sweep is refused before the engine starts', () async {
      final code = await run(<String>['--run', 'mutation-scope.xml']);

      expect(code, 2);
      expect(engineRan(), isFalse);
      expect(captured.buffer.toString(), contains('--allow-local-full'));
      expect(captured.buffer.toString(), contains('--changed-since'));
    });

    test('hosted CI runs the full sweep without local consent', () async {
      final code = await run(<String>[
        '--run',
        'mutation-scope.xml',
      ], command: GateCommand(log: lines.add, hostedCi: true));

      expect(code, 0, reason: captured.buffer.toString());
      expect(engineRan(), isTrue);
    });

    test('--allow-local-full lets the same sweep run', () async {
      final code = await run(<String>[
        '--run',
        'mutation-scope.xml',
        '--allow-local-full',
      ]);

      expect(code, 0, reason: captured.buffer.toString());
      expect(engineRan(), isTrue);
    });

    test('--changed-since proves a changed slice and sweeps it', () async {
      write('lib/src/a.dart', 'int a() => 2;\n');
      final base =
          Process.runSync('git', <String>[
                'rev-parse',
                'HEAD',
              ], workingDirectory: project.path).stdout
              as String;
      git(<String>['add', '-A']);
      git(<String>['commit', '-qm', 'change']);

      final code = await run(<String>[
        '--changed-since',
        base.trim(),
        '--run',
        'mutation-scope.xml',
      ]);

      expect(code, 0, reason: captured.buffer.toString());
      expect(engineRan(), isTrue);
      expect(
        File('${project.path}/engine-ran').readAsStringSync(),
        contains('changed-scope.xml'),
      );
    });

    test(
      '--changed-only --base remains the other changed-scope path',
      () async {
        write('lib/src/a.dart', 'int a() => 3;\n');
        final base =
            Process.runSync('git', <String>[
                  'rev-parse',
                  'HEAD',
                ], workingDirectory: project.path).stdout
                as String;
        git(<String>['add', '-A']);
        git(<String>['commit', '-qm', 'change']);

        final code = await run(<String>[
          '--changed-only',
          '--base',
          base.trim(),
          '--head',
          'HEAD',
          '--run',
          'mutation-scope.xml',
        ]);

        expect(code, 0, reason: captured.buffer.toString());
        expect(engineRan(), isTrue);
      },
    );

    test('a shard of the full scope is still a full local run', () async {
      final code = await run(<String>[
        '--shard',
        '0/2',
        '--run',
        'mutation-scope.xml',
      ]);

      expect(code, 2);
      expect(engineRan(), isFalse);
      expect(captured.buffer.toString(), contains('--allow-local-full'));
    });

    test('a report-only grade needs no consent', () async {
      write(
        'mutation-out/mutation-test.xunit.xml',
        '<testsuites><testsuite tests="1" failures="0" errors="0"/>'
            '</testsuites>',
      );

      final code = await run(<String>[
        '--report',
        'mutation-out/mutation-test.xunit.xml',
      ]);

      expect(code, 0, reason: captured.buffer.toString());
      expect(engineRan(), isFalse);
    });

    test(
      'measure is the shard-fan-out entrypoint and is refused too',
      () async {
        final root = Directory.systemTemp.createTempSync('local_measure_');
        addTearDown(() => root.deleteSync(recursive: true));

        final code = await run(<String>[
          'measure',
          '--worktree-root',
          root.path,
          '--shards',
          '1',
          '--parallel',
          '1',
        ]);

        expect(code, 2);
        expect(captured.buffer.toString(), contains('--allow-local-full'));
      },
    );

    test('--changed-since and --base are one choice, not two', () async {
      final code = await run(<String>[
        '--changed-since',
        'HEAD~1',
        '--base',
        'HEAD~1',
        '--run',
        'mutation-scope.xml',
      ]);

      expect(code, 2);
      expect(captured.buffer.toString(), contains('pass one'));
    });
  });
}
