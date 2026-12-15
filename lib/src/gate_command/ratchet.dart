part of '../gate_command.dart';

/// The files the ratchet reads and rewrites.
const String _ratchetRegistry = 'mutation-sweep-backlog.txt';
const String _ratchetManifest = 'mutation-scope.xml';
const String _ratchetWeights = 'mutation-weights.txt';
const String _ratchetInventory = 'test/mutation_scope_inventory_test.dart';
const String _ratchetReport = 'mutation-ratchet-survivors.md';

/// Walks this package's mutation backlog down, unattended.
///
///     zmutation_gate ratchet [--budget <n>] [--max-files <n>] [--dry-run]
///
/// The Dart twin of `scripts/mutation_ratchet.sh`: census the backlog by mass,
/// promote the cheapest batch into the scope, re-measure the weights, sweep the
/// batch, and keep the promotion only when nothing survived. A file that cannot
/// be promoted stays a declared to-do — nothing is ever excluded here.
extension _GateCommandRatchet on GateCommand {
  Future<int> _ratchet(ArgResults command) async {
    final budget = int.tryParse(command.option('budget')!);
    if (budget == null || budget < 1) {
      return _usage('--budget needs a positive number of mutants');
    }
    final maxFiles = int.tryParse(command.option('max-files')!);
    if (maxFiles == null || maxFiles < 1) {
      return _usage('--max-files needs a positive number of files');
    }
    final dryRun = command.flag('dry-run');

    final registryFile = File(_ratchetRegistry);
    if (!registryFile.existsSync()) {
      return _usage('no registry at $_ratchetRegistry');
    }
    final manifestFile = File(_ratchetManifest);
    if (!manifestFile.existsSync()) {
      return _usage('no manifest at $_ratchetManifest');
    }
    final backlog = _ratchetRows(registryFile);
    if (backlog.isEmpty) {
      log('mutation_ratchet: the backlog is empty — nothing to do');
      return 0;
    }

    final registryBackup = registryFile.readAsStringSync();
    final manifestBackup = manifestFile.readAsStringSync();
    final weightsFile = File(_ratchetWeights);
    final weightsBackup = weightsFile.existsSync()
        ? weightsFile.readAsStringSync()
        : null;
    final work = Directory.systemTemp.createTempSync('mutation_ratchet_');
    try {
      // 1. CENSUS: count each backlog file's mutants, so the batch is chosen by
      // MASS and not by filename order.
      final censusScope = File('${work.path}/backlog-scope.xml')
        ..writeAsStringSync(_ratchetCensusManifest(backlog));
      final censusWeights = '${work.path}/weights.txt';
      final census = await _measureWeights(
        backlog,
        censusWeights,
        '${work.path}/census',
        censusScope.path,
        allowDirty: true,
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
      final order =
          <(int, String)>[for (final path in backlog) (mass[path] ?? 0, path)]
            ..sort(((int, String) a, (int, String) b) {
              final byMass = a.$1.compareTo(b.$1);
              return byMass != 0 ? byMass : a.$2.compareTo(b.$2);
            });
      final batch = <(int, String)>[];
      var total = 0;
      // `take` rather than a counted loop: the first file is always promoted
      // (its own mass may exceed the budget), later ones only when they fit.
      for (final (count, path) in order.take(maxFiles)) {
        if (batch.isNotEmpty && total + count > budget) continue;
        batch.add((count, path));
        total += count;
      }
      log('mutation_ratchet: batch (mutants, file):');
      for (final (count, path) in batch) {
        log('    $count\t$path');
      }
      if (dryRun) return 0;

      // 3. SWEEP: promote, re-weigh, then grade only the promoted files.
      for (final (_, path) in batch) {
        _ratchetPromote(path);
      }
      final scope = MutationScope.parse(manifestFile.readAsStringSync());
      final batchFiles = batch.map(((int, String) row) => row.$2).toList();
      final batchSource = _ratchetBatchManifest(
        batchFiles,
        manifestFile.readAsStringSync(),
      );
      final batchManifest = File('${work.path}/batch.xml')
        ..writeAsStringSync(batchSource);
      // Re-measure BEFORE the sweep: the suite asserts the weights table
      // describes the scope exactly, so a promoted file with no row makes it
      // fail on unmutated source and mutation_test aborts before grading.
      final reweigh = await _measureWeights(
        scope.explicitFiles,
        _ratchetWeights,
        '${work.path}/reweigh',
        _ratchetManifest,
        allowDirty: true,
      );
      if (reweigh != 0) {
        _ratchetRestore(registryBackup, manifestBackup, weightsBackup);
        stderr.writeln(
          'mutation_ratchet: could not re-measure the weights — batch '
          'reverted',
        );
        return 1;
      }

      final sweepExit = await sweepRunner(
        batchManifest.path,
        'mutation-out',
        '.',
      );
      // A sweep writes mutants into the real sources; it must leave none
      // behind before the verdict is read.
      await Process.run('git', <String>['checkout', '--', 'lib']);

      // 4. VERDICT.
      final survivors = _ratchetSurvivors('mutation-out', sweepExit);
      if (survivors.isNotEmpty) {
        _ratchetRestore(registryBackup, manifestBackup, weightsBackup);
        File(
          _ratchetReport,
        ).writeAsStringSync(survivors.map((String row) => '$row\n\n').join());
        stderr.writeln(
          'mutation_ratchet: survivors — the batch cannot land yet:',
        );
        for (final row in survivors) {
          stderr.writeln('    $row');
        }
        return 1;
      }

      final remaining = _ratchetRows(registryFile).length;
      final inventory = File(_ratchetInventory);
      final inventorySource = inventory.readAsStringSync();
      final budgetLine = RegExp(r'const int mutationBacklogBudget = \d+;');
      if (!budgetLine.hasMatch(inventorySource)) {
        stderr.writeln(
          'mutation_ratchet: no mutationBacklogBudget constant to lower',
        );
        return 1;
      }
      inventory.writeAsStringSync(
        inventorySource.replaceFirst(
          budgetLine,
          'const int mutationBacklogBudget = $remaining;',
        ),
      );
      log(
        'mutation_ratchet: backlog now $remaining entries, budget lowered to '
        '$remaining',
      );
      log('mutation_ratchet: batch landed cleanly');
      return 0;
    } finally {
      work.deleteSync(recursive: true);
    }
  }
}

/// The non-comment rows of [registry], first column, unique and sorted.
List<String> _ratchetRows(File registry) => <String>{
  for (final line in registry.readAsLinesSync())
    if (line.trim().isNotEmpty && !line.trimLeft().startsWith('#'))
      line.split('\t').first.trim(),
}.toList()..sort();

/// The census manifest: the backlog files, with a command that never runs.
///
/// `mutation_test` rejects a config with no verification command, and the
/// census is `--dry`, which records every mutant Undetected and executes no
/// command at all (issue #130).
String _ratchetCensusManifest(List<String> files) =>
    _ratchetManifestText(files, 'true');

/// The sweep manifest: the promoted files under the scope's own commands,
/// with `working-directory` resolved to this package.
///
/// The manifest lives in a temp dir, so `.` would point at a directory with no
/// `pubspec.yaml` and mutation_test would abort before grading.
String _ratchetBatchManifest(List<String> files, String manifestSource) {
  final commands = _commandsBlock(manifestSource);
  final root = Directory.current.path;
  final patched = commands.contains('working-directory="')
      ? commands.replaceAll(
          RegExp(r'working-directory="[^"]*"'),
          'working-directory="$root"',
        )
      : commands.replaceFirst(
          '<command ',
          '<command working-directory="$root" ',
        );
  return _ratchetManifestText(files, patched, rawCommands: true);
}

String _ratchetManifestText(
  List<String> files,
  String commands, {
  bool rawCommands = false,
}) {
  final buffer = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<mutations version="1.2">')
    ..writeln('  <files>');
  for (final file in files) {
    buffer.writeln('    <file>$file</file>');
  }
  buffer.writeln('  </files>');
  if (rawCommands) {
    buffer.writeln('  $commands');
  } else {
    buffer
      ..writeln('  <commands>')
      ..writeln(
        '    <command group="test" expected-return="0" '
        'working-directory="${Directory.current.path}">$commands</command>',
      )
      ..writeln('  </commands>');
  }
  buffer.writeln('</mutations>');
  return buffer.toString();
}

/// Moves [path] from the backlog registry into the scope manifest.
void _ratchetPromote(String path) {
  final manifest = File(_ratchetManifest);
  final source = manifest.readAsStringSync();
  if (!source.contains('<file>$path</file>')) {
    manifest.writeAsStringSync(
      source.replaceFirst('  </files>', '    <file>$path</file>\n  </files>'),
    );
  }
  final registry = File(_ratchetRegistry);
  final kept = <String>[
    for (final line in registry.readAsLinesSync())
      if (!line.startsWith('$path\t')) line,
  ];
  registry.writeAsStringSync(kept.isEmpty ? '' : '${kept.join('\n')}\n');
}

/// Puts the registry, the manifest and the weights table back.
void _ratchetRestore(String registry, String manifest, String? weights) {
  File(_ratchetRegistry).writeAsStringSync(registry);
  File(_ratchetManifest).writeAsStringSync(manifest);
  if (weights != null) File(_ratchetWeights).writeAsStringSync(weights);
}

/// The survivors of the sweep's report, or one named finding when it cannot be
/// read.
///
/// A truncated report is a finding, not an empty sweep: grading nothing and
/// reporting a clean ratchet is the silent pass this package exists to refuse.
List<String> _ratchetSurvivors(String outDir, int sweepExit) {
  final report = _findReport(outDir);
  if (report == null) {
    return <String>[
      'MISSING REPORT\n'
          'File: $outDir\n'
          'Mutation: the sweep wrote no report, so no mutant was graded\n'
          'Sweep exit: $sweepExit',
    ];
  }
  final MutationGrade grade;
  try {
    grade = MutationGrade.parse(report.readAsStringSync());
  } on FormatException {
    return <String>['UNREADABLE REPORT\nFile: ${report.path}'];
  }
  return <String>[
    for (final mutant in grade.survivors)
      'File: ${mutant.file}\n'
          'Line: ${mutant.line ?? 0}\n'
          'Mutation: ${mutant.mutator}',
  ];
}
