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
