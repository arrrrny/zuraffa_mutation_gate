import 'mutation_grade.dart';

/// A one-off sweep over a subset of the scope: "which mutants survive in these
/// files, and what does each one change?"
///
/// The gate answers a yes/no question over the whole scope. Answering the
/// follow-up — the one that turns a red shard into a diff — used to mean
/// hand-editing a manifest, running `mutation_test`, and reading the xunit
/// report's failure bodies. That loop is identical in every repo, so it lives
/// here with the rest of the model rather than in a shell script per checkout.
///
/// A survey is deliberately not a gate: it grades nothing, it needs no report,
/// and it never partitions. Its verdict is the survivor list.
final class MutationSurvey {
  /// Sources to probe, spelled the way the scope manifest spells them.
  ///
  /// Deduplicated and sorted, so the emitted manifest and the report order are
  /// deterministic for the same input.
  final List<String> files;

  /// The test command every mutant is verified against.
  ///
  /// Emitted verbatim on ONE line: `mutation_test` runs a `<command>` through a
  /// shell, so a second line is executed as a second, bogus command.
  final String command;

  MutationSurvey({required Iterable<String> files, required this.command})
    : files = List<String>.unmodifiable(files.toSet().toList()..sort());

  /// The manifest this survey sweeps.
  String get manifest =>
      '<mutations version="1.2">\n'
      '  <files>\n'
      '${files.map((String file) => '    <file>$file</file>\n').join()}'
      '  </files>\n'
      '  <commands>\n'
      '    <command group="test">$command</command>\n'
      '  </commands>\n'
      '</mutations>\n';

  /// One line per survivor: its location, its mutator, and the two texts that
  /// say what changed.
  List<String> render(MutationGrade grade) => <String>[
    for (final MutantResult survivor in grade.survivors) renderOne(survivor),
  ];

  /// `file:line  mutator` plus an indented `was:`/`now:` pair when the report
  /// carried them.
  ///
  /// `mutation_test` writes the original and mutated source into the failure
  /// body, not into an attribute, so this is a text read of that body. A body
  /// that names neither (an error rather than a survival) renders as the
  /// location alone — never as an empty `was:` that reads like a real answer.
  static String renderOne(MutantResult mutant) {
    final buffer = StringBuffer('  ${mutant.location}  ${mutant.mutator}');
    final was = _squash(_between(mutant.detail, 'Original line:', 'Mutation:'));
    final now = _squash(_after(mutant.detail, 'Mutation:'));
    if (was.isNotEmpty) buffer.write('\n    was: $was');
    if (now.isNotEmpty) buffer.write('\n    now: $now');
    return buffer.toString();
  }

  static String _between(String text, String from, String to) {
    final start = text.indexOf(from);
    if (start < 0) return '';
    final body = text.substring(start + from.length);
    final end = body.indexOf(to);
    return end < 0 ? body : body.substring(0, end);
  }

  static String _after(String text, String from) {
    final start = text.indexOf(from);
    return start < 0 ? '' : text.substring(start + from.length);
  }

  static String _squash(String text) => text
      .split(RegExp(r'\s+'))
      .where((String part) => part.isNotEmpty)
      .join(' ');
}
