import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

/// The committed partition table must describe the committed scope.
///
/// `mutation-weights.txt` is the mutant mass each scoped file contributes, and
/// `--emit-shard-config` fills slices from it. Nothing about that is self-
/// correcting in a way a human would notice: a file added to `mutation-scope.xml`
/// without a row here sweeps with mass **0**, so it lands in whichever slice has
/// room — usually the last — and the shard that owns it is the one that finishes
/// last. A table row for a file no longer in the scope is dead weight that makes
/// the partition look balanced while it is not.
///
/// This is the census check, cheap: it reads two text files. Re-measure with
/// `bash scripts/mutation_gate.sh --measure-weights mutation-weights.txt`.
void main() {
  group('mutation-weights.txt describes exactly the scope', () {
    late String root;

    setUpAll(() async => root = await _packageRoot());

    test('every scoped file has a measured mass, and every row names a scoped file', () {
      final scope = File('$root/mutation-scope.xml');
      final weights = File('$root/mutation-weights.txt');
      expect(
        scope.existsSync(),
        isTrue,
        reason: 'mutation-scope.xml is missing',
      );
      expect(
        weights.existsSync(),
        isTrue,
        reason:
            'mutation-weights.txt is missing — the shards partition by it, and '
            'without it they fall back to file counts',
      );

      final scoped = _entries(scope.readAsStringSync(), 'file');
      expect(scoped, isNotEmpty, reason: 'the scope lists no files');

      final table = <String, int>{};
      for (final line in weights.readAsStringSync().split('\n')) {
        final trimmed = line.trim();
        if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
        final parts = trimmed.split(RegExp(r'\s+'));
        if (parts.length < 2) continue;
        table[parts.first] = int.tryParse(parts[1]) ?? 0;
      }
      expect(table, isNotEmpty, reason: 'the weights table lists no rows');

      final unmeasured = scoped.where(
        (String path) => !table.containsKey(path),
      );
      expect(
        unmeasured,
        isEmpty,
        reason:
            'these scoped files sweep with mass 0 (re-measure the table):\n'
            '${unmeasured.join('\n')}',
      );

      final stale = table.keys.where((String path) => !scoped.contains(path));
      expect(
        stale,
        isEmpty,
        reason:
            'these table rows name files the scope no longer judges (re-measure '
            'the table):\n${stale.join('\n')}',
      );
    });
  });
}

/// The text of every `<tag>…</tag>` in [xml], trimmed.
List<String> _entries(String xml, String tag) {
  final matches = RegExp('<$tag>([^<]*)</$tag>').allMatches(xml);
  return matches.map((RegExpMatch m) => m.group(1)!.trim()).toList()..sort();
}

/// The package root, resolved from the package URI rather than the process
/// working directory.
///
/// `dart test` runs suites concurrently and `Directory.current` is process-wide:
/// `gate_command_test.dart` points it at a throwaway project to exercise
/// `--root`, which is legitimate for that test and lethal for any sibling that
/// reads `mutation-scope.xml` by relative path. Resolving the root once here makes
/// these tests immune to it.
Future<String> _packageRoot() async {
  final resolved = await Isolate.resolvePackageUri(
    Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
  );
  // .../lib/zuraffa_mutation_gate.dart -> .../lib -> the package root.
  return Directory(resolved!.toFilePath()).parent.parent.path;
}
