/// XML comment/CDATA helpers shared by the scope emitters.
///
/// They live in their own library so `mutation_scope.dart` stays under the
/// 600-line module ceiling while the subset emitter grows; `mutation_scope.dart`
/// re-exports both for its direct importers.

library;

/// Makes every XML comment in [xml] legal, keeping its text.
///
/// `mutation_test` rejects comments XML forbids (`--` in a body or ending in
/// `-`), yet `package:xml` parses them — why an emitted config looked fine while
/// every conforming parser rejected it. One left-to-right scan copies a
/// `<![CDATA]` section verbatim and rewrites a `<!--` comment through `-->`,
/// so a CDATA in a comment is never an opener; an unclosed comment runs to EOF.
String wellFormedComments(String xml) {
  final buffer = StringBuffer();
  var index = 0;
  while (index < xml.length) {
    if (xml.startsWith('<![CDATA[', index)) {
      final end = xml.indexOf(']]>', index + 9);
      final stop = end < 0 ? xml.length : end + 3;
      buffer.write(xml.substring(index, stop));
      index = stop;
    } else if (xml.startsWith('<!--', index)) {
      final end = xml.indexOf('-->', index + 4);
      if (end < 0) {
        buffer.write(xml.substring(index));
        break;
      }
      var body = xml.substring(index + 4, end);
      body = body.replaceAllMapped(
        RegExp(r'-{2,}'),
        (Match run) => run.group(0)!.split('').join(' '),
      );
      if (body.endsWith('-')) {
        body = '$body ';
      }
      buffer.write('<!--$body-->');
      index = end + 3;
    } else {
      buffer.write(xml[index]);
      index += 1;
    }
  }
  return buffer.toString();
}

/// [xml] with every comment and CDATA section blanked to spaces; offsets and
/// line breaks are preserved so a match maps back onto the original byte for byte.
String maskedNonMarkup(String xml) {
  final buffer = StringBuffer();
  var index = 0;
  while (index < xml.length) {
    final int stop;
    if (xml.startsWith('<!--', index)) {
      final end = xml.indexOf('-->', index + 4);
      stop = end < 0 ? xml.length : end + 3;
    } else if (xml.startsWith('<![CDATA[', index)) {
      final end = xml.indexOf(']]>', index + 9);
      stop = end < 0 ? xml.length : end + 3;
    } else {
      buffer.write(xml[index]);
      index += 1;
      continue;
    }
    for (var i = index; i < stop; i += 1) {
      buffer.write(xml.codeUnitAt(i) == 0x0A ? '\n' : ' ');
    }
    index = stop;
  }
  return buffer.toString();
}
