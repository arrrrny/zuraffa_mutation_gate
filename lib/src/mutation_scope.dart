import 'dart:io';

import 'package:xml/xml.dart';

import 'workspace.dart';

/// The sweep config a repo keeps in `mutation-scope.xml` (`mutation_test`'s
/// own format), read as the gate needs it: an explicit `<file>` list or
/// `<include>` globs, plus the `<exclude><regex>` equivalent-mutant proofs.
///
/// The manifest is the single source of truth for *what is swept*. A generated
/// file that no kernel test can kill belongs outside it, not inside it with an
/// exclusion proof per survivor — which is why `zuraffa_core` excludes its
/// `*.zorphy.dart` parts here and covers them with emitted contract suites
/// instead.
final class MutationScope {
  /// Files the manifest names literally.
  final List<String> explicitFiles;

  /// `<include>` globs, used when [explicitFiles] is empty.
  final List<String> includePatterns;

  /// `<exclude><regex>` patterns: an equivalent-mutant proof, or a
  /// whole-file exclusion.
  final List<ScopeExclusion> exclusions;

  /// `<package root="…" test-command="…">` blocks: which federated package
  /// owns a path and which test command its mutants run against.
  ///
  /// Empty for a single-package manifest, which is every manifest written
  /// before the workspace routing existed: the routing is additive metadata,
  /// never a new required section.
  final List<WorkspacePackage> packages;

  /// Whether generated outputs (`*.zorphy.dart`, `*.g.dart`, `*.zfa.dart`) are
  /// swept too.
  ///
  /// Default `false`: a generated file is `build_to: source` output of a
  /// builder, so a surviving mutant in one is a *generator* defect. Every repo
  /// in the fleet covers those files with the contract suite the same
  /// descriptors emit, and each used to re-implement that policy in its own
  /// resolver — three filters, three places to forget. It is one rule here.
  final bool includeGenerated;

  /// The verbatim manifest text, when the scope was parsed from a file.
  ///
  /// A shard manifest is not a re-rendering of the scope: it is the SAME
  /// document carrying only this shard's `<file>` entries, so everything else
  /// `mutation_test` reads — `<commands>`, the version attribute, comments —
  /// has to ride along untouched. Synthesizing them loses the sweep command.
  final String? rawSource;

  const MutationScope({
    required this.explicitFiles,
    required this.includePatterns,
    required this.exclusions,
    this.packages = const <WorkspacePackage>[],
    this.rawSource,
    this.includeGenerated = false,
  });

  /// Suffixes a builder emits in place (`build_to: source`).
  static const List<String> generatedSuffixes = <String>[
    '.zorphy.dart',
    '.g.dart',
    '.zfa.dart',
  ];

  /// Whether [path] is generated output rather than hand-written source.
  static bool isGenerated(String path) {
    final normalized = normalizePath(path);
    return generatedSuffixes.any(normalized.endsWith);
  }

  /// This scope with the generated-output policy overridden.
  MutationScope withGenerated({required bool include}) => MutationScope(
    explicitFiles: explicitFiles,
    includePatterns: includePatterns,
    exclusions: exclusions,
    packages: packages,
    rawSource: rawSource,
    includeGenerated: include,
  );

  /// This scope with [packages] as its routing table.
  MutationScope withPackages(List<WorkspacePackage> packages) => MutationScope(
    explicitFiles: explicitFiles,
    includePatterns: includePatterns,
    exclusions: exclusions,
    packages: packages,
    rawSource: rawSource,
    includeGenerated: includeGenerated,
  );

  /// The nearest enclosing `<package>` for [path], or null when none contains
  /// it.
  WorkspacePackage? packageFor(String path) =>
      Workspace(packages).ownerOf(path);

  /// Whether [path] is in scope: named or matched, not excluded, not generated.
  bool admits(String path) =>
      !isExcluded(path) && (includeGenerated || !isGenerated(path));

  /// Parses a `mutation-scope.xml` document.
  ///
  /// Throws [FormatException] on a manifest that is not XML, so a malformed
  /// config fails the gate loudly instead of sweeping nothing.
  /// This manifest with only [keep] under `<files>`, everything else dropped.
  ///
  /// The commands, exclusions and comments are carried through verbatim: the
  /// subset is the same sweep narrowed to a slice, never a second config with
  /// different rules. When the parsed source is unavailable the files are
  /// emitted fresh, in the caller's order.
  String emitSubset(Iterable<String> keep) {
    final wanted = keep.toSet();
    final owners = <WorkspacePackage>[];
    for (final path in wanted) {
      final owner = packageFor(path);
      if (owner != null && !owners.contains(owner)) {
        owners.add(owner);
      }
    }
    owners.sort(
      (WorkspacePackage a, WorkspacePackage b) => a.root.compareTo(b.root),
    );
    final blocks = owners
        .map(
          (WorkspacePackage package) =>
              '  <package root="${_escapeAttribute(package.root)}" '
              'test-command="${_escapeAttribute(package.testCommand)}"/>',
        )
        .join('\n');
    final raw = rawSource;
    if (raw == null) {
      final buffer = StringBuffer()
        ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
        ..writeln('<mutations version="1.2">')
        ..writeln('  <files>');
      for (final file in wanted) {
        buffer.writeln('    <file>${escapeText(file)}</file>');
      }
      buffer.writeln('  </files>');
      if (blocks.isNotEmpty) {
        buffer.writeln(blocks);
      }
      buffer.writeln('</mutations>');
      return buffer.toString();
    }
    final filtered = rewriteFileEntries(
      raw,
      (String path, String entry) => wanted.contains(path) ? entry : null,
    );
    // The original routing table is stale for a subset: rebuild it from the
    // owners of the kept files, never carry a package whose files were dropped.
    final unrouted = filtered.replaceAll(
      RegExp(
        r'[ \t]*<package\b[^>]*(?:/>|>.*?</package>)[ \t]*\n?',
        dotAll: true,
      ),
      '',
    );
    final pinned = unrouted.replaceFirstMapped(
      RegExp(r'<mutations(?![^>]*\bversion=)'),
      (Match _) => '<mutations version="1.2"',
    );
    final routed = blocks.isEmpty
        ? pinned
        : pinned.replaceFirst('</mutations>', '$blocks\n</mutations>');
    return wellFormedComments(routed);
  }

  /// Rewrites the `<file>` entries of every `<files>` element in [raw].
  ///
  /// [rewrite] receives an entry's decoded path and its verbatim
  /// `<file>…</file>` source text, and returns the entry text to keep, or
  /// `null` to drop the entry together with its indentation and line break.
  ///
  /// The entry is matched as a whole element, so one carrying `<lines/>`
  /// children is handled like a plain one. Regions a manifest may carry but
  /// the sweep does not read as markup are skipped: a `<file>` inside a
  /// comment or a CDATA section is never visited, and `<exclude><file>` is out
  /// of reach because only `<files>` is rewritten. Every `<files>` block is
  /// rewritten because [parse] reads files from every one of them.
  static String rewriteFileEntries(
    String raw,
    String? Function(String path, String entry) rewrite,
  ) {
    final masked = _maskedNonMarkup(raw);
    final open = RegExp(r'<files\b[^>]*>');
    final buffer = StringBuffer();
    var last = 0;
    for (final match in open.allMatches(masked)) {
      if (match.start < last || match.group(0)!.endsWith('/>')) continue;
      final close = masked.indexOf('</files>', match.end);
      if (close < 0) continue;
      buffer
        ..write(raw.substring(last, match.end))
        ..write(
          _rewriteEntries(
            raw.substring(match.end, close),
            masked.substring(match.end, close),
            rewrite,
          ),
        );
      last = close;
    }
    buffer.write(raw.substring(last));
    return buffer.toString();
  }

  /// Rewrites the text of every [element] under each [container] of [raw].
  ///
  /// The sibling of [rewriteFileEntries] for the other path-bearing elements a
  /// manifest carries: `<include>` globs and `<exclude><file>`/`<directory>`
  /// proofs are read relative to the sweep's working directory too, so a
  /// config whose working directory moves has to re-spell them as well.
  /// [rewrite] receives the element's decoded text and returns the
  /// replacement; returning the same text keeps the element byte for byte.
  /// Comments and CDATA sections are skipped like they are in
  /// [rewriteFileEntries], and when [container] is omitted every element in
  /// the document is visited.
  static String rewriteTextElements(
    String raw, {
    required String element,
    String? container,
    required String Function(String text) rewrite,
  }) {
    final masked = _maskedNonMarkup(raw);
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

  static String _rewriteTextIn(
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
      final replacement = rewrite(decodeText(text));
      if (replacement == text) {
        buffer.write(original);
      } else {
        buffer
          ..write(original.substring(0, open))
          ..write(escapeText(replacement))
          ..write(original.substring(close));
      }
      last = match.end;
    }
    buffer.write(region.substring(last));
    return buffer.toString();
  }

  /// [region]'s `<file>` entries rewritten; [maskedRegion] is the same span of
  /// [_maskedNonMarkup], used only to locate the entries.
  static String _rewriteEntries(
    String region,
    String maskedRegion,
    String? Function(String path, String entry) rewrite,
  ) {
    final entry = RegExp(r'([ \t]*)(<file>[\s\S]*?</file>)([ \t]*\n?)');
    final buffer = StringBuffer();
    var last = 0;
    for (final match in entry.allMatches(maskedRegion)) {
      final indent = match.group(1)!;
      final entryStart = match.start + indent.length;
      final entryEnd = entryStart + match.group(2)!.length;
      final originalEntry = region.substring(entryStart, entryEnd);
      // Sliced from the ORIGINAL region: the match ran against the masked
      // text, where a comment (or CDATA) reads as spaces, and writing those
      // spaces back would erase it from the manifest.
      final tail = region.substring(entryEnd, match.end);
      final replacement = rewrite(_entryPath(originalEntry), originalEntry);
      buffer.write(region.substring(last, match.start));
      if (replacement == originalEntry) {
        buffer.write(region.substring(match.start, match.end));
      } else if (replacement != null) {
        buffer
          ..write(indent)
          ..write(replacement)
          ..write(tail);
      } else {
        // The entry goes, but never a comment riding on its line.
        final comment = tail.trimLeft();
        if (comment.trim().isNotEmpty) {
          buffer
            ..write(indent)
            ..write(comment);
        }
      }
      last = match.end;
    }
    buffer.write(region.substring(last));
    return buffer.toString();
  }

  /// [xml] with every comment and CDATA section blanked to spaces.
  ///
  /// Offsets and line breaks are preserved, so a match against the masked text
  /// maps back onto the original byte for byte.
  static String _maskedNonMarkup(String xml) => xml.replaceAllMapped(
    RegExp(r'<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>'),
    (Match match) => match.group(0)!.replaceAll(RegExp(r'[^\n]'), ' '),
  );

  /// The path one raw `<file>` entry names, `<lines/>` children ignored.
  static String _entryPath(String entry) {
    try {
      return XmlDocument.parse(entry).rootElement.innerText.trim();
    } on XmlException {
      final inner = entry.substring(
        entry.indexOf('>') + 1,
        entry.lastIndexOf('</file>'),
      );
      return decodeText(inner.split('<').first).trim();
    }
  }

  /// [value] escaped for XML element text.
  ///
  /// Every emitted manifest goes through this: a `<file>` is a path and a
  /// `<command>` is shell text, and either may carry `&`, `<` or `>` (a path
  /// with an ampersand, a command redirecting `2>&1`). Interpolating them raw
  /// writes a document `mutation_test` cannot parse.
  static String escapeText(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  /// [value] decoded from XML element text: the inverse of [escapeText], and
  /// the form [parse] leaves an entry in.
  ///
  /// The raw-source filters read `<file>` text out of the verbatim document,
  /// where a path is escaped (`lib/a&amp;b.dart`), while the set they filter
  /// against holds paths the parser decoded (`lib/a&b.dart`). Comparing the
  /// two forms directly silently drops the file from the emitted manifest.
  static String decodeText(String value) {
    if (!value.contains('&')) return value;
    try {
      return XmlDocument.parse('<t>$value</t>').rootElement.innerText;
    } on XmlException {
      return value;
    }
  }

  /// [value] escaped for an XML attribute.
  static String _escapeAttribute(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('"', '&quot;');

  factory MutationScope.parse(String source) {
    final XmlDocument document;
    try {
      document = XmlDocument.parse(source);
    } on XmlException catch (error) {
      throw FormatException('mutation-scope.xml is not valid XML: $error');
    }

    // Scoped files live under <files> only: <exclude><file> is an exclusion,
    // not a target, and reading every <file> in the document swept it.
    final files = <String>[
      for (final container in document.findAllElements('files'))
        for (final element in container.findElements('file'))
          if (element.innerText.trim().isNotEmpty) element.innerText.trim(),
    ];
    final includes = <String>[
      for (final element in document.findAllElements('include'))
        if (element.innerText.trim().isNotEmpty) element.innerText.trim(),
    ];
    // Exclusion proofs live under <exclude> only: <rules><regex> is a custom
    // mutation rule, and reading every <regex> turned it into an exclusion
    // that masked real survivors.
    final exclusions = <ScopeExclusion>[];
    for (final container in document.findAllElements('exclude')) {
      for (final element in container.children.whereType<XmlElement>()) {
        final name = element.name.local;
        if (name == 'regex') {
          final pattern = element.getAttribute('pattern') ?? '';
          if (pattern.isEmpty) continue;
          exclusions.add(
            ScopeExclusion(
              pattern: pattern,
              dotAll: element.getAttribute('dotAll') == 'true',
              reason: (element.getAttribute('reason') ?? '').trim(),
              owner: (element.getAttribute('owner') ?? '').trim(),
            ),
          );
        } else if (name == 'file') {
          // `mutation_test` reads these entries as globs too, so a literal
          // escape would turn `lib/generated/**` into a proof matching
          // nothing.
          final path = normalizePath(element.innerText.trim());
          if (path.isNotEmpty) {
            exclusions.add(ScopeExclusion(pattern: '^${_globBody(path)}\$'));
          }
        } else if (name == 'directory') {
          final directory = normalizePath(element.innerText.trim())
              .replaceFirst(RegExp(r'/+$'), '');
          if (directory.isNotEmpty) {
            exclusions.add(
              ScopeExclusion(pattern: '^${_globBody(directory)}(?:/.*)?\$'),
            );
          }
        }
      }
    }
    final packages = <WorkspacePackage>[
      for (final element in document.findAllElements('package'))
        if ((element.getAttribute('root') ?? '').trim().isNotEmpty)
          WorkspacePackage(
            root: normalizePath(element.getAttribute('root')!.trim()),
            testCommand: (element.getAttribute('test-command') ?? '').trim(),
          ),
    ];

    return MutationScope(
      explicitFiles: files,
      includePatterns: includes,
      exclusions: exclusions,
      packages: packages,
      rawSource: source,
    );
  }

  /// Whether [path] belongs to this manifest's declared universe, before the
  /// exclusions are consulted: named by a `<file>` entry or matched by an
  /// `<include>` glob.
  bool covers(String path) {
    final normalized = normalizePath(path);
    return explicitFiles.isNotEmpty
        ? explicitFiles.any((String file) => normalizePath(file) == normalized)
        : includePatterns.any((String glob) => _matches(normalized, glob));
  }

  /// The files a full sweep would mutate, out of [candidateFiles].
  ///
  /// An explicit list wins over `<include>` globs: `mutation_test` mutates
  /// exactly what the manifest names, and a `part` file is *not* pulled in by
  /// its library entry, so the list is authoritative.
  List<String> resolve(Iterable<String> candidateFiles) {
    final resolved = <String>[
      for (final file in candidateFiles.map(normalizePath).toSet())
        if (covers(file) && admits(file)) file,
    ]..sort();
    return resolved;
  }

  /// The explicit `<file>` entries that exist on disk, sorted.
  ///
  /// Resolved against the filesystem rather than against a `lib/` scan, because
  /// a repo-root manifest names paths from the repo root (`zorphy/lib/...`)
  /// while the package that runs the gate may sit in a subdirectory.
  List<String> resolveOnDisk() {
    final resolved = <String>[
      for (final file in explicitFiles.map(normalizePath))
        if (!isExcluded(file) && File(file).existsSync()) file,
    ]..sort();
    return resolved;
  }

  /// Manifest entries that name nothing on disk, so the gate sweeps no file
  /// and reports green over an empty slice.
  List<String> ghostEntries(Iterable<String> existingFiles) {
    final existing = existingFiles.map(normalizePath).toSet();
    return <String>[
      for (final file in explicitFiles.map(normalizePath))
        if (!existing.contains(file)) file,
    ]..sort();
  }

  /// `<exclude><regex>` entries that would mask nothing in [sources].
  ///
  /// An exclusion is live only when it still covers the mutant it was proved
  /// against; after the source changes shape it silently stops covering
  /// anything, and the proof needs re-deriving or deleting. A proof may also
  /// be a whole-file exclusion, which is matched against paths rather than
  /// source text: [candidateFiles] is the pre-exclusion universe, so a path
  /// proof that still excludes something is not reported inert.
  List<ScopeExclusion> inertExclusions(
    Map<String, String> sources, {
    Iterable<String> candidateFiles = const <String>[],
  }) {
    final paths = <String>{
      ...sources.keys,
      for (final file in candidateFiles.map(normalizePath))
        if (covers(file)) file,
    };
    final inert = <ScopeExclusion>[];
    for (final exclusion in exclusions) {
      final regex = exclusion.compile();
      if (!sources.values.any(regex.hasMatch) && !paths.any(regex.hasMatch)) {
        inert.add(exclusion);
      }
    }
    return inert;
  }

  bool isExcluded(String path) => exclusions.any(
    (ScopeExclusion exclusion) => exclusion.compile().hasMatch(path),
  );

  /// Normalizes a repo-relative path to forward slashes.
  static String normalizePath(String path) =>
      path.replaceAll(r'\', '/').replaceFirst(RegExp(r'^\.?/'), '');

  static bool _matches(String path, String glob) =>
      globToRegExp(glob).hasMatch(path);

  /// Translates a manifest glob into a regexp: `**/` spans directories, `*`
  /// stays inside one, `?` is one character.
  static RegExp globToRegExp(String glob) => RegExp('^${_globBody(glob)}\$');

  /// The unanchored regex source for [glob], shared by `<include>` globs and
  /// the `<exclude><file>`/`<directory>` entries `mutation_test` also reads as
  /// globs.
  static String _globBody(String glob) {
    final normalized = normalizePath(glob.trim());
    final buffer = StringBuffer();
    var i = 0;
    while (i < normalized.length) {
      if (normalized.startsWith('**/', i)) {
        buffer.write('(?:.+/)?');
        i += 3;
      } else if (normalized.startsWith('**', i)) {
        buffer.write('.*');
        i += 2;
      } else {
        final char = normalized[i];
        if (char == '*') {
          buffer.write('[^/]*');
        } else if (char == '?') {
          buffer.write('[^/]');
        } else {
          buffer.write(RegExp.escape(char));
        }
        i += 1;
      }
    }
    return buffer.toString();
  }
}

/// One `<exclude><regex>` entry from a scope manifest.
final class ScopeExclusion {
  final String pattern;

  /// `dotAll="true"` maps the pattern onto a multi-line mutant.
  final bool dotAll;

  /// Why the proof exists: the equivalent-mutant argument.
  ///
  /// Carried as an attribute so the argument lives beside the regex it
  /// justifies instead of in a commit message nobody reads when the proof
  /// goes inert. `mutation_test` ignores the attribute.
  final String reason;

  /// Who owns re-deriving the proof when it stops covering anything.
  final String owner;

  const ScopeExclusion({
    required this.pattern,
    this.dotAll = false,
    this.reason = '',
    this.owner = '',
  });

  RegExp compile() => RegExp(pattern, dotAll: dotAll);

  @override
  String toString() {
    final base = dotAll ? '$pattern (dotAll)' : pattern;
    return <String>[
      base,
      if (reason.isNotEmpty) 'reason: $reason',
      if (owner.isNotEmpty) 'owner: $owner',
    ].join(' — ');
  }
}

/// Makes every XML comment in [xml] legal, keeping its text.
///
/// `mutation_test` accepts comments XML forbids: the scope documents options
/// as `--strict`, `--measure-weights`, `--command-timeout`, and `--` may not
/// appear inside a comment body. `package:xml` parses it anyway, which is
/// exactly why an emitted config looked fine while `xmllint` and every other
/// conforming parser reject it. A comment body may also not END with `-`,
/// since the closing delimiter would read as `--->`. The repo's own scope file
/// is never touched; only an emitted copy is rewritten.
///
/// CDATA sections are copied through byte-identical and never rewritten: a
/// `<command>` may legally carry CDATA (the only way to put a `<` in a shell
/// command), and a literal `<!--` inside it is not a comment opener to the
/// XML parser. Rewriting across it would pair that opener with the next real
/// comment's `-->` and corrupt the document.
String wellFormedComments(String xml) {
  final cdata = RegExp(r'<!\[CDATA\[[\s\S]*?\]\]>');
  final buffer = StringBuffer();
  var last = 0;
  for (final match in cdata.allMatches(xml)) {
    buffer.write(_rewriteComments(xml.substring(last, match.start)));
    buffer.write(match.group(0));
    last = match.end;
  }
  buffer.write(_rewriteComments(xml.substring(last)));
  return buffer.toString();
}

String _rewriteComments(String xml) =>
    xml.replaceAllMapped(RegExp(r'<!--([\s\S]*?)-->'), (Match match) {
      var body = match
          .group(1)!
          .replaceAllMapped(
            RegExp(r'-{2,}'),
            (Match run) => run.group(0)!.split('').join(' '),
          );
      if (body.endsWith('-')) {
        body = '$body ';
      }
      return '<!--$body-->';
    });
