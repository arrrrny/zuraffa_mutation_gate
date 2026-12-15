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
}

/// The package root, resolved from the package URI rather than the process
/// working directory.
Future<String> _packageRoot() async {
  final resolved = await Isolate.resolvePackageUri(
    Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
  );
  return Directory(resolved!.toFilePath()).parent.parent.path;
}
