import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/src/mutation_scope.dart'
    show maskedNonMarkup, wellFormedComments;

/// Direct unit pins for the two comment/CDATA helpers in `xml_mask.dart`.
///
/// `mutation_scope_test.dart` only reaches them through `emitSubset`; these
/// cases pin the helpers' own contracts (MG-15): which text each one copies
/// verbatim, how far an unclosed construct runs, and that masking preserves
/// every offset and line break.
///
/// The two helpers differ on an unclosed construct, and both rules are
/// pinned here as the contract, not assumed:
///
/// * `wellFormedComments` only rewrites a comment it can see the end of; an
///   unclosed `<!--` / `<![CDATA[` is ordinary text and is copied verbatim
///   through EOF (nothing is rewritten, so nothing can be corrupted).
/// * `maskedNonMarkup` blanks an unclosed `<!--` / `<![CDATA[` through EOF
///   (MG-08): a truncated comment never closes, so a closing-delimiter regex
///   lets every tag after the opener through, and a match that maps into the
///   comment body is a false positive. Four call sites (`sync.dart`,
///   `packages.dart`, `ratchet.dart`, `ratchet_helpers.dart`) rely on that.

/// The reference mask: every character of [construct] becomes a space except
/// line breaks, so a pin built from it proves both the exact byte length and
/// the line-break preservation without hand-counting spaces.
String _blank(String construct) => construct.replaceAll(RegExp(r'[^\n]'), ' ');

void main() {
  group('wellFormedComments', () {
    test('copies a legal document byte for byte', () {
      const xml = '<a><!-- legal comment --><b x="1"/><![CDATA[a - b]]></a>';
      expect(wellFormedComments(xml), xml);
    });

    test('separates every `--` run inside a comment with single spaces', () {
      expect(wellFormedComments('<!-- a--b -->'), '<!-- a- -b -->');
      expect(wellFormedComments('<!-- a---b -->'), '<!-- a- - -b -->');
      expect(wellFormedComments('<!-- a----b -->'), '<!-- a- - - -b -->');
      // The separator `-->` itself is never touched.
      expect(wellFormedComments('<!-- x -- y -->'), '<!-- x - - y -->');
    });

    test('pads a comment body that ends with a trailing `-`', () {
      // `<!-- note--->` has body `note-`: one space is appended so the body
      // never runs into the closing `-->` (the result is `<!-- note- -->`).
      expect(wellFormedComments('<!-- note--->'), '<!-- note- -->');
      // Only the body's last character counts: ` note- ` (a trailing space
      // after the dash) is already legal and is padded by nothing -- the two
      // inputs converge on the same legal spelling.
      expect(wellFormedComments('<!-- note- -->'), '<!-- note- -->');
      expect(
        wellFormedComments('<!-- note---><!-- x- -->'),
        '<!-- note- --><!-- x- -->',
      );
      // Separation and padding compose: `a--b-` becomes `a- -b-` and is then
      // padded once.
      expect(wellFormedComments('<!-- a--b--->'), '<!-- a- -b- -->');
      // An unclosed comment never reaches the padding step (it is copied as
      // is through EOF), so a trailing dash there stays untouched.
      expect(wellFormedComments('<!-- note-'), '<!-- note-');
      // `<!-- note- -->` has body ` note- ` (trailing space): already legal,
      // nothing is padded.
      expect(wellFormedComments('<!-- note- -->'), '<!-- note- -->');
    });

    test('copies a CDATA section verbatim, even one holding `--`', () {
      const xml = '<r><![CDATA[a--b<!-- c -->d]]></r>';
      expect(wellFormedComments(xml), xml);
    });

    test('does not treat `<!--` inside CDATA as a comment opener', () {
      // The `-->` inside the CDATA would close a bogus comment were the
      // opener inside CDATA honoured; the real comment after it must still
      // be rewritten and the CDATA kept intact.
      const xml = '<![CDATA[<!-- -- >]]><!-- a--b -->';
      expect(wellFormedComments(xml), '<![CDATA[<!-- -- >]]><!-- a- -b -->');
    });

    test('copies an unclosed comment through EOF verbatim', () {
      // No `-->`: the comment is never rewritten, so its `--` run survives
      // as-is. (Pinned contract; see the library doc on unclosed comments.)
      const xml = '<r><!-- open a--b';
      expect(wellFormedComments(xml), xml);
    });

    test('copies an unclosed CDATA through EOF verbatim', () {
      const xml = '<r><![CDATA[open a--b<!-- c';
      expect(wellFormedComments(xml), xml);
    });

    test(
      'scans left to right: a `<![CDATA[` inside a comment is not a section',
      () {
        // Only the comment's own `--` runs are rewritten; the text after the
        // real `-->` is scanned normally (and a trailing `--` outside any
        // comment is plain text).
        const xml = '<!-- x <![CDATA[ y--z --> tail--';
        expect(wellFormedComments(xml), '<!-- x <![CDATA[ y- -z --> tail--');
      },
    );
  });

  group('maskedNonMarkup', () {
    test('leaves a document without comments or CDATA untouched', () {
      const xml = '<a><b x="1"/></a>';
      expect(maskedNonMarkup(xml), xml);
    });

    test('blanks a comment to spaces of the exact same length', () {
      // `<!-- hidden -->` is 15 characters.
      const xml = '<a><!-- hidden --><b/>';
      final masked = maskedNonMarkup(xml);
      expect(masked, '<a>${' ' * 15}<b/>');
      expect(masked.length, xml.length);
    });

    test('blanks a CDATA section to spaces of the exact same length', () {
      const section = '<![CDATA[ x -- y ]]>';
      final masked = maskedNonMarkup('<a>$section<b/>');
      expect(masked, '<a>${_blank(section)}<b/>');
      expect(masked.length, ('<a>$section<b/>').length);
    });

    test('preserves every line break inside a multi-line comment', () {
      // `<!-- l1\nl2\n\nl3 -->`: `<!-- l1` (7) / `l2` (2) / `` (0) / `l3 -->` (6).
      const xml = '<a><!-- l1\nl2\n\nl3 --><b/>';
      final masked = maskedNonMarkup(xml);
      expect(masked, '<a>${' ' * 7}\n${' ' * 2}\n\n${' ' * 6}<b/>');
      expect(masked.length, xml.length);
      expect('\n'.allMatches(masked).length, 3);
    });

    test('preserves line breaks inside a multi-line CDATA section', () {
      // `<![CDATA[a\nb]]>`: `<![CDATA[a` (10) / `b]]>` (4).
      const xml = '<![CDATA[a\nb]]>';
      expect(maskedNonMarkup(xml), '${' ' * 10}\n${' ' * 4}');
      expect(maskedNonMarkup(xml).length, xml.length);
    });

    test('blanks an unclosed comment through EOF (no `-->` to close it)', () {
      const xml = '<a><!-- open';
      expect(maskedNonMarkup(xml), '<a>${_blank('<!-- open')}');
    });

    test(
      'blanks an unclosed CDATA section through EOF (no `]]>` to close it)',
      () {
        const xml = '<a><![CDATA[open';
        expect(maskedNonMarkup(xml), '<a>${_blank('<![CDATA[open')}');
      },
    );

    test('handles `<!--` inside CDATA and `<![CDATA[` inside a comment in one '
        'pass', () {
      // The CDATA `<![CDATA[<!-- not a comment -->]]>` is blanked whole -- its
      // inner `-->` is not a comment close. Then the comment
      // `<!-- x <![CDATA[ y -->` is blanked whole -- its inner `<![CDATA[` is
      // not a section opener. ` t --></r>` is plain text and survives.
      const section = '<![CDATA[<!-- not a comment -->]]>';
      const comment = '<!-- x <![CDATA[ y -->';
      final masked = maskedNonMarkup('<r>$section$comment t --></r>');
      expect(masked, '<r>${_blank(section)}${_blank(comment)} t --></r>');
      expect(masked.length, ('<r>$section$comment t --></r>').length);
    });

    test('blanks several comments and CDATA sections independently', () {
      const xml = '<!-- a --><x/><![CDATA[b]]><!-- c -->';
      final masked = maskedNonMarkup(xml);
      expect(
        masked,
        '${_blank('<!-- a -->')}<x/>${_blank('<![CDATA[b]]>')}${_blank('<!-- c -->')}',
      );
      expect(masked.length, xml.length);
    });
  });
}
