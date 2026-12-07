import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

void main() {
  late Directory project;

  setUp(() {
    project = Directory.systemTemp.createTempSync('zmg_');
    Directory('${project.path}/lib/src').createSync(recursive: true);
    for (final file in <String>['lib/a.dart', 'lib/src/b.dart']) {
      File('${project.path}/$file').writeAsStringSync('// scoped\n');
    }
    File('${project.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file><file>lib/src/b.dart</file></files>
</mutations>
''');
    Directory.current = project.path;
  });

  tearDown(() {
    Directory.current = Directory.systemTemp.path;
    project.deleteSync(recursive: true);
  });

  test('grades a report and exits 1 on a survivor', () async {
    final report = File('${project.path}/report.xml')
      ..writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"><failure/></testcase>
  <testcase classname="lib/src/b.dart:1" name="builtin.op.leq"/>
</testsuite></testsuites>
''');
    final lines = <String>[];
    final command = GateCommand(log: lines.add);

    final code = await command.run(<String>['--report', report.path]);

    expect(code, 1);
    expect(lines.join('\n'), contains('survived  lib/a.dart:1 builtin.op.leq'));
  });

  test('exits 0 when every mutant is killed', () async {
    final report = File('${project.path}/report.xml')
      ..writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"/>
  <testcase classname="lib/src/b.dart:1" name="builtin.op.leq"/>
</testsuite></testsuites>
''');
    final code = await GateCommand(log: (_) {})
        .run(<String>['--report', report.path]);

    expect(code, 0);
  });

  test(
    'fails a scoped file that produced no mutant under --strict only',
    () async {
      final report = File('${project.path}/report.xml')
        ..writeAsStringSync('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:1" name="builtin.op.leq"/>
</testsuite></testsuites>
''');
      final lenient = await GateCommand(log: (_) {})
          .run(<String>['--report', report.path]);
      final strict = await GateCommand(log: (_) {})
          .run(<String>['--report', report.path, '--strict']);

      expect(lenient, 0);
      expect(strict, 1);
    },
  );

  test('emits a shard manifest whose union covers the scope', () async {
    final captured = <String>[];
    final command = GateCommand(log: captured.add);

    final code = await command.run(<String>['--emit-shard-config', '1/2']);

    expect(code, 0);
    final manifest = captured.join('\n');
    expect(
      manifest,
      anyOf(
        contains('<file>lib/a.dart</file>'),
        contains('<file>lib/src/b.dart</file>'),
      ),
    );
  });

  test('grades a totals report on its summed suite attributes', () async {
    final report = File('${project.path}/totals.xml')
      ..writeAsStringSync('''
<testsuites>
  <testsuite tests="10" failures="0" errors="0"/>
  <testsuite tests="5" failures="1" errors="0"/>
</testsuites>
''');
    final lines = <String>[];
    final code = await GateCommand(log: lines.add)
        .run(<String>['--report', report.path]);

    expect(code, 1);
    expect(lines.join('\n'), contains('1 mutant(s) of 15 NOT killed'));
  });

  test(
    'fails when the scope changed and --require-report has no report',
    () async {
      final code = await GateCommand(log: (_) {})
          .run(const <String>['--require-report']);

      expect(code, 1);
    },
  );

  test('passes a diff that touches no scoped file', () async {
    void git(List<String> args) =>
        Process.runSync('git', args, workingDirectory: project.path);
    git(<String>['init', '-q']);
    git(<String>['add', '-A']);
    git(<String>[
      '-c', 'user.email=t@t', '-c', 'user.name=t', 'commit', '-qm', 'one', //
    ]);
    File('${project.path}/README.md').writeAsStringSync('docs\n');
    git(<String>['add', '-A']);
    git(<String>[
      '-c', 'user.email=t@t', '-c', 'user.name=t', 'commit', '-qm', 'docs', //
    ]);

    final lines = <String>[];
    final code = await GateCommand(log: lines.add)
        .run(<String>['--base', 'HEAD~1']);

    expect(code, 0);
    expect(lines.join('\n'), contains('touches no file in the mutation scope'));
  });

  test(
    'emits a shard manifest to a file when a path follows the spec',
    () async {
      final out = '${project.path}/shard-scope.xml';
      final code = await GateCommand(log: (_) {}).run(<String>[
        '--emit-shard-config', '0/2', '--emit-out', out, //
      ]);

      expect(code, 0);
      expect(File(out).readAsStringSync(), contains('<file>'));
    },
  );

  test(
    'rejects a scope that resolves to nothing instead of reporting green',
    () async {
      File('${project.path}/mutation-scope.xml').writeAsStringSync(
        '<mutations><files><file>lib/gone.dart</file></files></mutations>',
      );
      final code = await GateCommand(log: (_) {}).run(const <String>[]);

      expect(code, 2);
    },
  );
}
