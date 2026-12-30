/// Tests for `zmutation_gate exclusions` — the lane that replaces a repo's own
/// `EXCLUDES` array.
///
/// The sweep is a fake: what is asserted is the decision each outcome produces —
/// which verdict is recorded, when a row leaves the registry, when the manifest
/// gains a file — and that an unusable registry is a configuration error rather
/// than a clean run.
library;

import 'dart:io';

import 'package:xml/xml.dart';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// The sweep a probe would run, replaced with a scripted answer.
class FakeProbe {
  FakeProbe({
    required this.code,
    List<String>? mutants,
    this.report = true,
    this.jsonReport,
  }) : mutants = mutants ?? <String>[];

  final int code;
  final List<String> mutants;
  final bool report;

  /// When set, the double writes this JSON document as `mutation-test-report.json`
  /// instead of the XML report, so a test can drive the JSON-first read.
  final String? jsonReport;

  /// Every probe-scope.xml the double was handed, so a test can assert what the
  /// gate wrote (e.g. that a `../` entry was namespace-translated).
  final List<String> configs = <String>[];

  final List<String> calls = <String>[];
  Duration? timeout;

  Future<int> call(
    String config,
    String out,
    String package,
    Duration limit,
  ) async {
    calls.add(config);
    timeout = limit;
    try {
      configs.add(File(config).readAsStringSync());
    } catch (_) {
      // The config may not exist yet; the assertion that needs it will say so.
    }
    Directory(out).createSync(recursive: true);
    if (jsonReport != null) {
      File('$out/mutation-test-report.json').writeAsStringSync(jsonReport!);
      return code;
    }
    if (!report) return code;
    File('$out/mutation-test.xunit.xml').writeAsStringSync(
      '<testsuites><testsuite tests="${mutants.length}">'
      '${mutants.join()}</testsuite></testsuites>',
    );
    return code;
  }
}

String survived(String file, int line, String mutator) =>
    '<testcase classname="$file" name="Line${line}_${mutator}_0">'
    '<failure type="undetected">\nFile: $file\nLine: $line\n'
    'Original line: a &lt;= 0;\nMutation: a &lt; 0;\n</failure></testcase>';

const String _manifest = '''<?xml version="1.0" encoding="UTF-8"?>
<mutations version="1.2">
  <commands>
    <command group="test" expected-return="0" working-directory="." timeout="900">dart test</command>
  </commands>
  <files>
    <file>lib/src/kept.dart</file>
  </files>
</mutations>
''';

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
    root = Directory.systemTemp.createTempSync('gate_exclusions');
    File('${root.path}/mutation-scope.xml').writeAsStringSync(_manifest);
    File('${root.path}/lib/src/a.dart').parent.createSync(recursive: true);
    File('${root.path}/lib/src/a.dart').writeAsStringSync('// a\n');
    File('${root.path}/lib/src/kept.dart').writeAsStringSync('// kept\n');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  void writeRegistry(String text) =>
      File('${root.path}/mutation-exclusions.txt').writeAsStringSync(text);

  String readRegistry() =>
      File('${root.path}/mutation-exclusions.txt').readAsStringSync();

  String readLedger() =>
      File('${root.path}/mutation-exclusion-probes.txt').readAsStringSync();

  Future<(int, List<String>)> run(
    List<String> arguments, {
    FakeProbe? probe,
  }) async {
    final lines = <String>[];
    final code = await GateCommand(
      log: lines.add,
      probeRunner: (probe ?? FakeProbe(code: 1, report: false)).call,
      drySweepRunner: (String config, String out, String package) async {
        Directory(out).createSync(recursive: true);
        File('$out/mutation-test.xunit.xml').writeAsStringSync(
          '<testsuites><testsuite tests="1">'
          // The census measures a mutant's SPAN, so its report carries the
          // original line: a report without one cannot be split across shards.
          '<testcase classname="lib/src/a.dart" name="Line1_builtin.op.eq_0">'
          '<failure type="undetected">\nFile: lib/src/a.dart\nLine: 1\n'
          'Original line: a == b;\nMutation: a != b;\n</failure></testcase>'
          '</testsuite></testsuites>',
        );
        return 0;
      },
    ).run(<String>['--root', root.path, 'exclusions', ...arguments]);
    return (code, lines);
  }

  test(
    'E1: the report names each exclusion with the verdict behind it',
    () async {
      writeRegistry('lib/src/a.dart\tsweep never returns\n');
      File('${root.path}/mutation-exclusion-probes.txt')
          .writeAsStringSync('lib/src/a.dart\ttimeout\t12\t0\t900\n');

      final (code, lines) = await run(<String>[]);

      expect(code, 0);
      expect(lines.join('\n'), contains('timeout'));
      expect(lines.join('\n'), contains('12 mutants, 0 survived, 900s'));
      expect(lines.join('\n'), contains('0 unprobed (budget 0)'));
    },
  );

  test(
    'E2: --strict fails on an unprobed exclusion, and names the fix',
    () async {
      writeRegistry('lib/src/a.dart\tsweep never returns\n');

      final (code, lines) = await run(<String>['--strict']);

      expect(code, 1);
      // The row AND the summary both say "unprobed", so the assertion names
      // the row: a substring let the branch that prints it be deleted.
      expect(
        lines.join('\n'),
        contains('unprobed  lib/src/a.dart — sweep never returns'),
      );
      expect(lines.join('\n'), contains('probe one, do not raise it'));
    },
  );

  test(
    'E3: --strict passes when every row has a probe and the budget is met',
    () async {
      writeRegistry('lib/src/a.dart\tsweep never returns\n');
      File('${root.path}/mutation-exclusion-probes.txt')
          .writeAsStringSync('lib/src/a.dart\ttimeout\t12\t0\t900\n');

      final (code, _) = await run(<String>['--strict']);

      expect(code, 0);
    },
  );

  test('E4: an unreasoned row is a configuration error, exit 2', () async {
    writeRegistry('lib/src/a.dart\n');

    final (code, _) = await run(<String>[]);

    expect(code, 2);
  });

  test(
    'E5: --strict fails when a declared row names a file that is gone',
    () async {
      writeRegistry('lib/src/a.dart\twhy\nlib/src/gone.dart\twhy\n');

      final (code, lines) = await run(<String>['--strict']);

      expect(code, 1);
      expect(
        lines.join('\n'),
        contains('missing   lib/src/gone.dart — declared, but not in the tree'),
      );
      expect(lines.join('\n'), contains('stale row cannot be probed'));
    },
  );

  test('E6: probing a path nobody declared is usage, exit 2', () async {
    writeRegistry('lib/src/a.dart\twhy\n');

    final (code, _) = await run(<String>['--probe', 'lib/src/other.dart']);

    expect(code, 2);
  });

  test(
    'E7: a probe with survivors records `excluded` and keeps the row',
    () async {
      writeRegistry('lib/src/a.dart\twhy\n');
      final probe = FakeProbe(
        code: 1,
        mutants: <String>[survived('lib/src/a.dart', 3, 'builtin.op.leq')],
      );

      final (code, _) = await run(<String>[
        '--probe',
        'lib/src/a.dart',
      ], probe: probe);

      expect(code, 0);
      expect(probe.timeout, const Duration(seconds: 900));
      expect(readLedger(), contains('lib/src/a.dart\texcluded\t1\t1\t'));
      expect(readRegistry(), contains('lib/src/a.dart\twhy'));
    },
  );

  test('E8: a clean probe promotes the file into the manifest', () async {
    writeRegistry('lib/src/a.dart\twhy\n');
    final probe = FakeProbe(
      code: 0,
      mutants: <String>[
        '<testcase classname="lib/src/a.dart" name="Line3_builtin.op.leq_0"/>',
      ],
    );

    final (code, lines) = await run(<String>[
      '--probe',
      'lib/src/a.dart',
    ], probe: probe);

    expect(code, 0);
    expect(readLedger(), contains('\tpromotable\t1\t0\t'));
    // The row left the registry and the file joined the sweep.
    expect(readRegistry(), isNot(contains('lib/src/a.dart')));
    final manifest = File('${root.path}/mutation-scope.xml').readAsStringSync();
    expect(manifest, contains('<file>lib/src/a.dart</file>'));
    expect(manifest, contains('<file>lib/src/kept.dart</file>'));
    expect(manifest, contains('<command group="test"'));
    expect(lines.join('\n'), contains('the registry lost a row'));
  });

  test('E9: a probe killed by its wall-clock bound (124) is a `timeout` verdict', () async {
    writeRegistry('lib/src/a.dart\twhy\n');
    // POSIX `timeout(1)` exits 124 when the bound fires. Exit 2 with no report
    // is a configuration error, not a timeout — that case has its own test.
    final probe = FakeProbe(code: 124, report: false);

    final (code, _) = await run(<String>[
      '--probe',
      'lib/src/a.dart',
      '--probe-timeout',
      '30',
    ], probe: probe);

    expect(code, 0);
    expect(probe.timeout, const Duration(seconds: 30));
    expect(readLedger(), contains('lib/src/a.dart\ttimeout\t0\t0\t'));
  });

  test('E10: a probe with no report and a zero exit is `no-report`', () async {
    writeRegistry('lib/src/a.dart\twhy\n');

    final (code, _) = await run(<String>[
      '--probe',
      'lib/src/a.dart',
    ], probe: FakeProbe(code: 0, report: false));

    expect(code, 0);
    expect(readLedger(), contains('lib/src/a.dart\tno-report\t'));
  });

  test('E11: --dry-run records nothing at all', () async {
    writeRegistry('lib/src/a.dart\twhy\n');
    final probe = FakeProbe(
      code: 0,
      mutants: <String>[
        '<testcase classname="lib/src/a.dart" name="Line3_builtin.op.leq_0"/>',
      ],
    );

    final (code, lines) = await run(<String>[
      '--probe',
      'lib/src/a.dart',
      '--dry-run',
    ], probe: probe);

    expect(code, 0);
    expect(
      File('${root.path}/mutation-exclusion-probes.txt').existsSync(),
      isFalse,
    );
    expect(readRegistry(), contains('lib/src/a.dart\twhy'));
    expect(lines.join('\n'), contains('would record'));
  });

  test('E12: a negative --budget is usage, exit 2', () async {
    writeRegistry('lib/src/a.dart\twhy\n');

    final (code, _) = await run(<String>['--budget', '-1']);

    expect(code, 2);
  });

  test('E13: a zero --probe-timeout is usage, exit 2', () async {
    writeRegistry('lib/src/a.dart\twhy\n');

    final (code, _) = await run(<String>[
      '--probe',
      'lib/src/a.dart',
      '--probe-timeout',
      '0',
    ], probe: FakeProbe(code: 0));

    expect(code, 2);
  });

  test(
    'E14: a promotion whose census fails still promotes, and says so',
    () async {
      writeRegistry('lib/src/a.dart\twhy\n');
      final lines = <String>[];
      final code =
          await GateCommand(
            log: lines.add,
            probeRunner: FakeProbe(
              code: 0,
              mutants: <String>[
                '<testcase classname="lib/src/a.dart" name="Line3_builtin.op.leq_0"/>',
              ],
            ).call,
            // A census report with no span cannot be sharded: the promotion stands,
            // but the run must fail loudly rather than leave a stale weights table.
            drySweepRunner: (String config, String out, String package) async {
              Directory(out).createSync(recursive: true);
              File('$out/mutation-test.xunit.xml').writeAsStringSync(
                '<testsuites><testsuite tests="1">'
                '<testcase classname="lib/src/a.dart" name="Line3_builtin.op.leq_0"/>'
                '</testsuite></testsuites>',
              );
              return 0;
            },
          ).run(<String>[
            '--root',
            root.path,
            'exclusions',
            '--probe',
            'lib/src/a.dart',
          ]);

      expect(code, 2);
      expect(lines.join('\n'), contains('the promotion stands'));
      expect(readRegistry(), isNot(contains('lib/src/a.dart')));
    },
  );

  test(
    'E15: the rewritten registry keeps its header and reason column',
    () async {
      writeRegistry('lib/src/a.dart\tsweep never returns\n');
      final lines = <String>[];

      await GateCommand(
        log: lines.add,
        probeRunner: FakeProbe(
          code: 0,
          mutants: <String>[
            '<testcase classname="lib/src/a.dart" name="Line3_builtin.op.leq_0"/>',
          ],
        ).call,
        drySweepRunner: (String config, String out, String package) async {
          Directory(out).createSync(recursive: true);
          File('$out/mutation-test.xunit.xml').writeAsStringSync(
            '<testsuites><testsuite tests="1">'
            '<testcase classname="lib/src/a.dart" name="Line1_builtin.op.eq_0">'
            '<failure type="undetected">\nFile: lib/src/a.dart\nLine: 1\n'
            'Original line: a == b;\nMutation: a != b;\n</failure></testcase>'
            '</testsuite></testsuites>',
          );
          return 0;
        },
      ).run(<String>[
        '--root',
        root.path,
        'exclusions',
        '--probe',
        'lib/src/a.dart',
      ]);

      final registry = readRegistry();
      expect(registry, startsWith('# mutation-exclusions.txt'));
      expect(registry, contains('# <path><TAB><reason>'));
      expect(registry, isNot(contains('lib/src/a.dart')));
    },
  );

  test('E16: a manifest with no <files> block still gains one', () async {
    File('${root.path}/mutation-scope.xml').writeAsStringSync(
      '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<mutations version="1.2">\n'
      '  <commands>\n'
      '    <command group="test">dart test</command>\n'
      '  </commands>\n'
      '</mutations>\n',
    );
    writeRegistry('lib/src/a.dart\twhy\n');

    final (code, _) = await run(
      <String>['--probe', 'lib/src/a.dart'],
      probe: FakeProbe(
        code: 0,
        mutants: <String>[
          '<testcase classname="lib/src/a.dart" name="Line3_builtin.op.leq_0"/>',
        ],
      ),
    );

    expect(code, 0);
    final manifest = File('${root.path}/mutation-scope.xml').readAsStringSync();
    expect(manifest, contains('<files>'));
    expect(manifest, contains('<file>lib/src/a.dart</file>'));
    expect(manifest, contains('<command group="test">dart test</command>'));
  });

  test(
    'E17: the two option errors name the option and the shape it takes',
    () async {
      writeRegistry('lib/src/a.dart\twhy\n');
      final negative = _CapturedStderr();
      final budgetCode = await IOOverrides.runZoned(
        () => GateCommand(log: (_) {})
            .run(<String>['--root', root.path, 'exclusions', '--budget', '-1']),
        stderr: () => negative,
      );
      await negative.close();
      expect(budgetCode, 2);
      expect(
        negative.buffer.toString(),
        contains('--budget needs a non-negative number of unprobed files'),
      );

      final zero = _CapturedStderr();
      final timeoutCode = await IOOverrides.runZoned(
        () => GateCommand(log: (_) {}, probeRunner: FakeProbe(code: 0).call)
            .run(<String>[
              '--root',
              root.path,
              'exclusions',
              '--probe',
              'lib/src/a.dart',
              '--probe-timeout',
              '0',
            ]),
        stderr: () => zero,
      );
      await zero.close();
      expect(timeoutCode, 2);
      expect(
        zero.buffer.toString(),
        contains('--probe-timeout needs a positive number of seconds'),
      );
    },
  );

  test('E18: a promotion says the weights table needs re-measuring', () async {
    writeRegistry('lib/src/a.dart\twhy\n');
    final lines = <String>[];

    final code =
        await GateCommand(
          log: lines.add,
          probeRunner: FakeProbe(
            code: 0,
            mutants: <String>[
              '<testcase classname="lib/src/a.dart" name="Line3_builtin.op.leq_0"/>',
            ],
          ).call,
          drySweepRunner: (String config, String out, String package) async {
            Directory(out).createSync(recursive: true);
            File('$out/mutation-test.xunit.xml').writeAsStringSync(
              '<testsuites><testsuite tests="1">'
              '<testcase classname="lib/src/a.dart" name="Line3_builtin.op.leq_0"/>'
              '</testsuite></testsuites>',
            );
            return 0;
          },
        ).run(<String>[
          '--root',
          root.path,
          'exclusions',
          '--probe',
          'lib/src/a.dart',
        ]);

    expect(code, 2);
    expect(
      lines.join('\n'),
      contains('re-run --measure-weights before trusting a shard plan'),
    );
  });

  test(
    'E19: a manifest that gains a <files> block stays well formed',
    () async {
      File('${root.path}/mutation-scope.xml').writeAsStringSync(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<mutations version="1.2">\n'
        '  <commands>\n'
        '    <command group="test">dart test</command>\n'
        '  </commands>\n'
        '</mutations>\n',
      );
      writeRegistry('lib/src/a.dart\twhy\n');

      await run(
        <String>['--probe', 'lib/src/a.dart'],
        probe: FakeProbe(
          code: 0,
          mutants: <String>[
            '<testcase classname="lib/src/a.dart" name="Line3_builtin.op.leq_0"/>',
          ],
        ),
      );

      final manifest = File('${root.path}/mutation-scope.xml')
          .readAsStringSync();
      expect(manifest.trimRight(), endsWith('</mutations>'));
      // Parsing is the assertion: a mutated closing tag is not XML at all.
      expect(() => XmlDocument.parse(manifest), returnsNormally);
    },
  );

  // ---------------------------------------------------------------------
  // The six defects from issue #106. Each test is red on the unfixed tree for
  // the reported reason and green once the fix lands.
  // ---------------------------------------------------------------------

  test('E20: a probe that exits 2 with no report is a configuration error, '
      'not a timeout — exit 2 and no `timeout` row', () async {
    writeRegistry('lib/src/a.dart\twhy\n');
    final probe = FakeProbe(code: 2, report: false);

    final (code, _) = await run(<String>[
      '--probe',
      'lib/src/a.dart',
      '--probe-timeout',
      '30',
    ], probe: probe);

    expect(code, 2, reason: 'a config error must surface as exit 2, not 0');
    final ledgerFile = File('${root.path}/mutation-exclusion-probes.txt');
    expect(
      ledgerFile.existsSync() &&
          ledgerFile.readAsStringSync().contains('timeout'),
      isFalse,
      reason: 'exit 2 with no report must not record a `timeout` row',
    );
  });

  test('E21: a 0-mutant report records `no-report`, NOT `promotable`, and '
      'keeps the registry row', () async {
    writeRegistry('lib/src/a.dart\twhy\n');
    final probe = FakeProbe(code: 0, mutants: <String>[]);

    final (code, _) = await run(<String>[
      '--probe',
      'lib/src/a.dart',
    ], probe: probe);

    expect(code, 0);
    expect(readLedger(), contains('lib/src/a.dart\tno-report\t'));
    expect(readLedger(), isNot(contains('promotable')));
    // A 0-mutant file must never be promoted: the row stays.
    expect(readRegistry(), contains('lib/src/a.dart\twhy'));
  });

  // Review finding on this PR (zuraffa-review[bot], exclusions.dart:224): a
  // malformed JSON report with no XML fallback must not record `excluded` —
  // that would be a silent pass. It reads `no-report` and the row stays.
  test('E26: a malformed JSON report with no XML fallback records '
      '`no-report`, NOT `excluded`', () async {
    writeRegistry('lib/src/a.dart\twhy\n');
    final probe = FakeProbe(code: 0, jsonReport: '{ this is not json');

    final (code, _) = await run(<String>[
      '--probe',
      'lib/src/a.dart',
    ], probe: probe);

    expect(code, 0);
    expect(readLedger(), contains('lib/src/a.dart\tno-report\t'));
    expect(readLedger(), isNot(contains('excluded')));
    // An unreadable report never promotes: the row stays in the registry.
    expect(readRegistry(), contains('lib/src/a.dart\twhy'));
  });

  test('E22: a JSON mutation-test-report.json with one killed mutant is '
      '`promotable` and promotes the file', () async {
    writeRegistry('lib/src/a.dart\twhy\n');
    final probe = FakeProbe(
      code: 0,
      jsonReport:
          '{"files":[{"path":"lib/src/a.dart","mutations":'
          '[{"status":"killed","line":3,"mutator":"builtin.op.leq"}]}]}',
    );

    final (code, _) = await run(<String>[
      '--probe',
      'lib/src/a.dart',
    ], probe: probe);

    expect(code, 0);
    expect(readLedger(), contains('lib/src/a.dart\tpromotable\t1\t0\t'));
    // Promoted: the row left the registry and the file joined the manifest.
    expect(readRegistry(), isNot(contains('lib/src/a.dart')));
    final manifest = File('${root.path}/mutation-scope.xml').readAsStringSync();
    expect(manifest, contains('<file>lib/src/a.dart</file>'));
  });

  test('E23: a dirty working tree makes `_guarded` refuse the probe — exit 2, '
      'the probe runner is not called, no ledger row', () async {
    // A real git checkout with a committed, clean tree, then one tracked
    // file modified: the guard must refuse before any sweep runs.
    void git(List<String> args) {
      final result = Process.runSync('git', <String>[
        '-c',
        'user.email=t@t',
        '-c',
        'user.name=t',
        ...args,
      ], workingDirectory: root.path);
      if (result.exitCode != 0) {
        throw StateError('git ${args.join(' ')}: ${result.stderr}');
      }
    }

    git(<String>['init', '-q']);
    git(<String>['add', '-A']);
    git(<String>['commit', '-qm', 'fixture']);
    // Dirty a tracked file after the commit.
    File('${root.path}/lib/src/a.dart').writeAsStringSync('// dirty\n');

    writeRegistry('lib/src/a.dart\twhy\n');
    final probe = FakeProbe(
      code: 0,
      mutants: <String>[
        '<testcase classname="lib/src/a.dart" name="Line3_builtin.op.leq_0"/>',
      ],
    );

    final (code, _) = await run(<String>[
      '--probe',
      'lib/src/a.dart',
    ], probe: probe);

    expect(code, 2, reason: 'a dirty tree must refuse the probe (exit 2)');
    expect(probe.calls, isEmpty, reason: 'the probe must not run');
    expect(
      File('${root.path}/mutation-exclusion-probes.txt').existsSync(),
      isFalse,
      reason: 'no ledger row may be written when the guard refuses',
    );
  });

  test('E24: a cross-package `../sibling/lib/a.dart` entry is namespace-'
      'translated — the emitted probe-scope.xml carries no `..`', () async {
    writeRegistry('../sibling/lib/a.dart\twhy\n');
    File('${root.path}/mutation-scope.xml').writeAsStringSync(
      '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<mutations version="1.2">\n'
      '  <files>\n'
      '    <file>lib/src/a.dart</file>\n'
      '  </files>\n'
      '  <commands>\n'
      '    <command group="test">dart test</command>\n'
      '  </commands>\n'
      '</mutations>\n',
    );
    final probe = FakeProbe(
      code: 0,
      mutants: <String>[
        '<testcase classname="lib/src/a.dart" name="Line3_builtin.op.leq_0"/>',
      ],
    );

    final (code, _) = await run(<String>[
      '--probe',
      '../sibling/lib/a.dart',
    ], probe: probe);

    expect(code, 0);
    expect(probe.configs, isNotEmpty);
    final emitted = probe.configs.single;
    expect(
      emitted.contains('..'),
      isFalse,
      reason:
          'the emitted probe-scope.xml must be namespace-translated, '
          'not carry `..`: $emitted',
    );
    expect(emitted, contains('sibling/lib/a.dart'));
  });

  // Negative control: the real child path (no injected runner) with a fake
  // `zuraffa_mutation_test` that records its argv, proving `--allow-local-full`
  // and `--engine-arg=--concurrency=2` reach both the probe child and the
  // post-promotion census. Mirrors the survey_engine_args pattern.
  test(
    'E25: negative control — `--allow-local-full --engine-arg=--concurrency=2` '
    'is forwarded to the probe child and to the census',
    () async {
      final project = Directory.systemTemp.createTempSync('exclusions_nc_');
      final engineRan = File('${project.path}/engine-ran');
      void write(String path, String content) => File('${project.path}/$path')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);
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

      write(
        'pubspec.yaml',
        'name: fixture\nenvironment:\n  sdk: ^3.13.0\n'
            'dependencies:\n  zuraffa_mutation_test:\n    path: fake_engine\n',
      );
      write(
        'fake_engine/pubspec.yaml',
        'name: zuraffa_mutation_test\nenvironment:\n  sdk: ^3.13.0\n',
      );
      // The fake engine records the argv it was invoked with and writes a
      // report shaped by the scope it was given: one file (the probe) gets a
      // killed mutant so the probe promotes; a multi-file scope (the census
      // after promotion) gets a spanning survivor so the census measures.
      write('fake_engine/bin/zuraffa_mutation_test.dart', r'''
import 'dart:io';

void main(List<String> args) {
  final outAt = args.indexOf('-o');
  final out = outAt >= 0 ? args[outAt + 1] : 'mutation-out';
  final configPath = args.where((a) => a.endsWith('.xml')).last;
  final config = File(configPath).existsSync() ? File(configPath).readAsStringSync() : '';
  final files = RegExp(r'<file>([^<]*)</file>').allMatches(config).map((m) => m.group(1)!).toList();
  Directory(out).createSync(recursive: true);
  File('engine-ran').writeAsStringSync('${args.join(' ')}\n', mode: FileMode.append);
  final target = files.isEmpty ? 'lib/src/a.dart' : files.first;
  final xml = files.length <= 1
      ? '<testsuites><testsuite tests="1">'
          '<testcase classname="$target" name="Line3_builtin.op.leq_0"/>'
          '</testsuite></testsuites>'
      : '<testsuites><testsuite tests="1">'
          '<testcase classname="$target" name="Line3_builtin.op.leq_0">'
          '<failure type="undetected">'
          'File: $target\nLine: 3\nOriginal line: a == b;\nMutation: a != b;\n'
          '</failure></testcase></testsuite></testsuites>';
  File('$out/mutation-test.xunit.xml').writeAsStringSync(xml);
}
''');
      write('lib/src/a.dart', 'int a() => 1;\n');
      write('lib/src/kept.dart', 'int kept() => 2;\n');
      write('mutation-scope.xml', '''
<mutations version="1.2">
  <files>
    <file>lib/src/a.dart</file>
    <file>lib/src/kept.dart</file>
  </files>
  <commands>
    <command group="test" expected-return="0">dart test</command>
  </commands>
</mutations>
''');
      write('mutation-exclusions.txt', 'lib/src/a.dart\twhy\n');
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

      final lines = <String>[];
      final code = await GateCommand(log: lines.add, hostedCi: false).run(
        <String>[
          '--root',
          project.path,
          'exclusions',
          '--probe',
          'lib/src/a.dart',
          '--allow-local-full',
          '--engine-arg=--concurrency=2',
        ],
      );

      expect(code, 0, reason: 'stderr: ${lines.join('\n')}');
      expect(
        engineRan.existsSync(),
        isTrue,
        reason: 'the real engine must have been spawned',
      );
      final invocations = engineRan.readAsStringSync().trim().split('\n');
      expect(
        invocations.length,
        greaterThanOrEqualTo(2),
        reason:
            'the probe child and the census child must both run; '
            'argv: ${invocations.join(' || ')}',
      );
      for (final argv in invocations) {
        expect(
          argv,
          contains('--allow-local-full'),
          reason: 'consent not forwarded to: $argv',
        );
        expect(
          argv,
          contains('--concurrency=2'),
          reason: '--engine-arg not forwarded to: $argv',
        );
      }
      // The probe promoted: the row left the registry and the file joined the
      // manifest, which is what triggers the census.
      expect(
        File('${project.path}/mutation-exclusions.txt').readAsStringSync(),
        isNot(contains('lib/src/a.dart')),
      );
      expect(
        File('${project.path}/mutation-scope.xml').readAsStringSync(),
        contains('<file>lib/src/a.dart</file>'),
      );

      project.deleteSync(recursive: true);
    },
  );
}
