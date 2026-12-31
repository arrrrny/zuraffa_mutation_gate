import 'mutation_grade.dart';
import 'mutation_scope.dart';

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

  /// The test commands every mutant is verified against, in ladder order.
  ///
  /// `mutation_test` runs the `<command>` elements in document order and stops
  /// at the first one that fails, so this is a *sequence*: a cheap suite that
  /// kills most mutants first, then the suites the scope declares. Collapsing
  /// the ladder into one leg — which the earlier single-`command` field did —
  /// makes a survey grade a mutant against a suite that never exercises it and
  /// report it as a survivor. That is a false finding about the tests, which is
  /// the one thing a survey must never print.
  ///
  /// Each entry is emitted verbatim on its own line: `mutation_test` runs a
  /// `<command>` through a shell, so a command containing a newline would be
  /// executed as several, bogus, commands.
  final List<String> commands;

  MutationSurvey({
    required Iterable<String> files,
    required Iterable<String> commands,
  }) : files = List<String>.unmodifiable(files.toSet().toList()..sort()),
       commands = List<String>.unmodifiable(commands.toList()) {
    for (final command in this.commands) {
      if (command.contains('\n') || command.contains('\r')) {
        throw ArgumentError.value(
          command,
          'commands',
          'commands must not contain newline characters',
        );
      }
    }
  }

  /// The manifest this survey sweeps.
  ///
  /// Every interpolated value is XML-escaped: a file path may carry `&`, and a
  /// command is shell text that routinely carries `<`, `>` or `&` (`2>&1`,
  /// `a < b`). Raw interpolation wrote a manifest `mutation_test` rejects, so
  /// the survey died before grading anything.
  String get manifest =>
      '<mutations version="1.2">\n'
      '  <files>\n'
      '${files.map((String file) => '    <file>${MutationScope.escapeText(file)}</file>\n').join()}'
      '  </files>\n'
      '  <commands>\n'
      '${commands.map((String command) => '    <command group="test">${MutationScope.escapeText(command)}</command>\n').join()}'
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
