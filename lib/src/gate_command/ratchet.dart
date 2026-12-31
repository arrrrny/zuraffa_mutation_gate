part of '../gate_command.dart';

/// The files the ratchet reads and rewrites.
/// The default backlog registry, used when `--registry` is not given. A repo
/// whose file has another name (codegen's is `mutation-scope-exempt.txt`) names
/// it rather than keeping a copy of this command that reads its own.
const String _ratchetDefaultRegistry = 'mutation-sweep-backlog.txt';
const String _ratchetManifest = 'mutation-scope.xml';
const String _ratchetWeights = 'mutation-weights.txt';

/// Where the budget constant lives, unless `--inventory` names another path.
/// zorphy and this package keep it at `test/`, codegen at `test/release/`.
const String _ratchetDefaultInventory =
    'test/mutation_scope_inventory_test.dart';
const String _ratchetReport = 'mutation-ratchet-survivors.md';

/// Walks this package's mutation backlog down, unattended.
///
///     zmutation_gate ratchet [--budget <n>] [--max-files <n>] [--dry-run]
///
/// The one ratchet implementation: census the backlog by mass, promote the
/// cheapest batch into the scope, re-measure the weights, sweep the batch, and
/// keep the promotion only when nothing survived. A file that cannot be
/// promoted stays a declared to-do — nothing is ever excluded here.
extension _GateCommandRatchet on GateCommand {
  Future<int> _ratchet(
    ArgResults command,
    ArgResults global,
    String root,
  ) async {
    // The engine consent and --engine-arg forwarding (issue 122): every sweep
    // and census the ratchet runs gets the same engine arguments the top-level
    // gate would pass. Empty is the common case and the existing seams.
    final engineArgs = _sweepEngineArguments(global, hostedCi: hostedCi);
    final budget = int.tryParse(command.option('budget')!);
    if (budget == null || budget < 1) {
      return _usage('--budget needs a positive number of mutants');
    }
    final maxFiles = int.tryParse(command.option('max-files')!);
    if (maxFiles == null || maxFiles < 1) {
      return _usage('--max-files needs a positive number of files');
    }
    final dryRun = command.flag('dry-run');

    final registryName = command.option('registry')!;
    final registryFile = File(_rooted(root, registryName));
    if (!registryFile.existsSync()) {
      return _usage('no registry at $registryName');
    }
    final manifestFile = File(_rooted(root, _ratchetManifest));
    if (!manifestFile.existsSync()) {
      return _usage('no manifest at $_ratchetManifest');
    }
    // A swept ledger inverts the queue: the rows are the files already graded
    // clean, so the work is every SCOPED file the ledger does not name. That is
    // a bigger hole than an ungraded backlog entry — a scope promotion changes a
    // manifest, not a source, and a push run cancelled by the next merge grades
    // nothing while the manifest claims the file is covered.
    final sweptOption = command.option('swept');
    final ledgerFile = sweptOption == null
        ? null
        : File(_rooted(root, sweptOption));
    if (ledgerFile != null && !ledgerFile.existsSync()) {
      return _usage('no swept ledger at $sweptOption');
    }
    final graded = ledgerFile == null
        ? const <String>{}
        : _sweptRows(ledgerFile);
    if (ledgerFile != null) {
      // Reported, not just internal: a comment line the parser mistook for a
      // row is invisible in every other number this command prints, and an
      // invisibly-wrong ledger is the one thing it must never be.
      log('mutation_ratchet: ${graded.length} file(s) already graded');
    }
    final scoped = MutationScope.parse(manifestFile.readAsStringSync())
        .explicitFiles;
    // Only a ledger inverts the queue. Without one, the queue is exactly the
    // registry's rows: treating every scoped file as "ungraded" would turn a
    // 0-row backlog into a whole-scope sweep nobody asked for.
    final ungraded = ledgerFile == null
        ? const <String>[]
        : <String>[
            for (final entry in scoped)
              if (!graded.contains(_repoTarget(root, entry))) entry,
          ];
    final backlog = <String>{
      ...ungraded,
      ..._ratchetRows(registryFile),
    }.toList(growable: false)..sort();
    if (backlog.isEmpty) {
      log('mutation_ratchet: the backlog is empty — nothing to do');
      return 0;
    }

    final registryBackup = registryFile.readAsStringSync();
    final manifestBackup = manifestFile.readAsStringSync();
    final weightsFile = File(_rooted(root, _ratchetWeights));
    final weightsBackup = weightsFile.existsSync()
        ? weightsFile.readAsStringSync()
        : null;
    final ledgerBackup = ledgerFile?.readAsStringSync();
    // The three reverts below restore the same five core backups; the ledger
    // is appended only after them, so only the budget path restores that too.
    void revert() {
      _ratchetRestore(
        registryBackup,
        manifestBackup,
        weightsBackup,
        root,
        registryName,
      );
    }

    final work = Directory.systemTemp.createTempSync('mutation_ratchet_');
    try {
      // 1. CENSUS: count each backlog file's mutants, so the batch is chosen by
      // MASS and not by filename order.
      final censusScope = File('${work.path}/backlog-scope.xml')
        ..writeAsStringSync(_ratchetCensusManifest(backlog, root));
      final censusWeights = '${work.path}/weights.txt';
      final census = await _measureWeights(
        backlog,
        censusWeights,
        '${work.path}/census',
        censusScope.path,
        engineArgs: engineArgs,
        allowDirty: true,
        packageDir: root,
        root: root,
      );
      if (census != 0 || !File(censusWeights).existsSync()) {
        stderr.writeln(
          'mutation_ratchet: census failed — a batch cannot be chosen '
          'without it',
        );
        return 2;
      }

      // 2. PROMOTE: the cheapest files that fit the budget.
      final mass = MutationWeights.parse(File(censusWeights).readAsStringSync())
          .byPath;
      // The weights table is keyed by normalized paths, but the backlog holds
      // registry/ledger rows as written (a leading `./`, for example). A raw
      // lookup would miss and read a mutant file as 0-mass, which the skip
      // below would then drop from the batch. Normalize both sides before the
      // lookup; the batch keeps the backlog's own path, which promotion
      // normalizes anyway.
      final massByPath = <String, int>{
        for (final entry in mass.entries)
          MutationScope.normalizePath(entry.key): entry.value,
      };
      final order =
          <(int, String)>[
            for (final path in backlog)
              (massByPath[MutationScope.normalizePath(path)] ?? 0, path),
          ]..sort(((int, String) a, (int, String) b) {
            final byMass = a.$1.compareTo(b.$1);
            return byMass != 0 ? byMass : a.$2.compareTo(b.$2);
          });
      final batch = <(int, String)>[];
      var total = 0;
      // Walk the whole mass-ordered backlog, skipping 0-mutant files: a
      // re-export barrel or a `part of` file has no standalone mutants and
      // cannot be promoted, and letting one into the batch fills it with files
      // that sweep 0 mutants or crowd mutant-bearing files off the end of the
      // window. The first >0 file is still promoted even when its mass exceeds
      // the budget; later ones only when they fit, up to --max-files files.
      for (final (count, path) in order) {
        if (count == 0) continue;
        if (batch.length >= maxFiles) break;
        if (batch.isNotEmpty && total + count > budget) continue;
        batch.add((count, path));
        total += count;
      }
      if (batch.isEmpty) {
        // The remaining backlog is all 0-mutant: there is nothing to promote,
        // and sweeping it would grade an empty batch as survivors. Say so and
        // fail without writing a survivors report, so no misleading issue is
        // filed (issue 177).
        stderr.writeln(
          'mutation_ratchet: batch has no mutants — every backlog file has '
          '0 mutants (a re-export barrel or a `part of` file cannot be '
          'mutated standalone), so there is nothing to promote',
        );
        return 1;
      }
      log('mutation_ratchet: batch (mutants, file):');
      for (final (count, path) in batch) {
        log('    $count\t$path');
      }
      if (dryRun) return 0;

      // 3. SWEEP: promote, re-weigh, then grade only the promoted files.
      for (final (_, path) in batch) {
        _ratchetPromote(path, root, registryName);
      }
      final scope = MutationScope.parse(manifestFile.readAsStringSync());
      final batchFiles = batch.map(((int, String) row) => row.$2).toList();
      // A sibling-package entry is spelled `../<sibling>/...`, which
      // zuraffa_mutation_test 2.x refuses to load. The batch is re-spelled from
      // a `..`-free root and swept there; its report is mapped back to these
      // entries before grading.
      final batchNamespace = ScopeNamespace.of(root, batchFiles);
      final batchSource = batchNamespace.translateManifest(
        _ratchetBatchManifest(
          this,
          batchFiles,
          manifestFile.readAsStringSync(),
          root,
        ),
      );
      final batchManifest = File('${work.path}/batch.xml')
        ..writeAsStringSync(batchSource);
      // Re-measure BEFORE the sweep: the suite asserts the weights table
      // describes the scope exactly, so a promoted file with no row makes it
      // fail on unmutated source and mutation_test aborts before grading.
      final reweigh = await _measureWeights(
        scope.explicitFiles,
        _rooted(root, _ratchetWeights),
        '${work.path}/reweigh',
        _rooted(root, _ratchetManifest),
        engineArgs: engineArgs,
        allowDirty: true,
        packageDir: root,
        root: root,
      );
      if (reweigh != 0) {
        revert();
        stderr.writeln(
          'mutation_ratchet: could not re-measure the weights — batch '
          'reverted',
        );
        return 1;
      }

      // Refuse before mutating when the restore set already carries a tracked
      // modification. The restore puts `lib` back wholesale and every batch
      // entry outside it by name, so those — not just the batch files — are
      // what a pre-existing edit must not be swept over or silently reverted
      // by. The manifest/registry/weights/ledger are excluded (this run
      // already wrote them) and the paths are repo-root-relative, which is
      // what the guard compares against the work tree. The guard counts
      // tracked changes only — the sweep never writes an untracked file and
      // the restore leaves one alone — so an untracked file under lib/ is
      // not a pre-existing edit.
      final metadata = <String>{
        _repoTarget(root, _ratchetManifest),
        _repoTarget(root, registryName),
        _repoTarget(root, _ratchetWeights),
        if (ledgerFile != null) _repoTarget(root, ledgerFile.path),
      };
      final guardPaths = <String>[
        _repoTarget(root, 'lib'),
        for (final f in batchFiles)
          if (!metadata.contains(_repoTarget(root, f))) _repoTarget(root, f),
      ];
      final guard = await _WorkingTreeGuard.begin(
        directory: root,
        paths: guardPaths,
        // Tracked changes only: the sweep never writes an untracked file and
        // the restore leaves one alone, so an untracked file under lib/ is
        // not a pre-existing edit (issue 122 contract).
        includeUntracked: false,
      );
      if (guard != null && !guard.known) {
        revert();
        stderr.writeln(
          'mutation_ratchet: could not read the work tree at $root — '
          'refusing to sweep, batch reverted',
        );
        return 1;
      }
      if (guard != null && guard.dirty.isNotEmpty) {
        revert();
        stderr.writeln(
          'mutation_ratchet: the restore set has uncommitted changes '
          '(${guard.dirty.join(', ')}) — refusing to sweep over them, '
          'batch reverted',
        );
        return 1;
      }

      // Only this run's stale report artifacts are removed; a tracked manifest
      // or fixture (`shard-scope.xml`) is not a report and survives. Rooted at
      // sweepRoot/absolute, handed to `-o`, read back by _findReport (#86).
      final outDir = Directory('${batchNamespace.sweepRoot}/mutation-out');
      if (outDir.existsSync()) {
        for (final entity in outDir.listSync()) {
          if (entity is File) {
            final name = entity.uri.pathSegments.last;
            final isReport =
                (name.startsWith('mutation-test') &&
                    (name.endsWith('.xml') ||
                        name.endsWith('.json') ||
                        name.endsWith('.html'))) ||
                (name.startsWith('report') && name.endsWith('.xml'));
            if (isReport) entity.deleteSync();
          }
        }
      }
      final int sweepExit;
      var unrestored = const <String>[];
      try {
        // Forward the engine arguments when there are any; otherwise use the
        // injected seam the tests drive (the real _sweep would bypass it).
        sweepExit = engineArgs.isEmpty
            ? await sweepRunner(
                batchManifest.path,
                outDir.path,
                batchNamespace.sweepRoot,
              )
            : await _sweep(
                batchManifest.path,
                outDir.path,
                batchNamespace.sweepRoot,
                engineArgs: engineArgs,
              );
      } finally {
        // A sweep writes mutants into the real sources; it must leave none
        // behind before the verdict is read, however the sweep ended. `lib` is
        // restored wholesale as it always was, and every batch entry outside it
        // (a sibling package) by name: `git checkout -- lib` cannot reach
        // `../<sibling>`.
        unrestored = await _ratchetRestoreTree(root, batchFiles);
      }

      // 4. VERDICT.
      if (unrestored.isNotEmpty) {
        // The restore failed, so a mutated source may still be on disk: the
        // batch cannot be recorded as landed clean on top of it. The registry,
        // manifest and weights go back like a survivor run, the unrestored
        // path is named in the survivors report, and the verdict is a failure.
        revert();
        File(_rooted(root, _ratchetReport)).writeAsStringSync(
          'UNRESTORED SOURCE\n'
          'File: ${unrestored.join(', ')}\n'
          'Mutation: the sweep mutated it and the restore failed, so the '
          'batch cannot be graded clean\n\n',
        );
        stderr.writeln(
          'mutation_ratchet: could not restore ${unrestored.join(', ')} '
          'after the sweep — the batch is not graded',
        );
        return 1;
      }
      final survivors = _ratchetSurvivors(
        outDir.path,
        sweepExit,
        batchNamespace,
      );
      if (survivors.isNotEmpty) {
        revert();
        File(
          _rooted(root, _ratchetReport),
        ).writeAsStringSync(survivors.map((String row) => '$row\n\n').join());
        stderr.writeln(
          'mutation_ratchet: survivors — the batch cannot land yet:',
        );
        for (final row in survivors) {
          stderr.writeln('    $row');
        }
        return 1;
      }

      if (ledgerFile != null) {
        _ratchetAppendSwept(ledgerFile, root, batchFiles);
        log(
          'mutation_ratchet: ${batchFiles.length} file(s) joined '
          '${_relativePath(root, ledgerFile.path)}',
        );
      }

      // Whichever queue this batch drained, the constant that measures it goes
      // down. Two queues need two numbers: a registry row is a declared
      // exemption, a scoped file missing from the ledger is work nobody has
      // done yet, and reporting only the first is how a repo reads "budget 0"
      // while 103 of its 210 scoped files were never graded.
      final remaining = ledgerFile == null
          ? _ratchetRows(registryFile).length
          : _ratchetUngraded(scoped, ledgerFile, root).length;
      final inventory = File(_rooted(root, command.option('inventory')!));
      final inventorySource = inventory.readAsStringSync();
      final budgetName = command.option('budget-constant')!;
      // The constant is an identifier, not a pattern: an unescaped `.` in a
      // dotted name matched `fooXbar` and rewrote the wrong constant.
      final budgetLine = RegExp(
        'const int ${RegExp.escape(budgetName)} = \\d+;',
      );
      if (!budgetLine.hasMatch(inventorySource)) {
        // Only this path can owe a ledger restore (it appends above).
        _ratchetRestore(
          registryBackup,
          manifestBackup,
          weightsBackup,
          root,
          registryName,
          ledgerBackup: ledgerBackup,
          ledgerFile: ledgerFile,
        );
        stderr.writeln('mutation_ratchet: no $budgetName constant to lower');
        return 1;
      }
      inventory.writeAsStringSync(
        inventorySource.replaceFirst(
          budgetLine,
          'const int $budgetName = $remaining;',
        ),
      );
      log('mutation_ratchet: $budgetName lowered to $remaining');
      log('mutation_ratchet: batch landed cleanly');
      return 0;
    } finally {
      work.deleteSync(recursive: true);
    }
  }
}

/// The non-comment rows of [registry], first column, unique and sorted.
///
/// The same parser the swept ledger uses: both files are `<path>` per line with
/// `#` comments and an optional tab-separated note, and two copies of that rule
/// is how one of them silently starts counting a comment as a path.
List<String> _ratchetRows(File registry) =>
    _sweptRows(registry).toList()..sort();

/// Moves [path] from the backlog registry into the scope manifest.
void _ratchetPromote(String path, String root, String registryName) {
  final manifest = File(_rooted(root, _ratchetManifest));
  final source = manifest.readAsStringSync();
  if (!MutationScope.parse(source).explicitFiles.contains(path)) {
    // Insert into the real `<files>` block via a length-preserving mask: a
    // `</files>` in a comment is not the close; the entry keeps the indent.
    final masked = _maskedXml(source);
    final closing = masked.indexOf('</files>');
    if (closing < 0) {
      throw StateError('mutation-scope.xml has no </files> block');
    }
    var indentStart = closing;
    while (indentStart > 0 &&
        (source[indentStart - 1] == ' ' || source[indentStart - 1] == '\t')) {
      indentStart--;
    }
    final indent = source.substring(indentStart, closing);
    manifest.writeAsStringSync(
      source.replaceRange(
        indentStart,
        closing,
        '$indent<file>${MutationScope.escapeText(path)}</file>\n$indent',
      ),
    );
  }
  // Drop the promoted row: a bare `<path>` and a `<path>\t<reason>` row
  // both match on the first column, exactly as `_sweptRows` parses the ledger,
  // so the filter cannot drift from the ledger parser; comments and other rows
  // stay.
  final registry = File(_rooted(root, registryName));
  final kept = <String>[
    for (final line in registry.readAsLinesSync())
      if (line.trim().isEmpty ||
          line.trimLeft().startsWith('#') ||
          line.split('\t').first.trim() != path)
        line,
  ];
  registry.writeAsStringSync(kept.isEmpty ? '' : '${kept.join('\n')}\n');
}

/// Puts the registry, manifest, weights table and swept ledger back.
void _ratchetRestore(
  String registry,
  String manifest,
  String? weights,
  String root,
  String registryName, {
  String? ledgerBackup,
  File? ledgerFile,
}) {
  File(_rooted(root, registryName)).writeAsStringSync(registry);
  File(_rooted(root, _ratchetManifest)).writeAsStringSync(manifest);
  if (weights != null) {
    File(_rooted(root, _ratchetWeights)).writeAsStringSync(weights);
  }
  if (ledgerBackup != null && ledgerFile != null) {
    ledgerFile.writeAsStringSync(ledgerBackup);
  }
}

/// Puts every path the batch could have mutated back after a sweep.
///
/// `lib` is restored wholesale, as it always was. An entry outside it (a
/// sibling package's source) cannot be reached by that pathspec, so it is
/// restored by the name the manifest spells, resolved from [root] like every
/// other path this command reads.
///
/// Returns the paths it could NOT restore; empty means the tree is back. A
/// failed checkout is not a warning: the sweep writes mutants into the real
/// sources, so this list is the difference between a verdict and a mutated
/// sibling left on disk (the same case [_WorkingTreeGuard.restore] treats as
/// fatal).
Future<List<String>> _ratchetRestoreTree(
  String root,
  List<String> entries,
) async {
  final unrestored = <String>[];
  // Reset the index before every checkout: `git checkout -- <path>` copies the
  // INDEX over the work tree, so a sweep that staged a mutation would
  // otherwise restore the mutation. The reset puts the index back to HEAD
  // first, then the checkout restores the committed content.
  Future<ProcessResult> restorePath(String pathspec) async {
    // Both git calls are bounded: a hung restore must surface as a failed
    // exit (124), never stall the ratchet past its own wall clock.
    try {
      await Process.run('git', <String>[
        'reset',
        '-q',
        '--',
        pathspec,
      ], workingDirectory: root).timeout(_gitTimeout);
      return await Process.run('git', <String>[
        'checkout',
        '--',
        pathspec,
      ], workingDirectory: root).timeout(_gitTimeout);
    } on TimeoutException {
      return ProcessResult(0, 124, '', 'git timed out restoring $pathspec');
    }
  }

  final lib = await restorePath('lib');
  // A repo without a `lib` directory has nothing that pathspec could restore,
  // and git answers non-zero for it: only a real tree counts as a failure.
  if (lib.exitCode != 0 && Directory(_rooted(root, 'lib')).existsSync()) {
    unrestored.add('lib');
    stderr.writeln(
      'mutation_ratchet: could not restore lib after the sweep: '
      '${(lib.stderr as String).trim()}',
    );
  }
  for (final entry in entries) {
    final path = MutationScope.normalizePath(entry);
    if (path.isEmpty ||
        path == 'lib' ||
        path.startsWith('lib/') ||
        path.startsWith('/') ||
        path.contains('*')) {
      continue;
    }
    final result = await restorePath(path);
    if (result.exitCode != 0) {
      // A path that is not on disk has nothing to put back: `git checkout`
      // fails on it ("did not match any file(s) known to git"), and that is
      // not a mutant left behind. Only a failed checkout of an existing
      // source means the sweep's mutation may still be there.
      if (!File(_rooted(root, path)).existsSync()) continue;
      unrestored.add(path);
      stderr.writeln(
        'mutation_ratchet: could not restore $path after the sweep: '
        '${(result.stderr as String).trim()}',
      );
    }
  }
  return unrestored;
}

/// Appends [entries] to the swept ledger as repo-root-relative rows.
///
/// Comments are preserved and the rows are sorted, so the same batch always
/// writes the same bytes (rule 2 of this package's `AGENTS.md`). A row is
/// evidence: it enters only after the sweep graded that file with zero
/// survivors.
void _ratchetAppendSwept(File ledger, String root, List<String> entries) {
  final comments = <String>[];
  final rows = <String>{};
  for (final line in ledger.readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    if (line.trimLeft().startsWith('#')) {
      comments.add(line);
      continue;
    }
    rows.add(line.split('\t').first.trim());
  }
  for (final entry in entries) {
    rows.add(_repoTarget(root, entry));
  }
  final sorted = rows.toList()..sort();
  ledger.writeAsStringSync('${<String>[...comments, ...sorted].join('\n')}\n');
}

/// The scoped files [ledgerFile] does not name, as manifest entries.
///
/// The same inversion the queue uses, re-read after the batch appended itself:
/// what the ratchet reports as "remaining" has to be what the inventory test
/// will recompute on a fresh clone.
List<String> _ratchetUngraded(
  List<String> scoped,
  File ledgerFile,
  String root,
) {
  final graded = _sweptRows(ledgerFile);
  return <String>[
    for (final entry in scoped)
      if (!graded.contains(_repoTarget(root, entry))) entry,
  ];
}
