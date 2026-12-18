import 'mutation_scope.dart';

/// The mutant-mass manifest: how many mutants each scoped file contributes.
///
/// Splitting a scope evenly by *file count* is what makes a shard hit a wall
/// clock limit while a sibling finishes early; splitting it by measured mass is
/// what keeps the shards within one another's shadow. The file is line
/// oriented so a CI step can append to it without a parser:
///
/// ```text
/// # Mutant-mass weights for zmutation_gate
/// lib/src/durable/wal/zfa_wal_journal.dart 412
/// lib/src/runtime/state/async_slice.dart 37
/// ```
///
/// A file can still be heavier than one shard's budget, and a whole file is
/// indivisible in the partition. The census therefore also records where its
/// mutants sit, one `# mutant-line <path> <line> <count>` row per source line.
/// The rows are comments to every reader that predates them (an older gate, the
/// scope inventory check), so the table stays backward compatible while a
/// budget-aware plan can divide one file's mass exactly.
final class MutationWeights {
  /// Weight per repo-relative path; a path may repeat (later lines add).
  final Map<String, int> byPath;

  /// Mutant count per source line, keyed by repo-relative path.
  ///
  /// Absent for a file the census wrote no detail for, and empty entirely for
  /// a table written before the rows existed.
  final Map<String, Map<int, int>> linesByPath;

  const MutationWeights(
    this.byPath, [
    this.linesByPath = const <String, Map<int, int>>{},
  ]);

  static const String header = '# Mutant-mass weights for zmutation_gate';

  /// The prefix of one per-line row: `# mutant-line <path> <line> <count>`.
  static const String linePrefix = '# mutant-line';

  /// Parses a weights file. `#` lines and blank lines are comments, except a
  /// `# mutant-line` row, which records per-line mass.
  ///
  /// A line that is not `<path> <int>` throws [FormatException]: a silently
  /// ignored weight line would quietly reintroduce the imbalance the file
  /// exists to prevent.
  factory MutationWeights.parse(String source) {
    final byPath = <String, int>{};
    final linesByPath = <String, Map<int, int>>{};
    final lines = source.split('\n');
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index].trim();
      if (line.isEmpty) {
        continue;
      }
      if (line.startsWith(linePrefix)) {
        _parseLineRow(line, index + 1, linesByPath);
        continue;
      }
      if (line.startsWith('#')) {
        continue;
      }
      final separator = line.lastIndexOf(' ');
      // `lastIndexOf` answers -1 when there is no space; a trimmed line can
      // never carry one at index 0, so the only negative is "no separator".
      if (separator < 0) {
        throw FormatException(
          'weights line ${index + 1} is not "<path> <count>": $line',
        );
      }
      final path = MutationScope.normalizePath(line.substring(0, separator));
      final count = int.tryParse(line.substring(separator + 1).trim());
      if (count == null || count < 0) {
        throw FormatException(
          'weights line ${index + 1} has a non-numeric mass: $line',
        );
      }
      byPath[path] = (byPath[path] ?? 0) + count;
    }
    return MutationWeights(byPath, linesByPath);
  }

  /// Reads one `# mutant-line <path> <line> <count>` row into [out].
  ///
  /// Parsed from the right so a path carrying a space still resolves, the same
  /// way the main rows are split.
  static void _parseLineRow(
    String row,
    int number,
    Map<String, Map<int, int>> out,
  ) {
    final rest = row.substring(linePrefix.length).trim();
    final countAt = rest.lastIndexOf(' ');
    final lineAt = countAt < 0 ? -1 : rest.lastIndexOf(' ', countAt - 1);
    final lineNumber = lineAt < 0
        ? null
        : int.tryParse(rest.substring(lineAt + 1, countAt).trim());
    final count = countAt < 0
        ? null
        : int.tryParse(rest.substring(countAt + 1));
    final path = lineAt < 0
        ? ''
        : MutationScope.normalizePath(rest.substring(0, lineAt).trim());
    if (lineAt < 0 ||
        lineNumber == null ||
        lineNumber < 1 ||
        count == null ||
        count < 0) {
      throw FormatException(
        'weights line $number is not '
        '"$linePrefix <path> <line> <count>": $row',
      );
    }
    final perLine = out.putIfAbsent(path, () => <int, int>{});
    perLine[lineNumber] = (perLine[lineNumber] ?? 0) + count;
  }

  /// The canonical text form, sorted, so two runs produce identical bytes.
  String encode() {
    final paths = byPath.keys.toList()..sort();
    final buffer = StringBuffer()
      ..writeln(header)
      ..writeln('# <repo-relative path> <mutant count>');
    for (final path in paths) {
      buffer.writeln('$path ${byPath[path]}');
    }
    final detailed = linesByPath.keys.toList()..sort();
    for (final path in detailed) {
      final perLine = linesByPath[path]!;
      final lines = perLine.keys.toList()..sort();
      for (final line in lines) {
        buffer.writeln('$linePrefix $path $line ${perLine[line]}');
      }
    }
    return buffer.toString();
  }

  MutationWeights merged(MutationWeights other) {
    final lines = <String, Map<int, int>>{
      for (final entry in linesByPath.entries)
        entry.key: Map<int, int>.of(entry.value),
    };
    for (final entry in other.linesByPath.entries) {
      final target = lines.putIfAbsent(entry.key, () => <int, int>{});
      for (final line in entry.value.entries) {
        target[line.key] = (target[line.key] ?? 0) + line.value;
      }
    }
    return MutationWeights(<String, int>{
      ...byPath,
      for (final entry in other.byPath.entries)
        entry.key: (byPath[entry.key] ?? 0) + entry.value,
    }, lines);
  }
}
