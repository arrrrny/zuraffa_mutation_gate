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
  final gitRoot = _gitTopLevel(rootAbs);
  final String prefix;
  if (gitRoot == null) {
    final segments = Directory(rootAbs).uri.pathSegments
        .where((String segment) => segment.isNotEmpty)
        .toList();
    prefix = segments.isEmpty ? '' : segments.last;
  } else {
    prefix = _relativeDirPath(gitRoot, rootAbs);
  }
  return _resolveUnder(prefix, entry);
}

/// The path from [from] to [to], both absolute, with `.`/`..` resolved:
/// empty when they are the same directory, otherwise the remainder of [to]
/// once [from] is a prefix (a `--root` is always inside the work tree, so this
/// is the normal case). When [to] is not under [from] it falls back to the
/// basename so the result stays rooted.
String _relativeDirPath(String from, String to) {
  final fromParts = _pathParts(from);
  final toParts = _pathParts(to);
  var common = 0;
  while (common < fromParts.length &&
      common < toParts.length &&
      fromParts[common] == toParts[common]) {
    common++;
  }
  if (common == fromParts.length) {
    return toParts.skip(common).join('/');
  }
  return toParts.isEmpty ? '' : toParts.last;
}

List<String> _pathParts(String path) => path
    .replaceAll(r'\', '/')
    .replaceAll(RegExp(r'/+$'), '')
    .split('/')
    .where((String segment) => segment.isNotEmpty)
    .toList();

/// The output of `git rev-parse --show-toplevel` in [path], or null when
/// [path] is not inside a git work tree (or git is unavailable).
String? _gitTopLevel(String path) {
  try {
    final result = Process.runSync('git', <String>[
      'rev-parse',
      '--show-toplevel',
    ], workingDirectory: path);
    if (result.exitCode != 0) return null;
    final out = (result.stdout as String).trim();
    return out.isEmpty ? null : out;
  } on ProcessException {
    return null;
  }
}

/// The tracked paths under [paths] that differ from HEAD, untracked files
/// excluded: an untracked swept file is the restore's `UNRESTORED` concern (it
/// reaches the sweep and fails there), not a pre-existing dirty source, so the
/// pre-check must not refuse it. Null when git could not answer (the caller
/// fails closed).
Future<List<String>?> _trackedDirty(String gitRoot, List<String> paths) async {
  try {
    final result = await Process.run('git', <String>[
      'status',
      '--porcelain',
      '-z',
      '--untracked-files=no',
      '--',
      ...paths,
    ], workingDirectory: gitRoot);
    if (result.exitCode != 0) return null;
    final dirty = <String>[];
    final fields = (result.stdout as String).split('\u0000');
    for (var index = 0; index < fields.length; index++) {
      final entry = fields[index];
      if (entry.length < 4) continue;
      dirty.add(entry.substring(3));
      final code = entry.substring(0, 2);
      // A rename/copy entry carries its source as the next field.
      if (code.startsWith('R') || code.startsWith('C')) index++;
    }
    dirty.sort();
    return dirty;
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
    grade = namespace.mapGrade(MutationGrade.parse(report.readAsStringSync()));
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
      'working-directory="$root">true</command>\n'
      '  </commands>\n'
      '</mutations>\n';
}

/// The sweep manifest: promoted files under the scope's own commands, with
/// `<command>`s repointed at [root] by masked offset (exclude/package kept).
String _ratchetBatchManifest(
  GateCommand command,
  List<String> files,
  String manifestSource,
  String root,
) {
  final scope = MutationScope.parse(manifestSource);
  final subset = command._routedSubset(scope, files);
  final masked = _maskedXml(subset);
  final workingDirectory = RegExp(r'\bworking-directory="[^"]*"');
  var result = subset;
  final tags = RegExp(r'<command\b[^>]*>').allMatches(masked).toList();
  for (final match in tags.reversed) {
    final tag = match.group(0)!;
    final rewritten = workingDirectory.hasMatch(tag)
        ? tag.replaceFirst(workingDirectory, 'working-directory="$root"')
        : tag.replaceFirst('<command', '<command working-directory="$root"');
    result = result.replaceRange(match.start, match.end, rewritten);
  }
  return result;
}
