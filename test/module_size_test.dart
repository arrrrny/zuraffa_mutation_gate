import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

/// No module grows back into a monolith.
///
/// `gate_command.dart` was 2,066 lines before issue #23: one class holding the
/// CLI parser, every subcommand handler and the working-tree guard, and more
/// than half the package's mutant mass. The handlers now live in named part
/// modules under `lib/src/gate_command/`, and this ceiling is what keeps the
/// next feature from quietly re-merging them: a pull request that pushes any
/// one source past it fails here, in the package's own suite, rather than
/// weeks later when one file owns most of the sweep again.
const int moduleLineCeiling = 600;

/// The subcommand modules the split must keep separate.
const List<String> handlerModules = <String>[
  'run_command',
  'shard_plan',
  'aggregate',
  'survey',
  'measure_weights',
  'packages',
];

void main() {
  group('module size', () {
    late String root;

    setUpAll(() async => root = await _packageRoot());

    test('no hand-written source exceeds $moduleLineCeiling lines', () {
      final oversized = <String, int>{};
      for (final path in _dartSources('lib/src', root: root)) {
        // Generated `*.zorphy.dart` parts are emitted by the zorphy builder, not
        // hand-written; the repo convention (see
        // mutation_scope_inventory_test.dart) excludes them from scope and size
        // checks, and the generated contract tests cover them.
        if (path.endsWith('.zorphy.dart')) continue;
        final count = File('$root/$path').readAsLinesSync().length;
        if (count > moduleLineCeiling) oversized[path] = count;
      }
      expect(
        oversized,
        isEmpty,
        reason:
            'these modules are over the $moduleLineCeiling-line ceiling: '
            '${oversized.entries.map((MapEntry<String, int> e) => '${e.key} (${e.value})').join(', ')} '
            '— split the responsibility instead of growing the file',
      );
    });

    test('the CLI is a thin library over its subcommand modules', () {
      final source = File('$root/lib/src/gate_command.dart').readAsStringSync();
      for (final module in handlerModules) {
        expect(
          source,
          contains("part 'gate_command/$module.dart';"),
          reason: '$module.dart is not part of the CLI library',
        );
      }
    });
  });
}

/// Every `.dart` source under [relative], repo-relative and sorted.
/// Excludes generated files (`.zorphy.dart`, `.g.dart`) since the ceiling
/// applies to hand-written sources only.
List<String> _dartSources(String relative, {required String root}) =>
    Directory('$root/$relative')
        .listSync(recursive: true)
        .whereType<File>()
        .map((File f) => f.path.replaceFirst('$root/', ''))
        .where(
          (String path) =>
              path.endsWith('.dart') &&
              !path.endsWith('.zorphy.dart') &&
              !path.endsWith('.g.dart'),
        )
        .toList()
      ..sort();

/// The package root, resolved from the package URI rather than the process
/// working directory (`dart test` suites share one process-wide cwd).
Future<String> _packageRoot() async {
  final resolved = await Isolate.resolvePackageUri(
    Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
  );
  return Directory(resolved!.toFilePath()).parent.parent.path;
}
