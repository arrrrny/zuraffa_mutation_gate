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
///
/// A mutant is not always one line: `mutation_test` matches a whole region and
/// enforces a `<lines>` whitelist against both ends of it. One
/// `# mutant-span <path> <start> <end>` row therefore records the farthest line
/// each mutant starting at `<start>` reaches, so a split never cuts a range
/// boundary through a mutant: the two shards either side would each reject it
/// (one by its start, one by its end) and it would be swept by neither.
final class MutationWeights {
  /// Weight per repo-relative path; a path may repeat (later lines add).
  final Map<String, int> byPath;

  /// Mutant count per source line, keyed by repo-relative path.
  ///
  /// Absent for a file the census wrote no detail for, and empty entirely for
  /// a table written before the rows existed.
  final Map<String, Map<int, int>> linesByPath;

  /// The farthest line reached by a mutant starting at a line, per path.
  ///
  /// Every census start line carries one row, even a single-line mutant
  /// (`end == start`), so a table with per-line rows but no span rows is a
  /// census written before spans existed: the plan refuses to split it rather
  /// than guess that every mutant is one line.
  final Map<String, Map<int, int>> spansByPath;

  const MutationWeights(
    this.byPath, [
    this.linesByPath = const <String, Map<int, int>>{},
    this.spansByPath = const <String, Map<int, int>>{},
  ]);

  static const String header = '# Mutant-mass weights for zmutation_gate';

  /// The prefix of one per-line row: `# mutant-line <path> <line> <count>`.
  static const String linePrefix = '# mutant-line';

  /// The prefix of one span row: `# mutant-span <path> <start> <end>`.
  static const String spanPrefix = '# mutant-span';

  /// Parses a weights file. `#` lines and blank lines are comments, except a
  /// `# mutant-line` row, which records per-line mass.
  ///
  /// A line that is not `<path> <int>` throws [FormatException]: a silently
  /// ignored weight line would quietly reintroduce the imbalance the file
  /// exists to prevent.
  factory MutationWeights.parse(String source) {
    final byPath = <String, int>{};
    final linesByPath = <String, Map<int, int>>{};
    final spansByPath = <String, Map<int, int>>{};
    final lines = source.split('\n');
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index].trim();
      if (line.isEmpty) {
        continue;
      }
      if (line.startsWith(spanPrefix)) {
        _parseSpanRow(line, index + 1, spansByPath);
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
    return MutationWeights(byPath, linesByPath, spansByPath);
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

  /// Reads one `# mutant-span <path> <start> <end>` row into [out].
  ///
  /// Parsed from the right, like the per-line rows. A span shorter than its
  /// start line is refused: it would let the plan cut through the mutant it is
  /// supposed to protect.
  static void _parseSpanRow(
    String row,
    int number,
    Map<String, Map<int, int>> out,
  ) {
    final rest = row.substring(spanPrefix.length).trim();
    final endAt = rest.lastIndexOf(' ');
    final startAt = endAt < 0 ? -1 : rest.lastIndexOf(' ', endAt - 1);
    final start = startAt < 0
        ? null
        : int.tryParse(rest.substring(startAt + 1, endAt).trim());
    final end = endAt < 0 ? null : int.tryParse(rest.substring(endAt + 1));
    final path = startAt < 0
        ? ''
        : MutationScope.normalizePath(rest.substring(0, startAt).trim());
    if (startAt < 0 ||
        start == null ||
        start < 1 ||
        end == null ||
        end < start) {
      throw FormatException(
        'weights line $number is not '
        '"$spanPrefix <path> <start> <end>": $row',
      );
    }
    final perStart = out.putIfAbsent(path, () => <int, int>{});
    final known = perStart[start];
    if (known == null || end > known) perStart[start] = end;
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
    final spanned = spansByPath.keys.toList()..sort();
    for (final path in spanned) {
      final perStart = spansByPath[path]!;
      final starts = perStart.keys.toList()..sort();
      for (final start in starts) {
        buffer.writeln('$spanPrefix $path $start ${perStart[start]}');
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
    // A span is a maximum, not a count: two runs of the same mutant must not
    // add up to a line it never reaches, but the farther one wins.
    final spans = <String, Map<int, int>>{
      for (final entry in spansByPath.entries)
        entry.key: Map<int, int>.of(entry.value),
    };
    for (final entry in other.spansByPath.entries) {
      final target = spans.putIfAbsent(entry.key, () => <int, int>{});
      for (final span in entry.value.entries) {
        final known = target[span.key];
        if (known == null || span.value > known) target[span.key] = span.value;
      }
    }
    return MutationWeights(
      <String, int>{
        ...byPath,
        for (final entry in other.byPath.entries)
          entry.key: (byPath[entry.key] ?? 0) + entry.value,
      },
      lines,
      spans,
    );
  }
}
