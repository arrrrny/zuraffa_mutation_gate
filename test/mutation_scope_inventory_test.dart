import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// Every hand-written source is swept or declared, never neither and never both.
///
/// The gate's own gate is a widening: `mutation-scope.xml` lists the files whose
/// sweep is clean, `mutation-sweep-backlog.txt` names the rest with the
/// measurement that justifies the delay. Without this test the two lists drift in
/// the one direction nobody notices — a new `lib/src` file that appears in
/// neither, so the instrument every downstream verdict depends on grows an
/// ungraded part and no job says so.
///
/// The same shape `zorphy` and `zuraffa_codegen` enforce over their own trees.
/// The ceiling the ratchet lowers, one clean batch at a time.
///
/// `zmutation_gate ratchet` promotes backlog files into `mutation-scope.xml`
/// and rewrites this constant in the same commit. It is a ceiling, not a target:
/// the backlog may shrink below it and can never grow back over it, which is what
/// stops a promotion from being quietly undone by the next unrelated change.
const int mutationBacklogBudget = 0;

void main() {
  group('the gate is swept or declared', () {
    late String root;

    setUpAll(() async => root = await _packageRoot());

    test('every lib/src source is in exactly one of scope or backlog', () {
      final sources = _dartSources('lib/src', root: root);
      expect(sources, isNotEmpty, reason: 'no sources found under lib/src');

      final scoped = _entries(
        File('$root/mutation-scope.xml').readAsStringSync(),
      );
      final backlog = _backlogRows(File('$root/mutation-sweep-backlog.txt'));

      final both = scoped.where(backlog.contains).toList()..sort();
      expect(
        both,
        isEmpty,
        reason:
            'a swept file is never also declared as backlog:\n${both.join('\n')}',
      );

      final uncovered =
          sources
              .where(
                (String path) =>
                    !scoped.contains(path) && !backlog.contains(path),
              )
              .toList()
            ..sort();
      expect(
        uncovered,
        isEmpty,
        reason:
            'these sources are neither swept nor declared — add a clean sweep to '
            'mutation-scope.xml, or a measured row to mutation-sweep-backlog.txt:\n'
            '${uncovered.join('\n')}',
      );
    });

    test('every declared row names a real file and carries a measurement', () {
      final backlog = _backlogRows(File('$root/mutation-sweep-backlog.txt'));
      for (final path in backlog) {
        expect(
          File('$root/$path').existsSync(),
          isTrue,
          reason: 'the backlog names a file that does not exist: $path',
        );
      }
      final rows = File('$root/mutation-sweep-backlog.txt')
          .readAsLinesSync()
          .where(
            (String line) => line.trim().isNotEmpty && !line.startsWith('#'),
          )
          .toList();
      for (final row in rows) {
        expect(
          row,
          matches(RegExp(r'\t.*measured mutants?')),
          reason:
              'a backlog row is a measurement, not an opinion: "$row" names no '
              'mutant count',
        );
      }
    });

    test('the backlog never grows past the budget the ratchet lowered', () {
      final rows = _backlogRows(File('$root/mutation-sweep-backlog.txt'))
          .length;
      expect(
        rows,
        lessThanOrEqualTo(mutationBacklogBudget),
        reason:
            'the backlog is at $rows entries and the budget is '
            '$mutationBacklogBudget — a row was added without a promotion, so '
            'lower the scope instead of raising the ceiling',
      );
    });

    test('every exclusion proof still covers a scoped source', () async {
      final scope = MutationScope.parse(
        File('$root/mutation-scope.xml').readAsStringSync(),
      );
      final sources = <String, String>{
        for (final path in scope.explicitFiles)
          path: File('$root/$path').readAsStringSync(),
      };

      expect(
        scope.inertExclusions(sources),
        isEmpty,
        reason:
            'a proof that no longer matches its source masks nothing, so the '
            'mutant it was proved against is no longer excluded: re-derive or '
            'delete it',
      );
    });

    test('the weights table describes exactly the scoped files', () {
      // A scoped file with no row partitions with mass 0 and lands wherever there
      // is room — the imbalance this whole file exists to prevent.
      final scoped = _entries(
        File('$root/mutation-scope.xml').readAsStringSync(),
      );
      final table = <String>{};
      for (final line in File('$root/mutation-weights.txt').readAsLinesSync()) {
        final trimmed = line.trim();
        if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
        table.add(trimmed.split(RegExp(r'\s+')).first);
      }
      expect(table, scoped.toSet());
    });
  });

  /// The inventory entry extractor must not let non-markup `<file>` constructs
  /// mis-report the scope: a commented example, an `<exclude><file>` exclusion,
  /// a `<file>` carrying a `<lines/>` child, or an entity-encoded path.
  group('inventory entries ignore non-markup constructs', () {
    test(
      '_entries reads only real <files> entries, decoded and <lines/>-aware',
      () {
        const xml = '''
<mutations version="1.2">
  <files>
    <file>lib/src/zed.dart</file>
    <!-- <file>lib/src/commented-example.dart</file> -->
    <file>lib/src/alpha.dart</file>
    <file>lib/src/ranges.dart<lines start="1" end="5"/></file>
    <file>lib/src/a&amp;b.dart</file>
  </files>
  <exclude>
    <file>lib/src/excluded-by-exclude.dart</file>
  </exclude>
</mutations>
''';
        expect(_entries(xml), [
          'lib/src/a&b.dart',
          'lib/src/alpha.dart',
          'lib/src/ranges.dart',
          'lib/src/zed.dart',
        ]);
      },
    );
  });
}

/// Every `.dart` source under [root], repo-relative and sorted.
List<String> _dartSources(String relative, {required String root}) =>
    Directory('$root/$relative')
        .listSync(recursive: true)
        .whereType<File>()
        .map(
          (File f) => f.path.replaceAll(r'\', '/').replaceFirst('$root/', ''),
        )
        .where((String path) => path.endsWith('.dart'))
        // Generated `*.zorphy.dart` parts are emitted by the zorphy builder, not
        // hand-written, and are covered by the generated contract tests — the
        // fleet convention (zuraffa_core mutation-scope.xml). They are not
        // hand-written mutation scope, so they are not here.
        .where((String path) => !path.endsWith('.zorphy.dart'))
        .toList()
      ..sort();

List<String> _entries(String xml) =>
    MutationScope.parse(xml).explicitFiles
        .map(MutationScope.normalizePath)
        .toList()
      ..sort();

Iterable<String> _backlogRows(File file) => file
    .readAsLinesSync()
    .where((String line) => line.trim().isNotEmpty && !line.startsWith('#'))
    .map((String line) => line.split('\t').first.trim());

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
