part of '../gate_command.dart';

extension _GateCommandSurvey1 on GateCommand {
  /// Sweeps [requested] (or the whole scope) and prints every survivor.
  ///
  /// Returns 0 when nothing survived, 1 when something did, 2 when the question
  /// cannot be asked (no files, no command, no report) — the same exit
  /// vocabulary the gate uses, so a script can tell "clean", "survivors" and
  /// "misconfigured" apart.
  Future<int> _survey(
    List<String> requested,
    List<String> requestedCommands,
    String sweepDir,
    String configPath,
    List<String> scopeFiles, {
    required List<String> engineArgs,
    required bool json,
    required String root,
  }) async {
    final files = requested.isEmpty ? scopeFiles : requested;
    if (files.isEmpty) {
      return _usage(
        '--survey has nothing to sweep: pass --file, or a --config that lists '
        'files',
      );
    }
    final resolved = requestedCommands.isNotEmpty
        ? requestedCommands
        : _scopeCommands(configPath, root);
    if (resolved.isEmpty) {
      return _usage(
        '--survey needs a test command: pass --command, or a --config whose '
        '<commands> block names one',
      );
    }
    final outDir = _rooted(root, sweepDir);
    final survey = MutationSurvey(files: files, commands: resolved);
    final config = File('$outDir/survey-scope.xml');
    config.parent.createSync(recursive: true);
    config.writeAsStringSync(survey.manifest);

    final exit = await _guarded(
      // Forwarded engine arguments are a process-level concern, exactly as in
      // the --run path: with none, the injected/default runner keeps the sweep
      // it was given; with any, the real sweep runs so they reach the child.
      // Without this, the gate's own --allow-local-full consent never reached
      // mutation_test and a full local survey was refused by the child
      // (issue #101).
      () => engineArgs.isEmpty
          ? sweepRunner(config.path, outDir, root)
          : _sweep(config.path, outDir, root, engineArgs: engineArgs),
      root: root,
    );
    if (exit == null) return 2;
    final report = _findReport(outDir);
    if (report == null) {
      stderr.writeln(
        'mutation_gate: the survey sweep exited $exit and wrote no report '
        'under $sweepDir',
      );
      return 2;
    }
    final grade = _tryRows(report.readAsStringSync());
    if (grade == null) {
      stderr.writeln(
        'mutation_gate: ${report.path} is not a mutation_test report, so no '
        'survivor can be named',
      );
      return 2;
    }
    // A sweep that produced no mutant at all is not a clean survey: either
    // `mutation_test` never ran (it is a dependency of the CONSUMER, not of this
    // package) or the question was asked of files that carry none. Reporting
    // green here is the silent pass the gate exists to refuse.
    if (grade.mutants.isEmpty) {
      stderr.writeln(
        'mutation_gate: the survey produced no mutants at all, so nothing was '
        'probed — is `mutation_test` a dev_dependency of this package, and do '
        'these files carry any mutable operator? (${survey.files.join(', ')})',
      );
      return 2;
    }
    final survivors = survey.render(grade);
    final reported = grade.mutants
        .map((MutantResult m) => MutationScope.normalizePath(m.file))
        .toSet();
    final unmuted = <String>[
      for (final file in survey.files)
        if (!reported.contains(MutationScope.normalizePath(file))) file,
    ];
    if (json) {
      _logJson(<String, Object?>{
        'surveyed': survey.files,
        'mutants': grade.mutants.length,
        'survivors': <Map<String, Object?>>[
          for (final survivor in grade.survivors) _mutantJson(survivor),
        ],
        'unmuted': unmuted,
        'passed': survivors.isEmpty,
      });
    } else {
      log(
        'mutation_gate: surveyed ${survey.files.length} file(s) — '
        '${grade.mutants.length} mutant(s), ${survivors.length} survivor(s)',
      );
      if (unmuted.isNotEmpty) {
        log('mutation_gate: no mutants in ${unmuted.join(', ')}');
      }
      for (final line in survivors) {
        log(line);
      }
      if (survivors.isEmpty) {
        log('mutation_gate: pass — every surveyed mutant was killed');
      }
    }
    return survivors.isEmpty ? 0 : 1;
  }
}

/// The `<command>` texts a scope manifest declares, in document order.
///
/// Read as a list, not as "the" command: a manifest may ladder a cheap suite
/// ahead of the expensive ones, and `mutation_test` grades a mutant against
/// each leg in turn until one fails. Taking only the first match grades the
/// ladder's cheapest leg and calls every mutant it misses a survivor.
///
/// Read through the XML parser, not a regex: a command is shell text that
/// may legally carry `<`, `&` (as entities) or a CDATA section, and a
/// regex over the raw source truncates or misreads it. A manifest that does
/// not parse declares no command, and the caller reports the missing one.
List<String> _scopeCommands(String configPath, String root) {
  final file = File(_rooted(root, configPath));
  if (!file.existsSync()) return const <String>[];
  final XmlDocument document;
  try {
    document = XmlDocument.parse(file.readAsStringSync());
  } on XmlException {
    return const <String>[];
  }
  return <String>[
    for (final element in document.findAllElements('command'))
      if (element.innerText.trim().isNotEmpty)
        element.innerText.trim().split(RegExp(r'\s*\n\s*')).join(' ').trim(),
  ];
}
