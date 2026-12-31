/// Tests for `survivor_issues.dart` — the mutant → issue mapping.
///
/// Every survivor is one issue, its marker is derived from the mutant alone,
/// and the order never depends on map iteration: a nightly rerun has to comment
/// on the same issues rather than shuffle them.
library;

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

MutantResult survived(
  String file,
  int line,
  String mutator, {
  String detail = '',
}) => MutantResult.fromTrusted(
  file: file,
  mutator: mutator,
  line: line,
  killed: false,
  detail: detail,
  excluded: false,
  blocked: false,
);

MutantResult killed(String file, int line, String mutator) =>
    MutantResult.fromTrusted(
      file: file,
      mutator: mutator,
      line: line,
      killed: true,
      excluded: false,
      detail: '',
      blocked: false,
    );

void main() {
  test('S0: the label is the token every repo filters on', () {
    expect(survivorIssueLabel, 'mutation-survivor');
  });

  test(
    'S1: a detail containing a fence is fenced with a longer fence (MG-11)',
    () {
      // The detail itself carries a ``` block, so a ``` fence would break out.
      final mutant = survived(
        'lib/a.dart',
        10,
        'builtin.op.eq',
        detail: 'before\n```\ndart\n```\nafter',
      );
      final issue = survivorIssues(
        MutationGrade.fromTrusted(
          mutants: <MutantResult>[mutant],
          zeroMutantFiles: const <String>[],
        ),
      ).single;

      // The body must fence the detail with a fence longer than any run inside
      // it, so the embedded ``` cannot terminate the outer fence early.
      expect(issue.body, contains('````\nbefore\n```\ndart\n```\nafter\n````'));
      final outer = issue.body.indexOf('````\n');
      final embedded = issue.body.indexOf('\n```\ndart');
      expect(outer, greaterThanOrEqualTo(0));
      expect(embedded, greaterThan(outer));
      // A detail with no backticks still gets the plain three-backtick fence.
      final plain = survivorIssues(
        MutationGrade.fromTrusted(
          mutants: <MutantResult>[survived('lib/a.dart', 1, 'm', detail: 'x')],
          zeroMutantFiles: const <String>[],
        ),
      ).single;
      expect(plain.body, contains('```\nx\n```'));
    },
  );

  test(
    'S0b: a default label reaches both the body and the issue title path',
    () {
      const mutant = MutantResult.fromTrusted(
        file: 'lib/a.dart',
        mutator: 'Line12_builtin.op.leq_0',
        line: 12,
        killed: false,
        detail: 'Original line: a <= 0; Mutation: a < 0;',
        excluded: false,
        blocked: false,
      );

      final issue = survivorIssues(
        MutationGrade.fromTrusted(
          mutants: <MutantResult>[mutant],
          zeroMutantFiles: const <String>[],
        ),
      ).single;

      expect(issue.title, 'mutation survivor: lib/a.dart:12 builtin.op.leq_0');
      // The body names the location and the mutator a reader must act on.
      expect(issue.body, contains('`lib/a.dart:12`'));
      expect(issue.body, contains('**`builtin.op.leq_0`**'));
      expect(issue.body, contains('`mutation-survivor` label'));
      expect(issue.body, contains('Original line: a <= 0;'));
    },
  );

  test('U1: one issue per distinct survivor, and none for a killed mutant', () {
    final grade = MutationGrade.fromTrusted(
      mutants: <MutantResult>[
        survived('lib/src/a.dart', 10, 'builtin.op.leq'),
        killed('lib/src/a.dart', 11, 'builtin.op.lt'),
        survived('lib/src/b.dart', 3, 'builtin.string.empty'),
      ],
      zeroMutantFiles: const [],
    );

    final issues = survivorIssues(grade);

    expect(issues, hasLength(2));
    expect(issues.map((issue) => issue.title), <String>[
      'mutation survivor: lib/src/a.dart:10 builtin.op.leq_0',
      'mutation survivor: lib/src/b.dart:3 builtin.string.empty_0',
    ]);
  });

  test('U2: two mutators on one line are two issues', () {
    // The shape codegen filed as #1144 and #1145: one line, two mutants.
    final grade = MutationGrade.fromTrusted(
      mutants: <MutantResult>[
        survived('lib/src/m.dart', 451, 'builtin.op.geq'),
        survived('lib/src/m.dart', 451, 'builtin.op.gt'),
      ],
      zeroMutantFiles: const [],
    );

    final issues = survivorIssues(grade);

    expect(issues, hasLength(2));
    expect(issues[0].marker, isNot(issues[1].marker));
  });

  test('U3: the marker is 16 hex characters and stable across calls', () {
    final mutant = survived('lib/src/a.dart', 10, 'builtin.op.leq');
    final first = survivorMarker(mutant);
    final second = survivorMarker(mutant);

    expect(first, second);
    expect(
      RegExp(r'^<!-- mutation-survivor: [0-9a-f]{16} -->$').hasMatch(first),
      isTrue,
    );
  });

  test('U4: the marker tracks the mutant, not the sweep', () {
    final one = survivorMarker(
      survived('lib/src/a.dart', 10, 'builtin.op.leq'),
    );
    final otherLine = survivorMarker(
      survived('lib/src/a.dart', 11, 'builtin.op.leq'),
    );
    final otherMutator = survivorMarker(
      survived('lib/src/a.dart', 10, 'builtin.op.lt'),
    );

    expect(one, isNot(otherLine));
    expect(one, isNot(otherMutator));
  });

  test('U5: an excluded mutant is not a survivor', () {
    final grade = MutationGrade.fromTrusted(
      mutants: <MutantResult>[
        const MutantResult.fromTrusted(
          file: 'lib/src/a.dart',
          mutator: 'builtin.op.leq',
          line: 10,
          killed: false,
          excluded: true,
          detail: '',
          blocked: false,
        ),
      ],
      zeroMutantFiles: const [],
    );

    expect(survivorIssues(grade), isEmpty);
  });

  test('U6: the body leads with the marker and carries the mutated text', () {
    final issue = survivorIssues(
      MutationGrade.fromTrusted(
        mutants: <MutantResult>[
          survived(
            'lib/src/a.dart',
            10,
            'builtin.op.leq',
            detail: 'i <= 0 -> i < 0',
          ),
        ],
        zeroMutantFiles: const [],
      ),
    ).single;

    expect(issue.body.trimLeft().startsWith(issue.marker), isTrue);
    expect(issue.body, contains('i <= 0 -> i < 0'));
    expect(issue.body, contains('never a new exemption'));
  });

  test('U7: the label the caller names reaches the body', () {
    final issue = survivorIssues(
      MutationGrade.fromTrusted(
        mutants: <MutantResult>[survived('lib/src/a.dart', 10, 'op')],
        zeroMutantFiles: const [],
      ),
      label: 'mutation',
    ).single;

    expect(issue.body, contains('`mutation` label'));
  });

  test('U8: the order is path, then line, then mutator', () {
    final grade = MutationGrade.fromTrusted(
      mutants: <MutantResult>[
        survived('lib/src/b.dart', 1, 'a'),
        survived('lib/src/a.dart', 9, 'z'),
        survived('lib/src/a.dart', 9, 'a'),
        survived('lib/src/a.dart', 2, 'm'),
      ],
      zeroMutantFiles: const [],
    );

    expect(
      survivorIssues(grade).map((issue) => issue.mutant.location).toList(),
      <String>[
        'lib/src/a.dart:2',
        'lib/src/a.dart:9',
        'lib/src/a.dart:9',
        'lib/src/b.dart:1',
      ],
    );
    expect(
      survivorIssues(grade)
          .where((issue) => issue.mutant.location == 'lib/src/a.dart:9')
          .map((issue) => issue.mutant.mutator),
      <String>['a', 'z'],
    );
  });

  test('U8b: ties sort on the canonical mutator, not the raw string (MG-11)', () {
    // Raw and canonical order disagree: raw 'Line5_z' < 'builtin.a' (uppercase
    // L sorts before lowercase b) but canonical 'builtin.a_0' < 'z_0'. The
    // xunit spelling and the JSON spelling of one report must file in the
    // same order regardless of which shape the report used.
    MutationGrade gradeOf(List<MutantResult> mutants) =>
        MutationGrade.fromTrusted(mutants: mutants, zeroMutantFiles: const []);

    final a = [
      survived('lib/a.dart', 5, 'Line5_z'),
      survived('lib/a.dart', 5, 'builtin.a'),
    ];
    final b = [
      survived('lib/a.dart', 5, 'builtin.a'),
      survived('lib/a.dart', 5, 'Line5_z'),
    ];

    final orderA = survivorIssues(gradeOf(a))
        .map((issue) => issue.mutant.mutator)
        .toList();
    final orderB = survivorIssues(gradeOf(b))
        .map((issue) => issue.mutant.mutator)
        .toList();

    expect(orderA, <String>['builtin.a', 'Line5_z']);
    expect(orderB, orderA, reason: 'the ordering must not depend on input');
  });

  test('U9: volatile timeout seconds do not enter the mutantKey', () {
    // The xunit report carries the wall-clock elapsed in the timeout detail, so
    // two runs of one mutant that timed out after 12 s vs 47 s must be the SAME
    // survivor, not two issues.
    final twelve = survived(
      'lib/src/a.dart',
      12,
      'builtin.timeout',
      detail: 'The test command timed out after 12 s',
    );
    final fortySeven = survived(
      'lib/src/a.dart',
      12,
      'builtin.timeout',
      detail: 'The test command timed out after 47 s',
    );

    expect(mutantKey(twelve), mutantKey(fortySeven));
    expect(survivorMarker(twelve), survivorMarker(fortySeven));
  });

  test('U10: the JSON and xunit spellings of one mutant share a marker', () {
    // The JSON report keeps the mutator bare (`builtin.op.leq`); the xunit
    // testcase repeats the line and the ordinal (`Line12_builtin.op.leq_0`).
    // They are one mutant, so they must file one issue with one marker.
    final jsonSpelling = survived('lib/a.dart', 12, 'builtin.op.leq');
    final xunitSpelling = survived('lib/a.dart', 12, 'Line12_builtin.op.leq_0');

    expect(mutantKey(jsonSpelling), mutantKey(xunitSpelling));
    expect(survivorMarker(jsonSpelling), survivorMarker(xunitSpelling));
    expect(mutatorLabel(jsonSpelling), 'builtin.op.leq_0');
    expect(mutatorLabel(xunitSpelling), 'builtin.op.leq_0');

    // Two ordinals on one line stay distinct — the canonical form does not
    // collapse `arg3_0` / `arg3_1`.
    expect(
      survivorMarker(survived('lib/a.dart', 12, 'builtin.function.arg3_0')),
      isNot(
        survivorMarker(survived('lib/a.dart', 12, 'builtin.function.arg3_1')),
      ),
    );
  });

  test('U11: an empty mutator stays empty', () {
    // A malformed report can carry no mutator name; canonicalizing it must
    // not invent an ordinal (`_0`) out of nothing.
    final empty = survived('lib/b.dart', 4, '');

    expect(mutatorLabel(empty), '');
    expect(mutantKey(empty), 'lib/b.dart:4::');
    expect(
      survivorIssues(
        MutationGrade.fromTrusted(
          mutants: <MutantResult>[empty],
          zeroMutantFiles: const <String>[],
        ),
      ).single.title,
      isNot(contains('_0')),
    );
  });
}
