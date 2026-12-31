/// The declared mutation exclusions, and the probes that justify them.
///
/// A repo that keeps this list in its own adapter gets an unbounded, un-ratcheted
/// queue: zorphy's `EXCLUDES` array names nine emission files that no manifest
/// lists, nothing measures and nothing schedules, while the ratchet works the
/// manifested backlog down in measured batches. The exclusion is a real thing —
/// a file whose sweep never returns cannot be graded — but the *claim* is what
/// needs evidence, so it lives here with a probe behind every row.
library;

/// One file declared out of the sweep, with the reason it cannot run inside one.
final class MutationExclusion {
  const MutationExclusion({required this.path, required this.reason});

  /// The repo-relative path.
  final String path;

  /// Why this file cannot be swept. Never empty: an unreasoned exclusion is an
  /// opinion, and this registry only stores measurements and the reason for them.
  final String reason;
}

/// What probing one exclusion concluded.
enum ExclusionVerdict {
  /// The sweep finished with zero survivors: the file is graded, not excluded,
  /// and the probe promotes it into the manifest.
  promotable('promotable'),

  /// The sweep finished and mutants survived: the exclusion stands, and now
  /// carries the counts behind it.
  excluded('excluded'),

  /// The sweep hit the wall-clock cap: "it does not finish" is now evidence.
  timeout('timeout'),

  /// `mutation_test` produced no report: the probe was inconclusive, and the
  /// next probe knows it.
  noReport('no-report');

  const ExclusionVerdict(this.wire);

  /// The stable token the ledger stores.
  final String wire;

  /// The verdict [wire] names, or null when it names none of them.
  static ExclusionVerdict? parse(String wire) {
    for (final verdict in values) {
      if (verdict.wire == wire) return verdict;
    }
    return null;
  }
}

/// One recorded probe of one exclusion.
final class ExclusionProbe {
  const ExclusionProbe({
    required this.path,
    required this.verdict,
    required this.mutants,
    required this.survivors,
    required this.seconds,
  });

  /// The path probed.
  final String path;

  /// What the probe concluded.
  final ExclusionVerdict verdict;

  /// Mutants the census counted in the file.
  final int mutants;

  /// Mutants no test killed.
  final int survivors;

  /// How long the sweep took, so the next batch can be sized by it.
  final int seconds;
}

/// How a registry or a ledger failed to parse.
final class ExclusionViolation {
  const ExclusionViolation({required this.line, required this.message});

  /// The 1-based line number.
  final int line;

  /// What is wrong with it.
  final String message;
}

/// The two files, parsed.
final class Exclusions {
  const Exclusions({
    required this.entries,
    required this.violations,
    required this.probes,
  });

  /// The declared exclusions, in registry order.
  final List<MutationExclusion> entries;

  /// Every reason this registry cannot be trusted as written. A non-empty list
  /// is a configuration error: a corrupt or unreasoned list must never be read
  /// as "nothing is excluded".
  final List<ExclusionViolation> violations;

  /// The last probe recorded for each path.
  final Map<String, ExclusionProbe> probes;

  /// The declared paths no probe has measured yet, in registry order — the
  /// number `--budget` bounds.
  List<String> get unprobed => <String>[
    for (final entry in entries)
      if (!probes.containsKey(entry.path)) entry.path,
  ];

  /// Probe rows that name a path the registry no longer declares.
  List<String> get ghostProbes => <String>[
    for (final path in probes.keys)
      if (!entries.any((MutationExclusion e) => e.path == path)) path,
  ]..sort();
}

/// Parses `mutation-exclusions.txt`.
///
/// One `<path><TAB><reason>` per line; `#` starts a comment line. A row without
/// a path or without a reason is a violation, never a silent skip: the failure
/// this registry exists to stop is an exemption nobody can account for.
Exclusions parseExclusions(String registry, String ledger) {
  final entries = <MutationExclusion>[];
  final violations = <ExclusionViolation>[];
  final seen = <String>{};
  final lines = registry.split('\n');
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
    final tab = line.indexOf('\t');
    final path = tab < 0 ? line.trim() : line.substring(0, tab).trim();
    final reason = tab < 0 ? '' : line.substring(tab + 1).trim();
    if (reason.isEmpty) {
      violations.add(
        ExclusionViolation(
          line: index + 1,
          message:
              '$path has no reason — an unreasoned exclusion is an opinion',
        ),
      );
      continue;
    }
    if (!seen.add(path)) {
      violations.add(
        ExclusionViolation(line: index + 1, message: '$path is declared twice'),
      );
      continue;
    }
    entries.add(MutationExclusion(path: path, reason: reason));
  }
  return Exclusions(
    entries: entries,
    violations: violations,
    probes: parseExclusionProbes(ledger, violations),
  );
}

/// Parses `mutation-exclusion-probes.txt`, one row per probe:
/// `path`, `verdict`, `mutants`, `survivors`, `seconds`, tab-separated. The last
/// row for a path wins, so a ledger only ever grows by appending.
Map<String, ExclusionProbe> parseExclusionProbes(
  String ledger,
  List<ExclusionViolation> violations,
) {
  final probes = <String, ExclusionProbe>{};
  final lines = ledger.split('\n');
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
    final cells = line.split('\t').map((String cell) => cell.trim()).toList();
    if (cells.length != 5) {
      violations.add(
        ExclusionViolation(
          line: index + 1,
          message:
              'a probe row needs 5 tab-separated cells, found ${cells.length}',
        ),
      );
      continue;
    }
    final verdict = ExclusionVerdict.parse(cells[1]);
    final mutants = _parseNonNegativeDecimal(cells[2]);
    final survivors = _parseNonNegativeDecimal(cells[3]);
    final seconds = _parseNonNegativeDecimal(cells[4]);
    if (verdict == null ||
        mutants == null ||
        survivors == null ||
        seconds == null) {
      violations.add(
        ExclusionViolation(
          line: index + 1,
          message: '${cells[0]}: unreadable verdict or counts',
        ),
      );
      continue;
    }
    probes[cells[0]] = ExclusionProbe(
      path: cells[0],
      verdict: verdict,
      mutants: mutants,
      survivors: survivors,
      seconds: seconds,
    );
  }
  return probes;
}

final RegExp _nonNegativeDecimal = RegExp(r'^[0-9]+$');

int? _parseNonNegativeDecimal(String cell) =>
    _nonNegativeDecimal.hasMatch(cell) ? int.tryParse(cell) : null;

/// Renders the ledger row for [probe].
String renderProbe(ExclusionProbe probe) =>
    '${probe.path}\t${probe.verdict.wire}\t${probe.mutants}'
    '\t${probe.survivors}\t${probe.seconds}';
