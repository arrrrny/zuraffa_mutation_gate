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
final class MutationWeights {
  /// Weight per repo-relative path; a path may repeat (later lines add).
  final Map<String, int> byPath;

  const MutationWeights(this.byPath);

  static const String header = '# Mutant-mass weights for zmutation_gate';

  /// Parses a weights file. `#` lines and blank lines are comments.
  ///
  /// A line that is not `<path> <int>` throws [FormatException]: a silently
  /// ignored weight line would quietly reintroduce the imbalance the file
  /// exists to prevent.
  factory MutationWeights.parse(String source) {
    final byPath = <String, int>{};
    final lines = source.split('\n');
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index].trim();
      if (line.isEmpty || line.startsWith('#')) {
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
    return MutationWeights(byPath);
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
    return buffer.toString();
  }

  MutationWeights merged(MutationWeights other) =>
      MutationWeights(<String, int>{
        ...byPath,
        for (final entry in other.byPath.entries)
          entry.key: (byPath[entry.key] ?? 0) + entry.value,
      });
}
