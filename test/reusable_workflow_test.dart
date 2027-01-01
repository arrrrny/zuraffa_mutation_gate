import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

/// The reusable workflow is a shipped artifact, so it is parsed, not trusted.
///
/// A YAML edit that breaks indentation, drops an input a Tier example passes,
/// or unpins an action is a silent regression for every consumer repo: the
/// caller only finds out when its PR's gate fails to start.
void main() {
  late String source;
  late Map<Object?, Object?> workflow;
  late Map<Object?, Object?> call;
  late Map<Object?, Object?> inputs;

  setUpAll(() async {
    final root = await _packageRoot();
    source = File('$root/.github/workflows/reusable-mutation.yml')
        .readAsStringSync();
    workflow = loadYaml(source) as Map<Object?, Object?>;
    // A YAML 1.1 parser reads the bare `on:` key as the boolean true.
    call = (workflow['on'] ?? workflow[true]) as Map<Object?, Object?>;
    inputs =
        (call['workflow_call'] as Map<Object?, Object?>)['inputs']
            as Map<Object?, Object?>;
  });

  test('is valid YAML with a workflow_call trigger', () {
    expect(call, contains('workflow_call'));
  });

  test('declares every input the tiers use', () {
    expect(
      inputs.keys,
      containsAll(<String>[
        'mode',
        'auto-scope',
        'auto-workspace',
        'shards',
        'min-kill-rate',
        'aggregate-shards',
        'shard-budget',
      ]),
    );
    expect((inputs['mode'] as Map<Object?, Object?>)['default'], 'diff');
  });

  test('permissions are explicit and minimal', () {
    final permissions = workflow['permissions'] as Map<Object?, Object?>;
    // The only write is the certification status, and it is scoped to the
    // job that records it -- never to the shard jobs that execute mutated
    // code and the caller's tests.
    expect(permissions, <Object?, Object?>{'contents': 'read'});
    final jobs = workflow['jobs'] as Map<Object?, Object?>;
    final writers = <String>[
      for (final MapEntry<Object?, Object?> job in jobs.entries)
        if ('${(job.value as Map<Object?, Object?>)['permissions']}'.contains(
          'statuses: write',
        ))
          '${job.key}',
    ];
    expect(writers, <String>['aggregate']);
  });

  test('every action is pinned to a commit', () {
    final uses = RegExp(
      r'^\s*(?:-\s+)?uses:\s*(\S+)',
      multiLine: true,
    ).allMatches(source).map((RegExpMatch m) => m.group(1)!).toList();
    expect(uses, isNotEmpty);
    for (final action in uses) {
      expect(
        action,
        matches(RegExp(r'@[0-9a-f]{40}$')),
        reason: '$action is not pinned to a 40-hex commit',
      );
    }
  });

  test('the certification is an explicit, opt-in input', () {
    final input = inputs['certify'] as Map<Object?, Object?>?;
    expect(input, isNotNull);
    expect(input!['type'], 'boolean');
    expect(input['default'], isFalse);
  });

  test('the sharded path aggregates its artifacts', () {
    expect(source, contains('--aggregate-shards'));
    expect(source, contains('--expect-head'));
  });

  test('the diff, file-set and shard paths restore the tree they mutate', () {
    expect(
      RegExp('tree-guard --restore').allMatches(source).length,
      3,
      reason: 'one restore per sweeping job (diff, files, shards)',
    );
  });

  group('engine arguments', () {
    List<Map<Object?, Object?>> stepsOf(String job) {
      final jobs = workflow['jobs'] as Map<Object?, Object?>;
      final steps =
          (jobs[job] as Map<Object?, Object?>)['steps'] as List<Object?>;
      return steps.cast<Map<Object?, Object?>>();
    }

    test('declares an optional engine-args input', () {
      final input = inputs['engine-args'] as Map<Object?, Object?>?;
      expect(input, isNotNull);
      expect(input!['type'], 'string');
      expect(input['default'], '');
    });

    test('both sweep paths use the Zuraffa engine and forward the input', () {
      for (final job in <String>['diff', 'shards']) {
        final sweep = stepsOf(job)
            .singleWhere((step) => '${step['name']}'.startsWith('Sweep the'));
        final script = sweep['run'] as String;
        expect(script, contains('dart run zuraffa_mutation_test'));
        expect(script, contains('ENGINE_ARGS'));
        expect(
          script,
          contains(r'''read -r -a engine_args <<< "${ENGINE_ARGS//$'\n'/ }"'''),
          reason: 'a multi-line engine-args value must not be truncated',
        );
        expect(script, contains(r'"${engine_args[@]}"'));
        expect(script, isNot(contains('dart run mutation_test')));
        expect(
          '${sweep['env']}',
          contains(r'${{ inputs.engine-args }}'),
          reason: '$job must pass the workflow input to its sweep script',
        );
      }
    });

    test('both grading paths select the report format actually emitted', () {
      for (final job in <String>['diff', 'shards']) {
        final grade = stepsOf(job)
            .singleWhere((step) => '${step['name']}'.startsWith('Grade the'));
        final script = grade['run'] as String;
        expect(script, contains('REPORT'));
        expect(script, contains(r'--report "$REPORT"'));
        expect(script, contains('mutation-test-report.json'));
        expect(script, contains('mutation-test.xunit.xml'));
        expect(script, contains(r'if [ ! -f "$REPORT" ]'));
        expect(
          script,
          isNot(contains('engine-format')),
          reason:
              '$job must discover the report on disk: a marker written after '
              'the sweep is absent exactly when the sweep failed',
        );
        expect(
          '${grade['env']}',
          isNot(contains(r'${{ inputs.engine-args }}')),
          reason: '$job must read the format recorded by its sweep',
        );
      }
    });

    test(
      'the sweep and grade scripts preserve argv and select reports',
      () async {
        for (final job in <String>['diff', 'shards']) {
          final sweep = stepsOf(job)
              .singleWhere((step) => '${step['name']}'.startsWith('Sweep the'));
          final grade = stepsOf(job)
              .singleWhere((step) => '${step['name']}'.startsWith('Grade the'));
          for (final example
              in <({String input, String report, String? forwarded})>[
                (input: '', report: 'mutation-test.xunit.xml', forwarded: null),
                (
                  input: '-f json',
                  report: 'mutation-test-report.json',
                  forwarded: null,
                ),
                (
                  input: '-fjson',
                  report: 'mutation-test-report.json',
                  forwarded: null,
                ),
                (
                  input: '-f=json',
                  report: 'mutation-test-report.json',
                  forwarded: null,
                ),
                (
                  input: '--format json',
                  report: 'mutation-test-report.json',
                  forwarded: null,
                ),
                (
                  input: '--format=json',
                  report: 'mutation-test-report.json',
                  forwarded: null,
                ),
                (
                  input: '-f xunit',
                  report: 'mutation-test.xunit.xml',
                  forwarded: null,
                ),
                (
                  input: '-f all',
                  report: 'mutation-test.xunit.xml',
                  forwarded: null,
                ),
                (
                  input: '--select-tests=imports\n--fail-fast-tests',
                  report: 'mutation-test.xunit.xml',
                  forwarded: '--select-tests=imports --fail-fast-tests',
                ),
              ]) {
            final dir = Directory.systemTemp.createTempSync('workflow_engine_');
            addTearDown(() => dir.deleteSync(recursive: true));
            Process.runSync('git', <String>[
              'init',
              '-q',
            ], workingDirectory: dir.path);
            File('${dir.path}/fixture').writeAsStringSync('fixture\n');
            Process.runSync('git', <String>[
              'add',
              'fixture',
            ], workingDirectory: dir.path);
            Process.runSync('git', <String>[
              '-c',
              'user.email=t@t',
              '-c',
              'user.name=t',
              'commit',
              '-qm',
              'fixture',
            ], workingDirectory: dir.path);
            final bin = Directory('${dir.path}/bin')..createSync();
            final argv = File('${dir.path}/argv');
            File('${bin.path}/dart').writeAsStringSync(r'''#!/bin/bash
printf '%s\n' "$*" >> "$ARGV_LOG"
if [[ "$*" == *"zuraffa_mutation_gate:zmutation_gate"* ]]; then
  exit 0
fi
out=""
previous=""
format=all
for argument in "$@"; do
  if [ "$previous" = "-o" ]; then out="$argument"; fi
  case "$argument" in
    -f=*) format="${argument#-f=}" ;;
    --format=*) format="${argument#*=}" ;;
    -f?*) format="${argument#-f}" ;;
  esac
  if [ "$previous" = "-f" ] || [ "$previous" = "--format" ]; then format="$argument"; fi
  previous="$argument"
done
mkdir -p "$out"
if [ "$format" = all ] || [ "$format" = xunit ]; then
  printf '%s' '<testsuites><testsuite tests="1" failures="0" errors="0"/>' > "$out/mutation-test.xunit.xml"
fi
if [ "$format" = all ] || [ "$format" = json ]; then
  printf '%s' '{"files":[],"mutants":[]}' > "$out/mutation-test-report.json"
fi
''');
            Process.runSync('chmod', <String>['+x', '${bin.path}/dart']);
            final environment = <String, String>{
              ...Platform.environment,
              'PATH': '${bin.path}:${Platform.environment['PATH']}',
              'ARGV_LOG': argv.path,
              'ENGINE_ARGS': example.input,
              'MIN_KILL_RATE': '100',
              'SHARD': '0',
              'WEIGHTS': 'mutation-weights.txt',
            };
            final swept = await Process.run(
              'bash',
              <String>['-c', sweep['run'] as String],
              workingDirectory: dir.path,
              environment: environment,
            );
            expect(
              swept.exitCode,
              0,
              reason: '$job ${example.input}: ${swept.stdout}${swept.stderr}',
            );
            final out = job == 'diff' ? 'mutation-out' : 'shard-out';
            final graded = await Process.run(
              'bash',
              <String>['-c', grade['run'] as String],
              workingDirectory: dir.path,
              environment: environment,
            );
            expect(
              graded.exitCode,
              0,
              reason: '$job ${example.input}: ${graded.stdout}${graded.stderr}',
            );
            final calls = argv.readAsLinesSync();
            final sweepCall = calls.firstWhere(
              (line) => line.contains('zuraffa_mutation_test'),
            );
            expect(calls.last, contains('--report $out/${example.report}'));
            if (job == 'shards') {
              expect(
                calls.last,
                contains('--weights mutation-weights.txt'),
                reason:
                    'the shard grade must receive the weights census, '
                    'or the INCOMPLETE check has nothing to read',
              );
            } else {
              expect(
                calls.last,
                isNot(contains('--weights')),
                reason:
                    'diff grading must not read the stale whole-repo '
                    'weights census against the changed scope',
              );
            }
            expect(swept.stderr, isNot(contains('INJECTED')));
            if (example.input.contains(';')) {
              expect(sweepCall, contains('--fail-fast-tests; printf INJECTED'));
            }
            if (example.input.isEmpty) {
              expect(sweepCall, contains('-f all'));
              expect(sweepCall, isNot(contains('  ')));
            }
            if (example.input == '-f all') {
              expect(
                '-f all'.allMatches(sweepCall),
                hasLength(1),
                reason:
                    'an explicit format must not be duplicated by the default',
              );
            }
            if (example.forwarded != null) {
              expect(sweepCall, contains(example.forwarded!));
            }
          }
        }
      },
    );

    test(
      'the sweep refuses format-less, gate-owned and positional engine args',
      () async {
        for (final job in <String>['diff', 'shards']) {
          final sweep = stepsOf(job)
              .singleWhere((step) => '${step['name']}'.startsWith('Sweep the'));
          final dir = Directory.systemTemp.createTempSync('workflow_format_');
          addTearDown(() => dir.deleteSync(recursive: true));
          Process.runSync('git', <String>[
            'init',
            '-q',
          ], workingDirectory: dir.path);
          File('${dir.path}/fixture').writeAsStringSync('fixture\n');
          Process.runSync('git', <String>[
            'add',
            'fixture',
          ], workingDirectory: dir.path);
          Process.runSync('git', <String>[
            '-c',
            'user.email=t@t',
            '-c',
            'user.name=t',
            'commit',
            '-qm',
            'fixture',
          ], workingDirectory: dir.path);
          final bin = Directory('${dir.path}/bin')..createSync();
          File('${bin.path}/dart').writeAsStringSync(r'''#!/bin/bash
if [[ "$*" == *"zuraffa_mutation_gate:zmutation_gate"* ]]; then
  exit 0
fi
out=""
previous=""
for argument in "$@"; do
  if [ "$previous" = "-o" ]; then out="$argument"; fi
  previous="$argument"
done
mkdir -p "$out"
''');
          Process.runSync('chmod', <String>['+x', '${bin.path}/dart']);
          for (final (input, message) in <(String, String)>[
            ('--format', 'engine format flag needs a value'),
            ('-o elsewhere', 'gate-owned'),
            ('--output=elsewhere', 'gate-owned'),
            ('-oelsewhere', 'gate-owned'),
            ('-d', 'gate-owned'),
            ('--dry', 'gate-owned'),
            ('extra-config.xml', 'forbidden'),
            ('--fail-fast-tests; printf INJECTED >&2', 'forbidden'),
          ]) {
            final result = await Process.run(
              'bash',
              <String>['-c', sweep['run'] as String],
              workingDirectory: dir.path,
              environment: <String, String>{
                ...Platform.environment,
                'PATH': '${bin.path}:${Platform.environment['PATH']}',
                'ENGINE_ARGS': input,
                'SHARD': '0',
              },
            );
            expect(result.exitCode, 2, reason: '$job $input: ${result.stderr}');
            expect(result.stderr, contains(message), reason: '$job $input');
            if (message == 'gate-owned') {
              expect(
                result.stderr,
                contains(input.split(' ').first),
                reason: '$job must name the offending argument',
              );
            }
          }
        }
      },
    );

    test('the sweep still accepts -f json and --format json after the positional guard', () async {
      for (final job in <String>['diff', 'shards']) {
        final sweep = stepsOf(job)
            .singleWhere((step) => '${step['name']}'.startsWith('Sweep the'));
        for (final input in <String>['-f json', '--format json']) {
          final dir = Directory.systemTemp.createTempSync(
            'workflow_format_ok_',
          );
          addTearDown(() => dir.deleteSync(recursive: true));
          Process.runSync('git', <String>[
            'init',
            '-q',
          ], workingDirectory: dir.path);
          File('${dir.path}/fixture').writeAsStringSync('fixture\n');
          Process.runSync('git', <String>[
            'add',
            'fixture',
          ], workingDirectory: dir.path);
          Process.runSync('git', <String>[
            '-c',
            'user.email=t@t',
            '-c',
            'user.name=t',
            'commit',
            '-qm',
            'fixture',
          ], workingDirectory: dir.path);
          final bin = Directory('${dir.path}/bin')..createSync();
          File('${bin.path}/dart').writeAsStringSync(r'''#!/bin/bash
if [[ "$*" == *"zuraffa_mutation_gate:zmutation_gate"* ]]; then
  exit 0
fi
out=""
previous=""
for argument in "$@"; do
  if [ "$previous" = "-o" ]; then out="$argument"; fi
  previous="$argument"
done
mkdir -p "$out"
''');
          Process.runSync('chmod', <String>['+x', '${bin.path}/dart']);
          final result = await Process.run(
            'bash',
            <String>['-c', sweep['run'] as String],
            workingDirectory: dir.path,
            environment: <String, String>{
              ...Platform.environment,
              'PATH': '${bin.path}:${Platform.environment['PATH']}',
              'ENGINE_ARGS': input,
              'SHARD': '0',
            },
          );
          expect(
            result.exitCode,
            0,
            reason: '$job $input must still be accepted: ${result.stderr}',
          );
        }
      }
    });

    test('shard-budget is declared and forwarded to the shard emitter', () {
      final budget = inputs['shard-budget'] as Map<Object?, Object?>?;
      expect(
        budget,
        isNotNull,
        reason: 'the workflow must declare shard-budget',
      );
      expect(budget!['type'], 'string');
      expect(budget['default'], '');
      final jobs = workflow['jobs'] as Map<Object?, Object?>;
      final emitSteps =
          ((jobs['shards'] as Map<Object?, Object?>)['steps'] as List<Object?>)
              .cast<Map<Object?, Object?>>()
              .where((step) => '${step['name']}'.startsWith('Emit this shard'));
      expect(emitSteps, hasLength(1));
      final script = emitSteps.single['run'] as String;
      expect(script, contains('SHARD_BUDGET'));
      expect(script, contains(r'--shard-budget "$SHARD_BUDGET"'));
      expect(
        script,
        contains(r'if [ -n "$SHARD_BUDGET" ]'),
        reason: 'an empty budget must disable the flag',
      );
    });

    test(
      'the shard emitter appends --shard-budget only when non-empty',
      () async {
        final jobs = workflow['jobs'] as Map<Object?, Object?>;
        final emitSteps =
            ((jobs['shards'] as Map<Object?, Object?>)['steps']
                    as List<Object?>)
                .cast<Map<Object?, Object?>>()
                .where(
                  (step) => '${step['name']}'.startsWith('Emit this shard'),
                );
        final script = emitSteps.single['run'] as String;
        for (final entry in <Map<String, Object?>>[
          {'budget': '5', 'expectFlag': true},
          {'budget': '', 'expectFlag': false},
        ]) {
          final budget = '${entry['budget']}';
          final expectFlag = entry['expectFlag'] as bool;
          final dir = Directory.systemTemp.createTempSync(
            'workflow_shard_budget_',
          );
          addTearDown(() => dir.deleteSync(recursive: true));
          Process.runSync('git', <String>[
            'init',
            '-q',
          ], workingDirectory: dir.path);
          File('${dir.path}/fixture').writeAsStringSync('fixture\n');
          Process.runSync('git', <String>[
            'add',
            'fixture',
          ], workingDirectory: dir.path);
          Process.runSync('git', <String>[
            '-c',
            'user.email=t@t',
            '-c',
            'user.name=t',
            'commit',
            '-qm',
            'fixture',
          ], workingDirectory: dir.path);
          final bin = Directory('${dir.path}/bin')..createSync();
          final argvLog = File('${dir.path}/argv.log');
          File('${bin.path}/dart').writeAsStringSync(r'''#!/bin/bash
printf '%s\n' "$*" >> "$ARGV_LOG"
exit 0
''');
          Process.runSync('chmod', <String>['+x', '${bin.path}/dart']);
          final outputs = File('${dir.path}/outputs')..createSync();
          final result = await Process.run(
            'bash',
            <String>['-c', script],
            workingDirectory: dir.path,
            environment: <String, String>{
              ...Platform.environment,
              'PATH': '${bin.path}:${Platform.environment['PATH']}',
              'ARGV_LOG': argvLog.path,
              'GITHUB_OUTPUT': outputs.path,
              'SHARD': '0',
              'COUNT': '6',
              'AUTO_SCOPE': 'false',
              'AUTO_WORKSPACE': 'false',
              'SCOPE': 'mutation-scope.xml',
              'WEIGHTS': 'mutation-weights.txt',
              'SHARD_BUDGET': budget,
            },
          );
          expect(
            result.exitCode,
            0,
            reason: 'budget=$budget: ${result.stdout}${result.stderr}',
          );
          final argv = argvLog.readAsStringSync();
          if (expectFlag) {
            expect(argv, contains('--shard-budget 5'));
          } else {
            expect(argv, isNot(contains('--shard-budget')));
          }
          expect(File(outputs.path).readAsStringSync(), contains('run=true'));
        }
      },
    );

    test('documents the recommended fast PR defaults', () {
      expect(source, contains('--select-tests=imports'));
      expect(source, contains('--fail-fast-tests'));
      expect(source, contains('--cache .dart_tool/mutation_cache'));
      expect(source, contains('-f json'));
    });
  });

  group('SDK provisioning', () {
    const sweepingJobs = <String>['diff', 'shards', 'aggregate'];

    List<Map<Object?, Object?>> stepsOf(String job) {
      final jobs = workflow['jobs'] as Map<Object?, Object?>;
      final steps =
          (jobs[job] as Map<Object?, Object?>)['steps'] as List<Object?>;
      return steps.cast<Map<Object?, Object?>>();
    }

    test('both SDK actions are commit-pinned and mutually exclusive', () {
      final condition = RegExp(
        r"needs\.guard\.outputs\.is_flutter\s*(==|!=)\s*'true'",
      );
      for (final job in sweepingJobs) {
        final steps = stepsOf(job);
        final dart = steps
            .where((s) => '${s['uses']}'.startsWith('dart-lang/setup-dart@'))
            .toList();
        final flutter = steps
            .where((s) => '${s['uses']}'.startsWith('subosito/flutter-action@'))
            .toList();
        expect(dart, hasLength(1), reason: '$job: one Dart provisioning step');
        expect(
          flutter,
          hasLength(1),
          reason: '$job: one Flutter provisioning step',
        );
        for (final action in <Map<Object?, Object?>>[...dart, ...flutter]) {
          expect(
            '${action['uses']}',
            matches(RegExp(r'@[0-9a-f]{40}$')),
            reason: '$job: ${action['uses']} is not commit-pinned',
          );
        }
        final dartCondition = condition.firstMatch('${dart.single['if']}');
        final flutterCondition = condition.firstMatch(
          '${flutter.single['if']}',
        );
        expect(
          dartCondition,
          isNotNull,
          reason: '$job: the Dart step does not read is_flutter',
        );
        expect(
          flutterCondition,
          isNotNull,
          reason: '$job: the Flutter step does not read is_flutter',
        );
        expect(
          dartCondition!.group(1),
          '!=',
          reason: '$job: Dart runs only when the caller is not Flutter',
        );
        expect(
          flutterCondition!.group(1),
          '==',
          reason: '$job: Flutter runs only when the caller is Flutter',
        );
      }
    });

    test('the guard detects Flutter from the caller manifest', () async {
      final detect = stepsOf('guard').where((s) => s['id'] == 'sdk').toList();
      expect(detect, hasLength(1), reason: 'guard carries one detection step');
      final script = detect.single['run'] as String;

      Future<bool> detects(
        String? manifest, {
        String flutter = 'auto',
        Map<String, String> extra = const <String, String>{},
      }) async {
        final dir = await Directory.systemTemp.createTemp('mutation_gate_sdk_');
        addTearDown(() => dir.delete(recursive: true));
        if (manifest != null) {
          File('${dir.path}/pubspec.yaml').writeAsStringSync(manifest);
        }
        for (final MapEntry<String, String> file in extra.entries) {
          File('${dir.path}/${file.key}')
            ..createSync(recursive: true)
            ..writeAsStringSync(file.value);
        }
        final output = File('${dir.path}/github-output')..writeAsStringSync('');
        final result = await Process.run(
          'bash',
          <String>['-c', script],
          workingDirectory: dir.path,
          environment: <String, String>{
            'FLUTTER_INPUT': flutter,
            'GITHUB_OUTPUT': output.path,
          },
        );
        expect(
          result.exitCode,
          0,
          reason: 'detection failed: ${result.stderr}',
        );
        final lines = output
            .readAsLinesSync()
            .where((line) => line.startsWith('is_flutter='))
            .toList();
        expect(lines, hasLength(1), reason: 'one is_flutter output');
        return lines.single.substring('is_flutter='.length) == 'true';
      }

      expect(
        await detects('dependencies:\n  flutter:\n    sdk: flutter\n'),
        isTrue,
        reason: 'a Flutter dependency cannot resolve under standalone Dart',
      );
      expect(
        await detects('environment:\n  sdk: ^3.13.0\n  flutter: ">=3.50.0"\n'),
        isTrue,
        reason: 'environment.flutter declares the Flutter SDK',
      );
      expect(
        await detects('environment:\n  sdk: ^3.13.0\n'),
        isFalse,
        reason: 'a pure Dart caller keeps the Dart SDK',
      );
      expect(
        await detects('flutter:\n  uses-material-design: true\n'),
        isFalse,
        reason: 'the top-level flutter block is registration metadata',
      );
      expect(
        await detects(
          'environment:\n  sdk: ^3.13.0\nworkspace:\n  - packages/flutter_pkg\n',
          extra: <String, String>{
            'packages/flutter_pkg/pubspec.yaml':
                'dependencies:\n  flutter:\n    sdk: flutter\n',
          },
        ),
        isTrue,
        reason:
            'a workspace member resolves from the root, so its Flutter '
            'dependency needs Flutter',
      );
      expect(
        await detects(
          'environment:\n  sdk: ^3.13.0\nworkspace:\n  - "modules/quoted"\n',
          extra: <String, String>{
            'modules/quoted/pubspec.yaml':
                'dependencies:\n  flutter_test:\n    sdk: flutter\n',
          },
        ),
        isTrue,
        reason:
            'a quoted workspace entry names the same member, and a member '
            'outside packages/ proves the parser, not the fallback',
      );
      expect(
        await detects(
          'environment:\n  sdk: ^3.13.0\n',
          extra: <String, String>{
            'packages/plugin/pubspec.yaml':
                'environment:\n  flutter: ">=3.50.0"\n',
          },
        ),
        isTrue,
        reason: 'every packages/* manifest is part of the federated checkout',
      );
      expect(
        await detects(
          'environment:\n  sdk: ^3.13.0\nworkspace:\n  - packages/dart_pkg\n',
          extra: <String, String>{
            'packages/dart_pkg/pubspec.yaml': 'environment:\n  sdk: ^3.13.0\n',
          },
        ),
        isFalse,
        reason: 'a pure-Dart workspace keeps the Dart SDK',
      );
      expect(
        await detects(
          'dependencies:\n  flutter:\n    sdk: flutter\n',
          flutter: 'false',
        ),
        isFalse,
        reason: 'an explicit false overrides detection',
      );
      expect(
        await detects(null, flutter: 'true'),
        isTrue,
        reason: 'an explicit true needs no manifest',
      );
    });

    test('the guard exports the detection step as is_flutter', () {
      final guard =
          (workflow['jobs'] as Map<Object?, Object?>)['guard']
              as Map<Object?, Object?>;
      expect(
        (guard['outputs'] as Map<Object?, Object?>)['is_flutter'],
        r'${{ steps.sdk.outputs.is_flutter }}',
        reason:
            'every sweeping job reads this output: a null keeps the Dart '
            'step running and the Flutter step off for a Flutter caller',
      );
    });
  });
  group('hosted certification evidence', () {
    List<Map<Object?, Object?>> stepsOf(String job) {
      final jobs = workflow['jobs'] as Map<Object?, Object?>;
      final steps =
          (jobs[job] as Map<Object?, Object?>)['steps'] as List<Object?>;
      return steps.cast<Map<Object?, Object?>>();
    }

    test('the status is posted after the aggregate, never before it', () {
      final names = stepsOf('aggregate')
          .map((Map<Object?, Object?> step) => '${step['name']}')
          .toList();
      final gradeAt = names.indexWhere(
        (String name) => name.startsWith('Grade every shard'),
      );
      final evidenceAt = names.indexWhere(
        (String name) => name.startsWith('Record the full-scope'),
      );
      expect(gradeAt, greaterThanOrEqualTo(0));
      expect(
        evidenceAt,
        greaterThan(gradeAt),
        reason: 'the status IS the verdict: it cannot be written before it',
      );
      final step = stepsOf('aggregate')[evidenceAt];
      expect(
        '${step['if']}',
        allOf(contains('success()'), contains('inputs.certify')),
        reason: 'a failed or unrequested aggregate certifies nothing',
      );
      final script = step['run'] as String;
      expect(script, contains('mutation/certification'));
      expect(script, contains('scope=full'));
      expect(script, contains('complete=true'));
      expect(script, contains(r'head=$head'));
      expect(script, contains('gh api -X POST'));
    });

    test('the aggregate forwards the kill rate and the Record step reports real values', () async {
      final steps = stepsOf('aggregate');
      final grade = steps.singleWhere(
        (step) => '${step['name']}'.startsWith('Grade every shard'),
      );
      final script = grade['run'] as String;
      expect(script, contains(r'--min-kill-rate "$MIN_KILL_RATE"'));
      expect(script, contains('--json'));
      expect(script, contains('aggregate-verdict.json'));
      expect(script, contains('tee'));
      expect(
        '${grade['env']}',
        contains(r'MIN_KILL_RATE: ${{ inputs.min-kill-rate }}'),
        reason: 'the aggregate must forward the caller kill rate',
      );
      final evidence = steps.singleWhere(
        (step) => '${step['name']}'.startsWith('Record the full-scope'),
      );
      final evidenceScript = evidence['run'] as String;
      expect(evidenceScript, contains('.shardCount'));
      expect(evidenceScript, contains('.expectedShards'));
      expect(evidenceScript, contains('.killRate'));
      expect(
        evidenceScript,
        isNot(contains('kill=100')),
        reason: 'the certification must report the real kill rate',
      );

      // dynamic: the Record step posts the values from aggregate-verdict.json
      final dir = Directory.systemTemp.createTempSync('workflow_aggregate_');
      addTearDown(() => dir.deleteSync(recursive: true));
      Process.runSync('git', <String>[
        'init',
        '-q',
      ], workingDirectory: dir.path);
      File('${dir.path}/fixture').writeAsStringSync('fixture\n');
      Process.runSync('git', <String>[
        'add',
        'fixture',
      ], workingDirectory: dir.path);
      Process.runSync('git', <String>[
        '-c',
        'user.email=t@t',
        '-c',
        'user.name=t',
        'commit',
        '-qm',
        'fixture',
      ], workingDirectory: dir.path);
      File('${dir.path}/aggregate-verdict.json').writeAsStringSync(
        '{"shardCount":3,"expectedShards":6,"killRate":87,"minKillRate":100}',
      );
      final bin = Directory('${dir.path}/bin')..createSync();
      final apiLog = File('${dir.path}/api.log');
      File('${bin.path}/gh').writeAsStringSync(r'''#!/bin/bash
printf '%s\n' "$*" >> "$API_LOG"
''');
      Process.runSync('chmod', <String>['+x', '${bin.path}/gh']);
      final result = await Process.run(
        'bash',
        <String>['-c', evidence['run'] as String],
        workingDirectory: dir.path,
        environment: <String, String>{
          ...Platform.environment,
          'PATH': '${bin.path}:${Platform.environment['PATH']}',
          'API_LOG': apiLog.path,
          'GITHUB_REPOSITORY': 'arrrrny/zuraffa_mutation_gate',
        },
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      final posted = apiLog.readAsStringSync();
      expect(
        posted,
        contains('description=scope=full shards=3/6 kill=87 head='),
        reason: 'the status must report the real shard/kill values',
      );
      expect(posted, contains('complete=true'));
    });
  });

  group('reusable-certification.yml', () {
    late String certificationSource;
    late Map<Object?, Object?> certification;
    late Map<Object?, Object?> certificationInputs;
    late Map<Object?, Object?> certificationJobs;

    setUpAll(() async {
      final root = await _packageRoot();
      certificationSource = File(
        '$root/.github/workflows/reusable-certification.yml',
      ).readAsStringSync();
      certification = loadYaml(certificationSource) as Map<Object?, Object?>;
      final call =
          (certification['on'] ?? certification[true]) as Map<Object?, Object?>;
      certificationInputs =
          (call['workflow_call'] as Map<Object?, Object?>)['inputs']
              as Map<Object?, Object?>;
      certificationJobs = certification['jobs'] as Map<Object?, Object?>;
    });

    List<Map<Object?, Object?>> stepsOf(String job) =>
        ((certificationJobs[job] as Map<Object?, Object?>)['steps']
                as List<Object?>)
            .cast<Map<Object?, Object?>>();

    test('is a workflow_call over the three certification modes', () {
      expect(
        certificationInputs.keys,
        containsAll(<String>[
          'mode',
          'shards',
          'max-age-hours',
          'unit-command',
          'coverage-command',
        ]),
      );
      expect(
        (certificationInputs['mode'] as Map<Object?, Object?>)['default'],
        'changed',
      );
      expect(
        (certificationInputs['max-age-hours']
            as Map<Object?, Object?>)['default'],
        24,
      );
      final guard = stepsOf('guard')
          .singleWhere((Map<Object?, Object?> step) => step['id'] == 'mode');
      final script = guard['run'] as String;
      for (final mode in <String>['changed', 'post-merge', 'daily']) {
        expect(script, contains(mode));
      }
    });

    Future<bool> detects(
      String? manifest, {
      String flutter = 'auto',
      String sdk = 'dart',
      Map<String, String> extra = const <String, String>{},
    }) async {
      final detect = stepsOf('guard')
          .where((Map<Object?, Object?> step) => step['id'] == 'sdk')
          .toList();
      expect(detect, hasLength(1), reason: 'guard carries one detection step');
      final script = detect.single['run'] as String;
      final dir = await Directory.systemTemp.createTemp('certification_sdk_');
      addTearDown(() => dir.delete(recursive: true));
      if (manifest != null) {
        File('${dir.path}/pubspec.yaml').writeAsStringSync(manifest);
      }
      for (final MapEntry<String, String> file in extra.entries) {
        File('${dir.path}/${file.key}')
          ..createSync(recursive: true)
          ..writeAsStringSync(file.value);
      }
      final output = File('${dir.path}/github-output')..writeAsStringSync('');
      final result = await Process.run(
        'bash',
        <String>['-c', script],
        workingDirectory: dir.path,
        environment: <String, String>{
          'FLUTTER_INPUT': flutter,
          'SDK': sdk,
          'GITHUB_OUTPUT': output.path,
        },
      );
      expect(result.exitCode, 0, reason: 'detection failed: ${result.stderr}');
      final lines = output
          .readAsLinesSync()
          .where((String line) => line.startsWith('is_flutter='))
          .toList();
      expect(lines, hasLength(1), reason: 'one is_flutter output');
      return lines.single.substring('is_flutter='.length) == 'true';
    }

    test('the guard detects Flutter from the caller manifest', () async {
      final guard = certificationJobs['guard'] as Map<Object?, Object?>;
      expect(
        (guard['outputs'] as Map<Object?, Object?>)['is_flutter'],
        r'${{ steps.sdk.outputs.is_flutter }}',
        reason: 'unit and decide read this output instead of inputs.sdk',
      );
      expect(
        await detects('environment:\n  sdk: ^3.13.0\n'),
        isFalse,
        reason: 'a pure-Dart caller keeps the Dart SDK',
      );
      expect(
        await detects('dependencies:\n  flutter:\n    sdk: flutter\n'),
        isTrue,
        reason: 'a Flutter dependency cannot resolve under standalone Dart',
      );
      expect(
        await detects(
          'environment:\n  sdk: ^3.13.0\nworkspace:\n  - packages/plugin\n',
          extra: <String, String>{
            'packages/plugin/pubspec.yaml':
                'environment:\n  flutter: ">=3.50.0"\n',
          },
        ),
        isTrue,
        reason:
            'an environment.flutter federated plugin resolves from the '
            'root, so it needs Flutter even when the root is pure Dart',
      );
      expect(
        await detects('environment:\n  sdk: ^3.13.0\n', sdk: 'flutter'),
        isTrue,
        reason: 'sdk: flutter stays a forcing hint for an automatic decision',
      );
      expect(
        await detects(null, flutter: 'true'),
        isTrue,
        reason: 'an explicit true needs no manifest',
      );
      expect(
        await detects(
          'dependencies:\n  flutter:\n    sdk: flutter\n',
          flutter: 'false',
        ),
        isFalse,
        reason: 'an explicit false overrides detection',
      );
    });

    test('the certification mirrors the mutation detection', () {
      String detection(String script) {
        final match = RegExp(
          r'''detects_flutter\(\) \{.*?\n\s*' "\$1"\n\s*\}''',
          dotAll: true,
        ).firstMatch(script);
        expect(match, isNotNull, reason: 'no detects_flutter function');
        return match!
            .group(0)!
            .split('\n')
            .map((String line) => line.trim())
            .join('\n');
      }

      final mutationGuard =
          ((workflow['jobs'] as Map<Object?, Object?>)['guard']
              as Map<Object?, Object?>);
      final mutationSdk =
          ((mutationGuard['steps'] as List<Object?>)
                  .cast<Map<Object?, Object?>>()
                  .singleWhere(
                    (Map<Object?, Object?> step) => step['id'] == 'sdk',
                  ))['run']
              as String;
      final certificationSdk =
          stepsOf('guard').singleWhere(
                (Map<Object?, Object?> step) => step['id'] == 'sdk',
              )['run']
              as String;
      expect(
        detection(certificationSdk),
        detection(mutationSdk),
        reason:
            'two copies of the detector drift: the certification must read '
            'the same manifests as the sweep it certifies',
      );
    });

    test('the decision reads the exact HEAD and defaults to running', () {
      final decide = (certificationJobs['decide'] as Map<Object?, Object?>);
      expect('${decide['if']}', contains("'changed'"));
      final step = stepsOf('decide')
          .singleWhere((Map<Object?, Object?> step) => step['id'] == 'decide');
      final script = step['run'] as String;
      expect(
        script,
        contains(r'commits/$GITHUB_SHA/statuses'),
        reason: 'statuses of the exact HEAD, never the branch tip by name',
      );
      expect(script, contains(r'--head "$GITHUB_SHA"'));
      expect(script, contains(r'--max-age-hours "$MAX_AGE_HOURS"'));
      expect(script, contains('certify'));
      expect(
        script,
        contains('run=true'),
        reason: 'an unreadable or failed decision certifies, never skips',
      );
      expect(script, contains(r'--github-output "$decision"'));
    });

    test('the decide step forwards min-kill-rate to certify', () {
      final step = stepsOf('decide')
          .singleWhere((Map<Object?, Object?> step) => step['id'] == 'decide');
      final env = step['env'] as Map<Object?, Object?>;
      expect(
        '${env['MIN_KILL_RATE']}',
        contains('inputs.min-kill-rate'),
        reason:
            'the decide step must bind the caller min-kill-rate so a Tier 3 '
            'repo with min-kill-rate < 100 is not certified at the 100 default',
      );
      final script = step['run'] as String;
      expect(
        script,
        contains(r'--min-kill-rate "$MIN_KILL_RATE"'),
        reason:
            'certify defaults to 100 and rejects a passing kill=90 status '
            'from a Tier 3 caller that asked for min-kill-rate 90',
      );
    });

    test('the statuses are paginated into one flat array', () async {
      final step = stepsOf('decide')
          .singleWhere((Map<Object?, Object?> step) => step['id'] == 'decide');
      final script = step['run'] as String;
      final dir = Directory.systemTemp.createTempSync('certification_pages_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final bin = Directory('${dir.path}/bin')..createSync();
      final seen = '${dir.path}/statuses-seen.json';
      final output = File('${dir.path}/github-output')..writeAsStringSync('');
      // `gh api --paginate` prints one JSON document per page; `--slurp`
      // wraps them in an outer array. Two pages, so the gate must receive
      // one flat array of two rows, never the nested pages.
      File('${bin.path}/gh').writeAsStringSync(r'''#!/bin/bash
case "$*" in
  *--paginate*--slurp*)
    printf '%s' '[[{"sha":"aaa"}],[{"sha":"bbb"}]]' ;;
  *--paginate*)
    printf '%s' '[{"sha":"aaa"}][{"sha":"bbb"}]' ;;
  *)
    echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
''');
      // The gate stub records the statuses document and the decision it wrote.
      File('${bin.path}/dart').writeAsStringSync('''
#!/bin/bash
while [ \$# -gt 0 ]; do
  case "\$1" in
    --statuses) cp "\$2" "$seen"; shift 2 ;;
    --github-output) printf 'run=false\\nreason=fresh\\n' > "\$2"; shift 2 ;;
    *) shift ;;
  esac
done
''');
      Process.runSync('chmod', <String>[
        '+x',
        '${bin.path}/gh',
        '${bin.path}/dart',
      ]);
      final result = await Process.run(
        'bash',
        <String>['-c', script],
        workingDirectory: dir.path,
        environment: <String, String>{
          ...Platform.environment,
          'PATH': '${bin.path}:${Platform.environment['PATH']}',
          'GITHUB_REPOSITORY': 'arrrrny/zuraffa_mutation_gate',
          'GITHUB_SHA': 'abcdef',
          'GITHUB_OUTPUT': output.path,
          'MAX_AGE_HOURS': '24',
          // The decide script reads MIN_KILL_RATE from the step env (the
          // workflow binds it from inputs.min-kill-rate); mirror it so the
          // stubbed run is not aborted by `set -u`.
          'MIN_KILL_RATE': '100',
        },
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        File(seen).existsSync(),
        isTrue,
        reason: 'the step never handed the gate a statuses document',
      );
      final document =
          jsonDecode(File(seen).readAsStringSync()) as List<Object?>;
      expect(document, hasLength(2), reason: 'both pages, one flat array');
      expect(output.readAsStringSync(), contains('run=false'));
    });

    test(
      'the full sweep is the certification, and changed mode is a slice',
      () {
        final mutation = certificationJobs['mutation'] as Map<Object?, Object?>;
        expect(mutation['uses'], './.github/workflows/reusable-mutation.yml');
        final passed = mutation['with'] as Map<Object?, Object?>;
        expect(
          '${passed['certify']}',
          contains("mode != 'changed'"),
          reason:
              'only a full sweep certifies; a changed slice is not evidence',
        );
        expect('${passed['mode']}', contains("'diff'"));
        expect('${passed['mode']}', contains("'sharded'"));
        expect('${passed['shards']}', contains('inputs.shards'));
        expect(
          '${mutation['if']}',
          allOf(
            contains('needs.decide.outputs.run'),
            contains("!= 'false'"),
            contains('always()'),
          ),
          reason:
              'a failed decision has no outputs, so only an explicit false '
              'may skip the sweep: the run is the safe default',
        );
        expect(
          '${mutation['needs']}',
          contains('unit'),
          reason: 'a red unit suite must not certify the HEAD',
        );
        expect('${mutation['if']}', contains('needs.unit.result'));
      },
    );

    test('unit and decide provision the SDK the guard resolved', () {
      for (final job in <String>['unit', 'decide']) {
        final uses = stepsOf(job)
            .where((Map<Object?, Object?> step) => step['uses'] != null)
            .toList();
        final dart = uses.singleWhere(
          (Map<Object?, Object?> step) =>
              '${step['uses']}'.startsWith('dart-lang/setup-dart@'),
        );
        final flutter = uses.singleWhere(
          (Map<Object?, Object?> step) =>
              '${step['uses']}'.startsWith('subosito/flutter-action@'),
        );
        expect(
          dart['if'],
          "needs.guard.outputs.is_flutter != 'true'",
          reason: '$job: Dart runs only when the caller is not Flutter',
        );
        expect(
          flutter['if'],
          "needs.guard.outputs.is_flutter == 'true'",
          reason: '$job: Flutter runs only when the caller is Flutter',
        );
        for (final action in <Map<Object?, Object?>>[dart, flutter]) {
          expect('${action['uses']}', matches(RegExp(r'@[0-9a-f]{40}$')));
        }
      }
    });

    test('post-merge runs the full unit suite and the optional coverage', () {
      final unit = certificationJobs['unit'] as Map<Object?, Object?>;
      expect('${unit['if']}', contains("'post-merge'"));
      final scripts = stepsOf('unit')
          .map((Map<Object?, Object?> step) => '${step['run']}')
          .join('\n');
      expect(scripts, contains(r'bash -c "$UNIT_COMMAND"'));
      expect(scripts, contains(r'bash -c "$COVERAGE_COMMAND"'));
    });

    test('every action is pinned to a commit', () {
      final uses = RegExp(
        r'^\s*(?:-\s+)?uses:\s*(\S+)',
        multiLine: true,
      ).allMatches(certificationSource).map((RegExpMatch m) => m.group(1)!);
      var count = 0;
      for (final action in uses) {
        if (action.startsWith('./')) continue;
        count += 1;
        expect(action, matches(RegExp(r'@[0-9a-f]{40}$')));
      }
      expect(count, greaterThan(0));
    });
  });
}

/// The package root, resolved from the package URI rather than the process
/// working directory.
Future<String> _packageRoot() async {
  final resolved = await Isolate.resolvePackageUri(
    Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
  );
  return Directory(resolved!.toFilePath()).parent.parent.path;
}
