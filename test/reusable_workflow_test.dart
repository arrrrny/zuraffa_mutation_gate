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
      ]),
    );
    expect((inputs['mode'] as Map<Object?, Object?>)['default'], 'diff');
  });

  test('permissions are explicit and minimal', () {
    final permissions = workflow['permissions'] as Map<Object?, Object?>;
    expect(permissions, <Object?, Object?>{'contents': 'read'});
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

  test('the sharded path aggregates its artifacts', () {
    expect(source, contains('--aggregate-shards'));
    expect(source, contains('--expect-head'));
  });

  test('the diff and shard paths restore the tree they mutate', () {
    expect(
      RegExp('tree-guard --restore').allMatches(source).length,
      2,
      reason: 'one restore per sweeping job',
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
                  input: '--fail-fast-tests; printf INJECTED >&2',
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
          'environment:\n  sdk: ^3.13.0\nworkspace:\n  - "packages/quoted"\n',
          extra: <String, String>{
            'packages/quoted/pubspec.yaml':
                'dependencies:\n  flutter_test:\n    sdk: flutter\n',
          },
        ),
        isTrue,
        reason: 'a quoted workspace entry names the same member',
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
}

/// The package root, resolved from the package URI rather than the process
/// working directory.
Future<String> _packageRoot() async {
  final resolved = await Isolate.resolvePackageUri(
    Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
  );
  return Directory(resolved!.toFilePath()).parent.parent.path;
}
