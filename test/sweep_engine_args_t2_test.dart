import 'package:args/args.dart';
import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

void main() {
  late ArgParser parser;

  setUp(() {
    parser = GateCommand().buildParser();
  });

  group('_sweepEngineArguments guard (parser.dart:527-541)', () {
    test('forwards --allow-local-full on a full local sweep when hostedCi is false', () {
      // Kills allow-local-full, !changedSlice, and !hostedCi guard mutants.
      final opts = parser.parse(const <String>[
        '--allow-local-full',
        '--engine-arg=--concurrency=2',
      ]);
      expect(
        GateCommand.resolveSweepEngineArguments(opts, hostedCi: false),
        <String>['--concurrency=2', '--allow-local-full'],
      );
    });

    test('does not forward --allow-local-full when the flag is absent', () {
      // Kills `options.flag('allow-local-full')` removal/inversion mutants.
      final opts = parser.parse(const <String>['--engine-arg=--schemata']);
      expect(
        GateCommand.resolveSweepEngineArguments(opts, hostedCi: false),
        <String>['--schemata'],
      );
    });

    test(
      'suppresses --allow-local-full forwarding on --changed-only slices',
      () {
        // Kills `options.flag('changed-only')` branch of `changedSlice` (parser.dart:533).
        final opts = parser.parse(const <String>[
          '--allow-local-full',
          '--changed-only',
        ]);
        expect(
          GateCommand.resolveSweepEngineArguments(opts, hostedCi: false),
          isEmpty,
        );
      },
    );

    test(
      'suppresses --allow-local-full forwarding when --changed-since is set',
      () {
        // Kills `options.option('changed-since') != null` branch (parser.dart:533).
        final opts = parser.parse(const <String>[
          '--allow-local-full',
          '--changed-since',
          'origin/master',
        ]);
        expect(
          GateCommand.resolveSweepEngineArguments(opts, hostedCi: false),
          isEmpty,
        );
      },
    );

    test('suppresses --allow-local-full forwarding on hostedCi', () {
      // Kills `!hostedCi` mutant (parser.dart:536).
      final opts = parser.parse(const <String>['--allow-local-full']);
      expect(
        GateCommand.resolveSweepEngineArguments(opts, hostedCi: true),
        isEmpty,
      );
    });

    test('does not duplicate --allow-local-full when already supplied via --engine-arg', () {
      // Kills `!forwarded.contains('--allow-local-full')` mutant (parser.dart:537).
      final opts = parser.parse(const <String>[
        '--allow-local-full',
        '--engine-arg=--allow-local-full',
      ]);
      expect(
        GateCommand.resolveSweepEngineArguments(opts, hostedCi: false),
        <String>['--allow-local-full'],
      );
    });
  });
}
