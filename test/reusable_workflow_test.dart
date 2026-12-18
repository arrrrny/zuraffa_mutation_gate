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
