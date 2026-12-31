/// Tests for the exclusion registry: the parse that decides whether a claim is
/// evidence or an opinion.
///
/// The registry is the queue zorphy kept in its own adapter (`EXCLUDES=( ... )`),
/// where a row could be added without a measurement behind it. Here a row
/// without a reason is a violation, a probe row that does not parse is a
/// violation, and nothing is ever read as "silently fine".
library;

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

void main() {
  group('parsing the registry', () {
    test('R1: reads a path and the reason after the tab', () {
      final parsed = parseExclusions(
        '# a comment\n'
            'zorphy/lib/src/a.dart\tits sweep never returns\n',
        '',
      );

      expect(parsed.violations, isEmpty);
      expect(parsed.entries, hasLength(1));
      expect(parsed.entries.single.path, 'zorphy/lib/src/a.dart');
      expect(parsed.entries.single.reason, 'its sweep never returns');
    });

    test('R2: a row with no reason is a violation, not a skip', () {
      final parsed = parseExclusions(
        'lib/src/a.dart\nlib/src/b.dart\tfine\n',
        '',
      );

      expect(parsed.violations, hasLength(1));
      expect(parsed.violations.single.line, 1);
      expect(parsed.violations.single.message, contains('no reason'));
      // The reasoned row is still read: one bad row does not discard the file.
      expect(parsed.entries.map((MutationExclusion e) => e.path), <String>[
        'lib/src/b.dart',
      ]);
    });

    test('R3: a duplicated path is a violation', () {
      final parsed = parseExclusions(
        'lib/src/a.dart\tone\nlib/src/a.dart\ttwo\n',
        '',
      );

      expect(parsed.violations.single.message, contains('declared twice'));
      expect(parsed.violations.single.line, 2);
      expect(parsed.entries, hasLength(1));
    });

    test('R4: an empty registry is a valid state, not a violation', () {
      final parsed = parseExclusions('', '');

      expect(parsed.violations, isEmpty);
      expect(parsed.entries, isEmpty);
      expect(parsed.unprobed, isEmpty);
    });
  });

  group('parsing the probe ledger', () {
    test('R5: a probe row carries the verdict and the counts', () {
      final parsed = parseExclusions(
        'lib/src/a.dart\tno report\n',
        'lib/src/a.dart\ttimeout\t12\t0\t900\n',
      );

      final probe = parsed.probes['lib/src/a.dart']!;
      expect(probe.verdict, ExclusionVerdict.timeout);
      expect(probe.mutants, 12);
      expect(probe.survivors, 0);
      expect(probe.seconds, 900);
      expect(parsed.unprobed, isEmpty);
    });

    test('R6: the last row for a path wins, so a ledger only appends', () {
      final parsed = parseExclusions(
        'lib/src/a.dart\twhy\n',
        'lib/src/a.dart\tno-report\t0\t0\t4\n'
            'lib/src/a.dart\tpromotable\t9\t0\t61\n',
      );

      expect(
        parsed.probes['lib/src/a.dart']!.verdict,
        ExclusionVerdict.promotable,
      );
      expect(parsed.probes['lib/src/a.dart']!.mutants, 9);
    });

    test('R7b: a probe row with non-integer counts is a violation (MG-09)', () {
      // int.tryParse accepted hex, signed and empty-suffixed cells; the
      // ledger must be non-negative decimal digits only.
      for (final row in [
        'lib/src/a.dart\ttimeout\t-1\t0\t900\n',
        'lib/src/a.dart\ttimeout\t0x10\t0\t900\n',
        'lib/src/a.dart\ttimeout\t+5\t0\t900\n',
        'lib/src/a.dart\ttimeout\t12\t-2\t900\n',
        'lib/src/a.dart\ttimeout\t12\t0\t-1\n',
        'lib/src/a.dart\ttimeout\t1e3\t0\t900\n',
      ]) {
        final parsed = parseExclusions('lib/src/a.dart\twhy\n', row);
        expect(
          parsed.probes.containsKey('lib/src/a.dart'),
          isFalse,
          reason: 'row "$row" must not be promoted into a probe',
        );
        expect(
          parsed.violations
              .map((v) => v.message)
              .any((m) => m.contains('unreadable verdict or counts')),
          isTrue,
          reason: 'row "$row" must be reported as unreadable',
        );
      }
    });

    test('R7: a malformed probe row is a violation, never dropped', () {
      final parsed = parseExclusions(
        'lib/src/a.dart\twhy\n',
        'lib/src/a.dart\ttimeout\t12\n',
      );

      expect(
        parsed.violations.single.message,
        contains('5 tab-separated cells'),
      );
      // The line number is the reader's only way back to the row.
      expect(parsed.violations.single.line, 1);
    });

    test('R8: an unreadable verdict or count is a violation', () {
      final parsed = parseExclusions(
        'lib/src/a.dart\twhy\n',
        'lib/src/a.dart\tsomehow\t12\t0\t900\n',
      );

      expect(parsed.violations.single.message, contains('unreadable'));
      expect(parsed.violations.single.line, 1);
    });

    test(
      'R9: an undeclared probe row is reported as a promotion, not a loss',
      () {
        final parsed = parseExclusions(
          'lib/src/a.dart\twhy\n',
          'lib/src/promoted.dart\tpromotable\t4\t0\t20\n',
        );

        expect(parsed.ghostProbes, <String>['lib/src/promoted.dart']);
        expect(parsed.unprobed, <String>['lib/src/a.dart']);
      },
    );

    test('R10: renderProbe round-trips through the parser', () {
      const probe = ExclusionProbe(
        path: 'lib/src/a.dart',
        verdict: ExclusionVerdict.excluded,
        mutants: 31,
        survivors: 2,
        seconds: 412,
      );

      final parsed = parseExclusions(
        'lib/src/a.dart\twhy\n',
        '${renderProbe(probe)}\n',
      );

      expect(parsed.violations, isEmpty);
      expect(parsed.probes['lib/src/a.dart']!.survivors, 2);
      expect(
        parsed.probes['lib/src/a.dart']!.verdict,
        ExclusionVerdict.excluded,
      );
    });
  });

  group('budgeting', () {
    test('R11: unprobed counts only the rows no probe measured', () {
      final parsed = parseExclusions(
        'lib/src/a.dart\tone\nlib/src/b.dart\ttwo\nlib/src/c.dart\tthree\n',
        'lib/src/b.dart\ttimeout\t3\t0\t900\n',
      );

      expect(parsed.unprobed, <String>['lib/src/a.dart', 'lib/src/c.dart']);
    });
  });
}
