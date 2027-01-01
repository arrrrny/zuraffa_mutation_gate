part of '../mutation_scope.dart';

/// Replaces the `<include>` / `<directories>` scope elements of [xml] with a
/// concrete sorted `<files>` block; `zuraffa_mutation_test` 2.x reads
/// `<files>` not `<include>`, so a glob-only subset is materialized.
String _materializeFileEntries(String xml, Set<String> wanted) {
  final withoutScopeElements = replaceMasked(
    xml,
    RegExp(
      r'[ \t]*<(include|directories)\b[^>]*(?:/>|>.*?</(?:include|directories)>)[ \t]*\n?',
      dotAll: true,
    ),
    (Match _) => '',
  );
  final buffer = StringBuffer()..writeln('  <files>');
  for (final file in wanted.toList()..sort()) {
    buffer.writeln('    <file>${MutationScope.escapeText(file)}</file>');
  }
  buffer.writeln('  </files>');
  return replaceMasked(
    withoutScopeElements,
    RegExp(r'</mutations>'),
    (Match _) => '${buffer.toString()}</mutations>',
  );
}

/// Adds every [wanted] path that [xml] does not carry as a `<file>` entry,
/// sorted, into its first populated `<files>` block (appending after the
/// last entry, or after the opening tag when every block is empty).
///
/// A manifest can scope a file through `<include>`/`<directories>` or not
/// list it explicitly at all; `mutation_test` reads `<files>` and not
/// `<include>`, so such a file would otherwise drop out of a subset manifest
/// and the sweep would under-cover the requested set — a false green. Every
/// caller of [emitSubset] asks for an exact set, so the emitted manifest
/// must carry all of it.
String _carryAllRequested(String xml, Set<String> wanted) {
  final masked = maskedNonMarkup(xml);
  final open = RegExp(r'<files\b[^>]*>');
  final entry = RegExp(r'<file>[\s\S]*?</file>');
  final blocks = <Match>[];
  final carried = <String>{};
  for (final block in open.allMatches(masked)) {
    if (block.group(0)!.endsWith('/>')) continue;
    final close = masked.indexOf('</files>', block.end);
    if (close < 0) continue;
    blocks.add(block);
    for (final e in entry.allMatches(masked.substring(block.end, close))) {
      carried.add(_entryPath(e.group(0)!));
    }
  }
  final missing = wanted.difference(carried).toList()..sort();
  if (missing.isEmpty) return xml;
  final additions = missing
      .map((f) => '    <file>${MutationScope.escapeText(f)}</file>\n')
      .join();
  if (blocks.isEmpty) {
    // Safety net: no <files> block at all — materialise one.
    final block = StringBuffer()
      ..writeln('  <files>')
      ..write(additions)
      ..writeln('  </files>');
    return replaceMasked(
      xml,
      RegExp(r'</mutations>'),
      (Match _) => '$block</mutations>',
    );
  }
  // Insert into the first populated <files> block; if none is populated,
  // append into the first block after its opening tag.
  var insertAt = -1;
  for (final block in blocks) {
    final close = masked.indexOf('</files>', block.end);
    final blockEntries = entry
        .allMatches(masked.substring(block.end, close))
        .toList();
    if (blockEntries.isEmpty) continue;
    insertAt = block.end + blockEntries.last.end;
    break;
  }
  if (insertAt < 0) insertAt = blocks.first.end;
  return xml.substring(0, insertAt) + additions + xml.substring(insertAt);
}

/// [region]'s `<file>` entries rewritten; [maskedRegion] is the same span of
/// [maskedNonMarkup], used only to locate the entries.
String _rewriteEntries(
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

/// The path one raw `<file>` entry names, `<lines/>` children ignored.
String _entryPath(String entry) {
  try {
    return XmlDocument.parse(entry).rootElement.innerText.trim();
  } on XmlException {
    final inner = entry.substring(
      entry.indexOf('>') + 1,
      entry.lastIndexOf('</file>'),
    );
    return MutationScope.decodeText(inner.split('<').first).trim();
  }
}

/// [value] escaped for an XML attribute.
String _escapeAttribute(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('"', '&quot;');
bool _matches(String path, String glob) =>
    MutationScope.globToRegExp(glob).hasMatch(path);

/// The unanchored regex source for [glob], shared by `<include>` globs and
/// the `<exclude><file>`/`<directory>` entries `mutation_test` also reads as
/// globs.
String _globBody(String glob) {
  final normalized = MutationScope.normalizePath(glob.trim());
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
