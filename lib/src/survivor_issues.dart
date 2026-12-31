import 'mutation_grade.dart';

/// The label every survivor issue carries, in every repo that files them.
const String survivorIssueLabel = 'mutation-survivor';

/// One issue a sweep's survivors deserve.
///
/// A survivor is a mutant no test kills. One issue per distinct survivor — not
/// per file, not per sweep — because the queue that matters is the mutants, and
/// a batch issue hides which of them is still alive (codegen filed #1144 and
/// #1145 for two mutants on the same line).
final class SurvivorIssue {
  const SurvivorIssue({
    required this.mutant,
    required this.marker,
    required this.title,
    required this.body,
  });

  /// The mutant that survived.
  final MutantResult mutant;

  /// The dedupe marker: a stable digests of the mutant, carried in the body so
  /// a nightly rerun updates its own record instead of opening a duplicate.
  final String marker;

  /// The issue title.
  final String title;

  /// The issue body, marker first so `gh issue list --json body` can find it.
  final String body;

  /// The mutant key the marker is derived from.
  String get key => mutantKey(mutant);
}

/// The mutator in canonical form: the one identity both report shapes share.
///
/// The xunit testcase repeats the line and carries the ordinal
/// (`Line12_builtin.op.leq_0`); the JSON report keeps the mutator verbatim and
/// carries neither (`builtin.op.leq`). `mutantKey` hashed the raw value, so the
/// same mutant filed from either report got a different marker and duplicated
/// its issue. Canonicalize once, here: strip the line prefix, and read an
/// ordinalless mutator as `_0` — the JSON shape's default ordinal, the same
/// mutant the xunit spells `_0`. An empty mutator stays empty: there is no
/// mutator name to give an ordinal to. The ordinal is never dropped when
/// present: `builtin.function.arg3_0` and `arg3_1` are distinct survivors.
String _canonicalMutator(String mutator) {
  final stripped = mutator.replaceFirst(RegExp(r'^Line\d+_'), '');
  return stripped.isEmpty || RegExp(r'_\d+$').hasMatch(stripped)
      ? stripped
      : '${stripped}_0';
}

/// The mutator name to show a reader, in canonical form.
///
/// `mutation_test` names a testcase `Line148_builtin.op.eq_0`: the line is
/// already in [MutantResult.location], so it is stripped here. An ordinalless
/// mutator (the JSON shape) is shown as `_0`, the same spelling the xunit
/// testcase carries, so one mutant names identically however it was reported.
/// The trailing ordinal is kept when present: two different mutants of one
/// mutator on one line (`builtin.function.arg3_0` / `arg3_1`) are distinct
/// survivors, and dropping the ordinal would file them as one.
String mutatorLabel(MutantResult mutant) => _canonicalMutator(mutant.mutator);

/// The volatile part of a timeout detail, masked so the key is stable across
/// sweeps: the elapsed seconds are wall-clock, not mutant identity. Two runs of
/// one mutant that timed out after 12 s vs 47 s are the same survivor.
String _stableDetail(String detail) => detail.replaceAll(
  RegExp(r'The test command timed out after \d+(?:\.\d+)? s'),
  'The test command timed out after <n> s',
);

/// The identity of one mutant, stable across sweeps.
///
/// The line moves when the file above it changes, and that is correct: a
/// survivor is reported at the place a reader must look. The mutator and the
/// mutated text are what make it the same mutant rather than a neighbour.
String mutantKey(MutantResult mutant) =>
    '${mutant.file}:${mutant.line ?? 0}:${_canonicalMutator(mutant.mutator)}:${_stableDetail(mutant.detail)}';

/// The dedupe marker for [mutant].
String survivorMarker(MutantResult mutant) =>
    '<!-- mutation-survivor: ${_digest64(mutantKey(mutant))} -->';

/// Every distinct survivor of [grade], as an issue to open, in a stable order.
///
/// Ordered by path, then line, then mutator: the same report always produces
/// the same list, so a rerun comments on the same issues rather than shuffling
/// them (rule 2 of the package's `AGENTS.md`).
List<SurvivorIssue> survivorIssues(
  MutationGrade grade, {
  String label = survivorIssueLabel,
}) {
  final survived = grade.mutants.where((mutant) => mutant.survived).toList()
    ..sort((a, b) {
      final byFile = a.file.compareTo(b.file);
      if (byFile != 0) return byFile;
      final byLine = (a.line ?? 0).compareTo(b.line ?? 0);
      if (byLine != 0) return byLine;
      final byMutator = _canonicalMutator(a.mutator)
          .compareTo(_canonicalMutator(b.mutator));
      if (byMutator != 0) return byMutator;
      final byDetail = _stableDetail(a.detail)
          .compareTo(_stableDetail(b.detail));
      if (byDetail != 0) return byDetail;
      return a.mutator.compareTo(b.mutator);
    });

  final seen = <String>{};
  final issues = <SurvivorIssue>[];
  for (final mutant in survived) {
    final key = mutantKey(mutant);
    if (!seen.add(key)) continue;
    issues.add(
      SurvivorIssue(
        mutant: mutant,
        marker: survivorMarker(mutant),
        title: 'mutation survivor: ${mutant.location} ${mutatorLabel(mutant)}',
        body: _body(mutant, label),
      ),
    );
  }
  return issues;
}

String _body(MutantResult mutant, String label) {
  final detail = mutant.detail.trim();
  final fence = _codeFence(detail);
  return '''
${survivorMarker(mutant)}

`${mutant.location}` — the mutant **`${mutatorLabel(mutant)}`** survived: the test
command passed with this change in place.

${detail.isEmpty ? '' : '$fence\n$detail\n$fence\n'}
A survivor is a missing assertion or a source shape that hides the change, and
never a new exemption: either assert the behaviour this mutant alters, or
reshape the code so the change cannot pass silently. Filed by the shared gate
(`zmutation_gate issues`) under the `$label` label; the marker above is its
identity, so a rerun updates this issue instead of opening another.
''';
}

/// The markdown fence that safely wraps [content]: one backtick longer than
/// the longest backtick run inside it, so a detail that itself carries a
/// code block cannot terminate the outer fence early.
String _codeFence(String content) {
  var longest = 2;
  for (final match in RegExp(r'`+').allMatches(content)) {
    final length = match.group(0)!.length;
    if (length > longest) longest = length;
  }
  return '`' * (longest + 1);
}

/// A 64-bit digests of [input], as 16 hex characters.
///
/// Two masked 32-bit FNV-1a lanes, concatenated: it has to be stable across
/// processes and machines for the same key and need no dependency to compute
/// (`crypto` is not a dependency of the gate, and adding one for a dedupe
/// marker would make every consumer resolve it).
///
/// The masking is not decoration. Dart's native int is 64-bit and signed, so a
/// single 64-bit multiply wraps negative and `toRadixString(16)` renders a
/// minus sign — a marker that changes shape depending on the input. 32-bit
/// lanes cannot leave the positive range at all.
String _digest64(String input) {
  var laneA = 0x811c9dc5;
  var laneB = 0x9e3779b9;
  for (final unit in input.codeUnits) {
    for (final byte in <int>[unit & 0xff, (unit >> 8) & 0xff]) {
      laneA = ((laneA ^ byte) * 0x01000193) & 0xffffffff;
      laneB = ((laneB ^ byte) * 0x85ebca6b) & 0xffffffff;
    }
  }
  return laneA.toRadixString(16).padLeft(8, '0') +
      laneB.toRadixString(16).padLeft(8, '0');
}
