import 'dart:math';

import 'mutation_scope.dart';

/// One unit of a shard: a file, or a line range of one.
///
/// A file heavier than the per-shard budget cannot be assigned whole without
/// one shard carrying its entire mutant mass past the job timeout, and no
/// shard count or weights table divides a single file. The plan therefore
/// divides such a file into ranges. [begin]/[end] are the manifest's
/// `<lines>` whitelist, 1-based and inclusive; a whole-file unit leaves both
/// null and emits the plain `<file>` entry.
final class ShardUnit {
  /// The repo-relative file this unit sweeps.
  final String file;

  /// Mutants this unit carries.
  final int mass;

  /// First line of the assigned range, when the unit is a range.
  final int? begin;

  /// Last line of the assigned range, inclusive, when the unit is a range.
  final int? end;

  const ShardUnit(this.file, this.mass, {this.begin, this.end});

  bool get isRange => begin != null;

  /// `file` alone, or `file lines begin-end` for a range.
  String get label => isRange ? '$file lines $begin-$end' : file;
}

/// A deterministic partition of one repo's mutation scope into `count` slices.
///
/// Every repo runs the same model: the manifest names the files, the plan
/// assigns each of them to exactly one shard, and the union of the shards is
/// the scope — no file swept twice, none dropped. Mass-weighted assignment is
/// the default when weights are known, because an index partition (`k % n`)
/// is blind to a 400-mutant file sharing a shard with a 4-mutant one.
///
/// A file heavier than a budget is the one thing whole-file assignment cannot
/// express: it is divided into [ShardUnit] line ranges instead, and the same
/// union rule then holds at the mutant level (the ranges are disjoint and
/// cover the file).
final class ShardPlan {
  /// The shards, each a sorted list of units.
  final List<List<ShardUnit>> units;

  const ShardPlan(this.units);

  int get count => units.length;

  /// The files each shard sweeps, deduplicated and sorted.
  ///
  /// A split file is listed by every shard that owns a range of it: the
  /// downstream union check is a set union over the shards' file lists, and
  /// disjoint mutant ranges of one file are not a file swept twice.
  List<List<String>> get shards => <List<String>>[
    for (final shard in units)
      <String>{for (final unit in shard) unit.file}.toList()..sort(),
  ];

  /// Every assigned file, sorted, for the "union == scope" assertion.
  List<String> get assigned => <String>{
    for (final shard in units)
      for (final unit in shard) unit.file,
  }.toList()..sort();

  /// Partitions [files] into [count] shards.
  ///
  /// With [weights] the assignment is longest-processing-time: files go
  /// heaviest-first onto the currently lightest shard, so an expensive file
  /// cannot sit behind a cheap one in the same shard. Without weights it is a
  /// round-robin over the sorted list, which is deterministic and stable but
  /// says nothing about cost.
  ///
  /// With [budget] the partition becomes a packing with a per-shard capacity:
  /// a file heavier than the budget is divided into line-range units using
  /// [lineWeights] (the per-line census) and [lineSpans] (how far each mutant
  /// reaches), and the plan refuses to be built when a shard would still
  /// exceed the budget. Without [budget] nothing changes, so an existing plan
  /// is byte-identical.
  factory ShardPlan.partition({
    required Iterable<String> files,
    required int count,
    Map<String, int> weights = const <String, int>{},
    Map<String, Map<int, int>> lineWeights = const <String, Map<int, int>>{},
    Map<String, Map<int, int>> lineSpans = const <String, Map<int, int>>{},
    int? budget,
    String Function(String file)? weightKey,
  }) {
    if (count < 1) {
      throw ArgumentError.value(count, 'count', 'must be at least 1');
    }
    if (budget != null && budget < 1) {
      throw ArgumentError.value(budget, 'budget', 'must be at least 1');
    }
    final sorted = files.map(MutationScope.normalizePath).toList()..sort();
    final shards = List<List<ShardUnit>>.generate(count, (_) => <ShardUnit>[]);
    if (sorted.isEmpty) {
      return ShardPlan(shards);
    }

    String keyOf(String file) => weightKey?.call(file) ?? file;
    final weightOf = <String, int>{
      for (final file in sorted) file: weights[keyOf(file)] ?? 0,
    };
    // A budget over an all-zero table caps nothing: every file fits, no file is
    // divided, and the plan is the plain round-robin. A cap the user asked for
    // and silently did not get is worse than a refusal.
    if (budget != null && weightOf.values.every((int weight) => weight == 0)) {
      throw FormatException(
        '--shard-budget needs a mass table, and every file resolved to 0 '
        'mutants: pass --weights <file>, or run --measure-weights first',
      );
    }
    if (budget == null && weightOf.values.every((int weight) => weight == 0)) {
      for (var i = 0; i < sorted.length; i++) {
        shards[i % count].add(ShardUnit(sorted[i], 0));
      }
      return ShardPlan(_sorted(shards));
    }

    final lineMassOf = <String, Map<int, int>>{
      for (final file in sorted)
        file: lineWeights[keyOf(file)] ?? const <int, int>{},
    };
    final lineSpanOf = <String, Map<int, int>>{
      for (final file in sorted)
        file: lineSpans[keyOf(file)] ?? const <int, int>{},
    };
    final queue = <ShardUnit>[];
    for (final file in sorted) {
      queue.addAll(
        budget == null
            ? <ShardUnit>[ShardUnit(file, weightOf[file]!)]
            : _divide(
                file,
                weightOf[file]!,
                lineMassOf[file]!,
                lineSpanOf[file]!,
                budget,
              ),
      );
    }
    queue.sort((ShardUnit a, ShardUnit b) {
      final delta = b.mass - a.mass;
      if (delta != 0) return delta;
      final byFile = a.file.compareTo(b.file);
      if (byFile != 0) return byFile;
      return (a.begin ?? 0).compareTo(b.begin ?? 0);
    });

    final load = List<int>.filled(count, 0);
    for (final unit in queue) {
      // Lightest shard first; ties break by FEWEST UNITS, then by index.
      //
      // The tie-break is load-bearing, not cosmetic: a zero-weight file adds
      // no load, so a search that only compares load keeps returning the same
      // shard for every one of them and one shard ends up carrying every
      // zero-mutant file in the scope (measured on zuraffa_core: 51 of 52
      // files on shard 1 with a sparse weights table).
      var lightest = 0;
      for (var i = 1; i < count; i++) {
        final lighter = load[i] < load[lightest];
        final tiedWithFewer =
            load[i] == load[lightest] &&
            shards[i].length < shards[lightest].length;
        if (lighter || tiedWithFewer) lightest = i;
      }
      shards[lightest].add(unit);
      load[lightest] += unit.mass;
    }
    if (budget != null && load.any((int carried) => carried > budget)) {
      // LPT is a heuristic: it can overshoot a budget a different packing
      // meets (units 9, 8, 7, 6 under 15: LPT loads 9+7 on one shard, while
      // {9, 6} and {8, 7} both fit). Retry with best-fit decreasing before
      // declaring the budget unsatisfiable.
      final packed = _packWithin(queue, count, budget);
      if (packed != null) {
        return ShardPlan(_sorted(packed));
      }
      final over = load.indexWhere((int carried) => carried > budget);
      throw FormatException(
        'the greedy packing overshot: shard $over would carry ${load[over]} '
        'mutants, above the budget $budget: raise --shard-budget or the shard '
        'count',
      );
    }
    return ShardPlan(_sorted(shards));
  }

  /// Best-fit decreasing over [queue] with a per-shard capacity, or null when
  /// no shard can take a unit.
  ///
  /// The retry behind a failed LPT: it prefers the fullest shard the unit
  /// still fits in, which is the classic way to close a bin the LPT opened
  /// needlessly. Deterministic: [queue] is sorted, ties go to the lower index.
  static List<List<ShardUnit>>? _packWithin(
    List<ShardUnit> queue,
    int count,
    int budget,
  ) {
    final packed = List<List<ShardUnit>>.generate(count, (_) => <ShardUnit>[]);
    final load = List<int>.filled(count, 0);
    for (final unit in queue) {
      var best = -1;
      for (var i = 0; i < count; i++) {
        if (load[i] + unit.mass > budget) continue;
        if (best < 0 || load[i] > load[best]) best = i;
      }
      if (best < 0) return null;
      packed[best].add(unit);
      load[best] += unit.mass;
    }
    return packed;
  }

  /// One file's units under [budget]: the whole file when it fits, otherwise
  /// contiguous line ranges whose measured mass never exceeds the budget.
  ///
  /// A range boundary is only placed where no mutant crosses it: the emitted
  /// `<lines>` whitelist is checked against a match's start AND end, so a
  /// mutant starting on the last line of one range and ending in the next is
  /// rejected by both and swept by neither. [lineSpans] is the census of how
  /// far each mutant starting at a line reaches; a file with none is refused,
  /// because assuming one line each is exactly the silent loss this guards.
  ///
  /// Fails closed on every way the split can be a lie: no per-line mass to
  /// split by, a per-line table that disagrees with the file's total, one line
  /// carrying more mutants than the budget (a line cannot be divided), or no
  /// segmentation that keeps every range within the budget without cutting a
  /// span.
  static List<ShardUnit> _divide(
    String file,
    int mass,
    Map<int, int> lineMass,
    Map<int, int> lineSpans,
    int budget,
  ) {
    if (mass <= budget) {
      return <ShardUnit>[ShardUnit(file, mass)];
    }
    if (lineMass.isEmpty) {
      throw FormatException(
        '$file carries $mass mutants, above the shard budget $budget, and the '
        'weights table records no per-line mass for it: re-run '
        '--measure-weights',
      );
    }
    final total = lineMass.values.fold<int>(0, (int sum, int n) => sum + n);
    if (total != mass) {
      throw FormatException(
        '$file is recorded as $mass mutants but its per-line rows sum to '
        '$total: re-run --measure-weights',
      );
    }
    if (lineSpans.isEmpty) {
      throw FormatException(
        '$file carries $mass mutants, above the shard budget $budget, and the '
        'weights table records no mutant spans for it: re-run '
        '--measure-weights',
      );
    }
    final lines = lineMass.keys.toList()..sort();
    for (final line in lines) {
      final count = lineMass[line]!;
      if (count > budget) {
        throw FormatException(
          '$file:$line carries $count mutants, above the shard budget '
          '$budget: a line cannot be split',
        );
      }
    }
    // Prefix mass over the census lines, so one range's mass is a subtraction.
    final prefix = <int>[0];
    for (final line in lines) {
      prefix.add(prefix.last + lineMass[line]!);
    }
    // cumReach[j] is the furthest any mutant starting at or before lines[j]
    // reaches. A boundary after lines[j] is clean only when that reach is
    // before the next census line lines[j + 1]; when it lands strictly
    // between lines[j] and lines[j + 1] the range still closes, at
    // end == max(lines[j], reach), so no mutant straddles the cut.
    final cumReach = List<int>.filled(lines.length, 0);
    var reach = 0;
    for (var j = 0; j < lines.length; j++) {
      final end = lineSpans[lines[j]] ?? lines[j];
      if (end > reach) reach = end;
      cumReach[j] = reach;
    }
    // reachable[j]: lines[0..j-1] segment into valid ranges. The window of
    // starts that fit the budget only moves forward, so one pass suffices,
    // and a DP (not a greedy cut) finds a segmentation when one exists.
    final reachable = List<bool>.filled(lines.length + 1, false);
    final previous = List<int>.filled(lines.length + 1, 0);
    reachable[0] = true;
    final starts = <int>[];
    var head = 0;
    var lowest = 0;
    for (var j = 1; j <= lines.length; j++) {
      if (reachable[j - 1]) starts.add(j - 1);
      while (lowest < j && prefix[j] - prefix[lowest] > budget) {
        lowest++;
      }
      while (head < starts.length && starts[head] < lowest) {
        head++;
      }
      // Close the range after lines[j - 1] only when nothing reaches past
      // lines[j] (the next census line); the range then ends at the last
      // census line or the furthest reach, never mid-mutant.
      final canEnd = j == lines.length || cumReach[j - 1] < lines[j];
      if (canEnd && head < starts.length) {
        reachable[j] = true;
        // The earliest start: the longest range, so the fewest units. Any
        // reachable start keeps the segmentation feasible; this one reads best.
        previous[j] = starts[head];
      }
    }
    if (!reachable[lines.length]) {
      throw FormatException(
        '$file cannot be divided under the shard budget $budget without '
        'cutting a multi-line mutant: raise --shard-budget or the shard count',
      );
    }
    // A mutant on the last census line can reach past it: the last range
    // carries that tail, or the whitelist would reject the mutant.
    var tail = lines.last;
    for (final end in lineSpans.values) {
      if (end > tail) tail = end;
    }
    final units = <ShardUnit>[];
    var j = lines.length;
    while (j > 0) {
      final i = previous[j];
      units.add(
        ShardUnit(
          file,
          prefix[j] - prefix[i],
          begin: lines[i],
          end: j == lines.length ? tail : max(lines[j - 1], cumReach[j - 1]),
        ),
      );
      j = i;
    }
    return units.reversed.toList();
  }

  static List<List<ShardUnit>> _sorted(List<List<ShardUnit>> shards) {
    for (final shard in shards) {
      shard.sort((ShardUnit a, ShardUnit b) {
        final byFile = a.file.compareTo(b.file);
        if (byFile != 0) return byFile;
        return (a.begin ?? 0).compareTo(b.begin ?? 0);
      });
    }
    return shards;
  }

  /// The manifest a single shard runs against: the repo's own document with
  /// only this shard's entries.
  ///
  /// A whole-file unit keeps its entry verbatim; a split file becomes ONE
  /// `<file>` entry carrying every range this shard owns as a `<lines begin
  /// end/>` child. The whitelist is the union of those ranges, so a mutant
  /// whose start and end fall in two ranges of the same shard still matches;
  /// one `<file>` per range would give each range its own whitelist and reject
  /// it twice.
  ///
  /// Filtering the verbatim source (rather than re-rendering the parsed model)
  /// is what keeps the sweep runnable: `mutation_test` needs the manifest's
  /// `<commands>` block, its version attribute and its comments, and a gate
  /// that dropped them would hand CI a config that sweeps nothing.
  String emitConfig({
    required MutationScope scope,
    required int shardIndex,
    int? commandTimeout,
  }) {
    if (shardIndex < 0 || shardIndex >= count) {
      throw ArgumentError.value(
        shardIndex,
        'shardIndex',
        'must be within 0..${count - 1}',
      );
    }
    final units = this.units[shardIndex];
    final whole = <String>{
      for (final unit in units)
        if (!unit.isRange) unit.file,
    };
    final ranges = <String, List<ShardUnit>>{};
    for (final unit in units) {
      if (unit.isRange) {
        ranges.putIfAbsent(unit.file, () => <ShardUnit>[]).add(unit);
      }
    }
    final raw = scope.rawSource;
    if (raw != null) {
      final filtered = MutationScope.rewriteFileEntries(raw, (
        String path,
        String entry,
      ) {
        if (whole.contains(path)) return entry;
        final assigned = ranges[path];
        if (assigned == null) return null;
        final whitelist = assigned
            .map(
              (ShardUnit unit) =>
                  '<lines begin="${unit.begin}" end="${unit.end}"/>',
            )
            .join();
        return '<file>${MutationScope.escapeText(path)}$whitelist</file>';
      });
      // A manifest that predates the schema attribute still sweeps, but the
      // emitted copy declares what it is: the same document, pinned to 1.2.
      // The pin runs on the masked view and splices the original, so a
      // `<mutations>` inside a comment or CDATA is not re-pinned.
      final masked = maskedNonMarkup(filtered);
      final buffer = StringBuffer();
      var last = 0;
      var done = 0;
      for (final match in RegExp(
        r'<mutations(?![^>]*\bversion=)',
      ).allMatches(masked)) {
        if (done >= 1) break;
        buffer.write(filtered.substring(last, match.start));
        buffer.write('<mutations version="1.2"');
        last = match.end;
        done += 1;
      }
      buffer.write(filtered.substring(last));
      final pinned = buffer.toString();
      final emitted = commandTimeout == null
          ? pinned
          : withCommandTimeout(pinned, commandTimeout);
      return wellFormedComments(emitted);
    }
    final buffer = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<mutations version="1.2">')
      ..writeln('  <files>');
    final byFile = <String, List<ShardUnit>>{};
    for (final unit in units) {
      byFile.putIfAbsent(unit.file, () => <ShardUnit>[]).add(unit);
    }
    for (final entry in byFile.entries) {
      final whitelist = entry.value
          .where((ShardUnit unit) => unit.isRange)
          .map(
            (ShardUnit unit) =>
                '<lines begin="${unit.begin}" end="${unit.end}"/>',
          )
          .join();
      buffer.writeln(
        '    <file>${MutationScope.escapeText(entry.key)}$whitelist</file>',
      );
    }
    buffer.writeln('  </files>');
    if (scope.exclusions.isNotEmpty) {
      buffer.writeln('  <exclude>');
      for (final exclusion in scope.exclusions) {
        final dotAll = exclusion.dotAll ? ' dotAll="true"' : '';
        buffer.writeln(
          '    <regex pattern="${_escapeXml(exclusion.pattern)}"$dotAll/>',
        );
      }
      buffer.writeln('  </exclude>');
    }
    buffer.writeln('</mutations>');
    return buffer.toString();
  }

  /// Rewrites every `<command>` element's `timeout` attribute on an emitted
  /// manifest, leaving the source scope file untouched.
  ///
  /// The scope's own `timeout` stays authoritative by default; this only runs
  /// when a caller asks for a different bound, which a machine running several
  /// sweeps at once needs because one mutant under contention is not one mutant
  /// on an idle box. `<commands>` is not matched: `d` and `s` are both word
  /// characters, so `<command\b` cannot reach the container element.
  static String withCommandTimeout(String xml, int seconds) {
    final masked = maskedNonMarkup(xml);
    final buffer = StringBuffer();
    var last = 0;
    for (final match in RegExp(r'<command\b[^>]*>').allMatches(masked)) {
      buffer.write(xml.substring(last, match.start));
      final element = match.group(0)!;
      final existing = RegExp(r'\btimeout="[^"]*"');
      buffer.write(
        existing.hasMatch(element)
            ? element.replaceFirst(existing, 'timeout="$seconds"')
            : element.replaceFirst('<command', '<command timeout="$seconds"'),
      );
      last = match.end;
    }
    buffer.write(xml.substring(last));
    return buffer.toString();
  }

  static String _escapeXml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}
