part of '../mutation_scope.dart';

/// One `<exclude><regex>` entry from a scope manifest.
final class ScopeExclusion {
  final String pattern;

  /// `dotAll="true"` maps the pattern onto a multi-line mutant.
  final bool dotAll;

  /// Why the proof exists: the equivalent-mutant argument.
  ///
  /// Carried as an attribute so the argument lives beside the regex it
  /// justifies instead of in a commit message nobody reads when the proof
  /// goes inert. `mutation_test` ignores the attribute.
  final String reason;

  /// Who owns re-deriving the proof when it stops covering anything.
  final String owner;

  const ScopeExclusion({
    required this.pattern,
    this.dotAll = false,
    this.reason = '',
    this.owner = '',
  });

  RegExp compile() => RegExp(pattern, dotAll: dotAll);

  @override
  String toString() {
    final base = dotAll ? '$pattern (dotAll)' : pattern;
    return <String>[
      base,
      if (reason.isNotEmpty) 'reason: $reason',
      if (owner.isNotEmpty) 'owner: $owner',
    ].join(' — ');
  }
}

/// Rewrites [pattern] matches in the non-markup view of [original], splicing
/// the ORIGINAL text at the masked offsets so comments/CDATA are never rewritten.
String replaceMasked(
  String original,
  RegExp pattern,
  String Function(Match match) replacement,
) {
  final masked = maskedNonMarkup(original);
  final buffer = StringBuffer();
  var last = 0;
  for (final match in pattern.allMatches(masked)) {
    buffer
      ..write(original.substring(last, match.start))
      ..write(replacement(match));
    last = match.end;
  }
  buffer.write(original.substring(last));
  return buffer.toString();
}

/// The unanchored regex source for [glob], shared by `<include>` globs and
/// the `<exclude><file>`/`<directory>` entries `mutation_test` also reads as
/// globs.
String _globBody(String glob) {
  final normalized = MutationScope.normalizePath(glob.trim());
  final buffer = StringBuffer();
  var i = 0;
  while (i < normalized.length) {
    if (normalized.startsWith('**/', i)) {
      buffer.write('(?:.+/)?');
      i += 3;
    } else if (normalized.startsWith('**', i)) {
      buffer.write('.*');
      i += 2;
    } else {
      final char = normalized[i];
      if (char == '*') {
        buffer.write('[^/]*');
      } else if (char == '?') {
        buffer.write('[^/]');
      } else {
        buffer.write(RegExp.escape(char));
      }
      i += 1;
    }
  }
  return buffer.toString();
}
