import 'dart:io';

import 'mutation_grade.dart';
import 'mutation_scope.dart';

/// One manifest's two spellings: the package-relative entries it is written
/// in, and the `..`-free paths a sweep can actually load.
///
/// `zuraffa_mutation_test` 2.x rejects any `<file>` entry carrying a `..`
/// segment (its path-matcher guard), while a package's manifest legitimately
/// reaches into a sibling package (`../zorphy_annotation/lib/src/a.dart`) and
/// says so. The two namespaces are both correct; they are just rooted
/// differently. This folds every entry against the manifest's directory and
/// re-spells it relative to the nearest directory that contains them all (the
/// repository root when git knows one), so a sweep runs from there with no
/// `..` in any emitted `<file>`, and a report row maps back to the manifest
/// entry that produced it for grading and ledger appends.
///
/// Entries that never leave the package are left exactly as written: the
/// translation is a repair for a cross-package manifest, never a re-spelling
/// of every manifest.
final class ScopeNamespace {
  /// Absolute directory the manifest lives in.
  final String root;

  /// Absolute directory a translated sweep runs in: [root] itself when no
  /// entry escapes it.
  final String sweepRoot;

  final Map<String, String> _sweepByManifest;
  final Map<String, String> _manifestBySweep;

  const ScopeNamespace._(
    this.root,
    this.sweepRoot,
    this._sweepByManifest,
    this._manifestBySweep,
  );

  /// The namespace of [entries], read against the manifest directory [root].
  factory ScopeNamespace.of(String root, Iterable<String> entries) {
    final base = _absolute(root);
    // The first spelling of a path is the one a report row maps back to: two
    // entries may name the same file (`./lib/a.dart`, `lib//a.dart`), and the
    // weights table wants one row per file, not one per spelling.
    final spelling = <String, String>{};
    for (final entry in entries) {
      final path = _entryPath(entry);
      if (path.isNotEmpty) spelling.putIfAbsent(path, () => entry.trim());
    }
    final paths = spelling.keys.toList();
    // An absolute entry is already runnable: the engine accepts it, and
    // re-rooting the run around it would move the working directory for no
    // gain. Only a package-relative entry that folds outside the package needs
    // the translation.
    final escapes = paths.any(
      (String entry) =>
          !entry.startsWith('/') && !_isUnder(base, _resolve(base, entry)),
    );
    if (!escapes) {
      return ScopeNamespace._(
        base,
        base,
        const <String, String>{},
        const <String, String>{},
      );
    }
    // The repository root is the namespace every consumer of an emitted config
    // already stands in; it is preferred whenever it contains every entry. A
    // manifest that reaches further out (or a checkout git cannot name) falls
    // back to the closest common ancestor, which is `..`-free by construction
    // too.
    final top = _gitTopLevel(base);
    final sweepRoot =
        top != null &&
            paths.every((String entry) => _isUnder(top, _resolve(base, entry)))
        ? top
        : _commonBase(base, paths);
    final sweepByManifest = <String, String>{};
    final manifestBySweep = <String, String>{};
    for (final entry in paths) {
      // An absolute entry keeps its spelling in both directions: it is not in
      // the manifest's relative namespace, and the engine reads it as-is.
      final sweep = entry.startsWith('/')
          ? entry
          : _relative(sweepRoot, _resolve(base, entry));
      sweepByManifest.putIfAbsent(entry, () => sweep);
      manifestBySweep.putIfAbsent(sweep, () => spelling[entry]!);
    }
    return ScopeNamespace._(base, sweepRoot, sweepByManifest, manifestBySweep);
  }

  /// Whether [root] and [sweepRoot] differ, i.e. whether anything is rewritten.
  bool get translated => root != sweepRoot;

  /// [entry], as the manifest spells it, in the sweep's spelling.
  String toSweep(String entry) {
    final normalized = _entryPath(entry);
    final known = _sweepByManifest[normalized];
    if (known != null) return known;
    if (!translated) return normalized;
    return _relative(sweepRoot, _resolve(root, normalized));
  }

  /// A swept path in the manifest's spelling.
  ///
  /// Unknown rows still resolve: a report may name a path the caller's entry
  /// list did not carry (an exclusion, a generated file), and folding it back
  /// against [root] keeps every row comparable instead of dropping it.
  ///
  /// A row's spelling is not proof of its namespace. This gate's translated
  /// sweep writes rows relative to [sweepRoot], but `--report` accepts any
  /// xunit/JSON document, and one produced from the package directory already
  /// carries the manifest's spelling. So for a row no entry knew, the reading
  /// whose file exists on disk wins; when neither (or both) does, the sweep
  /// spelling is kept, because that is what a translated sweep wrote.
  String toManifest(String path) {
    final normalized = _entryPath(path);
    final known = _manifestBySweep[normalized];
    if (known != null) return known;
    if (!translated) return normalized;
    final sweepSpelled = _relative(root, _resolve(sweepRoot, normalized));
    final manifestExists = File(_under(root, normalized)).existsSync();
    final sweepExists = File(_under(root, sweepSpelled)).existsSync();
    return manifestExists && !sweepExists ? normalized : sweepSpelled;
  }

  /// [xml] with its path-bearing entries in the sweep's spelling.
  ///
  /// Rewritten: `<file>` entries, `<include>` globs, `<exclude><file>` and
  /// `<exclude><directory>` proofs, and command directories. All of them are
  /// read relative to the directory the sweep runs in, so all of them move
  /// with it.
  ///
  /// `<exclude><regex>` proofs are deliberately left as written: an anchored
  /// user regex over manifest-relative paths cannot be re-rooted generically
  /// (its anchors and alternations encode the namespace it was written in).
  /// The contract is that such a proof is written against the manifest's
  /// spelling: this gate maps report rows back before applying it, so grading
  /// stays correct, while the engine sees the sweep spelling.
  ///
  /// The commands are rewritten with the files: an entry re-rooted to the
  /// repository root is resolved from there, and a `working-directory="."`
  /// left untouched would run the package's tests at the repository root.
  String translateManifest(String xml) {
    if (!translated) return xml;
    var document = MutationScope.rewriteFileEntries(xml, translateEntry);
    // <include> globs are read by the engine relative to its working
    // directory: a glob left in the package's spelling resolves one directory
    // too deep from [sweepRoot], and one that itself reaches a sibling escapes
    // the repository entirely.
    document = _rewriteTextElements(
      document,
      element: 'include',
      rewrite: toSweep,
    );
    // <exclude><file>/<directory> are glob-shaped proofs the engine applies to
    // the paths it sweeps: after re-rooting, `^lib/generated/` no longer
    // matches `pkg/lib/generated/...`, so an equivalent-mutant proof would
    // silently stop excluding.
    for (final element in <String>['file', 'directory']) {
      document = _rewriteTextElements(
        document,
        container: 'exclude',
        element: element,
        rewrite: toSweep,
      );
    }
    final masked = maskedNonMarkup(document);
    final buffer = StringBuffer();
    var last = 0;
    for (final match in RegExp(r'<command\b[^>]*>').allMatches(masked)) {
      buffer.write(document.substring(last, match.start));
      final element = match.group(0)!;
      final attribute = RegExp(r'\bworking-directory="([^"]*)"')
          .firstMatch(element);
      final declared = attribute == null ? '.' : attribute.group(1)!;
      // The attribute is still XML-escaped in the source: decode it before
      // mapping, or an entity in a working directory would be swept as a
      // literal `&amp;` and re-escaped into `&amp;amp;`.
      final decoded = MutationScope.decodeText(declared);
      if (decoded.startsWith('/')) {
        buffer.write(element);
      } else {
        final mapped = toSweep(decoded.isEmpty ? '.' : decoded);
        buffer.write(
          attribute == null
              ? element.replaceFirst(
                  '<command',
                  '<command working-directory="${_escapeAttribute(mapped)}"',
                )
              : element.replaceFirst(
                  attribute.group(0)!,
                  'working-directory="${_escapeAttribute(mapped)}"',
                ),
        );
      }
      last = match.end;
    }
    buffer.write(document.substring(last));
    return buffer.toString();
  }

  /// One `<file>…</file>` entry with its path re-spelled, children preserved.
  ///
  /// Only the text between `<file>` and the first child (or the closing tag)
  /// is touched: a `<lines begin end/>` whitelist rides along verbatim.
  String translateEntry(String path, String entry) {
    final target = toSweep(path);
    if (target == path) return entry;
    final open = entry.indexOf('>');
    if (open < 0) return entry;
    final rest = entry.substring(open + 1);
    final close = rest.indexOf('<');
    final tail = close < 0 ? '' : rest.substring(close);
    return '<file>${MutationScope.escapeText(target)}$tail';
  }

  /// [grade] with every file name in the manifest's spelling.
  MutationGrade mapGrade(MutationGrade grade) {
    if (!translated) return grade;
    return MutationGrade(
      mutants: <MutantResult>[
        for (final mutant in grade.mutants)
          MutantResult(
            file: toManifest(mutant.file),
            mutator: mutant.mutator,
            line: mutant.line,
            killed: mutant.killed,
            excluded: mutant.excluded,
            detail: mutant.detail,
          ),
      ],
      zeroMutantFiles: <String>[
        for (final file in grade.zeroMutantFiles) toManifest(file),
      ],
    );
  }

  /// [report] with every named file in the manifest's spelling.
  JsonMutationReport mapReport(JsonMutationReport report) {
    if (!translated) return report;
    return JsonMutationReport(
      grade: mapGrade(report.grade),
      files: <String>{for (final file in report.files) toManifest(file)},
      blockedCount: report.blockedCount,
    );
  }
}

/// [path] as an absolute, forward-slash path.
///
/// Not [MutationScope.normalizePath]: that is a manifest-relative normalizer
/// and it strips the leading `/`, which turns an absolute path relative again.
String _absolute(String path) {
  final absolute = Directory(path).absolute.path.replaceAll(r'\', '/');
  final parts = <String>[];
  for (final segment in absolute.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(segment);
  }
  return '/${parts.join('/')}';
}

/// One manifest entry, normalized while keeping an absolute path absolute.
///
/// [MutationScope.normalizePath] is the manifest-relative normalizer and strips
/// a leading `/`; an entry that already named an absolute file must not be
/// turned into a relative one.
String _entryPath(String entry) {
  final trimmed = entry.trim().replaceAll(r'\', '/');
  return trimmed.startsWith('/')
      ? _absolute(trimmed)
      : MutationScope.normalizePath(trimmed);
}

/// [path] resolved against [base] for a filesystem probe: an absolute path is
/// already rooted.
String _under(String base, String path) =>
    path.startsWith('/') ? path : '$base/$path';

/// The non-empty segments of an absolute [path].
List<String> _parts(String path) =>
    path.split('/').where((String part) => part.isNotEmpty).toList();

/// [entry] resolved against [base], both absolute, with `.`/`..` folded.
String _resolve(String base, String entry) {
  final normalized = _entryPath(entry);
  final joined = normalized.startsWith('/') ? normalized : '$base/$normalized';
  final parts = <String>[];
  for (final segment in joined.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(segment);
  }
  return '/${parts.join('/')}';
}

/// [path] relative to [from], both absolute; '.' when they are equal.
String _relative(String from, String to) {
  final fromParts = _parts(from);
  final toParts = _parts(to);
  var common = 0;
  while (common < fromParts.length &&
      common < toParts.length &&
      fromParts[common] == toParts[common]) {
    common += 1;
  }
  final parts = <String>[
    for (var index = common; index < fromParts.length; index += 1) '..',
    ...toParts.sublist(common),
  ];
  return parts.isEmpty ? '.' : parts.join('/');
}

/// Whether [path] is [base] or below it.
bool _isUnder(String base, String path) {
  final baseParts = _parts(base);
  final pathParts = _parts(path);
  if (baseParts.length > pathParts.length) return false;
  for (var index = 0; index < baseParts.length; index += 1) {
    if (baseParts[index] != pathParts[index]) return false;
  }
  return true;
}

/// The deepest directory containing [base] and every resolved [entries] path.
String _commonBase(String base, List<String> entries) {
  var common = _parts(base);
  for (final entry in entries) {
    final parts = _parts(_resolve(base, entry));
    var index = 0;
    while (index < common.length &&
        index < parts.length &&
        common[index] == parts[index]) {
      index += 1;
    }
    common = common.sublist(0, index);
  }
  return '/${common.join('/')}';
}

/// The git work-tree root of [directory], or null when it is not a checkout.
///
/// Spelled in [directory]'s own namespace. `--show-toplevel` answers with the
/// physical path, and a caller may stand in a symlinked spelling of it (macOS
/// `/var` is a link to `/private/var`), which reads as outside the repository
/// it is inside. `--show-prefix` is the root's path to the caller, so folding
/// it back into [directory] yields the root as the caller spelled it.
String? _gitTopLevel(String directory) {
  try {
    final result = Process.runSync('git', <String>[
      'rev-parse',
      '--show-prefix',
    ], workingDirectory: directory);
    if (result.exitCode != 0) return null;
    final top = Process.runSync('git', <String>[
      'rev-parse',
      '--show-toplevel',
    ], workingDirectory: directory);
    if (top.exitCode != 0) return null;
    final physical = _absolute((top.stdout as String).trim());
    final prefix = _parts((result.stdout as String).trim());
    final parts = _parts(_absolute(directory));
    if (prefix.length > parts.length) return null;
    final folded =
        '/${parts.sublist(0, parts.length - prefix.length).join('/')}';
    // The fold is only the root while the caller's spelling actually ends with
    // the prefix. A symlink whose target is deeper than the link breaks that:
    // the fold names an unrelated ancestor, and `_isUnder` accepts it because
    // `/` contains everything. A fold that resolves elsewhere is not a root to
    // name, so the caller falls back to the common ancestor.
    try {
      if (Directory(folded).resolveSymbolicLinksSync() != physical) {
        return null;
      }
    } on FileSystemException {
      return null;
    }
    return folded;
  } on ProcessException {
    return null;
  }
}

String _escapeAttribute(String value) =>
    MutationScope.escapeText(value).replaceAll('"', '&quot;');

/// Rewrites the text of every [element] under each [container] of [raw].
///
/// The sibling of [MutationScope.rewriteFileEntries] for the other
/// path-bearing elements a manifest carries: `<include>` globs and
/// `<exclude><file>`/`<directory>` proofs are read relative to the sweep's
/// working directory too, so a config whose working directory moves has to
/// re-spell them as well. [rewrite] receives the element's decoded text and
/// returns the replacement; returning the same text keeps the element byte for
/// byte. Comments and CDATA sections are skipped like they are in
/// [MutationScope.rewriteFileEntries], and when [container] is omitted every
/// element in the document is visited.
String _rewriteTextElements(
  String raw, {
  required String element,
  String? container,
  required String Function(String text) rewrite,
}) {
  final masked = maskedNonMarkup(raw);
  if (container == null) {
    return _rewriteTextIn(raw, masked, element, rewrite);
  }
  final open = RegExp('<$container\\b[^>]*>');
  final buffer = StringBuffer();
  var last = 0;
  for (final match in open.allMatches(masked)) {
    if (match.start < last || match.group(0)!.endsWith('/>')) continue;
    final close = masked.indexOf('</$container>', match.end);
    if (close < 0) continue;
    buffer
      ..write(raw.substring(last, match.end))
      ..write(
        _rewriteTextIn(
          raw.substring(match.end, close),
          masked.substring(match.end, close),
          element,
          rewrite,
        ),
      );
    last = close;
  }
  buffer.write(raw.substring(last));
  return buffer.toString();
}

String _rewriteTextIn(
  String region,
  String maskedRegion,
  String element,
  String Function(String text) rewrite,
) {
  final pattern = RegExp('<$element\\b[^>]*>[\\s\\S]*?</$element>');
  final buffer = StringBuffer();
  var last = 0;
  for (final match in pattern.allMatches(maskedRegion)) {
    buffer.write(region.substring(last, match.start));
    final original = region.substring(match.start, match.end);
    final open = original.indexOf('>') + 1;
    final close = original.lastIndexOf('</$element>');
    final inner = original.substring(open, close);
    final text = inner.trim();
    final replacement = rewrite(MutationScope.decodeText(text));
    if (replacement == text) {
      buffer.write(original);
    } else {
      buffer
        ..write(original.substring(0, open))
        ..write(MutationScope.escapeText(replacement))
        ..write(original.substring(close));
    }
    last = match.end;
  }
  buffer.write(region.substring(last));
  return buffer.toString();
}
