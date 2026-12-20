part of '../gate_command.dart';

extension _GateCommandSync on GateCommand {
  /// `zmutation_gate sync`: reconcile a manifest with the tree.
  ///
  ///     zmutation_gate sync [--workspace] [--dry-run]
  ///
  /// Adds hand-written sources the manifest does not name yet, prunes entries
  /// whose file is gone (a ghost sweeps nothing and reports green over an empty
  /// slice), and surfaces exclusions that no longer mask anything. Everything
  /// else in the document -- comments, commands, package blocks -- is carried
  /// through byte for byte, and a manifest already in sync is not rewritten.
  Future<int> _sync(ArgResults command, ArgResults global, String root) async {
    if (command.flag('workflow')) {
      _syncCallerWorkflows(
        root: root,
        workspace: command.flag('workspace'),
        dryRun: command.flag('dry-run'),
      );
    }
    final configPath = global.option('config')!;
    final manifestFile = File(_rooted(root, configPath));
    if (!manifestFile.existsSync()) {
      return _usage('no manifest at $configPath');
    }
    final source = manifestFile.readAsStringSync();
    final MutationScope scope;
    try {
      scope = MutationScope.parse(source);
    } on FormatException catch (error) {
      return _usage('$configPath: ${error.message}');
    }

    final discovered = _autoScopeFiles(
      root: root,
      workspace: command.flag('workspace'),
    );
    final existing = <String>[
      for (final entry in scope.explicitFiles)
        MutationScope.normalizePath(entry),
    ];
    final known = existing.toSet();
    final onDisk = <String>{
      for (final entry in known)
        if (File(_rooted(root, entry)).existsSync()) entry,
    };
    final ghosts = <String>[
      for (final entry in known)
        if (!onDisk.contains(entry)) entry,
    ]..sort();
    final added = <String>[
      for (final file in discovered)
        if (!known.contains(file)) file,
    ]..sort();

    final inert = scope.inertExclusions(<String, String>{
      for (final entry in onDisk)
        entry: File(_rooted(root, entry)).readAsStringSync(),
    });
    for (final exclusion in inert) {
      log(
        'mutation_gate: sync: inert exclusion (masks nothing now): $exclusion',
      );
    }

    if (added.isEmpty && ghosts.isEmpty) {
      log(
        'mutation_gate: sync: $configPath is in sync (${known.length} entries)',
      );
      return 0;
    }
    if (command.flag('dry-run')) {
      log(
        'mutation_gate: sync: would add ${added.length} and prune '
        '${ghosts.length} entr(y/ies) in $configPath',
      );
      for (final file in added) {
        log('    + $file');
      }
      for (final file in ghosts) {
        log('    - $file');
      }
      return 0;
    }

    final String updated;
    try {
      updated = _syncManifest(source, added: added, ghosts: ghosts);
    } on FormatException catch (error) {
      return _usage('$configPath: ${error.message}');
    }
    manifestFile.writeAsStringSync(updated);
    log(
      'mutation_gate: sync: ${added.length} added, ${ghosts.length} pruned '
      '-> $configPath',
    );
    if (File(_rooted(root, 'mutation-weights.txt')).existsSync()) {
      log(
        'mutation_gate: sync: mutation-weights.txt exists -- re-measure it so '
        'the table describes the new scope',
      );
    }
    return 0;
  }
}

/// Reconciles the canonical caller workflows with what the tree carries.
///
/// The PR caller and the post-merge/daily certification caller are shipped
/// artifacts too: a hand-edited or missing one silently drops a whole lane
/// (a repo with no certification caller never certifies its merges), so the
/// canonical bytes are the contract and this rewrites anything else.
extension _GateCommandSyncWorkflows on GateCommand {
  void _syncCallerWorkflows({
    required String root,
    required bool workspace,
    required bool dryRun,
  }) {
    final expected = <String, String>{
      '.github/workflows/mutation.yml': _callerWorkflow(workspace: workspace),
      '.github/workflows/mutation-certification.yml':
          _certificationCallerWorkflow(),
    };
    for (final MapEntry<String, String> entry in expected.entries) {
      final file = File(_rooted(root, entry.key));
      if (file.existsSync() && file.readAsStringSync() == entry.value) {
        log('mutation_gate: sync: ${entry.key} is canonical');
        continue;
      }
      if (dryRun) {
        log('mutation_gate: sync: would write ${entry.key}');
        continue;
      }
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
      log('mutation_gate: sync: wrote ${entry.key}');
    }
  }
}

/// [source] with [ghosts] removed from `<files>` and [added] inserted sorted.
///
/// Only the `<files>` block is rewritten: a manifest is a document with
/// comments, commands and package routing in it, and a re-render would lose
/// every one of them. Non-file lines inside the block are kept above the
/// entries.
String _syncManifest(
  String source, {
  required List<String> added,
  required List<String> ghosts,
}) {
  // The document's comments may spell XML tags (this package's own manifest
  // explains `<files>` in prose), so the block is located in a masked copy:
  // the first literal `<files>` in the raw text was inside a comment, and
  // rewriting from there swallowed the real block.
  final masked = _maskedXml(source);
  final block = RegExp(r'<files>[\s\S]*?</files>').firstMatch(masked);
  if (block == null) {
    throw const FormatException('no <files> block to sync');
  }
  // The group offsets are not exposed by Match, but the block's delimiters are
  // fixed, so the inner span is arithmetic on the whole match.
  final inner = source.substring(
    block.start + '<files>'.length,
    block.end - '</files>'.length,
  );
  final ghostSet = ghosts.toSet();
  final kept = <String>[];
  final entries = <String>{};
  var indent = '    ';
  for (final line in inner.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    final file = RegExp(r'^\s*<file>([^<]*)</file>\s*$').firstMatch(line);
    if (file == null) {
      kept.add(line);
      continue;
    }
    final entry = MutationScope.decodeText(file.group(1)!.trim());
    if (ghostSet.contains(entry)) continue;
    entries.add(entry);
    final at = line.indexOf('<file>');
    if (at > 0) indent = line.substring(0, at);
  }
  entries.addAll(added);
  final sorted = entries.toList()..sort();
  final rebuilt = <String>[
    '<files>',
    ...kept,
    for (final entry in sorted)
      '$indent<file>${MutationScope.escapeText(entry)}</file>',
    '  </files>',
  ].join('\n');
  return source.replaceRange(block.start, block.end, rebuilt);
}

/// [source] with every comment and CDATA section blanked to spaces.
///
/// The length is preserved, so a match found here is a match at the same
/// offset in the original document.
String _maskedXml(String source) {
  final buffer = StringBuffer();
  var index = 0;
  while (index < source.length) {
    final int stop;
    if (source.startsWith('<!--', index)) {
      final end = source.indexOf('-->', index + 4);
      stop = end < 0 ? source.length : end + 3;
    } else if (source.startsWith('<![CDATA[', index)) {
      final end = source.indexOf(']]>', index + 9);
      stop = end < 0 ? source.length : end + 3;
    } else {
      buffer.write(source[index]);
      index += 1;
      continue;
    }
    buffer.write(''.padRight(stop - index));
    index = stop;
  }
  return buffer.toString();
}
