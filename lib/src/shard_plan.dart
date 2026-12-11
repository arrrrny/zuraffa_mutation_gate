import 'mutation_scope.dart';

/// A deterministic partition of one repo's mutation scope into `count` slices.
///
/// Every repo runs the same model: the manifest names the files, the plan
/// assigns each of them to exactly one shard, and the union of the shards is
/// the scope — no file swept twice, none dropped. Mass-weighted assignment is
/// the default when weights are known, because an index partition (`k % n`)
/// is blind to a 400-mutant file sharing a shard with a 4-mutant one.
final class ShardPlan {
  /// The shards, each a sorted list of repo-relative file paths.
  final List<List<String>> shards;

  const ShardPlan(this.shards);

  int get count => shards.length;

  /// Every assigned file, sorted, for the "union == scope" assertion.
  List<String> get assigned =>
      <String>[for (final shard in shards) ...shard]..sort();

  /// Partitions [files] into [count] shards.
  ///
  /// With [weights] the assignment is longest-processing-time: files go
  /// heaviest-first onto the currently lightest shard, so an expensive file
  /// cannot sit behind a cheap one in the same shard. Without weights it is a
  /// round-robin over the sorted list, which is deterministic and stable but
  /// says nothing about cost.
  factory ShardPlan.partition({
    required Iterable<String> files,
    required int count,
    Map<String, int> weights = const <String, int>{},
    String Function(String file)? weightKey,
  }) {
    if (count < 1) {
      throw ArgumentError.value(count, 'count', 'must be at least 1');
    }
    final sorted = files.map(MutationScope.normalizePath).toList()..sort();
    final shards = List<List<String>>.generate(count, (_) => <String>[]);
    if (sorted.isEmpty) {
      return ShardPlan(shards);
    }

    final weightOf = <String, int>{
      for (final file in sorted)
        file: weights[weightKey?.call(file) ?? file] ?? 0,
    };
    if (weightOf.values.every((int weight) => weight == 0)) {
      for (var i = 0; i < sorted.length; i++) {
        shards[i % count].add(sorted[i]);
      }
    } else {
      final byMass = <String>[...sorted]
        ..sort((String a, String b) {
          final delta = weightOf[b]! - weightOf[a]!;
          return delta != 0 ? delta : a.compareTo(b);
        });
      final load = List<int>.filled(count, 0);
      for (final file in byMass) {
        // Lightest shard first; ties break by FEWEST FILES, then by index.
        //
        // The tie-break is load-bearing, not cosmetic: a zero-weight file adds
        // no load, so a search that only compares load keeps returning the same
        // shard for every one of them and one shard ends up carrying every
        // zero-mutant file in the scope (measured on zuraffa_core: 51 of 52
        // files on shard 1 with a sparse weights table).
        var lightest = 0;
        for (var i = 1; i < count; i++) {
          final lighter = load[i] < load[lightest];
          final tiedWithFewerFiles =
              load[i] == load[lightest] &&
              shards[i].length < shards[lightest].length;
          if (lighter || tiedWithFewerFiles) lightest = i;
        }
        shards[lightest].add(file);
        load[lightest] += weightOf[file]!;
      }
    }

    for (final shard in shards) {
      shard.sort();
    }
    return ShardPlan(shards);
  }

  /// The manifest a single shard runs against: the repo's own document with
  /// only this shard's `<file>` entries.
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
    final keep = shards[shardIndex].toSet();
    final raw = scope.rawSource;
    if (raw != null) {
      final filtered = raw.replaceAllMapped(
        RegExp(r'[ \t]*<file>([^<]*)</file>[ \t]*\n?'),
        (Match match) =>
            keep.contains((match.group(1) ?? '').trim()) ? match.group(0)! : '',
      );
      // A manifest that predates the schema attribute still sweeps, but the
      // emitted copy declares what it is: the same document, pinned to 1.2.
      final pinned = filtered.replaceFirstMapped(
        RegExp(r'<mutations(?![^>]*\bversion=)'),
        (Match _) => '<mutations version="1.2"',
      );
      final emitted = commandTimeout == null
          ? pinned
          : withCommandTimeout(pinned, commandTimeout);
      return _wellFormedComments(emitted);
    }
    final buffer = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<mutations version="1.2">')
      ..writeln('  <files>');
    for (final file in shards[shardIndex]) {
      buffer.writeln('    <file>$file</file>');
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
  static String withCommandTimeout(String xml, int seconds) =>
      xml.replaceAllMapped(RegExp(r'<command\b[^>]*>'), (Match match) {
        final element = match.group(0)!;
        final existing = RegExp(r'\btimeout="[^"]*"');
        if (existing.hasMatch(element)) {
          return element.replaceFirst(existing, 'timeout="$seconds"');
        }
        return element.replaceFirst('<command', '<command timeout="$seconds"');
      });

  /// Makes every XML comment in [xml] legal, keeping its text.
  ///
  /// `mutation_test` accepts comments XML forbids: the scope documents options
  /// as `--strict`, `--measure-weights`, `--command-timeout`, and `--` may not
  /// appear inside a comment body. `package:xml` parses it anyway, which is
  /// exactly why the emitted shard config looked fine while `xmllint` and every
  /// other conforming parser reject it. A comment body may also not END with
  /// `-`, since the closing delimiter would read as `--->`. The repo's own
  /// scope file is never touched; only the emitted copy is rewritten.
  static String _wellFormedComments(String xml) =>
      xml.replaceAllMapped(RegExp(r'<!--([\s\S]*?)-->'), (Match match) {
        var body = match
            .group(1)!
            .replaceAllMapped(
              RegExp(r'-{2,}'),
              (Match run) => run.group(0)!.split('').join(' '),
            );
        if (body.endsWith('-')) {
          body = '$body ';
        }
        return '<!--$body-->';
      });

  static String _escapeXml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}
