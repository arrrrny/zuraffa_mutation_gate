/// Tests for the `issues` subcommand — the lane every repo runs instead of
/// keeping its own filer script.
///
/// Every external effect is a fake: the decisions under test are "open one when
/// the marker is new", "comment when it is not", "touch nothing under
/// --dry-run", and "an unusable report is a configuration error, never a silent
/// pass".
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// A `gh` stand-in that records what would have happened.
class FakeFiler implements SurvivorIssueBackend {
  FakeFiler({this.existing = const <String>{}});

  /// Markers already on the tracker.
  final Set<String> existing;

  final List<String> created = <String>[];
  final List<String> bodies = <String>[];
  final List<String> commented = <String>[];
  final List<String> labels = <String>[];

  @override
  Future<Set<String>> openMarkers(String label) async => existing;

  @override
  Future<void> create({
    required String title,
    required String body,
    required String label,
  }) async {
    created.add(title);
    bodies.add(body);
    labels.add(label);
  }

  @override
  Future<void> comment(String marker, {required String body}) async {
    commented.add(marker);
  }
}

String report(List<String> mutants) =>
    '<testsuites><testsuite tests="${mutants.length}">'
    '${mutants.join()}</testsuite></testsuites>';

String survived(String file, int line, String mutator) =>
    '<testcase classname="$file" name="Line${line}_${mutator}_0">'
    '<failure type="undetected">\nFile: $file\nLine: $line\n'
    'Original line: a &lt;= 0;\nMutation: a &lt; 0;\n</failure></testcase>';

String killed(String file, int line, String mutator) =>
    '<testcase classname="$file" name="Line${line}_$mutator"/>';

/// Captures what the command writes to stderr, so a usage message is asserted
/// as a value instead of being unobservable (and therefore unkillable).
class _CapturedStderr implements Stdout {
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
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('gate_issues');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  void writeReport(String xml) =>
      File('${root.path}/mutation-test.xunit.xml').writeAsStringSync(xml);

  test(
    'U1: one issue per distinct survivor, killed mutants filed not',
    () async {
      writeReport(
        report(<String>[
          survived('lib/a.dart', 12, 'builtin.op.leq'),
          killed('lib/a.dart', 13, 'builtin.op.lt'),
          survived('lib/a.dart', 14, 'builtin.op.geq'),
        ]),
      );
      final filer = FakeFiler();

      final code = await GateCommand(log: (_) {}, issueBackend: filer).run(
        <String>[
          '--root',
          root.path,
          'issues',
          '--report',
          'mutation-test.xunit.xml',
        ],
      );

      expect(code, 0);
      expect(filer.created, <String>[
        'mutation survivor: lib/a.dart:12 builtin.op.leq_0',
        'mutation survivor: lib/a.dart:14 builtin.op.geq_0',
      ]);
      expect(filer.labels, <String>['mutation-survivor', 'mutation-survivor']);
      expect(filer.commented, isEmpty);
    },
  );

  test('U2: a marker already on the tracker is commented on, not duplicated', () async {
    // A rerun sees the same xunit bytes, so its marker must come from the same
    // parse — not from a hand-built MutantResult whose detail could only ever
    // approximate the parser's.
    writeReport(report(<String>[survived('lib/a.dart', 12, 'builtin.op.leq')]));
    final marker = survivorIssues(
      MutationGrade.parse(
        File('${root.path}/mutation-test.xunit.xml').readAsStringSync(),
      ),
    ).single.marker;
    final filer = FakeFiler(existing: <String>{marker});

    final code = await GateCommand(log: (_) {}, issueBackend: filer).run(
      <String>[
        '--root',
        root.path,
        'issues',
        '--report',
        'mutation-test.xunit.xml',
      ],
    );

    expect(code, 0);
    expect(filer.created, isEmpty);
    expect(filer.commented, <String>[marker]);
  });

  test('U3: --dry-run files nothing at all', () async {
    writeReport(report(<String>[survived('lib/a.dart', 12, 'builtin.op.leq')]));
    final filer = FakeFiler();
    final lines = <String>[];

    final code = await GateCommand(log: lines.add, issueBackend: filer).run(
      <String>[
        '--root',
        root.path,
        'issues',
        '--report',
        'mutation-test.xunit.xml',
        '--dry-run',
      ],
    );

    expect(code, 0);
    expect(filer.created, isEmpty);
    expect(filer.commented, isEmpty);
    expect(lines.join('\n'), contains('1 survivor(s) would be filed'));
  });

  test('U4: a clean report files nothing and says so', () async {
    writeReport(report(<String>[killed('lib/a.dart', 12, 'builtin.op.leq')]));
    final filer = FakeFiler();
    final lines = <String>[];

    final code = await GateCommand(log: lines.add, issueBackend: filer).run(
      <String>[
        '--root',
        root.path,
        'issues',
        '--report',
        'mutation-test.xunit.xml',
      ],
    );

    expect(code, 0);
    expect(filer.created, isEmpty);
    expect(lines.join('\n'), contains('no survivors'));
  });

  test('U5: --label names the queue', () async {
    writeReport(report(<String>[survived('lib/a.dart', 12, 'builtin.op.leq')]));
    final filer = FakeFiler();

    await GateCommand(log: (_) {}, issueBackend: filer).run(<String>[
      '--root',
      root.path,
      'issues',
      '--report',
      'mutation-test.xunit.xml',
      '--label',
      'mutation',
    ]);

    expect(filer.labels, <String>['mutation']);
  });

  test('U6: --json prints the survivors without filing', () async {
    writeReport(report(<String>[survived('lib/a.dart', 12, 'builtin.op.leq')]));
    final filer = FakeFiler();
    final lines = <String>[];

    final code = await GateCommand(log: lines.add, issueBackend: filer).run(
      <String>[
        '--root',
        root.path,
        'issues',
        '--report',
        'mutation-test.xunit.xml',
        '--json',
      ],
    );

    expect(code, 0);
    expect(filer.created, isEmpty);
    expect(lines.join('\n'), contains('"mutator": "builtin.op.leq_0"'));
  });

  test(
    'U7: a missing report is a configuration error, not a silent pass',
    () async {
      final filer = FakeFiler();
      final code = await GateCommand(
        log: (_) {},
        issueBackend: filer,
      ).run(<String>['--root', root.path, 'issues', '--report', 'absent.xml']);

      expect(code, 2);
      expect(filer.created, isEmpty);
    },
  );

  test('U8: an unparseable report is a configuration error too', () async {
    writeReport('<testsuites><testsuite>');
    final filer = FakeFiler();

    final code = await GateCommand(log: (_) {}, issueBackend: filer).run(
      <String>[
        '--root',
        root.path,
        'issues',
        '--report',
        'mutation-test.xunit.xml',
      ],
    );

    expect(code, 2);
    expect(filer.created, isEmpty);
  });

  test('U9: issues with no --report is usage, exit 2', () async {
    final code = await GateCommand(
      log: (_) {},
      issueBackend: FakeFiler(),
    ).run(<String>['--root', root.path, 'issues']);

    expect(code, 2);
  });

  test('U10: the report is required, and the error says so', () async {
    final captured = _CapturedStderr();

    final code = await IOOverrides.runZoned(
      () => GateCommand(
        log: (_) {},
        issueBackend: FakeFiler(),
      ).run(<String>['--root', root.path, 'issues']),
      stderr: () => captured,
    );
    await captured.close();

    expect(code, 2);
    expect(
      captured.buffer.toString(),
      contains('issues needs --report <mutation-test.xunit.xml>'),
    );
  });

  test('U11: the run summarises what it opened and what it updated', () async {
    writeReport(report(<String>[survived('lib/a.dart', 12, 'builtin.op.leq')]));
    final lines = <String>[];

    final code = await GateCommand(log: lines.add, issueBackend: FakeFiler())
        .run(<String>[
          '--root',
          root.path,
          'issues',
          '--report',
          'mutation-test.xunit.xml',
        ]);

    expect(code, 0);
    expect(
      lines.join('\n'),
      contains('mutation_issues: 1 survivor(s) — 1 opened, 0 updated'),
    );
  });

  test('U12: a JSON mutation report is parsed and filed', () async {
    // The JSON report shape the mutation engines publish; the issues command
    // must grade it exactly like the xunit one (bug: it only parsed xunit).
    File('${root.path}/mutation-test-report.json').writeAsStringSync(
      '{"files":[{"path":"lib/a.dart","mutations":'
      '[{"status":"survived","line":12,"mutator":"builtin.op.leq",'
      '"detail":"i <= 0 -> i < 0"}]}]}',
    );
    final filer = FakeFiler();

    final code = await GateCommand(log: (_) {}, issueBackend: filer).run(
      <String>[
        '--root',
        root.path,
        'issues',
        '--report',
        'mutation-test-report.json',
      ],
    );

    expect(code, 0);
    expect(filer.created, hasLength(1));
  });

  test('U13: --root resolves the repository and scopes gh to it', () async {
    // The harness root becomes a git repo whose origin is a GitHub URL, so the
    // `--root` path exercises repo resolution end to end: a `zmutation_gate
    // --root <other> issues` must file in that repo, not the cwd.
    Process.runSync('git', ['-C', root.path, 'init', '-q']);
    Process.runSync('git', [
      '-C',
      root.path,
      'remote',
      'add',
      'origin',
      'https://github.com/acme/widget.git',
    ]);
    writeReport(report(<String>[survived('lib/a.dart', 12, 'builtin.op.leq')]));

    final calls = <List<String>>[];
    Future<ProcessResult> runner(
      String executable,
      List<String> arguments,
    ) async {
      calls.add(<String>[executable, ...arguments]);
      if (arguments.contains('api')) return ProcessResult(0, 0, '[]', '');
      if (arguments.isNotEmpty && arguments[0] == 'label') {
        return ProcessResult(0, 0, '', '');
      }
      return ProcessResult(0, 0, '', ''); // issue create
    }

    final code =
        await GateCommand(
          log: (_) {},
          issueBackend: GhSurvivorIssueBackend(runner: runner),
        ).run(<String>[
          '--root',
          root.path,
          'issues',
          '--report',
          'mutation-test.xunit.xml',
        ]);

    expect(code, 0);
    // The listing hit the repo resolved from --root, not the cwd.
    expect(
      calls.any((c) => c.any((e) => e.contains('repos/acme/widget/issues'))),
      isTrue,
      reason: 'the listing should hit repos/acme/widget/issues',
    );
    // And the create was scoped to it.
    expect(
      calls.any((c) => c.contains('--repo') && c.contains('acme/widget')),
      isTrue,
      reason: 'create should pass --repo acme/widget',
    );
  });

  test('U14: the same mutant filed from a JSON and an xunit report shares one marker', () async {
    // The xunit spelling carries the line prefix and the ordinal; the JSON
    // spelling is bare. One mutant, one detail, one marker — the canonical
    // mutator is what makes the two report shapes converge.
    final xunitReport = report(<String>[
      survived('lib/a.dart', 12, 'builtin.op.leq'),
    ]);
    final detail = MutationGrade.parse(xunitReport).mutants.single.detail;
    final jsonReport = jsonEncode(<String, Object?>{
      'files': <Object?>[
        <String, Object?>{
          'path': 'lib/a.dart',
          'mutations': <Object?>[
            <String, Object?>{
              'status': 'survived',
              'line': 12,
              'mutator': 'builtin.op.leq',
              'detail': detail,
            },
          ],
        },
      ],
    });

    Future<Map<String, String>> filed(String name, String contents) async {
      File('${root.path}/$name').writeAsStringSync(contents);
      final filer = FakeFiler();
      final code = await GateCommand(
        log: (_) {},
        issueBackend: filer,
      ).run(<String>['--root', root.path, 'issues', '--report', name]);
      expect(code, 0);
      expect(filer.created, hasLength(1));
      return <String, String>{
        'marker': RegExp(r'<!-- mutation-survivor: ([0-9a-f]{16}) -->')
            .firstMatch(filer.bodies.single)!
            .group(1)!,
        'title': filer.created.single,
      };
    }

    final fromXunit = await filed('mutation-test.xunit.xml', xunitReport);
    final fromJson = await filed('mutation-test-report.json', jsonReport);
    expect(fromJson['marker'], fromXunit['marker']);
    expect(fromJson['title'], fromXunit['title']);
  });

  test('U15: --root with no GitHub origin is a configuration error, not a silent fallback', () async {
    // A git root whose origin is not GitHub: filing must exit 2 and never
    // call gh, instead of falling back to the cwd repository.
    final foreign = Directory.systemTemp.createTempSync('gate_issues_foreign');
    addTearDown(() => foreign.deleteSync(recursive: true));
    Process.runSync('git', ['-C', foreign.path, 'init', '-q']);
    Process.runSync('git', [
      '-C',
      foreign.path,
      'remote',
      'add',
      'origin',
      'https://example.com/acme/widget.git',
    ]);
    File('${foreign.path}/mutation-test.xunit.xml').writeAsStringSync(
      report(<String>[survived('lib/a.dart', 12, 'builtin.op.leq')]),
    );

    final calls = <List<String>>[];
    Future<ProcessResult> runner(
      String executable,
      List<String> arguments,
    ) async {
      calls.add(<String>[executable, ...arguments]);
      return ProcessResult(0, 0, '', '');
    }

    final code =
        await GateCommand(
          log: (_) {},
          issueBackend: GhSurvivorIssueBackend(runner: runner),
        ).run(<String>[
          '--root',
          foreign.path,
          'issues',
          '--report',
          'mutation-test.xunit.xml',
        ]);

    expect(code, 2);
    expect(calls, isEmpty, reason: 'no gh call before the root is rejected');
  });
}
