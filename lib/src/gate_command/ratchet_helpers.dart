part of '../gate_command.dart';

/// [entry] (relative to the manifest beside [root]) as a repo-root-relative
/// path, which is what a swept ledger stores.
///
/// The prefix is the path from the git top-level to [root], not the directory
/// name. At the repo root that prefix is empty, so `lib/a.dart` stays
/// `lib/a.dart` (never `<repoName>/lib/a.dart`); for a nested package
/// `packages/foo` it is `packages/foo`, so `lib/a.dart` becomes
/// `packages/foo/lib/a.dart` (never `foo/lib/a.dart`). Outside a git work
/// tree there is no top level, so it falls back to the directory name.
String _repoTarget(String root, String entry) {
  final rootAbs = Directory(root).absolute.path;
  final gitPrefix = _gitPrefix(rootAbs);
  final String prefix;
  if (gitPrefix == null) {
    final segments = Directory(rootAbs).uri.pathSegments
        .where((String segment) => segment.isNotEmpty)
        .toList();
    prefix = segments.isEmpty ? '' : segments.last;
  } else {
    prefix = gitPrefix;
  }
  return _resolveUnder(prefix, entry);
}

List<String> _pathParts(String path) => path
    .replaceAll(r'\', '/')
    .replaceAll(RegExp(r'/+$'), '')
    .split('/')
    .where((String segment) => segment.isNotEmpty)
    .toList();

/// The path from the git work-tree root to [path], or null when [path] is
/// not inside a git work tree (or git is unavailable).
///
/// `--show-prefix` answers with the root's path to the caller in the caller's
/// own spelling, so a symlinked checkout (macOS `/tmp` is a link to
/// `/private/tmp`) yields the same repo-relative prefix as the physical path.
String? _gitPrefix(String path) {
  try {
    final result = Process.runSync('git', <String>[
      'rev-parse',
      '--show-prefix',
    ], workingDirectory: path);
    if (result.exitCode != 0) return null;
    return _pathParts((result.stdout as String).trim()).join('/');
  } on ProcessException {
    return null;
  }
}

/// The rows of a swept ledger: one path per line, `#` comments and blank lines
/// skipped, the path alone when a row carries a tab-separated note.
///
/// One parser for the queue and for the remaining-count recompute: two copies
/// of this filter drifted apart the moment one of them was refactored, and a
/// ledger read two ways reports a gap the inventory test will not reproduce.
Set<String> _sweptRows(File ledgerFile) => <String>{
  for (final line in ledgerFile.readAsLinesSync())
    if (line.trim().isNotEmpty && !line.trimLeft().startsWith('#'))
      line.split('\t').first.trim(),
};

/// The survivors of the sweep's report, or one named finding when it cannot be
/// read or recorded nothing.
///
/// A truncated report is a finding, not an empty sweep: grading nothing and
/// reporting a clean ratchet is the silent pass this package exists to refuse.
/// [namespace] maps the report's sweep-spelled rows back to the manifest
/// entries the batch was chosen from. The structured JSON report is the
/// first-class source when the engine wrote one; the xunit report is the
/// fallback.
List<String> _ratchetSurvivors(
  String outDir,
  int sweepExit,
  ScopeNamespace namespace,
) {
  final jsonReport = _findJsonReport(outDir);
  if (jsonReport != null) {
    final MutationGrade grade;
    try {
      grade = namespace
          .mapReport(
            JsonMutationReport.parse(
              jsonReport.readAsStringSync(),
              origin: jsonReport.path,
            ),
          )
          .grade;
    } on FormatException {
      return <String>['UNREADABLE REPORT\nFile: ${jsonReport.path}'];
    }
    return _survivorsFor(grade, jsonReport.path);
  }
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
    grade = namespace.mapGrade(parseMutationGrade(report.readAsStringSync()));
  } on FormatException {
    return <String>['UNREADABLE REPORT\nFile: ${report.path}'];
  }
  return _survivorsFor(grade, report.path);
}

/// The survivor rows for [grade], or the single `EMPTY REPORT` finding when the
/// sweep recorded no mutants at all — an empty batch is not a clean batch.
List<String> _survivorsFor(MutationGrade grade, String reportPath) {
  if (grade.mutants.isEmpty) {
    return <String>[
      'EMPTY REPORT\n'
          'File: $reportPath\n'
          'Mutation: the sweep recorded 0 mutants, so no batch evidence was produced',
    ];
  }
  return <String>[
    for (final mutant in grade.survivors)
      'File: ${mutant.file}\n'
          'Line: ${mutant.line ?? 0}\n'
          'Mutation: ${mutant.mutator}',
  ];
}

/// The census manifest: the backlog files under a command that never runs
/// (`--dry`, issue #130). File entries are escaped like every other emit.
String _ratchetCensusManifest(List<String> files, String root) {
  final entries = [
    for (final file in files)
      '    <file>${MutationScope.escapeText(file)}</file>',
  ].join('\n');
  return '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<mutations version="1.2">\n'
      '  <files>\n'
      '$entries\n'
      '  </files>\n'
      '  <commands>\n'
      '    <command group="test" expected-return="0" '
      'working-directory="${_escapeAttribute(root)}">true</command>\n'
      '  </commands>\n'
      '</mutations>\n';
}

/// One `<command>…</command>` element, matched on the masked copy so a
/// commented-out or CDATA-spelled closer can't extend the span.
final RegExp _commandElement = RegExp(
  r'<command\b[^>]*>.*?</command>',
  dotAll: true,
);

/// The sweep manifest: promoted files under the scope's own commands, with
/// `<command>`s repointed at [root] by masked offset (exclude/package kept)
/// and every Dart/Flutter test command narrowed to the suites that import the
/// mutated file (`select-tests="imports"` + the `{tests}` placeholder) so one
/// slow full-suite run cannot kill the whole batch sweep before a report is
/// written (issue 206). A non-test command (compile, make) is left as the
/// scope wrote it, and the scope manifest and the census manifest are not
/// touched — a non-ratchet full-scope sweep stays full-suite.
String _ratchetBatchManifest(
  GateCommand command,
  List<String> files,
  String manifestSource,
  String root,
) {
  final scope = MutationScope.parse(manifestSource);
  final subset = command._routedSubset(scope, files);
  final masked = maskedNonMarkup(subset);
  final escapedRoot = _escapeAttribute(root);
  final edits = <(int, int, String)>[];
  for (final match in _commandElement.allMatches(masked)) {
    final element = match.group(0)!;
    final openEnd = element.indexOf('>') + 1;
    final opening = element.substring(0, openEnd);
    final body = element.substring(
      openEnd,
      element.length - '</command>'.length,
    );
    final narrow = _isDartTestCommand(body) && !body.contains('{tests}');
    edits.add((
      match.start,
      match.end,
      '${_repointOpening(opening, escapedRoot, narrow: narrow)}'
          '${narrow ? '${body.trimRight()} {tests}' : body}'
          '</command>',
    ));
  }
  var result = subset;
  for (final edit in edits.reversed) {
    result = result.replaceRange(edit.$1, edit.$2, edit.$3);
  }
  return result;
}

/// Whether [body] runs a Dart/Flutter test suite — the shape the import
/// selection narrows. Anything else (compile, make, a custom runner) is left
/// to run whole for the batch, which is unchanged from today.
bool _isDartTestCommand(String body) =>
    RegExp(r'^\s*(dart|flutter)\s+test\b').hasMatch(body);

/// The opening tag with `working-directory` repointed at [root] (added when
/// absent — the declared attribute is replaced, never duplicated) and, for a
/// narrowed test command, `select-tests="imports"` added so the engine runs
/// only the test files that import the mutated file.
String _repointOpening(
  String opening,
  String escapedRoot, {
  required bool narrow,
}) {
  final workingDirectory = RegExp(r'\bworking-directory="[^"]*"');
  var tag = workingDirectory.hasMatch(opening)
      ? opening.replaceFirst(
          workingDirectory,
          'working-directory="$escapedRoot"',
        )
      : opening.replaceFirst(
          '<command',
          '<command working-directory="$escapedRoot"',
        );
  if (narrow && !RegExp(r'\bselect-tests=').hasMatch(tag)) {
    tag = tag.replaceFirst('<command', '<command select-tests="imports"');
  }
  return tag;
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
  final weightsFile = File(_rooted(root, _ratchetWeights));
  if (weights != null) {
    weightsFile.writeAsStringSync(weights);
  } else if (weightsFile.existsSync()) {
    weightsFile.deleteSync();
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
