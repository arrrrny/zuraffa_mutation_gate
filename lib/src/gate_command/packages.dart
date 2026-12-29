part of '../gate_command.dart';

extension _GateCommandPackages0 on GateCommand {
  /// [scope] with the workspace routing table discovered from the tree.
  ///
  /// Explicit `<package>` blocks win per root: a manifest that pins a package's
  /// command is a decision, and discovery only fills the roots it did not.
  MutationScope _withWorkspace(
    MutationScope scope,
    bool discover,
    String root,
  ) {
    if (!discover) {
      return scope;
    }
    final discovered = Workspace.discover(root: root).packages;
    return scope.withPackages(<WorkspacePackage>[
      ...scope.packages,
      for (final package in discovered)
        if (!scope.packages.any(
          (WorkspacePackage declared) => declared.root == package.root,
        ))
          package,
    ]);
  }
}

extension _GateCommandPackageCommands on GateCommand {
  /// [scope]'s subset of [files] with one test-command leg per federated
  /// package the kept files route to.
  ///
  /// `mutation_test` reads only the legacy `<commands>` block: it runs every
  /// `<command>` leg in document order and stops at the first failing one. The
  /// root command alone runs the root package's tests, and the root suite never
  /// imports a federated member, so every member mutant survived a sweep that
  /// never ran its tests (0% kill rate, issue #75). The subset already carries
  /// the owning `<package>` blocks, so the legs are derived from the same
  /// owners: each runs its package's own command in the package's directory,
  /// which keeps a Flutter member on the Flutter runner beside a Dart root.
  ///
  /// A manifest with no `<command>` is returned untouched: there is no legacy
  /// command to complete, and a single-package subset stays byte-identical.
  String _routedSubset(MutationScope scope, Iterable<String> files) {
    final manifest = scope.emitSubset(files);
    final owners = <WorkspacePackage>[];
    for (final file in files) {
      final owner = scope.packageFor(file);
      if (owner == null ||
          owner.root == '.' ||
          owner.testCommand.trim().isEmpty) {
        continue;
      }
      if (owners.any((WorkspacePackage known) => known.root == owner.root)) {
        continue;
      }
      owners.add(owner);
    }
    if (owners.isEmpty) return manifest;
    owners.sort(
      (WorkspacePackage a, WorkspacePackage b) => a.root.compareTo(b.root),
    );

    final XmlDocument document;
    try {
      document = XmlDocument.parse(manifest);
    } on XmlException {
      return manifest;
    }
    final commands = document.findAllElements('command').toList();
    if (commands.isEmpty) return manifest;
    // The legacy root test leg is the template: its attributes carry the
    // scope's own group, return value, timeout and runner flags, so a package
    // leg runs under the same contract instead of a hard-coded one. Position
    // is not a signal (a compile or member leg may be listed first), so the
    // leg is selected by directory, preferring the `test` group.
    final rootLegs = commands.where((XmlElement command) {
      final directory = WorkspacePackage.normalize(
        command.getAttribute('working-directory') ?? '.',
      );
      return directory.isEmpty || directory == '.';
    });
    final template =
        rootLegs
            .where(
              (XmlElement command) => command.getAttribute('group') == 'test',
            )
            .firstOrNull ??
        rootLegs.firstOrNull;
    // Every attribute but the directory rides along: a leg is the same test
    // command run in another package, so retry, fail-fast,
    // test-stall-timeout, reporter and the rest keep their meaning.
    final attributes = <String, String>{
      'group': 'test',
      'expected-return': '0',
    };
    for (final attribute in template?.attributes ?? const <XmlAttribute>[]) {
      final name = attribute.name.local;
      if (name == 'working-directory') continue;
      attributes[name] = attribute.value;
    }
    final legs = <String>[];
    for (final owner in owners) {
      final covered = commands.any(
        (XmlElement command) =>
            WorkspacePackage.normalize(
                  command.getAttribute('working-directory') ?? '.',
                ) ==
                WorkspacePackage.normalize(owner.root) &&
            command.innerText.trim() == owner.testCommand.trim(),
      );
      if (covered) continue;
      legs.add(
        '    <command '
        '${attributes.entries.map((MapEntry<String, String> entry) => '${entry.key}="${_escapeAttribute(entry.value)}"').join(' ')} '
        'working-directory="${_escapeAttribute(owner.root)}">'
        '${MutationScope.escapeText(owner.testCommand)}</command>',
      );
    }
    if (legs.isEmpty) return manifest;
    // A comment or CDATA section may spell `</commands>` in prose, and the
    // first textual match would then receive the legs (inert commands, or an
    // illegal comment when a leg carries `--`). The closing tag is located in
    // a masked copy whose offsets are preserved -- the same approach
    // `_syncManifest` takes for `<files>` -- and the legs are spliced into the
    // original document at that offset.
    final masked = _maskedXml(manifest);
    final closing = masked.indexOf('</commands>');
    if (closing < 0) return manifest;
    var indentStart = closing;
    while (indentStart > 0 &&
        (manifest[indentStart - 1] == ' ' ||
            manifest[indentStart - 1] == '\t')) {
      indentStart--;
    }
    final indent = manifest.substring(indentStart, closing);
    return manifest.replaceRange(
      indentStart,
      closing,
      '${legs.join('\n')}\n$indent',
    );
  }
}

extension _GateCommandPackages1 on GateCommand {
  /// Sweeps each package's files with that package's own command and grades
  /// every report, aggregating one kill rate.
  ///
  /// A root sweep of a federated workspace imports no sub-package, so every
  /// sub-package mutant survives a suite that never ran its tests. Routing the
  /// files to their owner is the difference between a real verdict and a false
  /// red.
  Future<int> _runPackages({
    required MutationScope scope,
    required String configPath,
    required List<String> files,
    required String outDir,
    required int minKillRate,
    required bool json,
    required bool failFast,
    int? commandTimeout,
    required String checkoutRoot,
    required SweepRunner runner,
    bool strict = false,
    MutationWeights? weights,
  }) async {
    final fallback = WorkspacePackage(
      root: '.',
      testCommand:
          _scopeCommands(configPath, checkoutRoot).firstOrNull ??
          'dart test -j 2',
    );
    final owners = <String, WorkspacePackage>{};
    final groups = <String, List<String>>{};
    for (final file in files) {
      final owner = scope.packageFor(file) ?? fallback;
      owners[owner.root] = owner;
      groups.putIfAbsent(owner.root, () => <String>[]).add(file);
    }
    final roots = groups.keys.toList()..sort();
    var judged = 0;
    var notKilled = 0;
    // 0 pass, 1 gate failure, 2 configuration failure: the worst package wins,
    // so a config error is never reported as a mere survivor.
    var worst = 0;
    final verdicts = <Map<String, Object?>>[];
    final failures = <Map<String, Object?>>[];

    // The source manifest's own per-package <command timeout>, keyed by
    // working-directory; the synthesized manifest must not replace it with the
    // 900 default when --command-timeout is omitted. An unreadable manifest
    // yields no timeouts, and the per-package manifests fall back to 900.
    Map<String, int> manifestTimeouts = const <String, int>{};
    try {
      manifestTimeouts = _manifestCommandTimeouts(
        File(_rooted(checkoutRoot, configPath)).readAsStringSync(),
      );
    } on FileSystemException {
      // The sweep reads the same manifest through its own path and fails there
      // too; the per-package manifests fall back to the default.
    }

    /// Emits the one JSON document (when asked), then answers [code].
    ///
    /// Every exit goes through here: a `--fail-fast` return used to leave the
    /// loop before the document was printed, so the run a machine consumer
    /// cares about most wrote zero bytes.
    int settle(int code) {
      final rate = GateCommand.killRate(judged, notKilled);
      if (json) {
        _logJson(<String, Object?>{
          'packages': verdicts,
          'failures': failures,
          'killRate': rate,
          'minKillRate': minKillRate,
          'passed': worst == 0 && rate >= minKillRate,
        });
      }
      return code;
    }

    for (final root in roots) {
      final package = owners[root]!;
      final packageFiles = groups[root]!;
      final dir = _rooted(checkoutRoot, '$outDir/${_packageArtifactDir(root)}');
      final config = File('$dir/scope.xml')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          _packageManifest(
            package,
            packageFiles,
            exclusions: scope.exclusions,
            commandTimeout: commandTimeout,
            manifestTimeout:
                manifestTimeouts[WorkspacePackage.normalize(package.root)],
          ),
        );
      final exit = await runner(
        config.path,
        dir,
        root == '.' ? checkoutRoot : _rooted(checkoutRoot, root),
      );
      // The JSON report names every swept file, so INCOMPLETE sees the whole
      // scope; but JSON --strict trusts the files list — only UNLISTED scoped
      // files land in zeroMutantFiles, so a listed file with zero mutants
      // passes --strict (unlike the xunit path, which flags them via
      // withScope).
      final jsonReport = _findJsonReport(dir);
      final report = jsonReport ?? _findReport(dir);
      if (report == null) {
        stderr.writeln(
          'mutation_gate: ${package.root} sweep exited $exit and wrote no '
          'xunit or JSON report under $dir',
        );
        failures.add(<String, Object?>{
          'package': package.root,
          'exit': exit,
          'reason': 'wrote no xunit or JSON report',
        });
        if (worst < 2) worst = 2;
        if (failFast) return settle(2);
        continue;
      }
      MutationGrade graded;
      if (jsonReport != null) {
        final parsed = JsonMutationReport.parse(
          jsonReport.readAsStringSync(),
          origin: jsonReport.path,
        );
        // An unlisted scoped file was not swept (a zero-mutant file for --strict).
        final scoped = <String>[
          for (final file in packageFiles) _under(package.root, file),
        ];
        final listed = parsed.files.map(MutationScope.normalizePath).toSet();
        graded = MutationGrade(
          mutants: parsed.grade.mutants,
          zeroMutantFiles: [
            for (final file in scoped)
              if (!listed.contains(MutationScope.normalizePath(file))) file,
          ]..sort(),
        );
      } else {
        final source = report.readAsStringSync();
        final parsed = _tryRows(source);
        if (parsed == null) {
          stderr.writeln(
            'mutation_gate: ${report.path} is not a mutation_test report',
          );
          failures.add(<String, Object?>{
            'package': package.root,
            'exit': exit,
            'reason': 'not a mutation_test report: ${report.path}',
          });
          if (worst < 2) worst = 2;
          if (failFast) return settle(2);
          continue;
        }
        graded = parsed.withScope(<String>[
          for (final file in packageFiles) _under(package.root, file),
        ]);
      }
      // Issue #93: a sweep short of the plan is INCOMPLETE (exit 3), never a
      // kill-rate failure and never a pass.
      final planned = plannedMutants(packageFiles, weights);
      final incomplete = incompleteExit(
        planned,
        graded.mutants.length,
        package.root,
      );
      if (incomplete != 0) {
        failures.add(<String, Object?>{
          'package': package.root,
          'exit': incomplete,
          'reason':
              'incomplete: planned $planned, '
              'completed ${graded.mutants.length}',
        });
        return settle(incomplete);
      }
      if (graded.mutants.isEmpty) {
        // An empty report is not a 100% pass. With weights the INCOMPLETE
        // verdict above fires first; without them this is the no-evidence refusal.
        stderr.writeln(
          'mutation_gate: FAIL — ${package.root} sweep exited $exit and '
          'recorded 0 mutants under $dir',
        );
        failures.add(<String, Object?>{
          'package': package.root,
          'exit': exit,
          'reason': 'recorded 0 mutants',
        });
        if (worst < 2) worst = 1;
        if (failFast) return settle(1);
        continue;
      }
      // --strict fails a scoped file that produced no mutant; on the JSON path
      // only unlisted files reach zeroMutantFiles (the files list is trusted),
      // while the xunit path flags them via withScope — the JSON leniency is
      // the tested, intended behavior.
      if (strict && graded.zeroMutantFiles.isNotEmpty) {
        if (worst < 1) worst = 1;
        stderr.writeln(
          'mutation_gate: FAIL — ${package.root} produced no mutant in:',
        );
        for (final file in graded.zeroMutantFiles) {
          stderr.writeln('    $file');
        }
        failures.add(<String, Object?>{
          'package': package.root,
          'exit': 1,
          'reason': 'zero-mutant files: ${graded.zeroMutantFiles.join(', ')}',
        });
        if (failFast) return settle(1);
      }
      judged += graded.mutants.length - graded.excludedCount;
      notKilled += graded.survivors.length;
      if (json) {
        verdicts.add(<String, Object?>{
          'package': package.root,
          ...graded.toJson(),
        });
      } else {
        for (final line in graded.describe()) {
          log('${package.root}: $line');
        }
      }
    }
    // One verdict: the floor is a property of the aggregate kill rate, not of
    // any single package. A package below the floor with no survivors (every
    // mutant excluded, say) prints `pass` and would fail the run silently, and
    // a low package beside a high one can still meet the documented floor.
    final rate = GateCommand.killRate(judged, notKilled);
    if (worst != 0) return settle(worst);
    if (rate < minKillRate) {
      stderr.writeln(
        'mutation_gate: FAIL — kill rate $rate% is below the --min-kill-rate '
        'floor of $minKillRate%',
      );
      return settle(1);
    }
    if (!json) {
      log('mutation_gate: pass — ${roots.length} package(s), kill rate $rate%');
    }
    return settle(0);
  }
}

/// A per-package artifact directory that two distinct roots can never share.
///
/// `root.replaceAll('/', '_')` mapped `a/b_c` and `a_b/c` onto the same
/// `a_b_c`, so one package's `scope.xml` and report overwrote the other's.
/// Percent-encoding is self-delimiting (`/` becomes `%2F` and `%` itself
/// `%25`), so no two roots encode alike (`a_/b` → `a_%2Fb` vs `a/_b` →
/// `a%2F_b`), and the `pkg-` prefix keeps every non-root slug distinct from
/// the root package's readable `root` directory.
String _packageArtifactDir(String root) {
  if (root == '.') {
    return 'root';
  }
  return 'pkg-${Uri.encodeComponent(root)}';
}

/// The per-package `<command timeout="...">` of a federated source manifest,
/// keyed by working-directory (the package root; missing attribute = root).
/// `_packageManifest` synthesizes one command per package and would otherwise
/// substitute the 900 default, dropping the manifest's own bound (#123); an
/// unparseable manifest yields no timeouts and the per-package manifests
/// fall back to the 900 default, and the run continues.
Map<String, int> _manifestCommandTimeouts(String source) {
  final timeouts = <String, int>{};
  try {
    final document = XmlDocument.parse(source);
    for (final command in document.findAllElements('command')) {
      final raw = command.getAttribute('timeout');
      if (raw == null) continue;
      final timeout = int.tryParse(raw);
      if (timeout == null) continue;
      final directory = WorkspacePackage.normalize(
        command.getAttribute('working-directory') ?? '.',
      );
      timeouts[directory] = timeout;
    }
  } on XmlException {
    // Unparseable manifest: no timeouts; the per-package manifests carry the
    // 900 default exactly as before and the run continues.
  }
  return timeouts;
}

/// The one-package manifest a routed sweep runs: this package's files, this
/// package's command, and the scope's exclusion proofs.
///
/// The proofs must ride along: a federated sweep that drops them turns every
/// proved-equivalent mutant into a false survivor. [commandTimeout] overrides
/// the bound, exactly as `--command-timeout` does for a non-federated sweep;
/// [manifestTimeout] is the source manifest's own per-package `<command
/// timeout>`, preserved when [commandTimeout] is absent; the 900 default
/// applies only when neither specifies one.
String _packageManifest(
  WorkspacePackage package,
  List<String> files, {
  List<ScopeExclusion> exclusions = const <ScopeExclusion>[],
  int? commandTimeout,
  int? manifestTimeout,
}) {
  final buffer = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<mutations version="1.2">')
    ..writeln('  <files>');
  for (final file in files) {
    buffer.writeln(
      '    <file>${MutationScope.escapeText(_under(package.root, file))}'
      '</file>',
    );
  }
  buffer.writeln('  </files>');
  if (exclusions.isNotEmpty) {
    buffer.writeln('  <exclude>');
    for (final exclusion in exclusions) {
      final dotAll = exclusion.dotAll ? ' dotAll="true"' : '';
      buffer.writeln(
        '    <regex pattern="${_escapeAttribute(exclusion.pattern)}"'
        '$dotAll/>',
      );
    }
    buffer.writeln('  </exclude>');
  }
  buffer
    ..writeln('  <commands>')
    ..writeln(
      '    <command group="test" expected-return="0" working-directory="." '
      'timeout="${commandTimeout ?? manifestTimeout ?? 900}">'
      '${MutationScope.escapeText(package.testCommand)}'
      '</command>',
    )
    ..writeln('  </commands>')
    ..writeln('</mutations>');
  return buffer.toString();
}

/// [value] escaped for an XML attribute delimited by double quotes.
///
/// CR/LF/TAB must be character references: attribute-value normalization
/// rewrites a literal one to a space when the manifest is re-parsed.
String _escapeAttribute(String value) =>
    MutationScope.escapeText(value)
        .replaceAll('"', '&quot;')
        .replaceAll('\r', '&#13;')
        .replaceAll('\n', '&#10;')
        .replaceAll('\t', '&#9;');

/// [file] relative to [root]: the spelling a package's own sweep resolves.
String _under(String root, String file) =>
    root == '.' || !file.startsWith('$root/')
    ? file
    : file.substring(root.length + 1);

/// Whether [xunitXml] declares any `<testsuite tests=…>` total.
///
/// Tells "a fixture report with no totals" (graded row by row) apart from "a
/// report whose totals are malformed" (a configuration error, exit 2).
bool _declaresSuiteTotals(String xunitXml) {
  try {
    return XmlDocument.parse(xunitXml)
        .findAllElements('testsuite')
        .any((XmlElement suite) => suite.getAttribute('tests') != null);
  } on XmlException {
    return false;
  }
}

/// The HTML completeness report a sweep writes beside its xunit sibling.
String? _siblingHtmlReport(String? reportPath) => reportPath == null
    ? null
    : '${File(reportPath).parent.path}/mutation-test-report.html';

extension _GateCommandRun2 on GateCommand {
  /// Scoped files the HTML completeness evidence does not account for.
  ///
  /// Only a `0 / 0` row is evidence: it proves the sweep covered the file and
  /// found nothing to mutate. A row with counts means the file *was* mutated,
  /// so the xunit report owes its mutants — HTML cannot waive that.
  List<String> _zeroMutantUncovered(
    String? evidencePath,
    List<String> files, {
    ScopeNamespace? namespace,
  }) {
    if (evidencePath == null || !File(evidencePath).existsSync()) {
      return files;
    }
    final zeroRows = <String>{
      for (final row in _zeroMutantRows(File(evidencePath).readAsStringSync()))
        namespace?.toManifest(row) ?? row,
    };
    return <String>[
      for (final file in files)
        if (!zeroRows.contains(file)) file,
    ];
  }
}

/// The file rows of a `mutation_test` HTML report that record `0 / 0`.
///
/// Each file row spans several lines and nests its own detection-rate table,
/// so row depth is tracked: the nested `</tr>` must not end the file row
/// before its counts are read.
Set<String> _zeroMutantRows(String html) {
  final zero = <String>{};
  String? current;
  var depth = 0;
  for (final line in html.split('\n')) {
    if (line.contains('class="FileLink"')) {
      final match = RegExp(r'<a [^>]*>(.*?)</a>').firstMatch(line);
      current = match?.group(1);
      depth = 1;
      if (current != null && line.contains('0 / 0')) zero.add(current);
      continue;
    }
    if (depth > 0) {
      if (current != null && line.contains('0 / 0')) zero.add(current);
      depth += '<tr'.allMatches(line).length;
      depth -= '</tr>'.allMatches(line).length;
      if (depth <= 0) {
        depth = 0;
        current = null;
      }
    }
  }
  return zero;
}

extension _GateCommandRun3 on GateCommand {
  /// Scoped files the report never mentions.
  ///
  /// A file is covered when the xunit report carries its `classname`, or when
  /// the HTML evidence records a `0 / 0` row for it — the same pair the sweep
  /// writes, graded the way the sweep means it.
  List<String> _uncoveredFiles(
    String source,
    List<String> scopeFiles,
    String? evidencePath, {
    ScopeNamespace? namespace,
  }) {
    final parsed = _tryRows(source);
    if (parsed == null) {
      return scopeFiles;
    }
    final rows = namespace?.mapGrade(parsed) ?? parsed;
    final zeroRows = evidencePath != null && File(evidencePath).existsSync()
        ? <String>{
            for (final row in _zeroMutantRows(
              File(evidencePath).readAsStringSync(),
            ))
              namespace?.toManifest(row) ?? row,
          }
        : const <String>{};
    return <String>[
      for (final file in rows.withScope(scopeFiles).zeroMutantFiles)
        if (!zeroRows.contains(file)) file,
    ];
  }
}
