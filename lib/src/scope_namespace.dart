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
  String toManifest(String path) {
    final normalized = _entryPath(path);
    final known = _manifestBySweep[normalized];
    if (known != null) return known;
    if (!translated) return normalized;
    return _relative(root, _resolve(sweepRoot, normalized));
  }

  /// [xml] with its `<file>` entries and command directories in the sweep's
  /// spelling.
  ///
  /// The commands are rewritten with the files: an entry re-rooted to the
  /// repository root is resolved from there, and a `working-directory="."`
  /// left untouched would run the package's tests at the repository root.
  String translateManifest(String xml) {
    if (!translated) return xml;
    final files = MutationScope.rewriteFileEntries(xml, translateEntry);
    return files.replaceAllMapped(RegExp(r'<command\b[^>]*>'), (Match match) {
      final element = match.group(0)!;
      final attribute = RegExp(r'\bworking-directory="([^"]*)"')
          .firstMatch(element);
      final declared = attribute == null ? '.' : attribute.group(1)!;
      if (declared.startsWith('/')) return element;
      final mapped = toSweep(declared.isEmpty ? '.' : declared);
      if (attribute == null) {
        return element.replaceFirst(
          '<command',
          '<command working-directory="${_escapeAttribute(mapped)}"',
        );
      }
      return element.replaceFirst(
        attribute.group(0)!,
        'working-directory="${_escapeAttribute(mapped)}"',
      );
    });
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
String? _gitTopLevel(String directory) {
  try {
    final result = Process.runSync('git', <String>[
      'rev-parse',
      '--show-toplevel',
    ], workingDirectory: directory);
    if (result.exitCode != 0) return null;
    final path = (result.stdout as String).trim();
    return path.isEmpty ? null : _absolute(path);
  } on ProcessException {
    return null;
  }
}

String _escapeAttribute(String value) =>
    MutationScope.escapeText(value).replaceAll('"', '&quot;');
