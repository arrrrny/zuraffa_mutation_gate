import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

void main() {
  group('MutationWeights.parse', () {
    test('reads "<path> <count>" rows, skipping comments and blank lines', () {
      final weights = MutationWeights.parse('''
# Mutant-mass weights for zmutation_gate

lib/a.dart 3
lib/b.dart 2
''');

      expect(weights.byPath, <String, int>{'lib/a.dart': 3, 'lib/b.dart': 2});
    });

    test('a repeated path accumulates its rows', () {
      final weights = MutationWeights.parse('lib/a.dart 3\nlib/a.dart 2\n');

      expect(weights.byPath, <String, int>{'lib/a.dart': 5});
    });

    test('a row without a separator is a FormatException naming its line', () {
      // `lastIndexOf(' ')` answers -1 here: the error must be the declared
      // FormatException, must name line 2 (the malformed row), and must not
      // fall through to a RangeError or an off-by-one line number.
      expect(
        () => MutationWeights.parse('lib/a.dart 1\nnoseparator\n'),
        throwsA(
          isA<FormatException>().having(
            (FormatException error) => error.message,
            'message',
            contains('weights line 2 is not "<path> <count>": noseparator'),
          ),
        ),
      );
    });

    test('a non-numeric mass is a FormatException, never a silent skip', () {
      expect(
        () => MutationWeights.parse('lib/a.dart lots\n'),
        throwsA(
          isA<FormatException>().having(
            (FormatException error) => error.message,
            'message',
            contains('weights line 1 has a non-numeric mass: lib/a.dart lots'),
          ),
        ),
      );
    });

    test('a negative mass is a FormatException too', () {
      // A negative weight would subtract mass from a shard and quietly invert
      // the partition; int.tryParse accepts '-3', so the sign is checked.
      expect(
        () => MutationWeights.parse('lib/a.dart -3\n'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('MutationWeights.encode', () {
    test('writes the canonical header, format line and sorted rows', () {
      final encoded = MutationWeights(<String, int>{
        'lib/b.dart': 2,
        'lib/a.dart': 3,
      }).encode();

      expect(encoded, '''
# Mutant-mass weights for zmutation_gate
# <repo-relative path> <mutant count>
lib/a.dart 3
lib/b.dart 2
''');
    });
  });

  group('MutationWeights.merged', () {
    test('adds the mass of shared paths and keeps the distinct ones', () {
      final merged =
          MutationWeights(<String, int>{
            'lib/a.dart': 2,
            'lib/b.dart': 1,
          }).merged(
            MutationWeights(<String, int>{'lib/a.dart': 3, 'lib/c.dart': 4}),
          );

      expect(merged.byPath, <String, int>{
        'lib/a.dart': 5,
        'lib/b.dart': 1,
        'lib/c.dart': 4,
      });
    });

    test('unions the per-line mass of shared paths', () {
      final merged =
          MutationWeights(
            <String, int>{'lib/a.dart': 2},
            <String, Map<int, int>>{
              'lib/a.dart': <int, int>{1: 2},
            },
          ).merged(
            MutationWeights(
              <String, int>{'lib/a.dart': 3},
              <String, Map<int, int>>{
                'lib/a.dart': <int, int>{1: 1, 5: 2},
              },
            ),
          );

      expect(merged.byPath, <String, int>{'lib/a.dart': 5});
      expect(merged.linesByPath, <String, Map<int, int>>{
        'lib/a.dart': <int, int>{1: 3, 5: 2},
      });
    });

    test('keeps per-line mass of a path only the other table has', () {
      final merged = MutationWeights(<String, int>{'lib/a.dart': 2})
          .merged(MutationWeights(<String, int>{'lib/b.dart': 4}));

      expect(merged.byPath, <String, int>{'lib/a.dart': 2, 'lib/b.dart': 4});
    });
  });

  group('MutationWeights per-line mass', () {
    test('reads "# mutant-line <path> <line> <count>" rows', () {
      final weights = MutationWeights.parse('''
# Mutant-mass weights for zmutation_gate
lib/a.dart 5
# mutant-line lib/a.dart 12 3
# mutant-line lib/a.dart 40 2
''');

      expect(weights.byPath, <String, int>{'lib/a.dart': 5});
      expect(weights.linesByPath, <String, Map<int, int>>{
        'lib/a.dart': <int, int>{12: 3, 40: 2},
      });
    });

    test('encode writes per-line rows after the path rows, sorted', () {
      final encoded = MutationWeights(
        <String, int>{'lib/b.dart': 2, 'lib/a.dart': 5},
        <String, Map<int, int>>{
          'lib/a.dart': <int, int>{40: 2, 12: 3},
        },
      ).encode();

      expect(encoded, '''
# Mutant-mass weights for zmutation_gate
# <repo-relative path> <mutant count>
lib/a.dart 5
lib/b.dart 2
# mutant-line lib/a.dart 12 3
# mutant-line lib/a.dart 40 2
''');
    });

    test('a parsed table re-encodes to the same bytes', () {
      final source = MutationWeights.parse(
        'lib/a.dart 5\n# mutant-line lib/a.dart 12 3\n',
      ).encode();

      expect(MutationWeights.parse(source).encode(), source);
    });

    test('a malformed per-line row is a FormatException naming it', () {
      expect(
        () => MutationWeights.parse('# mutant-line lib/a.dart nope 3\n'),
        throwsA(
          isA<FormatException>().having(
            (FormatException error) => error.message,
            'message',
            contains('mutant-line'),
          ),
        ),
      );
    });

    test('a per-line row that is not a real line or mass is refused', () {
      for (final row in <String>[
        '# mutant-line',
        '# mutant-line lib/a.dart 0 3',
        '# mutant-line lib/a.dart 12',
        '# mutant-line lib/a.dart 12 -3',
      ]) {
        expect(
          () => MutationWeights.parse('$row\n'),
          throwsA(isA<FormatException>()),
          reason: row,
        );
      }
    });
  });

  group('MutationWeights spans', () {
    test('reads "# mutant-span <path> <start> <end>" rows', () {
      final weights = MutationWeights.parse('''
# Mutant-mass weights for zmutation_gate
lib/a.dart 5
# mutant-line lib/a.dart 12 3
# mutant-span lib/a.dart 12 20
''');

      expect(weights.spansByPath, <String, Map<int, int>>{
        'lib/a.dart': <int, int>{12: 20},
      });
    });

    test('encode writes span rows after the per-line rows, sorted', () {
      final encoded = MutationWeights(
        <String, int>{'lib/a.dart': 5},
        <String, Map<int, int>>{
          'lib/a.dart': <int, int>{40: 2, 12: 3},
        },
        <String, Map<int, int>>{
          'lib/a.dart': <int, int>{40: 44, 12: 20},
        },
      ).encode();

      expect(encoded, '''
# Mutant-mass weights for zmutation_gate
# <repo-relative path> <mutant count>
lib/a.dart 5
# mutant-line lib/a.dart 12 3
# mutant-line lib/a.dart 40 2
# mutant-span lib/a.dart 12 20
# mutant-span lib/a.dart 40 44
''');
    });

    test('a parsed table re-encodes to the same bytes', () {
      final source = MutationWeights.parse(
        'lib/a.dart 5\n# mutant-line lib/a.dart 12 3\n'
        '# mutant-span lib/a.dart 12 20\n',
      ).encode();

      expect(MutationWeights.parse(source).encode(), source);
    });

    test('merge keeps the farther span instead of adding them', () {
      final merged =
          MutationWeights(
            <String, int>{'lib/a.dart': 2},
            <String, Map<int, int>>{
              'lib/a.dart': <int, int>{10: 1},
            },
            <String, Map<int, int>>{
              'lib/a.dart': <int, int>{10: 14},
            },
          ).merged(
            MutationWeights(
              <String, int>{'lib/a.dart': 3},
              <String, Map<int, int>>{
                'lib/a.dart': <int, int>{10: 2},
              },
              <String, Map<int, int>>{
                'lib/a.dart': <int, int>{10: 12},
              },
            ),
          );

      expect(merged.spansByPath, <String, Map<int, int>>{
        'lib/a.dart': <int, int>{10: 14},
      });
    });

    test('a malformed span row is a FormatException naming it', () {
      for (final row in <String>[
        '# mutant-span',
        '# mutant-span lib/a.dart 0 3',
        '# mutant-span lib/a.dart 12',
        '# mutant-span lib/a.dart 12 9',
      ]) {
        expect(
          () => MutationWeights.parse('$row\n'),
          throwsA(
            isA<FormatException>().having(
              (FormatException error) => error.message,
              'message',
              contains('mutant-span'),
            ),
          ),
          reason: row,
        );
      }
    });
  });
}
