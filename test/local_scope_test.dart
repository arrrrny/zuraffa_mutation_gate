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

/// Enforces GitMutationScopePolicy 2.x the way the real engine does: a local
/// full-scope run needs --allow-local-full, a --changed-since run needs only
/// the slice, and the two are mutually exclusive. Hosted CI needs neither.
/// The gate must therefore authorise a changed slice itself, or the engine
/// exits 2 and the sweep fails.
void main(List<String> args) {
  final outAt = args.indexOf('-o');
  final out = outAt >= 0 ? args[outAt + 1] : 'mutation-out';
  final allowLocalFull = args.contains('--allow-local-full');
  final changedSince = args.any(
    (String arg) => arg == '--changed-since' || arg.startsWith('--changed-since='),
  );
  final hosted = Platform.environment['GITHUB_ACTIONS'] == 'true';
  if (allowLocalFull && changedSince) {
    stderr.writeln(
      '--allow-local-full and --changed-since select different scopes; pass one',
    );
    exit(2);
  }
  if (!hosted && !allowLocalFull && !changedSince) {
    stderr.writeln(
      'Local mutation is changed-scope by default. Pass --changed-since <ref> '
      'for a Git-proven changed slice, or --allow-local-full to explicitly '
      'permit this full local run. Hosted CI needs neither option.',
    );
    exit(2);
  }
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

  /// The engine the hosted tests run against. Hosted CI runs a full sweep with
  /// no consent flag, and the gate-under-test must not add one; the engine's
  /// own hosted decision comes from `GITHUB_ACTIONS` in a real hosted run, which
  /// an in-process test cannot set in the child env, so this double assumes
  /// hosted (authorized) and simply records the argv it was given.
  const enginePermissive = r'''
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

  /// Builds a fixture whose engine records the argv but does not enforce the
  /// scope policy (used by the hosted tests, which run the gate with
  /// `hostedCi: true`). Returns the project directory.
  String permissiveFixture() {
    final dir = Directory.systemTemp.createTempSync('local_hosted_');
    void write(String path, String content) => File('${dir.path}/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
    write(
      'pubspec.yaml',
      'name: fixture\nenvironment:\n  sdk: ^3.13.0\n'
          'dependencies:\n  zuraffa_mutation_test:\n    path: fake_engine\n',
    );
    write(
      'fake_engine/pubspec.yaml',
      'name: zuraffa_mutation_test\nenvironment:\n  sdk: ^3.13.0\n',
    );
    write('fake_engine/bin/zuraffa_mutation_test.dart', enginePermissive);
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
    Process.runSync('git', ['init', '-q'], workingDirectory: dir.path);
    Process.runSync('git', ['add', '-A'], workingDirectory: dir.path);
    Process.runSync('git', [
      '-c',
      'user.email=t@t',
      '-c',
      'user.name=t',
      'commit',
      '-qm',
      'fixture',
    ], workingDirectory: dir.path);
    final resolved = Process.runSync('dart', [
      'pub',
      'get',
    ], workingDirectory: dir.path);
    if (resolved.exitCode != 0) {
      throw StateError('permissive fixture pub get: ${resolved.stderr}');
    }
    addTearDown(() => dir.deleteSync(recursive: true));
    return dir.path;
  }

  /// Runs the gate in-process with hosted CI set against the given permissive
  /// fixture, returning the exit code and the argv the child engine received
  /// ('' when the engine did not run). Asserts the gate does not add
  /// `--allow-local-full` when hosted.
  Future<({int exitCode, String argv})> runHostedOn(
    String root,
    List<String> args,
  ) async {
    final code = await IOOverrides.runZoned(
      () => GateCommand(
        log: lines.add,
        hostedCi: true,
      ).run(<String>['--root', root, ...args]),
      stderr: () => _CapturedStdout(),
    );
    final ran = File('$root/engine-ran');
    return (
      exitCode: code,
      argv: code == 0 && ran.existsSync() ? ran.readAsStringSync() : '',
    );
  }

  group('local full-scope mutation needs explicit consent', () {
    test('a full sweep is refused before the engine starts', () async {
      final code = await run(<String>['--run', 'mutation-scope.xml']);

      expect(code, 2);
      expect(engineRan(), isFalse);
      expect(captured.buffer.toString(), contains('--allow-local-full'));
      expect(captured.buffer.toString(), contains('--changed-since'));
    });

    test('hosted CI runs the full sweep without local consent', () async {
      // In-process with hostedCi:true on a permissive-engine fixture: the
      // gate-under-test must not add --allow-local-full for a hosted full
      // sweep (hosted needs no consent). The engine's own GITHUB_ACTIONS
      // decision is the engine's, not the gate's.
      final root = permissiveFixture();
      final r = await runHostedOn(root, <String>[
        '--no-require-cover',
        '--run',
        'mutation-scope.xml',
      ]);

      expect(r.exitCode, 0, reason: 'hosted full sweep should pass');
      expect(r.argv, isNotEmpty, reason: 'the engine should have run');
      expect(r.argv, isNot(contains('--allow-local-full')));
    });

    test('--allow-local-full lets the same sweep run', () async {
      final code = await run(<String>[
        '--no-require-cover',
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
        '--no-require-cover',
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
      // The gate must authorise the changed slice for the child engine, or the
      // engine exits 2 with localFullRefusal (issue #104).
      expect(
        File('${project.path}/engine-ran').readAsStringSync(),
        contains('--allow-local-full'),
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
          '--no-require-cover',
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
        expect(
          File('${project.path}/engine-ran').readAsStringSync(),
          contains('--allow-local-full'),
        );
        expect(
          File('${project.path}/engine-ran').readAsStringSync(),
          contains('changed-scope.xml'),
        );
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
        '--no-require-cover',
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

    test('hosted changed-slice does not add --allow-local-full', () async {
      final root = permissiveFixture();
      // base is the pre-change commit: --changed-since must have a diff.
      final base = Process.runSync('git', [
        'rev-parse',
        'HEAD',
      ], workingDirectory: root).stdout.toString().trim();
      File('$root/lib/src/a.dart').writeAsStringSync('int a() => 4;\n');
      Process.runSync('git', ['add', '-A'], workingDirectory: root);
      Process.runSync('git', [
        '-c',
        'user.email=t@t',
        '-c',
        'user.name=t',
        'commit',
        '-qm',
        'change',
      ], workingDirectory: root);

      // Hosted + changed slice: the gate must not append --allow-local-full
      // (it would conflict with the slice, and hosted needs no consent).
      final r = await runHostedOn(root, [
        '--no-require-cover',
        '--changed-since',
        base,
        '--run',
        'mutation-scope.xml',
      ]);

      expect(r.exitCode, 0, reason: 'hosted changed-slice sweep should pass');
      expect(r.argv, isNotEmpty, reason: 'the engine should have run');
      expect(r.argv, isNot(contains('--allow-local-full')));
    });

    test('--changed-since with --engine-arg=--changed-since does not append --allow-local-full', () async {
      write('lib/src/a.dart', 'int a() => 5;\n');
      final base =
          Process.runSync('git', <String>[
                'rev-parse',
                'HEAD',
              ], workingDirectory: project.path).stdout
              as String;
      git(<String>['add', '-A']);
      git(<String>['commit', '-qm', 'change']);

      final code = await run(<String>[
        '--no-require-cover',
        '--changed-since',
        base.trim(),
        '--engine-arg=--changed-since=HEAD~1',
        '--run',
        'mutation-scope.xml',
      ]);

      expect(code, 0, reason: captured.buffer.toString());
      expect(engineRan(), isTrue);
      final child = File('${project.path}/engine-ran').readAsStringSync();
      expect(child, contains('--changed-since=HEAD~1'));
      expect(child, isNot(contains('--allow-local-full')));
    });

    test('negative control: full local without --allow-local-full exits 2 and never starts the engine', () async {
      final code = await run(<String>['--run', 'mutation-scope.xml']);

      expect(code, 2);
      expect(engineRan(), isFalse);
      expect(captured.buffer.toString(), contains('--allow-local-full'));
    });
  });
}
