import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// `--root` re-roots every path explicitly; it never moves the process-wide
/// working directory (`Directory.current`), which every concurrent suite and
/// lane in this process shares.
void main() {
  late Directory project;
  late Directory other;

  void write(Directory root, String relative, String content) {
    File('${root.path}/$relative')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  void git(Directory root, List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: root.path);
    if (result.exitCode != 0) {
      fail('git ${args.join(' ')} failed: ${result.stderr}');
    }
  }

  void commitAll(Directory root, String message) {
    git(root, <String>['add', '-A']);
    git(root, <String>[
      '-c',
      'user.email=t@t',
      '-c',
      'user.name=t',
      'commit',
      '-qm',
      message,
    ]);
  }

  void seed(Directory root, String command) {
    Directory('${root.path}/lib').createSync(recursive: true);
    write(root, 'lib/a.dart', '// scoped\n');
    write(
      root,
      'mutation-scope.xml',
      '<mutations version="1.2">\n'
          '  <files><file>lib/a.dart</file></files>\n'
          '  <commands><command group="test">$command</command></commands>\n'
          '</mutations>\n',
    );
    git(root, <String>['init', '-q']);
    commitAll(root, 'seed');
  }

  setUp(() {
    project = Directory.systemTemp.createTempSync('zmg_root_a_');
    other = Directory.systemTemp.createTempSync('zmg_root_b_');
  });

  tearDown(() {
    project.deleteSync(recursive: true);
    other.deleteSync(recursive: true);
  });

  test('--root never moves the process-wide working directory', () async {
    seed(project, 'cmd-a');
    String? seenDuringSweep;

    final code =
        await GateCommand(
          log: (_) {},
          sweepRunner: (String config, String out, String package) async {
            seenDuringSweep = Directory.current.path;
            Directory(out).createSync(recursive: true);
            File('$out/mutation-test.xunit.xml').writeAsStringSync(
              '<testsuites><testsuite tests="1" failures="0" errors="0"/>'
              '</testsuites>',
            );
            return 0;
          },
        ).run(<String>[
          '--no-require-cover',
          '--root',
          project.path,
          '--run',
          'mutation-scope.xml',
          '--out',
          'out',
        ]);

    expect(code, 0);
    expect(
      seenDuringSweep,
      isNot(project.path),
      reason:
          'the sweep runs inside the run: a chdir is visible to every '
          'concurrent isolate before it is restored',
    );
    expect(
      Directory.current.path,
      isNot(project.path),
      reason: '--root must not leave the process in the checkout it named',
    );
  });

  test('two concurrent --root runs resolve their own checkout', () async {
    seed(project, 'cmd-a');
    seed(other, 'cmd-b');
    final seen = <String, String>{};

    Future<int> runner(String config, String out, String package) async {
      // Both runs are in flight by now: a process-wide chdir from the other
      // run lands inside this await.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final source = File('$package/$config').readAsStringSync();
      seen[out.split(Platform.pathSeparator).last] = RegExp(
        r'<command[^>]*>([^<]*)</command>',
      ).firstMatch(source)!.group(1)!;
      Directory(out).createSync(recursive: true);
      File('$out/mutation-test.xunit.xml').writeAsStringSync(
        '<testsuites><testsuite tests="1" failures="0" errors="0"/>'
        '</testsuites>',
      );
      return 0;
    }

    final codes = await Future.wait(<Future<int>>[
      GateCommand(log: (_) {}, sweepRunner: runner).run(<String>[
        '--no-require-cover',
        '--root',
        project.path,
        '--run',
        'mutation-scope.xml',
        '--out',
        'out-a',
      ]),
      GateCommand(log: (_) {}, sweepRunner: runner).run(<String>[
        '--no-require-cover',
        '--root',
        other.path,
        '--run',
        'mutation-scope.xml',
        '--out',
        'out-b',
      ]),
    ]);

    expect(codes, <int>[0, 0]);
    expect(seen['out-a'], 'cmd-a');
    expect(seen['out-b'], 'cmd-b');
  });

  /// A checkout with two scoped files, a totals report for one of them and
  /// the HTML completeness row proving the other is zero-mutant.
  void seedEvidence() {
    write(project, 'lib/a.dart', '// scoped\n');
    write(project, 'lib/src/b.dart', '// scoped\n');
    write(
      project,
      'mutation-scope.xml',
      '<mutations version="1.2">\n'
          '  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>\n'
          '</mutations>\n',
    );
    write(
      project,
      'evidence/report.xml',
      '<testsuites><testsuite tests="1" failures="0" errors="0">'
          '<testcase classname="lib/a.dart:1" name="m"/></testsuite></testsuites>',
    );
    write(
      project,
      'evidence/mutation-test-report.html',
      '<tr><td class="FileLink"><a href="x">lib/src/b.dart</a></td>'
          '<td>0 / 0</td></tr>\n',
    );
  }

  test('--root resolves the HTML sibling of a relative --report', () async {
    seedEvidence();

    final code = await GateCommand(log: (_) {}).run(<String>[
      '--root',
      project.path,
      '--report',
      'evidence/report.xml',
      '--require-cover',
    ]);

    expect(
      code,
      0,
      reason:
          'the sibling HTML lives beside the rooted report, not under the '
          'invocation cwd',
    );
  });

  test('--root resolves a relative --zero-mutant-evidence', () async {
    seedEvidence();
    write(
      project,
      'evidence/zero.html',
      '<tr><td class="FileLink"><a href="x">lib/src/b.dart</a></td>'
          '<td>0 / 0</td></tr>\n',
    );

    final code = await GateCommand(log: (_) {}).run(<String>[
      '--root',
      project.path,
      '--report',
      'evidence/report.xml',
      '--zero-mutant-evidence',
      'evidence/zero.html',
      '--require-cover',
    ]);

    expect(code, 0);
  });

  test('--root re-roots the git-backed diff commands', () async {
    seed(project, 'cmd-a');
    write(project, 'lib/a.dart', '// changed\n');
    commitAll(project, 'touch a');

    final code = await GateCommand(log: (_) {}).run(<String>[
      '--root',
      project.path,
      '--base',
      'HEAD~1',
      '--emit-changed-config',
      'changed.xml',
    ]);

    expect(code, 0);
    expect(
      File('${project.path}/changed.xml').readAsStringSync(),
      contains('<file>lib/a.dart</file>'),
    );
  });
}
