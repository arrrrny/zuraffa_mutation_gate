import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

String _git(Directory root, List<String> args) {
  final result = Process.runSync('git', args, workingDirectory: root.path);
  if (result.exitCode != 0) {
    fail('git ${args.join(' ')} failed: ${result.stderr}');
  }
  return (result.stdout as String).trim();
}

void _write(Directory root, String relative, String content) {
  File('${root.path}/$relative')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(content);
}

const String _manifest =
    '<mutations version="1.2">\n'
    '  <files>\n'
    '    <file>lib/a.dart</file>\n'
    '    <file>lib/b.dart</file>\n'
    '  </files>\n'
    '</mutations>\n';

/// A package checkout a measurement can run against: one commit, a manifest,
/// two scoped sources, and (unless [resolved] is false) a resolved package
/// config so a shard does not have to reach the network.
Directory _package({String? at, bool resolved = true}) {
  final dir = at == null
      ? Directory.systemTemp.createTempSync('measure_command_')
      : (Directory(at)..createSync(recursive: true));
  _git(dir, <String>['init', '-q']);
  _git(dir, <String>['config', 'user.email', 't@t']);
  _git(dir, <String>['config', 'user.name', 't']);
  _write(
    dir,
    'pubspec.yaml',
    "name: pkg\nenvironment:\n  sdk: '>=3.0.0 <4.0.0'\n",
  );
  if (resolved) {
    _write(
      dir,
      '.dart_tool/package_config.json',
      '{"configVersion":2,"packages":[]}',
    );
  }
  _write(dir, 'lib/a.dart', '// a\n');
  _write(dir, 'lib/b.dart', '// b\n');
  _write(dir, 'mutation-scope.xml', _manifest);
  _git(dir, <String>['add', '-A']);
  _git(dir, <String>['commit', '-qm', 'base']);
  return dir;
}

/// A `mutation_test` xunit report: a bare testcase is a kill, `<failure>` a
/// survivor, `<skipped>` an excluded equivalence proof.
String _report({int killed = 1, int survived = 0, int skipped = 0}) {
  final cases = <String>[
    for (var i = 0; i < killed; i++)
      '<testcase classname="lib/a.dart:${i + 1}" name="builtin.op.leq"/>',
    for (var i = 0; i < survived; i++)
      '<testcase classname="lib/a.dart:${killed + i + 1}" '
          'name="builtin.op.leq">'
          '<failure type="undetected">survived</failure></testcase>',
    for (var i = 0; i < skipped; i++)
      '<testcase classname="lib/a.dart:${killed + survived + i + 1}" '
          'name="builtin.op.leq"><skipped/></testcase>',
  ];
  return '<testsuites><testsuite name="mutation_test">'
      '${cases.join()}</testsuite></testsuites>';
}

/// A fake sweep: records where it ran, writes (or withholds) a report, and
/// answers the exit code the test asks for.
SweepRunner _sweep({
  List<String>? worktrees,
  List<String>? artifacts,
  int Function(int shard)? code,
  bool Function(int shard)? writesReport,
  String Function(int shard)? report,
  void Function(int shard, String worktree)? onSweep,
}) => (String config, String out, String worktree) async {
  final shard = int.parse(
    RegExp(r'mutation-shard-(\d+)').firstMatch(out)!.group(1)!,
  );
  worktrees?.add(worktree);
  artifacts?.add(out);
  onSweep?.call(shard, worktree);
  if (writesReport?.call(shard) ?? true) {
    File('$out/mutation-test.xunit.xml')
        .writeAsStringSync(report?.call(shard) ?? _report());
  }
  return code?.call(shard) ?? 0;
};

Future<(int, List<String>)> _measure(
  Directory package, {
  required String worktreeRoot,
  required SweepRunner runner,
  List<String> extra = const <String>[],
  List<String> globalExtra = const <String>[],
  List<String> packages = const <String>[],
  int shards = 2,
  int? parallel,
  PubGetRunner? pubGetRunner,
  Directory Function()? invocationDirectory,
}) async {
  final lines = <String>[];
  final code =
      await GateCommand(
        sweepRunner: runner,
        pubGetRunner: pubGetRunner,
        log: lines.add,
        invocationDirectory: invocationDirectory,
      ).run(<String>[
        '--root',
        package.path,
        ...globalExtra,
        'measure',
        for (final dir in packages) ...<String>['--package', dir],
        '--worktree-root',
        worktreeRoot,
        '--shards',
        '$shards',
        '--parallel',
        '${parallel ?? shards}',
        ...extra,
      ]);
  return (code, lines);
}

/// A committed git repo at [dir] carrying [files] and [manifest] as its
/// mutation-scope.xml, with a dependency-free pubspec so a shard worktree's
/// `dart pub get` needs no network.
void _committedRepo(
  Directory dir, {
  required String manifest,
  required Map<String, String> files,
}) {
  dir.createSync(recursive: true);
  _git(dir, <String>['init', '-q']);
  _git(dir, <String>['config', 'user.email', 't@t']);
  _git(dir, <String>['config', 'user.name', 't']);
  _write(
    dir,
    'pubspec.yaml',
    "name: pkg\nenvironment:\n  sdk: '>=3.0.0 <4.0.0'\n",
  );
  files.forEach((relative, content) => _write(dir, relative, content));
  _write(dir, 'mutation-scope.xml', manifest);
  _git(dir, <String>['add', '-A']);
  _git(dir, <String>['commit', '-qm', 'base']);
}

/// A manifest that scopes an `<include>` glob and names no explicit file, so
/// the scope resolves through the auto path.
String _includeManifest(String glob) =>
    '<mutations version="1.2">\n'
    '  <files>\n'
    '    <include>$glob</include>\n'
    '  </files>\n'
    '</mutations>\n';

/// A [Stdout] that only collects what the gate writes, so a test can assert a
/// diagnostic without printing it.
final class _CapturedStdout implements Stdout {
  _CapturedStdout(this.buffer);

  final StringBuffer buffer;

  @override
  void write(Object? object) => buffer.write(object);

  @override
  void writeln([Object? object = '']) => buffer.writeln(object);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('test capture carries writes only');
}

void main() {
  test(
    'measure-weights grades this run, not the restored stale JSON (MG-03)',
    () async {
      final package = _package();
      addTearDown(() => package.deleteSync(recursive: true));
      final worktreeRoot = Directory.systemTemp.createTempSync('measure_mg03_');
      addTearDown(() => worktreeRoot.deleteSync(recursive: true));
      // A consumer that COMMITS its census documents (zuraffa_core tracks its
      // reports under mutation-out/) leaves a stale one behind: the guarded
      // body deletes the tracked JSON, the sweep writes only fresh xunit, and
      // the restore puts the stale document back — so the post-restore
      // `_findJsonReport(sweepDir)` re-query answers with the PREVIOUS run's
      // report and the census is graded from it (MG-03).
      _write(
        package,
        'mutation-out/mutation-test-report.json',
        '{"files": [{"path": "lib/c.dart", "mutations": []}]}',
      );
      _git(package, <String>['add', '-A']);
      _git(package, <String>['commit', '-qm', 'stale census']);
      final weightsPath = '${worktreeRoot.path}/weights.txt';
      final lines = <String>[];
      final code =
          await GateCommand(
            // XUNIT only: this run never produces a JSON document.
            drySweepRunner: (String config, String out, String worktree) async {
              Directory(out).createSync(recursive: true);
              File('$out/mutation-test.xunit.xml').writeAsStringSync(
                '<testsuites><testsuite name="mutation_test">'
                '<testcase classname="lib/a.dart:1" name="builtin.op.leq">'
                '<failure type="undetected">Original line: if (x) {\n'
                'Mutation: if (true) {\n'
                '</failure></testcase>'
                '<testcase classname="lib/a.dart:2" name="builtin.op.neq">'
                '<failure type="undetected">Original line: if (x) {\n'
                'Mutation: if (false) {\n'
                '</failure></testcase>'
                '</testsuite></testsuites>',
              );
              return 0;
            },
            log: lines.add,
          ).run(<String>[
            '--root',
            package.path,
            '--config',
            'mutation-scope.xml',
            '--measure-weights',
            weightsPath,
          ]);
      expect(code, 0, reason: lines.join('\n'));
      final weights = File(weightsPath).readAsStringSync();
      expect(
        weights,
        contains('lib/a.dart'),
        reason:
            'this run swept lib/a.dart: the fresh xunit must be graded '
            '(weights: ${weights.split('\n').take(6).join(' | ')})',
      );
      expect(
        weights,
        isNot(contains('lib/c.dart')),
        reason:
            'the restored stale census names lib/c.dart, which this run '
            'never swept — it must not be mistaken for this run\'s report',
      );
    },
  );

  late Directory package;
  late Directory worktreeRoot;

  setUp(() {
    package = _package();
    worktreeRoot = Directory.systemTemp.createTempSync('measure_sweeps_');
  });

  tearDown(() {
    package.deleteSync(recursive: true);
    worktreeRoot.deleteSync(recursive: true);
  });

  /// `<worktreeRoot>/<package name>-measure/mutation-shard-<shard>`.
  String artifact(int shard) {
    final name = package.path.replaceAll(RegExp(r'/+$'), '').split('/').last;
    return '${worktreeRoot.path}/$name-measure/mutation-shard-$shard';
  }

  test('measure forwards engine args to every shard sweep', () async {
    _write(
      package,
      'pubspec.yaml',
      'name: pkg\n'
          "environment:\n  sdk: '>=3.13.0 <4.0.0'\n"
          'dev_dependencies:\n'
          // Any cached version: the fixture only needs the engine
          // package to resolve offline, and a pinned version goes stale
          // against the runner's pub cache on the next release.
          '  zuraffa_mutation_test: any\n',
    );
    final resolved = await Process.run(Platform.resolvedExecutable, <String>[
      'pub',
      'get',
      '--offline',
    ], workingDirectory: package.path);
    expect(
      resolved.exitCode,
      0,
      reason: '${resolved.stdout}${resolved.stderr}',
    );
    _git(package, <String>['add', '-A']);
    _git(package, <String>['commit', '-qm', 'engine dependency']);

    const marker = '--zuraffa-gate-forwarding-probe';
    final err = StringBuffer();
    var injectedRunnerCalls = 0;
    final code = await IOOverrides.runZoned(() async {
      final (code, _) = await _measure(
        package,
        worktreeRoot: worktreeRoot.path,
        runner: (String config, String out, String worktree) async {
          injectedRunnerCalls += 1;
          return 0;
        },
        // A real full measurement locally: the explicit consent the
        // changed-scope default requires (this test drives the real engine).
        globalExtra: <String>['--allow-local-full', '--engine-arg=$marker'],
      );
      return code;
    }, stderr: () => _CapturedStdout(err));

    expect(code, 2);
    expect(injectedRunnerCalls, 0);
    final diagnostic = 'Could not find an option named "$marker"';
    expect(
      diagnostic.allMatches(err.toString()),
      hasLength(2),
      reason: 'each shard must receive the forwarded option: $err',
    );
    // A real engine sweep takes 7-25s and more on a loaded shared host: the
    // 30s default would read host load as a code failure.
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('measure binds a JSON report when JSON format is forwarded', () async {
    _write(
      package,
      'pubspec.yaml',
      'name: pkg\n'
          "environment:\n  sdk: '>=3.13.0 <4.0.0'\n"
          'dev_dependencies:\n'
          '  test: ^1.31.1\n'
          // Any cached version: the fixture only needs the engine
          // package to resolve offline, and a pinned version goes stale
          // against the runner's pub cache on the next release.
          '  zuraffa_mutation_test: any\n',
    );
    _write(
      package,
      'lib/a.dart',
      'int f(bool x) {\n  if (x) {\n    return 1;\n  }\n  return 0;\n}\n',
    );
    _write(package, 'lib/b.dart', '// barrel\n');
    _write(
      package,
      'test/a_test.dart',
      "import 'package:test/test.dart';\n"
          "import 'package:pkg/a.dart';\n"
          "void main() => test('f', () { expect(f(true), 1); expect(f(false), 0); });\n",
    );
    _write(
      package,
      'mutation-scope.xml',
      '<mutations version="1.2"><files><file>lib/a.dart</file></files>'
          '<commands><command group="test">dart test</command></commands></mutations>',
    );
    final pub = await Process.run(Platform.resolvedExecutable, <String>[
      'pub',
      'get',
      '--offline',
    ], workingDirectory: package.path);
    expect(pub.exitCode, 0, reason: '${pub.stdout}${pub.stderr}');
    _git(package, <String>['add', '-A']);
    _git(package, <String>['commit', '-qm', 'real engine fixture']);

    final (code, lines) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: _sweep(),
      shards: 1,
      // The fixture resolved its packages offline above; re-resolve the
      // worktree from the same cache instead of paying a network round trip
      // that host load can stretch past the test's bound.
      pubGetRunner: (String worktree, String sdk) async {
        final result = await Process.run(sdk, <String>[
          'pub',
          'get',
          '--offline',
        ], workingDirectory: worktree);
        return result.exitCode;
      },
      globalExtra: <String>[
        '--allow-local-full',
        // The real engine enforces the same local-consent guard as the gate:
        // the fixture sweep is a full local run, so forward the consent too.
        '--engine-arg=--allow-local-full',
        '--engine-arg=--format=json',
      ],
    );

    expect(code, 0, reason: lines.join('\n'));
    expect(
      File('${artifact(0)}/mutation-test-report.json').existsSync(),
      isTrue,
    );
    expect(File('${artifact(0)}/mutation-run.head').existsSync(), isTrue);
    expect(File('${artifact(0)}/mutation-shard-files').existsSync(), isTrue);
    expect(lines.join('\n'), contains('1 mutant(s), 1 killed, 0 undetected'));
    // The real engine compiles the fixture and runs its whole test suite
    // inside the worktree: 7-25s bare, and several multiples of that on a
    // loaded shared host. The 2m bound read host load as a code failure.
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('measure-weights accepts a JSON-only dry-run report and writes accurate masses', () async {
    _write(
      package,
      'pubspec.yaml',
      'name: pkg\n'
          "environment:\n  sdk: '>=3.13.0 <4.0.0'\n"
          'dev_dependencies:\n'
          '  test: ^1.31.1\n'
          '  zuraffa_mutation_test: any\n',
    );
    _write(
      package,
      'lib/a.dart',
      'int f(bool x) {\n  if (x) {\n    return 1;\n  }\n  return 0;\n}\n',
    );
    _write(package, 'lib/b.dart', '// barrel\n');
    _write(
      package,
      'test/a_test.dart',
      "import 'package:test/test.dart';\n"
          "import 'package:pkg/a.dart';\n"
          "void main() => test('f', () { expect(f(true), 1); });\n",
    );
    _write(
      package,
      'mutation-scope.xml',
      '<mutations version="1.2">'
          '<files><file>lib/a.dart</file><file>lib/b.dart</file></files>'
          '<commands><command group="test">dart test</command></commands>'
          '</mutations>',
    );
    final pub = await Process.run(Platform.resolvedExecutable, <String>[
      'pub',
      'get',
      '--offline',
    ], workingDirectory: package.path);
    expect(pub.exitCode, 0, reason: '${pub.stdout}${pub.stderr}');
    _git(package, <String>['add', '-A']);
    _git(package, <String>['commit', '-qm', 'json fixture']);

    final weightsPath = '${worktreeRoot.path}/weights.txt';
    final lines = <String>[];
    final code =
        await GateCommand(
          // JSON only: no mutation-test.xunit.xml, so an XML-only census would
          // call it a missing report (exit 2).
          drySweepRunner: (String config, String out, String worktree) async {
            Directory(out).createSync(recursive: true);
            File('$out/mutation-test-report.json').writeAsStringSync('''
{"files": [
  {"path": "lib/a.dart", "mutations": [
    {"line": 2, "mutator": "builtin.op.leq", "status": "killed",
     "original": "  if (x) {", "mutated": "  if (false) {"},
    {"line": 5, "mutator": "builtin.op.neq", "status": "survived",
     "original": "  return 0;", "mutated": "  return 1;"}
  ]},
  {"path": "lib/b.dart", "mutations": []}
]}''');
            return 0;
          },
          log: lines.add,
        ).run(<String>[
          '--root',
          package.path,
          '--config',
          'mutation-scope.xml',
          '--measure-weights',
          weightsPath,
          '--allow-dirty',
        ]);

    expect(code, 0, reason: lines.join('\n'));
    final weights = File(weightsPath).readAsStringSync();
    expect(weights, contains('lib/a.dart 2'), reason: 'file mass');
    expect(weights, contains('lib/b.dart 0'), reason: 'a barrel counts 0');
    expect(weights, contains('# mutant-line lib/a.dart 2 1'));
    expect(weights, contains('# mutant-span lib/a.dart 2 2'));
    expect(weights, contains('# mutant-span lib/a.dart 5 5'));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('measure refuses gate-owned engine args before sweeping', () async {
    var swept = false;
    final err = StringBuffer();
    final code = await IOOverrides.runZoned(() async {
      final (code, _) = await _measure(
        package,
        worktreeRoot: worktreeRoot.path,
        runner: (String config, String out, String worktree) async {
          swept = true;
          return 0;
        },
        globalExtra: <String>['--engine-arg=--output=elsewhere'],
      );
      return code;
    }, stderr: () => _CapturedStdout(err));

    expect(code, 2);
    expect(err.toString(), contains('gate-owned'));
    expect(swept, isFalse);
    expect(
      Directory('${worktreeRoot.path}/${package.path.split('/').last}-0')
          .existsSync(),
      isFalse,
    );
  });

  test(
    'sweeps every shard and binds each report to the measured head',
    () async {
      final worktrees = <String>[];
      final artifacts = <String>[];
      final (code, lines) = await _measure(
        package,
        worktreeRoot: worktreeRoot.path,
        runner: _sweep(worktrees: worktrees, artifacts: artifacts),
      );

      expect(code, 0);
      expect(worktrees, hasLength(2));
      expect(artifacts.toSet(), hasLength(2));
      final head = _git(package, <String>['rev-parse', 'HEAD']);
      for (var shard = 0; shard < 2; shard++) {
        final dir = artifact(shard);
        expect(File('$dir/mutation-test.xunit.xml').existsSync(), isTrue);
        expect(
          File('$dir/mutation-shard-files').readAsStringSync().trim(),
          isNotEmpty,
        );
        expect(File('$dir/mutation-run.head').readAsStringSync().trim(), head);
      }
      expect(lines.join('\n'), contains('2 shard(s), 2 to sweep'));
    },
  );

  test('a finished shard is skipped until --force', () async {
    final worktrees = <String>[];
    final runner = _sweep(worktrees: worktrees);

    final (first, _) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: runner,
    );
    expect(first, 0);
    expect(worktrees, hasLength(2));

    worktrees.clear();
    final (resumed, _) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: runner,
    );
    expect(resumed, 0);
    expect(worktrees, isEmpty);

    worktrees.clear();
    final (forced, _) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: runner,
      extra: <String>['--force'],
    );
    expect(forced, 0);
    expect(worktrees, hasLength(2));
  });

  test('a failed forced re-sweep does not re-stamp the old report', () async {
    final (first, _) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: _sweep(),
    );
    expect(first, 0);
    expect(File('${artifact(0)}/mutation-run.head').existsSync(), isTrue);

    final (second, _) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: _sweep(
        code: (int shard) => shard == 0 ? 1 : 0,
        writesReport: (int shard) => shard != 0,
      ),
      extra: <String>['--force'],
    );

    expect(second, 1);
    expect(
      File('${artifact(0)}/mutation-test.xunit.xml').existsSync(),
      isFalse,
    );
    expect(File('${artifact(0)}/mutation-shard-files').existsSync(), isFalse);
    expect(File('${artifact(0)}/mutation-run.head').existsSync(), isFalse);
    // The shard that did finish is still bound to this run.
    expect(File('${artifact(1)}/mutation-run.head').existsSync(), isTrue);
  });

  test('a reused worktree is re-bound to the measured head', () async {
    final seen = <String>[];
    final runner = _sweep(
      onSweep: (int shard, String worktree) =>
          seen.add(_git(Directory(worktree), <String>['rev-parse', 'HEAD'])),
    );

    final (first, _) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: runner,
    );
    expect(first, 0);
    final base = _git(package, <String>['rev-parse', 'HEAD']);
    expect(seen, everyElement(base));

    _write(package, 'lib/a.dart', '// a, changed\n');
    _git(package, <String>['add', '-A']);
    _git(package, <String>['commit', '-qm', 'second']);
    final next = _git(package, <String>['rev-parse', 'HEAD']);
    expect(next, isNot(base));

    seen.clear();
    final (second, _) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: runner,
      extra: <String>['--force'],
    );
    expect(second, 0);
    expect(seen, everyElement(next));
  });

  test('a malformed manifest is a configuration error, not a crash', () async {
    _write(package, 'mutation-scope.xml', '<mutations><files>');

    final (code, _) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: _sweep(),
    );

    expect(code, 2);
  });

  test('the summary leaves excluded mutants out of the denominator', () async {
    final (code, lines) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: _sweep(
        report: (int shard) => shard == 0
            ? _report(killed: 1, survived: 1, skipped: 1)
            : _report(killed: 1),
      ),
    );

    expect(code, 0);
    expect(
      lines.join('\n'),
      contains('3 mutant(s), 2 killed, 1 undetected (66.67%)'),
    );
  });

  test('--progress reads the shard log the sweep tee writes', () async {
    final runner = _sweep(
      code: (int shard) => shard == 0 ? 1 : 0,
      writesReport: (int shard) => shard != 0,
      onSweep: (int shard, String worktree) =>
          stdout.write('Total [=>  ]   4% (15/377) ~5h\r'),
    );

    final (first, _) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: runner,
    );
    expect(first, 1);

    final (code, lines) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: runner,
      extra: <String>['--progress'],
    );

    expect(code, 0);
    final text = lines.join('\n');
    expect(text, contains('shard 0: 15/377 (3%)'));
    expect(text, contains('total 15/377 mutants (3%)'));
  });

  test('a relative worktree root is resolved to an absolute path', () async {
    // The relative root is resolved against an INJECTED invocation directory,
    // never `Directory.current`: that is process-wide, so assigning it re-roots
    // every other file `dart test` runs concurrently and fails a test that
    // never asked for it.
    final scratch = Directory.systemTemp.createTempSync('measure_relative_');
    addTearDown(() => scratch.deleteSync(recursive: true));

    final worktrees = <String>[];
    final artifacts = <String>[];
    final (code, _) = await _measure(
      package,
      worktreeRoot: 'sweeps',
      invocationDirectory: () => scratch,
      runner: _sweep(worktrees: worktrees, artifacts: artifacts),
    );

    expect(code, 0);
    // No symlink-spelling caveat: the root is resolved from the injected
    // directory itself, not from a cwd this test borrowed and had to
    // re-resolve afterwards.
    expect(worktrees, everyElement(startsWith(scratch.path)));
    expect(artifacts, everyElement(startsWith(scratch.path)));
  });

  test('two packages sharing a basename get distinct namespaces', () async {
    final root = Directory.systemTemp.createTempSync('measure_multi_');
    addTearDown(() => root.deleteSync(recursive: true));
    final first = _package(at: '${root.path}/apps/core');
    final second = _package(at: '${root.path}/packages/core');

    final artifacts = <String>[];
    final code =
        await GateCommand(
          sweepRunner: _sweep(artifacts: artifacts),
          log: (_) {},
        ).run(<String>[
          '--root',
          root.path,
          'measure',
          '--package',
          first.path,
          '--package',
          second.path,
          '--worktree-root',
          worktreeRoot.path,
          '--shards',
          '1',
          '--parallel',
          '1',
        ]);

    expect(code, 0);
    expect(
      artifacts.where((String a) => a.contains('apps-core')),
      hasLength(1),
    );
    expect(
      artifacts.where((String a) => a.contains('packages-core')),
      hasLength(1),
    );
  });

  test(
    'a Flutter package resolves with flutter pub get, a Dart package with dart',
    () async {
      final clients = <String>[];
      Future<int> pubGet(String worktree, String sdk) async {
        clients.add(sdk);
        return 0;
      }

      final dartPackage = _package(resolved: false);
      addTearDown(() => dartPackage.deleteSync(recursive: true));
      final (dartCode, _) = await _measure(
        dartPackage,
        worktreeRoot: worktreeRoot.path,
        runner: _sweep(),
        shards: 1,
        pubGetRunner: pubGet,
      );
      expect(dartCode, 0);
      expect(clients, <String>['dart']);

      final flutterPackage = _package(resolved: false);
      addTearDown(() => flutterPackage.deleteSync(recursive: true));
      _write(
        flutterPackage,
        'pubspec.yaml',
        'name: pkg\n'
            "environment:\n  sdk: '>=3.0.0 <4.0.0'\n"
            'dependencies:\n  flutter:\n    sdk: flutter\n',
      );
      _git(flutterPackage, <String>['add', '-A']);
      _git(flutterPackage, <String>['commit', '-qm', 'flutter package']);
      clients.clear();
      final (flutterCode, _) = await _measure(
        flutterPackage,
        worktreeRoot: worktreeRoot.path,
        runner: _sweep(),
        shards: 1,
        pubGetRunner: pubGet,
      );
      expect(flutterCode, 0);
      expect(clients, <String>['flutter']);
    },
  );

  test(
    'the pub client reads an indented sdk line, comment allowed, prose not',
    () async {
      final clients = <String>[];
      Future<int> pubGet(String worktree, String sdk) async {
        clients.add(sdk);
        return 0;
      }

      Future<void> clientFor(String pubspec) async {
        final dir = _package(resolved: false);
        addTearDown(() => dir.deleteSync(recursive: true));
        _write(dir, 'pubspec.yaml', pubspec);
        _git(dir, <String>['add', '-A']);
        _git(dir, <String>['commit', '-qm', 'pubspec']);
        clients.clear();
        final (code, _) = await _measure(
          dir,
          worktreeRoot: worktreeRoot.path,
          runner: _sweep(),
          shards: 1,
          pubGetRunner: pubGet,
        );
        expect(code, 0);
      }

      await clientFor(
        'name: pkg\ndependencies:\n  flutter:\n    sdk: flutter  # widgets\n',
      );
      expect(clients, <String>['flutter']);

      await clientFor('name: pkg\nsdk: flutter\n');
      expect(clients, <String>['dart']);
    },
  );

  test(
    'a pub get that cannot run is a configuration error, not a crash',
    () async {
      final err = StringBuffer();
      final code = await IOOverrides.runZoned(() async {
        final dartPackage = _package(resolved: false);
        addTearDown(() => dartPackage.deleteSync(recursive: true));
        final (code, _) = await _measure(
          dartPackage,
          worktreeRoot: worktreeRoot.path,
          runner: _sweep(),
          shards: 1,
          pubGetRunner: (String worktree, String sdk) async =>
              throw const ProcessException('dart', <String>['pub', 'get']),
        );
        return code;
      }, stderr: () => _CapturedStdout(err));

      expect(code, 2);
      expect(err.toString(), contains('cannot run dart pub get'));
    },
  );

  test('a pub get that times out is a configuration error', () async {
    final err = StringBuffer();
    final code = await IOOverrides.runZoned(() async {
      final dartPackage = _package(resolved: false);
      addTearDown(() => dartPackage.deleteSync(recursive: true));
      final (code, _) = await _measure(
        dartPackage,
        worktreeRoot: worktreeRoot.path,
        runner: _sweep(),
        shards: 1,
        pubGetRunner: (String worktree, String sdk) async =>
            throw TimeoutException('pub get timed out'),
      );
      return code;
    }, stderr: () => _CapturedStdout(err));

    expect(code, 2);
    expect(err.toString(), contains('pub get timed out after'));
  });

  test(
    'a free slot starts the next shard before the slow batch finishes',
    () async {
      _write(package, 'lib/c.dart', '// c\n');
      _write(
        package,
        'mutation-scope.xml',
        '<mutations version="1.2">\n'
            '  <files>\n'
            '    <file>lib/a.dart</file>\n'
            '    <file>lib/b.dart</file>\n'
            '    <file>lib/c.dart</file>\n'
            '  </files>\n'
            '</mutations>\n',
      );
      _git(package, <String>['add', '-A']);
      _git(package, <String>['commit', '-qm', 'third file']);

      var slowRunning = false;
      var nextStartedWhileSlow = false;
      final release = Completer<void>();
      Future<int> runner(String config, String out, String worktree) async {
        final shard = int.parse(
          RegExp(r'mutation-shard-(\d+)').firstMatch(out)!.group(1)!,
        );
        if (shard == 0) {
          slowRunning = true;
          await release.future.timeout(
            const Duration(seconds: 5),
            onTimeout: () {},
          );
          slowRunning = false;
        } else if (shard == 2) {
          nextStartedWhileSlow = slowRunning;
          if (!release.isCompleted) release.complete();
        }
        File('$out/mutation-test.xunit.xml').writeAsStringSync(_report());
        return 0;
      }

      final (code, _) = await _measure(
        package,
        worktreeRoot: worktreeRoot.path,
        runner: runner,
        shards: 3,
        parallel: 2,
      );

      expect(code, 0);
      expect(
        nextStartedWhileSlow,
        isTrue,
        reason: 'shard 2 waited for the whole batch instead of a free slot',
      );
    },
  );

  test('a throwing sweep still restores its worktree', () async {
    late String sweptWorktree;
    Future<int> runner(String config, String out, String worktree) async {
      final shard = int.parse(
        RegExp(r'mutation-shard-(\d+)').firstMatch(out)!.group(1)!,
      );
      sweptWorktree = worktree;
      File('$worktree/lib/a.dart')
          .writeAsStringSync('// a mutant left behind\n');
      if (shard == 0) throw StateError('sweep blew up');
      File('$out/mutation-test.xunit.xml').writeAsStringSync(_report());
      return 0;
    }

    await expectLater(
      _measure(
        package,
        worktreeRoot: worktreeRoot.path,
        runner: runner,
        shards: 1,
      ),
      throwsA(isA<StateError>()),
    );

    expect(
      _git(Directory(sweptWorktree), <String>['status', '--porcelain']),
      isEmpty,
      reason: 'the mutated worktree was left behind',
    );
  });

  test(
    'a malformed shard report is a configuration error, not a crash',
    () async {
      final err = StringBuffer();
      final code = await IOOverrides.runZoned(() async {
        final (code, _) = await _measure(
          package,
          worktreeRoot: worktreeRoot.path,
          runner: _sweep(report: (int shard) => '<testsuites><testsuite>'),
        );
        return code;
      }, stderr: () => _CapturedStdout(err));

      expect(code, 2);
      expect(err.toString(), contains('not valid XML'));
    },
  );

  test('--command-timeout is forwarded into every shard manifest', () async {
    _write(
      package,
      'mutation-scope.xml',
      '<mutations version="1.2">\n'
          '  <files>\n'
          '    <file>lib/a.dart</file>\n'
          '    <file>lib/b.dart</file>\n'
          '  </files>\n'
          '  <commands>\n'
          '    <command timeout="900">dart test</command>\n'
          '  </commands>\n'
          '</mutations>\n',
    );
    _git(package, <String>['add', '-A']);
    _git(package, <String>['commit', '-qm', 'commands']);

    final (code, _) = await _measure(
      package,
      worktreeRoot: worktreeRoot.path,
      runner: _sweep(),
      globalExtra: <String>['--command-timeout', '1800'],
    );

    expect(code, 0);
    for (var shard = 0; shard < 2; shard++) {
      final config = File('${artifact(shard)}/shard-config.xml')
          .readAsStringSync();
      expect(config, contains('<command timeout="1800">dart test</command>'));
    }
  });

  test('the shard-log tee forwards the whole Stdout surface', () async {
    final recorded = _RecordingStdout();
    final observed = <String, Object?>{};

    final (code, _) = await IOOverrides.runZoned(() async {
      return _measure(
        package,
        worktreeRoot: worktreeRoot.path,
        shards: 1,
        runner: (String config, String out, String worktree) async {
          stdout.write('plain ');
          stdout.writeln('line');
          stdout.writeAll(<Object>['a', 'b'], '-');
          stdout.writeCharCode(65);
          stdout.add(<int>[66, 67]);
          await stdout.flush();
          observed['hasTerminal'] = stdout.hasTerminal;
          observed['supportsAnsiEscapes'] = stdout.supportsAnsiEscapes;
          File('$out/mutation-test.xunit.xml').writeAsStringSync(_report());
          return 0;
        },
      );
    }, stdout: () => recorded);

    expect(code, 0);
    expect(observed, <String, Object?>{
      'hasTerminal': false,
      'supportsAnsiEscapes': false,
    });
    const expected = 'plain line\na-bABC';
    expect(recorded.text.toString(), expected);
    expect(
      File('${artifact(0)}/shard.log').readAsStringSync(),
      expected,
      reason: 'the log gets the same bytes the real stdout got',
    );
    await recorded.close();
  });

  test("parallel shards never splice each other's console lines", () async {
    final recorded = _RecordingStdout();
    final first = Completer<void>();
    final second = Completer<void>();

    final (code, _) = await IOOverrides.runZoned(() async {
      return _measure(
        package,
        worktreeRoot: worktreeRoot.path,
        shards: 2,
        parallel: 2,
        runner: (String config, String out, String worktree) async {
          final shard = int.parse(
            RegExp(r'mutation-shard-(\d+)').firstMatch(out)!.group(1)!,
          );
          final mine = shard == 0 ? first : second;
          final other = shard == 0 ? second : first;
          stdout.write('shard$shard ');
          mine.complete();
          await other.future;
          stdout.writeln('done');
          File('$out/mutation-test.xunit.xml').writeAsStringSync(_report());
          return 0;
        },
      );
    }, stdout: () => recorded);

    expect(code, 0);
    final lines = recorded.text.toString().split('\n')
      ..removeWhere((String line) => line.isEmpty);
    expect(lines, hasLength(2));
    for (final line in lines) {
      expect(line, matches(RegExp(r'^shard[01] done$')));
    }
    await recorded.close();
  });

  test(
    'an unreadable shard report is a configuration error',
    () async {
      final err = StringBuffer();
      final code = await IOOverrides.runZoned(() async {
        final (code, _) = await _measure(
          package,
          worktreeRoot: worktreeRoot.path,
          shards: 1,
          runner: (String config, String out, String worktree) async {
            final report = File('$out/mutation-test.xunit.xml')
              ..writeAsStringSync(_report());
            Process.runSync('chmod', <String>['000', report.path]);
            return 0;
          },
        );
        return code;
      }, stderr: () => _CapturedStdout(err));

      expect(code, 2);
      expect(err.toString(), contains('cannot grade'));
    },
    skip: Platform.isWindows
        ? 'chmod is POSIX-only'
        : (Process.runSync('id', <String>['-u']).stdout as String).trim() == '0'
        ? 'root can read anything'
        : false,
  );

  test('measure --package resolves an include glob against the package, not the root', () async {
    final root = Directory.systemTemp.createTempSync('measure_root_');
    final package = Directory.systemTemp.createTempSync('measure_pkg_');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
      if (package.existsSync()) package.deleteSync(recursive: true);
    });
    // The root carries a file the package's glob must not match, so a scope
    // resolved against the root comes up empty.
    _committedRepo(
      root,
      manifest: _manifest,
      files: {'lib/main.dart': '// main\n'},
    );
    // The package's manifest scopes an include glob that matches only its
    // own files.
    _committedRepo(
      package,
      manifest: _includeManifest('lib/other_*.dart'),
      files: {'lib/other_a.dart': '// a\n', 'lib/other_b.dart': '// b\n'},
    );
    final configs = <String>[];
    Future<int> runner(String config, String out, String worktree) async {
      configs.add(config);
      File('$out/mutation-test.xunit.xml').writeAsStringSync(_report());
      return 0;
    }

    final (code, _) = await _measure(
      root,
      worktreeRoot: '${root.path}/sweeps',
      runner: runner,
      packages: <String>[package.path],
      shards: 2,
      parallel: 2,
    );
    expect(
      code,
      0,
      reason: 'the scope must resolve against the package, not the root',
    );
    // The run swept (shards emitted configs) and the package's own manifest
    // — with its include glob — is what was emitted.
    expect(configs, hasLength(2));
    final config = File(configs.first).readAsStringSync();
    expect(config, contains('lib/other_*.dart'));
    expect(config, isNot(contains('lib/main.dart')));
  });

  test('measure --package resolves relative --weights against the package, not the root', () async {
    final root = Directory.systemTemp.createTempSync('measure_root_');
    final package = Directory.systemTemp.createTempSync('measure_pkg_');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
      if (package.existsSync()) package.deleteSync(recursive: true);
    });
    // The root carries a MALFORMED weights file at the relative path: the
    // buggy code reads it from the root and fails to parse it, while the
    // package carries a valid one.
    _write(root, 'weights.txt', 'invalid');
    _committedRepo(
      root,
      manifest: _manifest,
      files: {'lib/main.dart': '// main\n'},
    );
    _committedRepo(
      package,
      manifest: _manifest,
      files: {
        'lib/a.dart': '// a\n',
        'lib/b.dart': '// b\n',
        'weights.txt': 'lib/a.dart 3\nlib/b.dart 4\n',
      },
    );
    Future<int> runner(String config, String out, String worktree) async {
      File('$out/mutation-test.xunit.xml').writeAsStringSync(_report());
      return 0;
    }

    final (code, _) = await _measure(
      root,
      worktreeRoot: '${root.path}/sweeps',
      runner: runner,
      packages: <String>[package.path],
      extra: <String>['--weights', 'weights.txt'],
      shards: 2,
      parallel: 2,
    );
    expect(code, 0, reason: 'the weights file must be read from the package');
  });

  test(
    '_cleanWorktree resets a staged mutation before the next sweep',
    () async {
      final entryClean = <bool>[];
      String? worktree;
      Future<int> runner(String config, String out, String wt) async {
        worktree = wt;
        entryClean.add(
          _git(Directory(wt), <String>['status', '--porcelain']).isEmpty,
        );
        File('$out/mutation-test.xunit.xml').writeAsStringSync(_report());
        return 0;
      }

      // Run 1 creates the shard worktree and its report (the fake does not
      // touch the tree).
      var (code, _) = await _measure(
        package,
        worktreeRoot: worktreeRoot.path,
        runner: runner,
        shards: 1,
        parallel: 1,
      );
      expect(code, 0);
      expect(worktree, isNotNull);
      // Dirty the reused worktree the way a killed sweep would leave it: a
      // staged mutation that `git checkout -- .` alone would not revert.
      _write(Directory(worktree!), 'lib/a.dart', '// a\nstaged mutation\n');
      _git(Directory(worktree!), <String>['add', 'lib/a.dart']);
      expect(
        _git(Directory(worktree!), <String>['status', '--porcelain']),
        isNotEmpty,
      );
      // Run 2, forced, reuses the worktree: the cleanup before the sweep must
      // reset the staged change so the sweep starts clean.
      entryClean.clear();
      (code, _) = await _measure(
        package,
        worktreeRoot: worktreeRoot.path,
        runner: runner,
        extra: <String>['--force'],
        shards: 1,
        parallel: 1,
      );
      expect(code, 0);
      expect(
        entryClean.single,
        isTrue,
        reason: 'the staged mutation must be reset before the sweep',
      );
    },
  );

  test('_sweepShard translates a cross-package manifest and runs from the namespace root', () async {
    final tmp = Directory.systemTemp.createTempSync('measure_xpkg_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final repo = Directory('${tmp.path}/repo')..createSync();
    _committedRepo(
      repo,
      manifest:
          '<mutations version="1.2">\n'
          '  <files>\n'
          '    <file>lib/a.dart</file>\n'
          '    <file>../sibling/lib/s.dart</file>\n'
          '  </files>\n'
          '</mutations>\n',
      files: {'lib/a.dart': '// a\n'},
    );
    final sibling = Directory('${tmp.path}/sibling')
      ..createSync(recursive: true);
    _write(sibling, 'lib/s.dart', '// s\n');
    // The worktree root is the sibling directory, so the namespace's fold of
    // the escaped `../sibling` entry lands on the real sibling.
    final worktreeRoot = tmp;
    final configs = <String>[];
    final cwds = <String>[];
    Future<int> runner(String config, String out, String worktree) async {
      configs.add(config);
      cwds.add(worktree);
      File('$out/mutation-test.xunit.xml').writeAsStringSync(_report());
      return 0;
    }

    final (code, _) = await _measure(
      repo,
      worktreeRoot: worktreeRoot.path,
      runner: runner,
      shards: 1,
      parallel: 1,
    );
    expect(code, 0);
    expect(configs, hasLength(1));
    final config = File(configs.single).readAsStringSync();
    // The emitted manifest must not carry a `..` segment.
    expect(config, isNot(contains('..')));
    // The sweep ran from the translated namespace root, and every entry in
    // the config it was given resolves there to the right file: the package
    // file in the shard worktree (the head copy) and the sibling in place.
    final root = cwds.single;
    final entries = RegExp(r'<file>([^<]+)</file>')
        .allMatches(config)
        .map((m) => m.group(1)!)
        .toList();
    expect(entries, hasLength(2));
    final resolved = {for (final entry in entries) File('$root/$entry').path};
    final shardWorktree = '${tmp.path}/repo-0';
    expect(
      resolved,
      contains('$shardWorktree/lib/a.dart'),
      reason: 'the package entry must resolve into the shard worktree',
    );
    expect(
      resolved,
      contains('${tmp.path}/sibling/lib/s.dart'),
      reason: 'the sibling entry must resolve to the real sibling',
    );
    expect(
      resolved,
      isNot(contains('${repo.path}/lib/a.dart')),
      reason: 'the sweep must not run against the main checkout copy',
    );
  });
}

/// A [Stdout] that records every member the shard-log tee may forward, so a
/// test can assert delegation instead of a crash.
final class _RecordingStdout implements Stdout {
  final StringBuffer text = StringBuffer();

  @override
  void write(Object? object) => text.write(object);

  @override
  void writeln([Object? object = '']) => text.writeln(object);

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      text.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => text.writeCharCode(charCode);

  @override
  void add(List<int> data) => text.write(utf8.decode(data));

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      add(chunk);
    }
  }

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {}

  @override
  Future<void> get done => Future<void>.value();

  @override
  Encoding get encoding => utf8;

  @override
  set encoding(Encoding value) {}

  @override
  bool get hasTerminal => false;

  @override
  bool get supportsAnsiEscapes => false;

  @override
  int get terminalColumns => 0;

  @override
  int get terminalLines => 0;

  @override
  IOSink get nonBlocking => this;

  @override
  String get lineTerminator => '\n';

  @override
  set lineTerminator(String value) {}
}
