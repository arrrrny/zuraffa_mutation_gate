part of '../gate_command.dart';

/// The manifests a delta judges when the caller names none.
///
/// The fleet's three shapes: zorphy's two packages, zuraffa_core's root
/// manifest, zuraffa_codegen's catalog / di-bootstrap manifests. Only the ones
/// present are compared.
const List<String> _deltaDefaultManifests = <String>[
  'mutation-scope.xml',
  'zorphy/mutation-scope.xml',
  'zorphy_migrator/mutation-scope.xml',
  'mutation-scope-catalog.xml',
  'mutation-scope-di-bootstrap.xml',
];

/// Does this diff change WHAT the mutation sweep judges?
///
/// The Dart twin of `scripts/mutation_scope_delta.sh`, so a consumer repo can
/// drop its forked copy:
///
///     zmutation_gate delta <base-ref> [manifest ...] [--gated-prefix <path>]...
///
/// Prints `required=true` when `base...HEAD` changes what is judged, and
/// `required=false` when it cannot. Exit 2 when the base ref is unresolvable:
/// a gate that cannot read its own diff must not answer "no".
extension _GateCommandDelta on GateCommand {
  Future<int> _delta(ArgResults command, String root) async {
    final rest = command.rest;
    if (rest.isEmpty) {
      return _usage('delta needs a <base-ref> (and optionally manifests)');
    }
    final base = rest.first;
    final manifestArgs = rest.skip(1).toList();
    final prefixes = command.multiOption('gated-prefix');

    if (!await _commitExists(base, root)) {
      stderr.writeln("mutation_scope_delta: cannot resolve base ref '$base'");
      return 2;
    }

    final changed = await _changedNames('$base...HEAD', root);
    if (changed == null) {
      stderr.writeln('mutation_scope_delta: git diff $base...HEAD failed');
      return 2;
    }

    final manifests = manifestArgs.isNotEmpty
        ? manifestArgs
        : <String>[
            for (final candidate in _deltaDefaultManifests)
              if (File(_rooted(root, candidate)).existsSync()) candidate,
          ];

    // A manifest is NOT a source: it is judged by what it lists, below.
    final prefixed = prefixes.isEmpty ? null : '^(${prefixes.join('|')})';
    final libAlternation = prefixed == null ? r'(^|/)lib/' : '${prefixed}lib/';
    // The weights table is the partition the shards are held to, not a source:
    // an edit that moves one file's mass re-plans every slice without touching
    // a mutant (issue #856). It is scoped by --gated-prefix for the same reason
    // the lib/ half is: the table a gate owns lives in that gate's tree.
    final weightsAlternation = prefixed == null
        ? r'mutation-weights\.txt$'
        : '${prefixed}mutation-weights\\.txt\$';
    final gated = RegExp(
      '$libAlternation|$weightsAlternation'
      r'|mutation-sweep-backlog\.txt$|mutation-exclusion-probes\.txt$'
      r'|scripts/mutation_(gate|test_command|tree_guard|scope_delta)\.sh$',
    );
    for (final path in changed) {
      if (gated.hasMatch(path)) {
        log('required=true');
        stderr.writeln(
          'mutation_scope_delta: a gated source, registry or gate script '
          'changed',
        );
        return 0;
      }
    }

    for (final manifest in manifests) {
      if (!changed.contains(manifest)) continue;
      final before = await _manifestAt(base, manifest, root);
      // A manifest named on the command line may have been DELETED by the diff
      // being judged: the base side already reads as absent there, and the
      // after side must answer the same way instead of throwing.
      final afterFile = File(_rooted(root, manifest));
      final after = afterFile.existsSync() ? afterFile.readAsStringSync() : '';
      final filesBefore = _sortedTagRows(before, 'file');
      final filesAfter = _sortedTagRows(after, 'file');
      if (!_sameRows(filesBefore, filesAfter)) {
        log('required=true');
        stderr.writeln(
          'mutation_scope_delta: $manifest judges a different file set',
        );
        return 0;
      }
      if (_commandsBlock(before) != _commandsBlock(after)) {
        log('required=true');
        stderr.writeln(
          'mutation_scope_delta: $manifest runs a different test command',
        );
        return 0;
      }
      stderr.writeln(
        'mutation_scope_delta: $manifest changed, but it judges the same '
        'files by the same command',
      );
    }

    log('required=false');
    return 0;
  }
}

/// Whether [ref] resolves to a commit in the checkout at [root].
///
/// Bounded like every other git call the gate makes: a wedged git (an index
/// lock, a network filesystem) must not hang the delta forever. A timeout is
/// answered "no", so the caller fails closed on exit 2.
Future<bool> _commitExists(String ref, String root) async {
  try {
    final result = await Process.run('git', <String>[
      'rev-parse',
      '--verify',
      '-q',
      '$ref^{commit}',
    ], workingDirectory: root).timeout(_gitTimeout);
    return result.exitCode == 0;
  } on TimeoutException {
    return false;
  }
}

/// The repository-relative paths [range] changed, or null when git refuses.
Future<List<String>?> _changedNames(String range, String root) async {
  final ProcessResult result;
  try {
    result = await Process.run('git', <String>[
      'diff',
      '--name-only',
      range,
    ], workingDirectory: root).timeout(_gitTimeout);
  } on TimeoutException {
    return null;
  }
  if (result.exitCode != 0) return null;
  return <String>[
    for (final line in (result.stdout as String).split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
}

/// The manifest at [ref], or the empty string when it did not exist there.
Future<String> _manifestAt(String ref, String manifest, String root) async {
  try {
    final result = await Process.run('git', <String>[
      'show',
      '$ref:$manifest',
    ], workingDirectory: root).timeout(_gitTimeout);
    return result.exitCode == 0 ? result.stdout as String : '';
  } on TimeoutException {
    return '';
  }
}

/// The `<tag>…</tag>` rows of [xml], sorted in C collation.
List<String> _sortedTagRows(String xml, String tag) {
  final rows = <String>[
    for (final match in RegExp('<$tag>[^<]*</$tag>').allMatches(xml))
      match.group(0)!,
  ];
  rows.sort();
  return rows;
}

/// The `<commands>` block of [xml], or the empty string when it has none.
String _commandsBlock(String xml) {
  final start = xml.indexOf('<commands>');
  if (start < 0) return '';
  final end = xml.indexOf('</commands>', start);
  if (end < 0) return xml.substring(start);
  return xml.substring(start, end + '</commands>'.length);
}

/// Whether two row lists are the same sequence.
bool _sameRows(List<String> before, List<String> after) {
  if (before.length != after.length) return false;
  for (var i = 0; i < before.length; i += 1) {
    if (before[i] != after[i]) return false;
  }
  return true;
}
