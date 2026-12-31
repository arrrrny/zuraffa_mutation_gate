import 'dart:io';

import 'package:args/args.dart';
import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// Captures stderr emitted by [GateCommand.run] without spawning a subprocess.
class _NullSink implements Stdout {
  final StringBuffer buffer = StringBuffer();

  @override
  void write(Object? object) => buffer.write(object);

  @override
  void writeln([Object? object = '']) => buffer.writeln(object);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<(int, String)> _runHermetic(
  Directory root,
  List<String> args, {
  bool hostedCi = false,
}) async {
  final err = _NullSink();
  final out = <String>[];
  final command = GateCommand(
    log: out.add,
    invocationDirectory: () => root,
    hostedCi: hostedCi,
  );
  final code = await IOOverrides.runZoned(
    () => command.run(<String>['--root', root.path, ...args]),
    stderr: () => err,
  );
  await err.close();
  return (code, '${out.join('\n')}\n${err.buffer}');
}

void main() {
  late ArgParser parser;

  setUp(() {
    parser = GateCommand().buildParser();
  });

  group('top-level parser defaults & option types (parser.dart:3-285,486)', () {
    test('pins every default value on empty argv', () {
      // Kills string-clear / literal mutants on defaultsTo for config, head,
      // out, and min-kill-rate.
      final res = parser.parse(const <String>[]);
      expect(res.option('config'), 'mutation-scope.xml');
      expect(res.option('head'), 'HEAD');
      expect(res.option('out'), 'mutation-out');
      expect(res.option('min-kill-rate'), '100');
      expect(res.option('root'), isNull);
      expect(res.option('scope'), isNull);
      expect(res.option('base'), isNull);
      expect(res.option('changed-since'), isNull);
      expect(res.option('report'), isNull);
      expect(res.option('shard'), isNull);
      expect(res.option('command-timeout'), isNull);
      expect(res.option('emit-shard-config'), isNull);
      expect(res.option('emit-out'), isNull);
      expect(res.option('weights'), isNull);
      expect(res.option('shard-budget'), isNull);
      expect(res.option('measure-weights'), isNull);
      expect(res.option('emit-shard-plan'), isNull);
      expect(res.option('run'), isNull);
      expect(res.option('emit-changed-config'), isNull);
      expect(res.option('aggregate-shards'), isNull);
      expect(res.option('shards'), isNull);
      expect(res.option('expect-head'), isNull);
      expect(res.option('zero-mutant-evidence'), isNull);
      expect(res.option('head-marker'), isNull);
    });

    test('pins repeatable multi-options preserve order', () {
      // Kills addMultiOption -> addOption or argument-order mutants.
      final res = parser.parse(const <String>[
        '--lib-path',
        'lib/',
        '--lib-path',
        'packages/a/lib/',
        '--exclude',
        '**.g.dart',
        '--exclude',
        '**.zorphy.dart',
        '--engine-arg=--concurrency=4',
        '--engine-arg=-f',
        '--file',
        'lib/a.dart',
        '--file',
        'lib/b.dart',
        '--command',
        'dart test a',
        '--command',
        'dart test b',
      ]);
      expect(res.multiOption('lib-path'), <String>['lib/', 'packages/a/lib/']);
      expect(res.multiOption('exclude'), <String>[
        '**.g.dart',
        '**.zorphy.dart',
      ]);
      expect(res.multiOption('engine-arg'), <String>['--concurrency=4', '-f']);
      expect(res.multiOption('file'), <String>['lib/a.dart', 'lib/b.dart']);
      expect(res.multiOption('command'), <String>[
        'dart test a',
        'dart test b',
      ]);
    });

    test('pins every non-negatable top-level flag rejects --no-<flag>', () {
      // Kills negatable: false -> true mutants on all 15 non-negatable flags.
      const nonNegatable = <String>[
        'allow-local-full',
        'changed-only',
        'allow-zero-mutants',
        'require-report',
        'auto-workspace',
        'auto-scope',
        'fail-fast',
        'include-generated',
        'allow-dirty',
        'list-scope',
        'inert-exclusions',
        'survey',
        'strict',
        'json',
        'help',
      ];
      for (final flag in nonNegatable) {
        expect(
          parser.parse(const <String>[]).flag(flag),
          isFalse,
          reason: '$flag must default to false',
        );
        expect(
          parser.parse(<String>['--$flag']).flag(flag),
          isTrue,
          reason: '--$flag must set $flag to true',
        );
        expect(
          () => parser.parse(<String>['--no-$flag']),
          throwsA(isA<FormatException>()),
          reason: '--no-$flag must be rejected (negatable: false)',
        );
      }
      // Kills abbr: 'h' removal on top-level help flag.
      expect(parser.parse(const <String>['-h']).flag('help'), isTrue);
    });
  });

  group('subcommand parsers, defaults & non-negatable flags (parser.dart:288-485)', () {
    test('registers all 9 subcommands', () {
      // Kills addCommand removal/rename mutants.
      expect(
        parser.commands.keys,
        containsAll(<String>[
          'delta',
          'tree-guard',
          'issues',
          'exclusions',
          'certify',
          'ratchet',
          'init',
          'sync',
          'measure',
        ]),
      );
    });

    test('delta subcommand pins gated-prefix multi-option and -h/non-negatable help', () {
      // Kills delta parser option/flag mutants (parser.dart:289-298).
      final res = parser.parse(const <String>[
        'delta',
        '--gated-prefix',
        'lib/',
        '--gated-prefix',
        'packages/x/',
      ]);
      expect(res.command!.name, 'delta');
      expect(res.command!.multiOption('gated-prefix'), <String>[
        'lib/',
        'packages/x/',
      ]);
      expect(
        parser.parse(const <String>['delta', '-h']).command!.flag('help'),
        isTrue,
      );
      expect(
        () => parser.parse(const <String>['delta', '--no-help']),
        throwsA(isA<FormatException>()),
      );
    });

    test(
      'tree-guard subcommand pins path, restore, exec, and non-negatable flags',
      () {
        // Kills tree-guard parser mutants (parser.dart:300-321).
        final res = parser.parse(const <String>[
          'tree-guard',
          '--path',
          'lib/a.dart',
          '--path',
          'lib/b.dart',
          '--restore',
          '--exec',
        ]);
        expect(res.command!.multiOption('path'), <String>[
          'lib/a.dart',
          'lib/b.dart',
        ]);
        expect(res.command!.flag('restore'), isTrue);
        expect(res.command!.flag('exec'), isTrue);
        expect(
          parser
              .parse(const <String>['tree-guard', '-h'])
              .command!
              .flag('help'),
          isTrue,
        );
        for (final flag in const <String>['restore', 'exec', 'help']) {
          expect(
            () => parser.parse(<String>['tree-guard', '--no-$flag']),
            throwsA(isA<FormatException>()),
          );
        }
      },
    );

    test('issues subcommand pins label default and dry-run/json non-negatable flags', () {
      // Kills issues defaultsTo & negatable mutants (parser.dart:323-347).
      final defaults = parser.parse(const <String>['issues']).command!;
      expect(defaults.option('label'), 'mutation-survivor');
      expect(defaults.option('report'), isNull);
      expect(defaults.flag('dry-run'), isFalse);
      expect(defaults.flag('json'), isFalse);
      expect(
        parser.parse(const <String>['issues', '-h']).command!.flag('help'),
        isTrue,
      );
      for (final flag in const <String>['dry-run', 'json', 'help']) {
        expect(
          () => parser.parse(<String>['issues', '--no-$flag']),
          throwsA(isA<FormatException>()),
        );
      }
    });

    test('exclusions subcommand pins budget=0, probe-timeout=900, and strict/dry-run flags', () {
      // Kills exclusions defaultsTo & negatable mutants (parser.dart:349-383).
      final defaults = parser.parse(const <String>['exclusions']).command!;
      expect(defaults.option('budget'), '0');
      expect(defaults.option('probe-timeout'), '900');
      expect(defaults.option('probe'), isNull);
      expect(defaults.flag('strict'), isFalse);
      expect(defaults.flag('dry-run'), isFalse);
      expect(
        parser.parse(const <String>['exclusions', '-h']).command!.flag('help'),
        isTrue,
      );
      for (final flag in const <String>['strict', 'dry-run', 'help']) {
        expect(
          () => parser.parse(<String>['exclusions', '--no-$flag']),
          throwsA(isA<FormatException>()),
        );
      }
    });

    test('ratchet subcommand pins budget=60, max-files=2, budget-constant, and dry-run', () {
      // Kills ratchet defaultsTo & negatable mutants (parser.dart:386-437).
      final defaults = parser.parse(const <String>['ratchet']).command!;
      expect(defaults.option('budget'), '60');
      expect(defaults.option('max-files'), '2');
      expect(defaults.option('budget-constant'), 'mutationBacklogBudget');
      expect(defaults.option('registry'), isNotEmpty);
      expect(defaults.option('inventory'), isNotEmpty);
      expect(defaults.option('swept'), isNull);
      expect(defaults.flag('dry-run'), isFalse);
      expect(
        parser.parse(const <String>['ratchet', '-h']).command!.flag('help'),
        isTrue,
      );
      for (final flag in const <String>['dry-run', 'help']) {
        expect(
          () => parser.parse(<String>['ratchet', '--no-$flag']),
          throwsA(isA<FormatException>()),
        );
      }
    });

    test('measure subcommand pins shards=4, parallel=4, negatable grade=true, and force/progress', () {
      // Kills measure defaultsTo: '4' / true, negatable: false on force/progress/help,
      // and negatable: true on grade (parser.dart:441-485).
      final defaults = parser.parse(const <String>['measure']).command!;
      expect(defaults.option('shards'), '4');
      expect(defaults.option('parallel'), '4');
      expect(defaults.option('worktree-root'), isNull);
      expect(defaults.flag('grade'), isTrue);
      expect(defaults.flag('force'), isFalse);
      expect(defaults.flag('progress'), isFalse);

      final negated = parser.parse(const <String>[
        'measure',
        '--no-grade',
      ]).command!;
      expect(negated.flag('grade'), isFalse);
      expect(
        parser.parse(const <String>['measure', '-h']).command!.flag('help'),
        isTrue,
      );
      for (final flag in const <String>['force', 'progress', 'help']) {
        expect(
          () => parser.parse(<String>['measure', '--no-$flag']),
          throwsA(isA<FormatException>()),
        );
      }
    });
  });

  group('_engineArguments validation via GateCommand.run (parser.dart:495-516)', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('zmg_parser_t1_');
      addTearDown(() => root.deleteSync(recursive: true));
      File('${root.path}/lib/a.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('int a() => 1;\n');
      File('${root.path}/mutation-scope.xml').writeAsStringSync(
        '<mutations version="1.2"><files><file>lib/a.dart</file></files></mutations>\n',
      );
    });

    test('rejects empty and non-flag --engine-arg values with exit 2', () async {
      // Kills `arg.isEmpty || !arg.startsWith('-')` mutants (parser.dart:498).
      for (final bad in const <String>[
        '',
        'lib/a.dart',
        'mutation-scope.xml',
      ]) {
        final (code, output) = await _runHermetic(root, <String>[
          '--engine-arg=$bad',
          '--list-scope',
        ]);
        expect(code, 2, reason: 'bad engine-arg "$bad" must exit 2');
        expect(output, contains('needs a flag'));
      }
    });

    test(
      'rejects gate-owned -d, --dry, -o, --output, and attached -o<dir> flags',
      () async {
        // Kills every equality/prefix branch in parser.dart:503-513.
        for (final owned in const <String>[
          '-d',
          '--dry',
          '--dry=true',
          '-o',
          '--output',
          '--output=/tmp/out',
          '-o/tmp/out',
        ]) {
          final (code, output) = await _runHermetic(root, <String>[
            '--engine-arg=$owned',
            '--list-scope',
          ]);
          expect(code, 2, reason: 'gate-owned "$owned" must exit 2');
          expect(output, contains('gate-owned'));
        }
      },
    );

    test(
      'accepts legitimate mutation_test flags including --output-format',
      () async {
        // Kills false-rejection mutants (e.g. `name.startsWith('--output')` or
        // inverting `!arg.startsWith('-')`) in parser.dart:498-515.
        final (code, output) = await _runHermetic(root, <String>[
          '--engine-arg=--concurrency=4',
          '--engine-arg=-f',
          '--engine-arg=--schemata',
          '--engine-arg=--output-format=json',
          '--list-scope',
        ]);
        expect(code, 0, reason: 'valid engine args must succeed: $output');
        expect(output, contains('lib/a.dart'));
      },
    );
  });
}
