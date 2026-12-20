part of '../gate_command.dart';

/// The two files the exclusion registry owns: the claims, and the probes that
/// justify them.
const String _exclusionRegistry = 'mutation-exclusions.txt';
const String _exclusionLedger = 'mutation-exclusion-probes.txt';

/// Sweeps one file for a probe, bounded so an exclusion that never finishes is
/// a measurement instead of a hung job.
///
/// A seam because a probe's whole subject is an external effect: what a test
/// asserts is which verdict each exit code and report produces.
typedef ProbeRunner = Future<int> Function(
  String config,
  String out,
  String package,
  Duration timeout,
);

Future<int> _probeSweep(
  String config,
  String out,
  String package,
  Duration timeout,
) => _runChildProcess(
  Platform.resolvedExecutable,
  _sweepArguments(config, out),
  workingDirectory: package,
  timeout: timeout,
);

/// `zmutation_gate exclusions` — the bounded, measured replacement for a repo's
/// own `EXCLUDES=( ... )` array.
///
///     zmutation_gate exclusions [--budget <n>] [--strict]
///     zmutation_gate exclusions --probe <path> [--probe-timeout <s>]
///
/// A file is out of the sweep for exactly one honest reason: its sweep does not
/// finish, so `mutation_test` can never return a verdict on it. That reason is a
/// measurement, and this command takes it — probe the file with a wall-clock
/// cap, record the verdict, and promote the file into the manifest the moment a
/// probe comes back clean. An unprobed exclusion is a to-do item with a budget
/// that only shrinks, never a silent exemption.
extension _GateCommandExclusions on GateCommand {
  Future<int> _exclusions(ArgResults command, String root) async {
    final registryFile = File(_rooted(root, _exclusionRegistry));
    final ledgerFile = File(_rooted(root, _exclusionLedger));
    final parsed = parseExclusions(
      registryFile.existsSync() ? registryFile.readAsStringSync() : '',
      ledgerFile.existsSync() ? ledgerFile.readAsStringSync() : '',
    );
    if (parsed.violations.isNotEmpty) {
      for (final violation in parsed.violations) {
        stderr.writeln(
          'mutation_gate: $_exclusionRegistry:${violation.line}: '
          '${violation.message}',
        );
      }
      return 2;
    }
    final probe = command.option('probe');
    if (probe != null) {
      return _probeExclusion(probe, parsed, command, root);
    }
    return _reportExclusions(command, root, parsed);
  }

  /// Lists the declared exclusions with the verdict behind each one.
  int _reportExclusions(ArgResults command, String root, Exclusions parsed) {
    final budget = int.tryParse(command.option('budget')!);
    if (budget == null || budget < 0) {
      return _usage('--budget needs a non-negative number of unprobed files');
    }
    for (final entry in parsed.entries) {
      final probe = parsed.probes[entry.path];
      if (!File(_rooted(root, entry.path)).existsSync()) {
        log(
          '${'missing'.padRight(9)} ${entry.path} — declared, but not in the tree',
        );
        continue;
      }
      if (probe == null) {
        log('${'unprobed'.padRight(9)} ${entry.path} — ${entry.reason}');
        continue;
      }
      log(
        '${probe.verdict.wire.padRight(9)} ${entry.path} — '
        '${probe.mutants} mutants, ${probe.survivors} survived, '
        '${probe.seconds}s — ${entry.reason}',
      );
    }
    final missing = parsed.entries
        .where(
          (MutationExclusion entry) =>
              !File(_rooted(root, entry.path)).existsSync(),
        )
        .length;
    log(
      'mutation_gate: ${parsed.entries.length} declared, '
      '${parsed.unprobed.length} unprobed (budget $budget), '
      '${parsed.ghostProbes.length} probed and promoted, $missing missing',
    );
    if (!command.flag('strict')) return 0;
    if (missing > 0) {
      log(
        'mutation_gate: $missing declared exclusion(s) name no file — a stale '
        'row cannot be probed and cannot stay',
      );
      return 1;
    }
    if (parsed.unprobed.length > budget) {
      log(
        'mutation_gate: ${parsed.unprobed.length} exclusion(s) have no probe '
        'behind them and the budget is $budget — probe one, do not raise it',
      );
      return 1;
    }
    return 0;
  }

  /// Probes one declared exclusion and records what it found.
  Future<int> _probeExclusion(
    String path,
    Exclusions parsed,
    ArgResults command,
    String root,
  ) async {
    final declared = parsed.entries.where(
      (MutationExclusion entry) => entry.path == path,
    );
    if (declared.isEmpty) {
      return _usage('$path is not declared in $_exclusionRegistry');
    }
    final seconds = int.tryParse(command.option('probe-timeout')!);
    if (seconds == null || seconds < 1) {
      return _usage('--probe-timeout needs a positive number of seconds');
    }
    final manifestFile = File(_rooted(root, _ratchetManifest));
    if (!manifestFile.existsSync()) {
      return _usage('no manifest at $_ratchetManifest');
    }
    final manifest = manifestFile.readAsStringSync();
    final work = Directory.systemTemp.createTempSync('mutation_probe_');
    try {
      final config = File('${work.path}/probe-scope.xml')
        ..writeAsStringSync(_withFiles(manifest, <String>[path]));
      final out = '${work.path}/report';
      final watch = Stopwatch()..start();
      final code = await probeRunner(
        config.path,
        out,
        root,
        Duration(seconds: seconds),
      );
      watch.stop();
      final report = _findReport(out);
      final grade = report == null ? null : _tryRows(report.readAsStringSync());
      // A report is the verdict; an exit code is not. `mutation_test` exits
      // non-zero on a *successful* census and on survivors alike, so only a
      // report can say whether anything survived.
      final verdict = report == null
          ? code == 2
                ? ExclusionVerdict.timeout
                : ExclusionVerdict.noReport
          : grade != null && grade.survivors.isEmpty
          ? ExclusionVerdict.promotable
          : ExclusionVerdict.excluded;
      final probe = ExclusionProbe(
        path: path,
        verdict: verdict,
        mutants: grade?.mutants.length ?? 0,
        survivors: grade?.survivors.length ?? 0,
        seconds: watch.elapsed.inSeconds,
      );
      if (command.flag('dry-run')) {
        log('would record  ${renderProbe(probe)}');
        return 0;
      }
      _appendProbe(File(_rooted(root, _exclusionLedger)), probe);
      log('recorded  ${renderProbe(probe)}');
      if (verdict != ExclusionVerdict.promotable) return 0;
      return await _promote(path, manifestFile, root, out);
    } finally {
      if (work.existsSync()) work.deleteSync(recursive: true);
    }
  }

  /// Moves a probed-clean file out of the registry and into the manifest, then
  /// re-measures the weights the shard maths reads.
  Future<int> _promote(
    String path,
    File manifestFile,
    String root,
    String sweepDir,
  ) async {
    // Read the manifest again: a promotion follows a probe, and the probe may
    // have been the previous promotion's successor.
    final current = manifestFile.readAsStringSync();
    final files = <String>[...MutationScope.parse(current).explicitFiles, path]
      ..sort();
    manifestFile.writeAsStringSync(_withFiles(current, files));
    final registryFile = File(_rooted(root, _exclusionRegistry));
    final kept = parseExclusions(
      registryFile.readAsStringSync(),
      '',
    ).entries.where((MutationExclusion entry) => entry.path != path);
    registryFile.writeAsStringSync(_renderExclusions(kept));
    final census = await _measureWeights(
      files,
      _rooted(root, _ratchetWeights),
      sweepDir,
      manifestFile.path,
      allowDirty: true,
      packageDir: root,
      root: root,
    );
    log('promoted  $path — it is swept now, and the registry lost a row');
    if (census != 0) {
      log(
        'mutation_gate: the promotion stands but the census failed — '
        're-run --measure-weights before trusting a shard plan',
      );
      return 2;
    }
    return 0;
  }
}

/// Rewrites the registry with [entries], preserving the reason column.
///
/// Deterministic: sorted by path, so a promotion produces a byte-identical file
/// from the same inputs (rule 2 of this package's `AGENTS.md`).
String _renderExclusions(Iterable<MutationExclusion> entries) {
  final sorted = entries.toList()
    ..sort(
      (MutationExclusion a, MutationExclusion b) => a.path.compareTo(b.path),
    );
  final buffer = StringBuffer()
    ..writeln('# mutation-exclusions.txt — declared out of the sweep, with a')
    ..writeln(
      '# probe behind every row. `zmutation_gate exclusions --probe <path>`',
    )
    ..writeln(
      '# writes the verdict and promotes a clean file into the manifest.',
    )
    ..writeln('# <path><TAB><reason>');
  for (final entry in sorted) {
    buffer.writeln('${entry.path}\t${entry.reason}');
  }
  return buffer.toString();
}

/// Appends [probe] to the ledger, replacing the path's previous row.
void _appendProbe(File ledger, ExclusionProbe probe) {
  final rows = <String>[
    if (ledger.existsSync())
      for (final line in ledger.readAsLinesSync())
        if (line.trim().isNotEmpty && !line.trimLeft().startsWith('#'))
          if (line.split('\t').first.trim() != probe.path) line,
    renderProbe(probe),
  ]..sort();
  ledger.writeAsStringSync(
    '${<String>['# mutation-exclusion-probes.txt — one row per probe:', '# <path><TAB><verdict><TAB><mutants><TAB><survivors><TAB><seconds>', ...rows].join('\n')}\n',
  );
}

/// [manifest] with its `<files>` block replaced by [files].
///
/// `MutationScope.emitSubset` filters the entries a document already lists, so
/// it can narrow a scope but never widen one — and widening is exactly what a
/// promotion is. Everything else (`<commands>`, `<package>` routing, the
/// comments) is carried through verbatim, because the probe runs the same
/// command the scope runs.
String _withFiles(String manifest, Iterable<String> files) {
  final sorted = files.toList()..sort();
  final block = <String>[
    '  <files>',
    for (final file in sorted)
      '    <file>${MutationScope.escapeText(file)}</file>',
    '  </files>',
  ].join('\n');
  final existing = RegExp(r'[ \t]*<files>.*?</files>', dotAll: true);
  if (existing.hasMatch(manifest)) {
    return manifest.replaceFirst(existing, block);
  }
  return manifest.replaceFirst('</mutations>', '$block\n</mutations>');
}

extension _GateCommandInertExclusions on GateCommand {
  /// Lists the exclusion proofs no scoped source matches any more.
  ///
  /// An exclusion is a proof of equivalence, so one that masks nothing is
  /// stale: the mutant it was proved against is no longer excluded, or the
  /// source moved and the proof needs re-deriving. `--strict` turns that into
  /// a failure, the shape `--survey` already uses.
  int _inertExclusions(
    ArgResults options,
    MutationScope scope,
    List<String> scopeFiles,
    String root,
  ) {
    final sources = <String, String>{
      for (final path in scopeFiles)
        if (File(_rooted(root, path)).existsSync())
          path: File(_rooted(root, path)).readAsStringSync(),
    };
    final inert = scope.inertExclusions(
      sources,
      candidateFiles: _candidateFiles(root),
    );
    if (options.flag('json')) {
      _logJson(<String, Object?>{
        'checked': sources.length,
        'proofs': scope.exclusions.length,
        'inert': <Map<String, Object?>>[
          for (final exclusion in inert)
            <String, Object?>{
              'pattern': exclusion.pattern,
              'dotAll': exclusion.dotAll,
              'reason': exclusion.reason,
              'owner': exclusion.owner,
            },
        ],
      });
    } else {
      for (final exclusion in inert) {
        log('inert  $exclusion');
      }
      log(
        'mutation_gate: ${inert.length} inert of ${scope.exclusions.length} '
        'exclusion proof(s), ${sources.length} source(s) checked',
      );
    }
    return options.flag('strict') && inert.isNotEmpty ? 1 : 0;
  }
}
