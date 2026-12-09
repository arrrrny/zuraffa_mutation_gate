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
  });
}
