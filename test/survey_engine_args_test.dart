import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// A `zuraffa_mutation_test` double that records the argv it was invoked with
/// and writes a report where the one scoped mutant is killed, so a `--survey`
/// reaches a clean verdict without a real mutation engine.
///
/// The argv record is the point: the gate must forward its consent
/// (`--allow-local-full`) and its `--engine-arg` values to the child, and a
/// stub engine that does not enforce the scope policy would otherwise pass a
/// forwarding regression -- the child's argv is what carries the consent.
class _RecordingEngine {
  static const source = r"""
import 'dart:io';

void main(List<String> args) {
  final outAt = args.indexOf('-o');
  final out = outAt >= 0 ? args[outAt + 1] : 'mutation-out';
  Directory(out).createSync(recursive: true);
  File('engine-ran').writeAsStringSync(args.join(' '));
  File('$out/mutation-test.xunit.xml').writeAsStringSync('''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="mutation_test">
    <testcase classname="lib/src/a.dart:12" name="builtin.op.leq"/>
  </testsuite>
</testsuites>
''');
}
""";
}

/// Records everything written to it, so a test can read what the gate wrote.
/// Implements `Stdout` because `IOOverrides` types the stderr slot as one.
class _Captured implements Stdout {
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

void main() {
  late Directory project;
  late _Captured captured;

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
    project = Directory.systemTemp.createTempSync('survey_engine_args_');
    captured = _Captured();
    write(
      'pubspec.yaml',
      'name: fixture\nenvironment:\n  sdk: ^3.13.0\n'
          'dependencies:\n  zuraffa_mutation_test:\n    path: fake_engine\n',
    );
    write(
      'fake_engine/pubspec.yaml',
      'name: zuraffa_mutation_test\nenvironment:\n  sdk: ^3.13.0\n',
    );
    write(
      'fake_engine/bin/zuraffa_mutation_test.dart',
      _RecordingEngine.source,
    );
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

  Future<int> runSurvey(List<String> extra, {bool hostedCi = false}) async {
    return IOOverrides.runZoned(
      () => GateCommand(log: (_) {}, hostedCi: hostedCi).run(<String>[
        '--root',
        project.path,
        '--survey',
        '--file',
        'lib/src/a.dart',
        '--command',
        'dart test -j 2',
        '--config',
        'mutation-scope.xml',
        '--out',
        'survey-out',
        ...extra,
      ]),
      stderr: () => captured,
    );
  }

  Future<int> runRun(List<String> extra) async {
    return IOOverrides.runZoned(
      () => GateCommand(log: (_) {}, hostedCi: false).run(<String>[
        '--root',
        project.path,
        '--run',
        'mutation-scope.xml',
        '--out',
        'run-out',
        ...extra,
      ]),
      stderr: () => captured,
    );
  }

  String engineArgv() => File('${project.path}/engine-ran').readAsStringSync();

  List<String> engineArgvTokens() => engineArgv().split(' ');

  int argvCount(String token) =>
      engineArgvTokens().where((t) => t == token).length;

  group(
    '--survey forwards the local-full consent to the child engine (issue #101)',
    () {
      test('--allow-local-full reaches the mutation_test argv', () async {
        final code = await runSurvey(<String>['--allow-local-full']);

        expect(
          File('${project.path}/engine-ran').existsSync(),
          isTrue,
          reason:
              'the survey sweep must spawn the engine; '
              'stderr: ${captured.buffer.toString()}',
        );
        expect(code, 0, reason: captured.buffer.toString());
        expect(engineArgv(), contains('--allow-local-full'));
      });

      test(
        '--engine-arg=--allow-local-full reaches the mutation_test argv',
        () async {
          final code = await runSurvey(<String>[
            '--engine-arg=--allow-local-full',
          ]);

          expect(
            File('${project.path}/engine-ran').existsSync(),
            isTrue,
            reason:
                'the survey sweep must spawn the engine; '
                'stderr: ${captured.buffer.toString()}',
          );
          expect(code, 0, reason: captured.buffer.toString());
          expect(engineArgv(), contains('--allow-local-full'));
        },
      );

      test('--survey --changed-since <ref> does not forward the local-full '
          'consent (a changed slice is already bounded)', () async {
        final baseSha = Process.runSync('git', <String>[
          'rev-parse',
          'HEAD',
        ], workingDirectory: project.path).stdout.toString().trim();
        File('${project.path}/lib/src/a.dart')
            .writeAsStringSync('int a() => 2;\n');
        git(<String>['commit', '-qam', 'touch a.dart']);

        final code = await runSurvey(<String>[
          '--allow-local-full',
          '--changed-since',
          baseSha,
        ]);

        expect(
          File('${project.path}/engine-ran').existsSync(),
          isTrue,
          reason:
              'the changed-slice survey must still spawn the engine; '
              'stderr: ${captured.buffer.toString()}',
        );
        expect(code, 0, reason: captured.buffer.toString());
        expect(
          engineArgvTokens(),
          isNot(contains('--allow-local-full')),
          reason:
              'a changed slice must not forward the local-full consent: '
              '${engineArgv()}',
        );
      });

      test('a duplicate --allow-local-full is not doubled '
          '(gate consent plus --engine-arg)', () async {
        final code = await runSurvey(<String>[
          '--allow-local-full',
          '--engine-arg=--allow-local-full',
        ]);

        expect(
          File('${project.path}/engine-ran').existsSync(),
          isTrue,
          reason:
              'the survey must spawn the engine; '
              'stderr: ${captured.buffer.toString()}',
        );
        expect(code, 0, reason: captured.buffer.toString());
        expect(
          argvCount('--allow-local-full'),
          1,
          reason:
              'the consent must reach the child exactly once, not '
              'doubled: ${engineArgv()}',
        );
      });
    },
  );

  group(
    '--run forwards the gate-level consent to the child engine (issue #101)',
    () {
      test('--run --allow-local-full reaches the mutation_test argv '
          '(the root cause names the same construction in --run)', () async {
        final code = await runRun(<String>['--allow-local-full']);

        expect(
          File('${project.path}/engine-ran').existsSync(),
          isTrue,
          reason:
              'the run sweep must spawn the engine; '
              'stderr: ${captured.buffer.toString()}',
        );
        expect(code, 0, reason: captured.buffer.toString());
        expect(engineArgv(), contains('--allow-local-full'));
      });
    },
  );

  group('--survey under an injected hostedCi does not forward the local-full consent', () {
    test('GateCommand(hostedCi: true) --survey --allow-local-full leaves the '
        'flag out of the child argv', () async {
      final code = await runSurvey(<String>[
        '--allow-local-full',
      ], hostedCi: true);

      expect(
        File('${project.path}/engine-ran').existsSync(),
        isTrue,
        reason:
            'the hosted survey must still spawn the engine; '
            'stderr: ${captured.buffer.toString()}',
      );
      expect(code, 0, reason: captured.buffer.toString());
      expect(
        engineArgvTokens(),
        isNot(contains('--allow-local-full')),
        reason:
            'a hosted CI run must not forward the local-full consent: '
            '${engineArgv()}',
      );
    });
  });
}
