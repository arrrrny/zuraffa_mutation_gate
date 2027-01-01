part of '../gate_command.dart';

extension _GateCommandShardPlan1 on GateCommand {
  /// The library trees a change must fall under to fire the gate.
  List<String> _gatedLibPaths(List<String> overrides) {
    final declared = _normalizeLibPaths(overrides);
    return declared.isEmpty ? <String>['lib/'] : declared;
  }
}

/// The declared trees in the form the comparisons use.
///
/// `startsWith` is a plain prefix, so an unnormalized declaration is wrong in
/// two directions: `--lib-path lib` keeps `library/l.dart`, and
/// `--lib-path ./lib/` matches nothing at all (the `./` stays in the prefix,
/// and the slice silently reports "touches no scoped file"). Both sides of
/// the gate compare against these, so normalization happens once here.
List<String> _normalizeLibPaths(List<String> paths) {
  final normalized = <String>[];
  for (final path in paths) {
    final tree = MutationScope.normalizePath(path);
    if (tree.isEmpty) continue;
    normalized.add(tree.endsWith('/') ? tree : '$tree/');
  }
  return normalized;
}

/// Whether [path] falls under one of [libPaths].
///
/// An empty declaration owns no particular tree, so nothing is filtered.
bool _underLibPaths(String path, List<String> libPaths) =>
    libPaths.isEmpty || libPaths.any(path.startsWith);

/// The bound on one git call: a wedged git must not hang the gate.
const Duration _gitTimeout = Duration(seconds: 60);

/// The ref the diff is taken against: `--changed-since` proves a changed slice
/// exactly as `--base` does, and is the local default's spelling.
String? _diffBase(ArgResults options) =>
    options.option('changed-since') ?? options.option('base');

extension _GateCommandShardPlan2 on GateCommand {
  /// `git diff --name-only merge-base(base, head)..head`, or null when git
  /// refuses the range.
  ///
  /// The range starts at the MERGE BASE, never at the base ref's tip. Two-dot
  /// against a branch tip makes the PR look like it reverted everything that
  /// landed on the base branch since it forked: a gated file the base branch
  /// changed appears in the diff even though this change never touched it, so
  /// the gate demands evidence for someone else's work. A docs-only PR open
  /// across a mainline lib change is the shape that breaks.
  ///
  /// A base that cannot be merged (no common ancestor, a shallow clone) falls
  /// back to the ref as given — the caller named it, and refusing to diff would
  /// trade a false positive for a silent pass.
  Future<List<String>?> _changedFiles(
    String base,
    String head,
    String root,
  ) async {
    try {
      final merged = await Process.run('git', <String>[
        'merge-base',
        base,
        head,
      ], workingDirectory: root).timeout(_gitTimeout);
      final from =
          merged.exitCode == 0 && (merged.stdout as String).trim().isNotEmpty
          ? (merged.stdout as String).trim()
          : base;
      final result = await Process.run('git', <String>[
        'diff',
        '--name-only',
        '$from..$head',
      ], workingDirectory: root).timeout(_gitTimeout);
      if (result.exitCode != 0) {
        final reason = (result.stderr as String).trim();
        if (reason.isNotEmpty) {
          stderr.writeln('mutation_gate: git diff $from..$head: $reason');
        }
        return null;
      }
      return <String>[
        for (final line in (result.stdout as String).split('\n'))
          if (line.trim().isNotEmpty) MutationScope.normalizePath(line.trim()),
      ];
    } on ProcessException {
      return null;
    } on TimeoutException {
      stderr.writeln('mutation_gate: git diff $base..$head timed out');
      return null;
    }
  }

  /// The scoped entries [scopeFiles] carries that the manifest at [ref] did
  /// not — the files a promotion just put into scope.
  ///
  /// Empty when the manifest cannot be read at [ref]: a manifest that did not
  /// exist yet is a NEW scope rather than a promotion, and sweeping the whole
  /// tree because somebody created the file is not what this gate is for.
  ///
  /// Entries are compared manifest-relative and normalized, which is the form
  /// both sides are in: the parsed base manifest and [scopeFiles] name the same
  /// document, so no repository-relative conversion is due here.
  ///
  /// [libPaths] is the caller's declaration of the trees its sweep owns. When
  /// non-empty, a promoted entry is kept only if it resolves under one of
  /// them: the manifest may name a sibling repository's tree, and widening the
  /// slice with it hands the sweep a path outside its write namespace. The
  /// entry is resolved the way the diff side resolves it ([_diffNames]), so
  /// the filter compares repository-relative paths.
  Future<List<String>> _addedEntries(
    String ref,
    String manifestPath,
    List<String> scopeFiles, {
    List<String> libPaths = const <String>[],
    required String root,
  }) async {
    final String baseManifest;
    try {
      final result = await Process.run('git', <String>[
        'show',
        '$ref:$manifestPath',
      ], workingDirectory: root).timeout(_gitTimeout);
      if (result.exitCode != 0) return const <String>[];
      baseManifest = result.stdout as String;
    } on ProcessException {
      return const <String>[];
    } on TimeoutException {
      stderr.writeln('mutation_gate: git show $ref:$manifestPath timed out');
      return const <String>[];
    }
    final before = MutationScope.parse(baseManifest).explicitFiles
        .map(MutationScope.normalizePath)
        .toSet();
    final directory = _dirOf(MutationScope.normalizePath(manifestPath));
    return <String>[
      for (final entry in scopeFiles)
        if (!before.contains(MutationScope.normalizePath(entry)) &&
            _underLibPaths(_resolveUnder(directory, entry), libPaths))
          entry,
    ];
  }

  /// Each scoped file under the name the DIFF uses.
  ///
  /// The manifest is written in its package's spelling (`lib/src/a.dart`, or
  /// `../zorphy_annotation/lib/src/a.dart` from a sibling package), while a diff
  /// is repo-relative. Re-rooting each entry through the config's own directory
  /// is what makes the two comparable; without it the intersection is empty and
  /// a push silently sweeps nothing.
  Map<String, String> _diffNames(String configPath, List<String> scopeFiles) {
    final directory = _dirOf(MutationScope.normalizePath(configPath));
    return <String, String>{
      for (final file in scopeFiles) _resolveUnder(directory, file): file,
    };
  }
}

String _dirOf(String path) {
  final cut = path.lastIndexOf('/');
  return cut < 0 ? '' : path.substring(0, cut);
}

/// The absolute directory a manifest at [configPath] lives in: the namespace
/// its package-relative entries are written in.
String _manifestDirectory(String root, String configPath) {
  final manifest = _rooted(root, configPath);
  final cut = manifest.lastIndexOf('/');
  final directory = cut < 0 ? '.' : manifest.substring(0, cut);
  return Directory(directory.isEmpty ? '.' : directory).absolute.path;
}

/// `..`-folding join of [directory] and [file], posix-only.
///
/// Written out rather than taken from `package:path`: this is the one place
/// the gate needs it, and the package has exactly two dependencies by
/// design.
String _resolveUnder(String directory, String file) {
  final parts = <String>[];
  for (final segment in '$directory/$file'.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(segment);
  }
  return parts.join('/');
}

extension _GateCommandShardPlan3 on GateCommand {
  MutationWeights _weights(String? path, String root) {
    if (path == null) return const MutationWeights(<String, int>{});
    final file = File(_rooted(root, path));
    if (!file.existsSync()) {
      return const MutationWeights(<String, int>{});
    }
    return MutationWeights.parse(file.readAsStringSync());
  }

  /// The `--shard-budget` value, or null when it is absent.
  ///
  /// A malformed value is a [FormatException], which the CLI turns into exit 2
  /// (a configuration error), exactly as it does for a malformed manifest.
  int? _shardBudget(ArgResults options) {
    final raw = options.option('shard-budget');
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    final budget = int.tryParse(raw.trim());
    if (budget == null || budget < 1) {
      throw FormatException(
        '--shard-budget needs a positive number of mutants, not "$raw"',
      );
    }
    return budget;
  }

  /// The one partition: scope files, mass table and the optional budget.
  ShardPlan _partition(
    ArgResults options,
    List<String> files,
    MutationWeights weights,
    int count,
  ) => ShardPlan.partition(
    files: files,
    count: count,
    weights: weights.byPath,
    lineWeights: weights.linesByPath,
    lineSpans: weights.spansByPath,
    budget: _shardBudget(options),
  );
}

/// Parses `<index>/<count>`, or null when the spec is malformed. A usage
/// error is the caller's to report and must exit 2 — never an unhandled
/// exception, which would surface as exit 255 and read as a gate failure.
(int, int)? _tryShardSpec(String spec) {
  final parts = spec.split('/');
  final index = parts.length == 2 ? int.tryParse(parts[0]) : null;
  final count = parts.length == 2 ? int.tryParse(parts[1]) : null;
  if (index == null ||
      count == null ||
      count < 1 ||
      index < 0 ||
      index >= count) {
    return null;
  }
  return (index, count);
}

extension _GateCommandShardPlan4 on GateCommand {
  Future<int> _emitChangedConfig(
    ArgResults options,
    String changedOut,
    String configPath,
    MutationScope scope,
    List<String> scopeFiles,
    int? commandTimeout,
    String root,
  ) async {
    final base = _diffBase(options);
    if (base == null) {
      return _usage('--emit-changed-config needs --base (and --head)');
    }
    final head = options.option('head')!;
    final touched = await _diffSlice(options, configPath, scopeFiles, root);
    if (touched == null) {
      return 2;
    }
    if (touched.isEmpty) {
      log(
        'mutation_gate: $base..$head touches no scoped file — nothing to '
        'sweep',
      );
      return 0;
    }
    final out = File(_rooted(root, changedOut))
      ..parent.createSync(recursive: true);
    // Same re-rooting as a shard: the slice is emitted for a sweep started at
    // the namespace's root, and a sibling entry must reach it without `..`.
    // The manifest's own directory is the anchor, because that is the
    // namespace its entries are written in.
    final manifest = ScopeNamespace.of(
      _manifestDirectory(root, configPath),
      touched,
    ).translateManifest(_routedSubset(scope, touched));
    out.writeAsStringSync(
      commandTimeout == null
          ? manifest
          : ShardPlan.withCommandTimeout(manifest, commandTimeout),
    );
    log(
      'mutation_gate: ${touched.length}/${scopeFiles.length} scoped file(s) '
      'touched by $base..$head -> $changedOut',
    );
    return 0;
  }

  /// The explicit `--files` slice: a manifest of exactly those files, routed
  /// to their packages and namespace-translated, written to [out] and exited.
  /// A bounded set that is neither a diff nor a weight shard (one named
  /// builder_core set, say) gets the same emitted manifest the diff and shard
  /// paths produce, so a sweep of it grades exactly that set.
  Future<int> _emitFilesConfig(
    ArgResults options,
    String out,
    String configPath,
    MutationScope scope,
    List<String> scopeFiles,
    int? commandTimeout,
    String root,
  ) async {
    final files = <String>{
      for (final raw in options.multiOption('files'))
        for (final part in raw.split(RegExp(r'[\n,]'))) part.trim(),
    }.where((f) => f.isNotEmpty).toList()..sort();
    if (files.isEmpty) {
      return _usage('--emit-files-config needs --files <path>[,<path>...]');
    }
    final missing = [
      for (final f in files)
        if (!File(_rooted(root, f)).existsSync()) f,
    ];
    if (missing.isNotEmpty) {
      stderr.writeln(
        'mutation_gate: --files names no such file(s): ${missing.join(', ')}',
      );
      return 2;
    }
    final outFile = File(_rooted(root, out))
      ..parent.createSync(recursive: true);
    // Same re-rooting as a shard: the slice is emitted for a sweep started at
    // the namespace's root, and a sibling entry must reach it without `..`.
    final manifest = ScopeNamespace.of(
      _manifestDirectory(root, configPath),
      files,
    ).translateManifest(_routedSubset(scope, files));
    outFile.writeAsStringSync(
      commandTimeout == null
          ? manifest
          : ShardPlan.withCommandTimeout(manifest, commandTimeout),
    );
    log('mutation_gate: ${files.length} file(s) requested -> $out');
    return 0;
  }

  int _emitShardPlan(
    String planSpec,
    List<String> scopeFiles,
    MutationWeights weights,
    ArgResults options, {
    required bool json,
  }) {
    final parsed = _tryShardSpec(planSpec);
    if (parsed == null) {
      return _usage('`$planSpec` is not a valid `<index>/<count>` shard spec');
    }
    final (index, count) = parsed;
    final plan = _partition(options, scopeFiles, weights, count);
    if (index >= plan.count || plan.units[index].isEmpty) {
      return _usage('shard $planSpec owns no scope files');
    }
    var mass = 0;
    final files = <Map<String, Object?>>[];
    for (final unit in plan.units[index]) {
      mass += unit.mass;
      files.add(<String, Object?>{
        'file': unit.file,
        'weight': unit.mass,
        if (unit.isRange) 'begin': unit.begin,
        if (unit.isRange) 'end': unit.end,
      });
      if (!json) {
        log('${unit.mass}\t${unit.label}');
      }
    }
    if (json) {
      _logJson(<String, Object?>{
        'shard': planSpec,
        'mass': mass,
        'files': files,
      });
    } else {
      final units = plan.units[index].length;
      final ranged = units != plan.shards[index].length;
      log(
        'mutation_gate: shard $planSpec mass $mass across '
        '${plan.shards[index].length} file(s)'
        '${ranged ? ' in $units mutant-range unit(s)' : ''}',
      );
    }
    return 0;
  }

  int _emitShardConfig(
    String emitSpec,
    ArgResults options,
    MutationScope scope,
    List<String> scopeFiles,
    MutationWeights weights,
    int? commandTimeout,
    String configPath,
    String root,
  ) {
    final parts = emitSpec.split(RegExp(r'\s+'));
    final parsed = _tryShardSpec(parts.first);
    if (parsed == null) {
      return _usage(
        '`${parts.first}` is not a valid `<index>/<count>` shard spec',
      );
    }
    final (index, count) = parsed;
    final emitPlan = _partition(options, scopeFiles, weights, count);
    if (emitPlan.units[index].isEmpty) {
      stderr.writeln('mutation_gate: shard $index/$count owns no scope files');
      return 3;
    }
    // A manifest may reach into a sibling package; the engine rejects the
    // `..` that spelling needs, so the emitted shard is re-rooted (files and
    // command directories) and swept from that root by its consumer. The
    // anchor is the manifest's own directory, not the working root: a
    // package-relative entry must resolve against the manifest's package.
    final manifest =
        ScopeNamespace.of(
          _manifestDirectory(root, configPath),
          scopeFiles,
        ).translateManifest(
          emitPlan.emitConfig(
            scope: scope,
            shardIndex: index,
            commandTimeout: commandTimeout,
          ),
        );
    final outPath = parts.length > 1 ? parts[1] : options.option('emit-out');
    if (outPath != null) {
      File(_rooted(root, outPath)).writeAsStringSync(manifest);
      log(
        'mutation_gate: shard $index/$count config written to $outPath '
        '(${emitPlan.units[index].length} entries)',
      );
    } else {
      log(manifest);
    }
    return 0;
  }
}

extension _GateCommandShardPlan5 on GateCommand {
  /// Every Dart source under `lib/`, normalized — the candidate set the
  /// manifest narrows down. A repo that scopes other trees can override this
  /// by passing an explicit `<file>` list that names them.
  List<String> _candidateFiles(String root) {
    final lib = Directory(_rooted(root, 'lib'));
    if (!lib.existsSync()) {
      return const <String>[];
    }
    return <String>[
      for (final entity in lib.listSync(recursive: true))
        if (entity is File && entity.path.endsWith('.dart'))
          _relativePath(root, entity.path),
    ];
  }

  /// The scoped entries the `--base`/`--head` diff touches, or null when git
  /// cannot answer.
  ///
  /// This is the slice `--emit-changed-config` writes, computed inline for
  /// `--changed-only`: a source the diff touched, bounded by the declared
  /// lib-paths, plus every manifest promotion (a newly scoped file's first
  /// sweep is the one that decides whether its assertions exist at all).
  Future<List<String>?> _diffSlice(
    ArgResults options,
    String configPath,
    List<String> scopeFiles,
    String root,
  ) async {
    final base = _diffBase(options)!;
    final head = options.option('head')!;
    final changed = await _changedFiles(base, head, root);
    if (changed == null) {
      stderr.writeln(
        'mutation_gate: FAIL — git diff $base..$head failed (invalid base '
        'ref?), so the slice is unknown',
      );
      return null;
    }
    final changedSet = changed.map(MutationScope.normalizePath).toSet();
    final libPaths = _normalizeLibPaths(options.multiOption('lib-path'));
    final names = _diffNames(configPath, scopeFiles);
    return <String>{
      // The declared trees bound BOTH sources of the slice. Filtering only
      // the promotions left the invariant "slice ⊆ declared lib-paths"
      // false whenever a sibling file outside them changed: the diff
      // intersection kept it because the manifest names it.
      for (final entry in names.entries)
        if (changedSet.contains(entry.key) &&
            _underLibPaths(entry.key, libPaths))
          entry.value,
      ...await _addedEntries(
        base,
        configPath,
        scopeFiles,
        libPaths: libPaths,
        root: root,
      ),
    }.toList()..sort();
  }

  /// The `--changed-only` gate step: [scopeFiles] narrowed to the diff slice.
  ///
  /// A PR gate wants the slice, not the scope, and a diff that touches none
  /// skips the sweep instead of sweeping everything. Returns the exit code to
  /// stop with, or null to continue with the returned files. `--require-report`
  /// is the caller forcing verification: an empty slice must not short-circuit
  /// it, exactly as the plain `--base` path keeps going (and then demands the
  /// report) when the diff touches nothing.
  Future<(int?, List<String>)> _applyChangedOnly(
    ArgResults options,
    String configPath,
    List<String> scopeFiles,
    String root,
  ) async {
    final changedSince = options.option('changed-since');
    if (!options.flag('changed-only') && changedSince == null) {
      return (null, scopeFiles);
    }
    if (_diffBase(options) == null) {
      return (_usage('--changed-only needs --base (and --head)'), scopeFiles);
    }
    final slice = await _diffSlice(options, configPath, scopeFiles, root);
    if (slice == null) return (2, scopeFiles);
    if (slice.isEmpty && !options.flag('require-report')) {
      _logSkip(options, 'diff touches no scoped files');
      return (0, scopeFiles);
    }
    return (null, slice.isEmpty ? scopeFiles : slice);
  }
}

/// Every manifest the gate itself writes into a sweep directory: the scope
/// it narrows, the shard slice, the changed-only slice, the command-timeout
/// copy, the synthesized auto scope and the survey scope.
///
/// A manifest is never a report: it must not be graded as one, and the
/// stale-report cleanup must not delete one (an `--auto-scope` run
/// materializes its manifest into the very directory it sweeps into, and
/// `--survey` writes its manifest into the directory it then scans).
const Set<String> _sweepManifests = <String>{
  'scope.xml',
  'shard-scope.xml',
  'changed-scope.xml',
  'command-timeout-scope.xml',
  'auto-scope.xml',
  'survey-scope.xml',
  'translated-scope.xml',
};

/// The xunit report a sweep left in [outDir], preferring a name that says so.
///
/// `mutation_test` names its output after the requested format and the tool
/// version has moved that name before, so the gate finds the report rather
/// than pinning a filename it does not own.
///
/// The gate writes its own manifests into the directory it sweeps into, so a
/// manifest is never a report: without this skip, a sweep that wrote nothing
/// "finds" the manifest, parses it to an empty grade, and passes.
File? _findReport(String outDir) {
  final dir = Directory(outDir);
  if (!dir.existsSync()) return null;
  final reports = <File>[
    for (final entity in dir.listSync())
      if (entity is File &&
          entity.path.endsWith('.xml') &&
          !_sweepManifests.contains(entity.uri.pathSegments.last))
        entity,
  ]..sort((File a, File b) => a.path.compareTo(b.path));
  if (reports.isEmpty) return null;
  for (final report in reports) {
    if (report.path.contains('xunit')) return report;
  }
  return reports.first;
}
