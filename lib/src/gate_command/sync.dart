part of '../gate_command.dart';

/// The `sync` subcommand's argument surface.
///
/// It lives beside the handler that reads it, in the same part module, so the
/// CLI parser stays under its module ceiling and an option cannot drift from
/// the code that consumes it.
ArgParser _syncParser() => ArgParser()
  ..addOption(
    'ref',
    defaultsTo: 'master',
    help: 'Git tag or commit SHA to pin reusable workflow uses: refs to.',
  )
  ..addFlag(
    'workspace',
    negatable: false,
    help: 'Discover the federated packages under packages/ too.',
  )
  ..addFlag(
    'workflow',
    negatable: false,
    help:
        'Also reconcile the canonical caller workflows '
        '(.github/workflows/mutation.yml and '
        'mutation-certification.yml).',
  )
  ..addFlag(
    'dry-run',
    negatable: false,
    help: 'Print the entries that would change and write nothing.',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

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
    // The manifest is checked and parsed BEFORE any caller workflow is
    // rewritten, and the workflows are written only after the verdict: a
    // `sync --workflow` that cannot reconcile the manifest (no manifest,
    // no `<files>` block) exits 2 and must leave no workflow behind.
    final configPath = global.option('config')!;
    final ref = (command.option('ref') ?? 'master').trim();
    if (ref.isEmpty || RegExp(r'\s').hasMatch(ref)) {
      return _usage(
        '--ref needs a non-empty tag or commit SHA without whitespace',
      );
    }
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
      if (command.flag('workflow')) {
        _syncCallerWorkflows(
          root: root,
          workspace: command.flag('workspace'),
          ref: ref,
          dryRun: command.flag('dry-run'),
        );
      }
      log(
        'mutation_gate: sync: $configPath is in sync (${known.length} entries)',
      );
      return 0;
    }
    if (command.flag('dry-run')) {
      if (command.flag('workflow')) {
        _syncCallerWorkflows(
          root: root,
          workspace: command.flag('workspace'),
          ref: ref,
          dryRun: true,
        );
      }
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
    if (command.flag('workflow')) {
      _syncCallerWorkflows(
        root: root,
        workspace: command.flag('workspace'),
        ref: ref,
        dryRun: false,
      );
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
    required String ref,
    required bool dryRun,
  }) {
    final expected = <String, String>{
      '.github/workflows/mutation.yml': _callerWorkflow(
        workspace: workspace,
        ref: ref,
      ),
      '.github/workflows/mutation-certification.yml':
          _certificationCallerWorkflow(workspace: workspace, ref: ref),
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

/// [source] with [ghosts] removed from every `<files>` block and [added]
/// inserted sorted at the end of the last one.
///
/// Ghost removal goes through `MutationScope.rewriteFileEntries`, which
/// rewrites every `<files>` element (not just the first), matches entries as
/// whole elements so `<lines/>` children ride along, skips comments/CDATA, and
/// drops an entry while keeping a comment that rides on its line. Insertion
/// then appends only the entries the tree truly lacks -- the parser reads every
/// block, so nothing the manifest already names is duplicated -- sorted, at the
/// end of the last real block (located in the masked copy so a comment that
/// spells `<files>` cannot shadow it).
String _syncManifest(
  String source, {
  required List<String> added,
  required List<String> ghosts,
}) {
  final updated = MutationScope.rewriteFileEntries(source, (
    String path,
    String entry,
  ) {
    if (ghosts.contains(path)) return null;
    // Re-emit canonically (path escaped) but carry any child elements such
    // as `<lines/>` over verbatim, so they are never dropped.
    return _canonicalEntry(path, entry);
  });

  final existing = <String>{
    for (final file in MutationScope.parse(source).explicitFiles)
      MutationScope.normalizePath(file),
  };
  final missing = <String>[
    for (final file in added)
      if (!existing.contains(MutationScope.normalizePath(file))) file,
  ]..sort();
  if (missing.isEmpty) return updated;

  final masked = _maskedXml(updated);
  final opens = RegExp(r'<files\b[^>]*>')
      .allMatches(masked)
      .where((Match m) => !m.group(0)!.endsWith('/>'))
      .toList();
  if (opens.isEmpty) {
    throw const FormatException('no <files> block to sync');
  }
  final last = opens.last;
  final close = masked.indexOf('</files>', last.end);
  if (close < 0) {
    throw const FormatException('no <files> block to sync');
  }

  final innerStart = last.end;
  final inner = updated.substring(innerStart, close);
  final indent = _entryIndent(masked.substring(innerStart, close)) ?? '    ';
  final entries = missing
      .map(
        (String file) =>
            '$indent<file>${MutationScope.escapeText(file)}</file>',
      )
      .join('\n');
  final trimmed = inner.trimRight();
  final appended = trimmed.isEmpty
      ? '\n$entries\n  '
      : '$trimmed\n$entries${inner.substring(trimmed.length)}';
  return updated.replaceRange(innerStart, close, appended);
}

/// The indentation of the first `<file>` entry in [maskedInner], else null.
String? _entryIndent(String maskedInner) {
  final match = RegExp(
    r'^([ \t]*)<file>',
    multiLine: true,
  ).firstMatch(maskedInner);
  return match?.group(1);
}

/// [entry] re-emitted canonically: the path escaped, any child elements
/// (e.g. `<lines/>`) carried over verbatim so they are never dropped.
String _canonicalEntry(String path, String entry) {
  final openEnd = entry.indexOf('>');
  const close = '</file>';
  final openTag = openEnd < 0 ? '<file>' : entry.substring(0, openEnd + 1);
  final innerStart = openEnd < 0 ? 0 : openEnd + 1;
  final innerEnd = entry.lastIndexOf(close);
  final inner = entry.substring(innerStart, innerEnd);
  final childStart = inner.indexOf('<');
  final children = childStart < 0 ? '' : inner.substring(childStart);
  return '$openTag${MutationScope.escapeText(path)}$children</file>';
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
