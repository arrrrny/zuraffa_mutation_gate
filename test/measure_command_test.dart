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
/// two scoped sources, and a resolved package config so a shard does not have
/// to reach the network.
Directory _package([String? at]) {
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
  _write(
    dir,
    '.dart_tool/package_config.json',
    '{"configVersion":2,"packages":[]}',
  );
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
  List<String> packages = const <String>[],
  int shards = 2,
  Directory Function()? invocationDirectory,
}) async {
  final lines = <String>[];
  final code =
      await GateCommand(
        sweepRunner: runner,
        log: lines.add,
        invocationDirectory: invocationDirectory,
      ).run(<String>[
        '--root',
        package.path,
        'measure',
        for (final dir in packages) ...<String>['--package', dir],
        '--worktree-root',
        worktreeRoot,
        '--shards',
        '$shards',
        '--parallel',
        '$shards',
        ...extra,
      ]);
  return (code, lines);
}

void main() {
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
    final first = _package('${root.path}/apps/core');
    final second = _package('${root.path}/packages/core');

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
}
