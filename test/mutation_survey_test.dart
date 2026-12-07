import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

void main() {
  group('MutationSurvey — manifest', () {
    test('emits the files sorted and deduplicated, one command line', () {
      final survey = MutationSurvey(
        files: <String>['lib/b.dart', 'lib/a.dart', 'lib/b.dart'],
        command: 'dart test test/a_test.dart',
      );

      expect(survey.files, <String>['lib/a.dart', 'lib/b.dart']);
      expect(survey.manifest, '''
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/b.dart</file>
  </files>
  <commands>
    <command group="test">dart test test/a_test.dart</command>
  </commands>
</mutations>
''');
    });

    test('is byte-identical for the same input in any order', () {
      // The manifest is written to disk and diffed; map/set iteration order must
      // never reach it.
      String manifestOf(List<String> files) =>
          MutationSurvey(files: files, command: 'x').manifest;

      expect(
        manifestOf(<String>['lib/c.dart', 'lib/a.dart', 'lib/b.dart']),
        manifestOf(<String>['lib/b.dart', 'lib/c.dart', 'lib/a.dart']),
      );
    });
  });

  group('MutationSurvey — render', () {
    MutantResult survivor({String detail = '', int? line = 12}) => MutantResult(
      file: 'lib/a.dart',
      mutator: 'builtin.op.leq',
      line: line,
      killed: false,
      detail: detail,
    );

    test('names the location, the mutator, and the two mutated texts', () {
      final rendered = MutationSurvey.renderOne(
        survivor(
          detail:
              'File: lib/a.dart\n'
              'Line: 12\n'
              'Original line: final isUpper = code >= 0x41 && code <= 0x5A;\n'
              'Mutation: final isUpper = code >= 0x41 || code <= 0x5A;\n',
        ),
      );

      expect(rendered, contains('lib/a.dart:12'));
      expect(rendered, contains('builtin.op.leq'));
      expect(
        rendered,
        contains('was: final isUpper = code >= 0x41 && code <= 0x5A;'),
      );
      expect(
        rendered,
        contains('now: final isUpper = code >= 0x41 || code <= 0x5A;'),
      );
    });

    test('collapses the mutant text into one readable line', () {
      final rendered = MutationSurvey.renderOne(
        survivor(
          detail:
              'Original line: a(\n  b,\n  c,\n);\n'
              'Mutation: a();\n',
        ),
      );

      expect(rendered, contains('was: a( b, c, );'));
      expect(rendered, contains('now: a();'));
    });

    test('renders the location alone when the body names no mutation', () {
      // An error body must not read like an answer: no `was:` with nothing in it.
      final rendered = MutationSurvey.renderOne(
        survivor(detail: 'Timeout after 300s'),
      );

      expect(rendered, contains('lib/a.dart:12'));
      expect(rendered, isNot(contains('was:')));
      expect(rendered, isNot(contains('now:')));
    });

    test('renders one entry per survivor and nothing for killed mutants', () {
      final grade = MutationGrade.parse('''
<testsuites><testsuite>
  <testcase classname="lib/a.dart:3" name="builtin.op.eq"><failure/></testcase>
  <testcase classname="lib/a.dart:9" name="builtin.op.neq"><failure/></testcase>
  <testcase classname="lib/b.dart:1" name="builtin.op.leq"/>
  <testcase classname="lib/b.dart:2" name="builtin.op.gt"><skipped/></testcase>
</testsuite></testsuites>
''');

      final lines = MutationSurvey(
        files: const <String>['lib/a.dart', 'lib/b.dart'],
        command: 'x',
      ).render(grade);

      expect(lines, hasLength(2));
      expect(lines.first, contains('lib/a.dart:3'));
    });
  });
}
