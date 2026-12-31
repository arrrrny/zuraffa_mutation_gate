import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// Does this diff change WHAT the mutation sweep judges? (issue #423)
///
/// `scripts/mutation_scope_delta.sh` answers that once for both CI jobs. It used
/// to be answered twice inline — the aggregate job matched source trees, the
/// scope manifest, the backlog registry and the probe record; each shard job
/// matched source trees and the scope manifest only. Two regexes over one diff,
/// free to disagree, and the shard one could not see a backlog change at all.
///
/// The case that motivated extracting it: a manifest edit that only reorders
/// entries or touches comments changes no mutant, yet the filename match
/// scheduled sixteen shard sweeps (arrrrny/zorphy#817 — ~24 shard-hours to
/// re-prove 2,564 mutants both sides judge identically).

/// The repository root, which is also the package root here.
late String _repoRoot;

String _run(Directory root, List<String> command) {
  final result = Process.runSync(
    command.first,
    command.sublist(1),
    workingDirectory: root.path,
  );
  if (result.exitCode != 0) {
    fail(
      'command failed (${result.exitCode}): ${command.join(' ')}\n'
      '${result.stdout}\n${result.stderr}',
    );
  }
  return (result.stdout as String).trim();
}

void _git(Directory root, List<String> args) => _run(root, ['git', ...args]);

void _write(Directory root, String relative, String content) {
  File('${root.path}/$relative')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
}

/// A two-file manifest in the shape the real ones take: comments and grouped
/// entries, so a formatting-only edit is representable.
String _manifest({
  List<String> files = const [],
  String command = 'bash ../scripts/mutation_test_command.sh',
}) =>
    '<mutations version="1.2">\n'
    '<files>\n'
    '${files.map((String f) => '<file>$f</file>').join('\n')}\n'
    '</files>\n'
    '<commands>\n'
    '<command group="test">$command</command>\n'
    '</commands>\n'
    '</mutations>\n';

void main() {
  group('mutation scope delta (scripts/mutation_scope_delta.sh)', () {
    late Directory root;
    late String script;

    setUpAll(() async => _repoRoot = await _packageRoot());

    setUp(() {
      script = '$_repoRoot/scripts/mutation_scope_delta.sh';
      root = Directory.systemTemp.createTempSync('zorphy_scope_delta_');
      _git(root, ['init', '-q']);
      _git(root, ['config', 'user.email', 'test@example.com']);
      _git(root, ['config', 'user.name', 'Test']);
      _write(root, 'README.md', '# base\n');
      _write(root, 'lib/src/aaa.dart', '// aaa\n');
      _write(
        root,
        'mutation-scope.xml',
        _manifest(files: ['lib/src/aaa.dart', 'lib/src/mmm.dart']),
      );
      _write(root, 'mutation-sweep-backlog.txt', 'lib/src/zzz.dart\tslow\n');
      _git(root, ['add', '-A']);
      _git(root, ['commit', '-q', '-m', 'base']);
    });

    tearDown(() => root.deleteSync(recursive: true));

    String commit(Map<String, String> files, String message) {
      files.forEach(
        (String path, String content) => _write(root, path, content),
      );
      _git(root, ['add', '-A']);
      _git(root, ['commit', '-q', '-m', message]);
      return _run(root, ['git', 'rev-parse', 'HEAD']);
    }

    /// Runs the script against `base...HEAD` and returns its stdout.
    ProcessResult delta(String base) =>
        Process.runSync('bash', [script, base], workingDirectory: root.path);

    test('a scoped source change requires the sweep', () {
      final base = _run(root, ['git', 'rev-parse', 'HEAD']);
      commit({'lib/src/aaa.dart': '// aaa, changed\n'}, 'lib change');

      final result = delta(base);

      expect(result.exitCode, 0);
      expect((result.stdout as String).trim(), 'required=true');
    });

    test('a docs-only change does not require the sweep', () {
      final base = _run(root, ['git', 'rev-parse', 'HEAD']);
      commit({'docs/notes.md': '# notes\n'}, 'docs only');

      final result = delta(base);

      expect(result.exitCode, 0);
      expect((result.stdout as String).trim(), 'required=false');
    });

    test('a manifest edit that judges the same files by the same command does not require the sweep', () {
      // The #817 shape: blank lines and entry order, nothing else.
      final base = _run(root, ['git', 'rev-parse', 'HEAD']);
      commit({
        'mutation-scope.xml':
            '<mutations version="1.2">\n'
            '<files>\n'
            '\n'
            '<file>lib/src/mmm.dart</file>\n'
            '<file>lib/src/aaa.dart</file>\n'
            '\n'
            '</files>\n'
            '<commands>\n'
            '<command group="test">bash ../scripts/mutation_test_command.sh</command>\n'
            '</commands>\n'
            '</mutations>\n',
      }, 'manifest formatting only');

      final result = delta(base);

      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(
        (result.stdout as String).trim(),
        'required=false',
        reason: 'a reordered manifest judges the same mutants',
      );
      expect(result.stderr as String, contains('judges the same files'));
    });

    test('a manifest that gains a file requires the sweep', () {
      final base = _run(root, ['git', 'rev-parse', 'HEAD']);
      commit({
        'mutation-scope.xml': _manifest(
          files: ['lib/src/aaa.dart', 'lib/src/mmm.dart', 'lib/src/zzz.dart'],
        ),
      }, 'manifest widens');

      final result = delta(base);

      expect(result.exitCode, 0);
      expect((result.stdout as String).trim(), 'required=true');
      expect(result.stderr as String, contains('different file set'));
    });

    test(
      'a manifest that runs a different test command requires the sweep',
      () {
        final base = _run(root, ['git', 'rev-parse', 'HEAD']);
        commit({
          'mutation-scope.xml': _manifest(
            files: ['lib/src/aaa.dart', 'lib/src/mmm.dart'],
            command: 'bash ../scripts/mutation_test_command.sh --only aaa',
          ),
        }, 'manifest narrows the command');

        final result = delta(base);

        expect(result.exitCode, 0);
        expect((result.stdout as String).trim(), 'required=true');
        expect(result.stderr as String, contains('different test command'));
      },
    );

    test('a backlog registry change requires the sweep', () {
      // The shard job's old inline regex could not see this one at all.
      final base = _run(root, ['git', 'rev-parse', 'HEAD']);
      commit({
        'mutation-sweep-backlog.txt':
            'lib/src/zzz.dart\tslow\n'
            'lib/src/yyy.dart\tslow too\n',
      }, 'backlog gains a row');

      final result = delta(base);

      expect(result.exitCode, 0);
      expect((result.stdout as String).trim(), 'required=true');
    });

    test('a weights table change requires the sweep', () {
      // The table is the partition the shards are held to: a table-only diff
      // re-plans every slice without touching a mutant, so the plan job that
      // proves the new partition must run (issue #856).
      final base = _run(root, ['git', 'rev-parse', 'HEAD']);
      commit({'mutation-weights.txt': 'lib/src/aaa.dart 12\n'}, 'weights only');

      final result = delta(base);

      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect((result.stdout as String).trim(), 'required=true');
    });

    test('--gated-prefix keeps a sibling package\'s change out of this gate', () {
      // zorphy runs two gates over one diff: the package and the migrator. A
      // change under `zorphy_migrator/lib/` must not fire the zorphy sweep —
      // seventeen shards re-proving 2,564 mutants for a file the zorphy scope
      // does not even list.
      _write(root, 'lib/src/aaa.dart', '// aaa\n');
      _write(root, 'zorphy_migrator/lib/src/rw.dart', '// rw\n');
      final base = commit({
        'lib/src/aaa.dart': '// aaa\n',
        'zorphy_migrator/lib/src/rw.dart': '// rw\n',
      }, 'two packages');
      // The commit itself is the assertion's subject: it is `HEAD` when the
      // script diffs `base...HEAD`, so nothing reads it back here.
      commit({
        'zorphy_migrator/lib/src/rw.dart': '// rw, changed\n',
      }, 'migrator only');

      ProcessResult runScoped(List<String> prefixes) =>
          Process.runSync('bash', [
            script,
            base,
            'mutation-scope.xml',
            for (final String prefix in prefixes) ...['--gated-prefix', prefix],
          ], workingDirectory: root.path);

      final zorphyLane = runScoped(['zorphy/', 'zorphy_annotation/']);
      final migratorLane = runScoped(['zorphy_migrator/']);

      expect(zorphyLane.exitCode, 0, reason: zorphyLane.stderr.toString());
      expect(
        (zorphyLane.stdout as String).trim(),
        'required=false',
        reason: 'a migrator change is not the zorphy package\'s verdict',
      );
      expect(migratorLane.exitCode, 0, reason: migratorLane.stderr.toString());
      expect((migratorLane.stdout as String).trim(), 'required=true');

      // Without a prefix the script answers for the whole repository, which is
      // what a single-package repo (zuraffa_core) wants.
      final repoWide = Process.runSync('bash', [
        script,
        base,
      ], workingDirectory: root.path);
      expect((repoWide.stdout as String).trim(), 'required=true');
    });

    test('an unresolvable base fails closed with exit 2', () {
      final result = delta('no-such-ref');

      expect(result.exitCode, 2);
      expect(result.stderr as String, contains('cannot resolve base ref'));
    });

    test('a missing base argument fails closed with exit 2', () {
      final result = Process.runSync('bash', [
        script,
      ], workingDirectory: root.path);

      expect(result.exitCode, 2);
    });

    test('a manifest deleted in the diff requires the sweep', () {
      // The default manifest list must judge a manifest present in the base
      // even when HEAD removed it: the deletion is the scope change.
      final base = _run(root, ['git', 'rev-parse', 'HEAD']);
      File('${root.path}/mutation-scope.xml').deleteSync();
      _git(root, ['add', '-A']);
      _git(root, ['commit', '-q', '-m', 'delete manifest']);

      final result = delta(base);

      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect((result.stdout as String).trim(), 'required=true');
      expect(result.stderr as String, contains('added or removed'));
    });

    test('a zero-byte manifest deleted in the diff requires the sweep', () {
      // Absence is decided by existence, not content: a zero-byte manifest
      // present in base and deleted in HEAD is a removal, not "same empty".
      final base = commit({'mutation-scope.xml': ''}, 'empty manifest');
      File('${root.path}/mutation-scope.xml').deleteSync();
      _git(root, ['add', '-A']);
      _git(root, ['commit', '-q', '-m', 'delete empty manifest']);

      final result = delta(base);

      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect((result.stdout as String).trim(), 'required=true');
      expect(result.stderr as String, contains('added or removed'));
    });

    test('an invalid UTF-8 manifest fails closed', () {
      // A decode failure must fail closed (required=true), not crash without a
      // verdict.
      final base = _run(root, ['git', 'rev-parse', 'HEAD']);
      File('${root.path}/mutation-scope.xml')
          .writeAsBytesSync([0xff, 0xfe, 0x00, 0x80]);
      _git(root, ['add', '-A']);
      _git(root, ['commit', '-q', '-m', 'corrupt manifest bytes']);

      final result = delta(base);

      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect((result.stdout as String).trim(), 'required=true');
      expect(result.stderr as String, contains('not valid XML (fail closed)'));
    });

    test('a <commands> reorder requires the sweep', () {
      // The rung ladder is ordered: reordering <command> entries changes what
      // runs even though the file set is untouched.
      const firstCommands =
          '<mutations version="1.2">\n'
          '<files>\n'
          '<file>lib/src/aaa.dart</file>\n'
          '</files>\n'
          '<commands>\n'
          '<command group="test">dart test a</command>\n'
          '<command group="test">dart test b</command>\n'
          '</commands>\n'
          '</mutations>\n';
      const swappedCommands =
          '<mutations version="1.2">\n'
          '<files>\n'
          '<file>lib/src/aaa.dart</file>\n'
          '</files>\n'
          '<commands>\n'
          '<command group="test">dart test b</command>\n'
          '<command group="test">dart test a</command>\n'
          '</commands>\n'
          '</mutations>\n';
      final base = commit({
        'mutation-scope.xml': firstCommands,
      }, 'two-command manifest');
      commit({'mutation-scope.xml': swappedCommands}, 'reorder the commands');

      final result = delta(base);

      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect((result.stdout as String).trim(), 'required=true');
      expect(result.stderr as String, contains('different test command'));
    });

    test('reordering <file> entries alone does not require the sweep', () {
      final base = _run(root, ['git', 'rev-parse', 'HEAD']);
      commit({
        'mutation-scope.xml': _manifest(
          files: ['lib/src/mmm.dart', 'lib/src/aaa.dart'],
        ),
      }, 'reorder the files');

      final result = delta(base);

      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect((result.stdout as String).trim(), 'required=false');
    });
  });

  group('zmutation_gate delta vs script parity (issue #114)', () {
    late Directory root;
    late String script;
    late String base;

    /// A manifest in the full shape `delta` must digest: scoped files (one
    /// carrying a `<lines begin end/>` child), a directory, an include, an
    /// exclusion block (regex/file/directory/token), a package, an engine, and a
    /// command with attributes — plus a comment that itself contains a `<file>`
    /// pair, which a naive grep counts as a scoped file.
    String richManifest({
      String comment = '  <!-- mentions <file>lib/commented.dart</file> in a comment only -->\n',
      List<String> files = const [
        'lib/src/aaa.dart',
        'lib/src/mmm.dart<lines begin="1" end="10"/>',
      ],
      String include = 'lib/shared/**',
      String extraExclude = '',
      String package = '  <package root="zorphy_migrator" test-command="dart test -n migrator"/>\n',
      String engine =
          '  <engine name="zuraffa_mutation_test" version="0.20.1"/>\n',
      String commandTimeout = '900',
      String commandsTagAttrs = '',
    }) =>
        '<mutations version="1.2">\n'
        '$comment'
        '  <files>\n'
        '${files.map((f) => '    <file>$f</file>').join('\n')}\n'
        '  </files>\n'
        '  <directories>\n'
        '    <directory>lib/generated</directory>\n'
        '  </directories>\n'
        '  <include>$include</include>\n'
        '  <exclude>\n'
        '    <regex pattern="index \\+ 9\\)"/>\n'
        '    <file>lib/src/generated.dart</file>\n'
        '    <directory>lib/legacy</directory>\n'
        '    <token>TODO</token>\n'
        '$extraExclude'
        '  </exclude>\n'
        '$package'
        '$engine'
        '  <commands$commandsTagAttrs>\n'
        '    <command group="test" expected-return="0" working-directory="." timeout="$commandTimeout">dart test</command>\n'
        '  </commands>\n'
        '</mutations>\n';

    setUpAll(() async => _repoRoot = await _packageRoot());

    setUp(() {
      script = '$_repoRoot/scripts/mutation_scope_delta.sh';
      root = Directory.systemTemp.createTempSync('zmg_parity_');
      _git(root, ['init', '-q']);
      _git(root, ['config', 'user.email', 'test@example.com']);
      _git(root, ['config', 'user.name', 'Test']);
      _write(root, 'README.md', '# base\n');
      _write(root, 'lib/src/aaa.dart', '// aaa\n');
      _write(root, 'lib/src/mmm.dart', '// mmm\n');
      _write(root, 'axb/lib/x.dart', '// x\n');
      _write(root, 'mutation-scope.xml', richManifest());
      _write(root, 'mutation-sweep-backlog.txt', 'lib/src/zzz.dart\tslow\n');
      _write(root, 'mutation-weights.txt', 'lib/src/aaa.dart 12\n');
      _git(root, ['add', '-A']);
      _git(root, ['commit', '-q', '-m', 'base']);
      base = _run(root, ['git', 'rev-parse', 'HEAD']);
    });

    tearDown(() => root.deleteSync(recursive: true));

    /// Commits the current working tree and returns the new HEAD sha.
    String commitChange(String message) {
      _git(root, ['add', '-A']);
      _git(root, ['commit', '-q', '-m', message]);
      return _run(root, ['git', 'rev-parse', 'HEAD']);
    }

    /// Runs the Dart command in-process against [baseSha] and returns its verdict.
    Future<String> dartVerdict(String baseSha, List<String> extra) async {
      final logs = <String>[];
      final code = await GateCommand(log: logs.add).run([
        '--root',
        root.path,
        'delta',
        baseSha,
        'mutation-scope.xml',
        ...extra,
      ]);
      final verdict = logs.where((l) => l.startsWith('required=')).lastOrNull;
      if (verdict == null) {
        fail(
          'zmutation_gate delta printed no verdict (exit $code): '
          '${logs.join(' | ')}',
        );
      }
      return verdict;
    }

    /// Runs the script as a subprocess and returns its stdout verdict.
    String scriptVerdict(String baseSha, List<String> extra) {
      final result = Process.runSync('bash', [
        script,
        baseSha,
        'mutation-scope.xml',
        ...extra,
      ], workingDirectory: root.path);
      if (result.exitCode != 0) {
        fail('script exited ${result.exitCode}: ${result.stderr}');
      }
      return (result.stdout as String).trim();
    }

    /// Both implementations must print [expected] and agree with each other.
    Future<void> expectParity(
      String baseSha,
      String expected, {
      List<String> extra = const [],
    }) async {
      final dart = await dartVerdict(baseSha, extra);
      final script = scriptVerdict(baseSha, extra);
      expect(dart, expected, reason: 'zmutation_gate delta');
      expect(script, expected, reason: 'mutation_scope_delta.sh');
      expect(dart, script, reason: 'the two implementations must agree');
    }

    test('a comment-only edit does not require the sweep', () async {
      // The comment's <file> pair changes; the judged content does not. A naive
      // grep counts the commented <file> and would wrongly answer required=true.
      _write(
        root,
        'mutation-scope.xml',
        richManifest(
          comment: '  <!-- mentions <file>lib/different.dart</file> in a comment only -->\n',
        ),
      );
      commitChange('comment only');

      await expectParity(base, 'required=false');
    });

    test(
      'a reordered <file> list with blank lines does not require the sweep',
      () async {
        _write(
          root,
          'mutation-scope.xml',
          richManifest(
            files: const [
              'lib/src/mmm.dart<lines begin="1" end="10"/>',
              'lib/src/aaa.dart',
            ],
          ),
        );
        commitChange('reorder only');

        await expectParity(base, 'required=false');
      },
    );

    test('changing a <lines begin end/> child requires the sweep', () async {
      _write(
        root,
        'mutation-scope.xml',
        richManifest(
          files: const [
            'lib/src/aaa.dart',
            'lib/src/mmm.dart<lines begin="1" end="20"/>',
          ],
        ),
      );
      commitChange('widen the line range');

      await expectParity(base, 'required=true');
    });

    test('adding an <exclude><regex> requires the sweep', () async {
      _write(
        root,
        'mutation-scope.xml',
        richManifest(
          extraExclude:
              '    <regex pattern="new reason" reason="new proof"/>\n',
        ),
      );
      commitChange('add an exclusion proof');

      await expectParity(base, 'required=true');
    });

    test('changing an <include> requires the sweep', () async {
      _write(
        root,
        'mutation-scope.xml',
        richManifest(include: 'lib/shared/**/*.dart'),
      );
      commitChange('narrow the include');

      await expectParity(base, 'required=true');
    });

    test('changing a <package> requires the sweep', () async {
      _write(
        root,
        'mutation-scope.xml',
        richManifest(
          package: '  <package root="zorphy_migrator" test-command="dart test -n other"/>\n',
        ),
      );
      commitChange('retarget the package');

      await expectParity(base, 'required=true');
    });

    test('changing a <engine> requires the sweep', () async {
      _write(
        root,
        'mutation-scope.xml',
        richManifest(
          engine: '  <engine name="zuraffa_mutation_test" version="0.21.0"/>\n',
        ),
      );
      commitChange('bump the engine');

      await expectParity(base, 'required=true');
    });

    test('changing a <command> attribute requires the sweep', () async {
      _write(root, 'mutation-scope.xml', richManifest(commandTimeout: '1200'));
      commitChange('raise the command timeout');

      await expectParity(base, 'required=true');
    });

    test(
      'changing a <commands> container attribute requires the sweep',
      () async {
        // The defect the issue records: _commandsBlock looked for the literal
        // `<commands>` and missed the container's own attributes.
        _write(
          root,
          'mutation-scope.xml',
          richManifest(commandsTagAttrs: ' version="2"'),
        );
        commitChange('tag the commands container');

        await expectParity(base, 'required=true');
      },
    );

    test('modifying mutation-exclusions.txt requires the sweep', () async {
      _write(root, 'mutation-exclusions.txt', 'lib/src/x.dart\treason\n');
      commitChange('add an exclusion row');

      await expectParity(base, 'required=true');
    });

    test('modifying pubspec.yaml requires the sweep', () async {
      _write(root, 'pubspec.yaml', 'name: x\nversion: 0.0.1\n');
      commitChange('touch pubspec.yaml');

      await expectParity(base, 'required=true');
    });

    test('modifying pubspec.lock requires the sweep', () async {
      _write(root, 'pubspec.lock', 'packages: {}\n');
      commitChange('touch pubspec.lock');

      await expectParity(base, 'required=true');
    });

    test(
      'modifying scripts/mutation_test_from_root.sh requires the sweep',
      () async {
        _write(
          root,
          'scripts/mutation_test_from_root.sh',
          '#!/usr/bin/env bash\n',
        );
        commitChange('touch the from-root gate script');

        await expectParity(base, 'required=true');
      },
    );

    test('--gated-prefix a.b/ does not match axb/lib/x.dart', () async {
      // The `.` in the prefix is a regex metacharacter: unescaped it matches
      // `x`, so the scoped gate fires on `axb/` — a false positive.
      _write(root, 'axb/lib/x.dart', '// x, changed\n');
      commitChange('change under axb/');

      await expectParity(
        base,
        'required=false',
        extra: ['--gated-prefix', 'a.b/'],
      );
    });

    test('malformed XML in the HEAD manifest fails closed', () async {
      // Junk after the root element is not parseable XML: both must answer
      // required=true (fail closed), never a silent false.
      _write(root, 'mutation-scope.xml', '${richManifest()}<unclosed>');
      commitChange('corrupt the manifest');

      await expectParity(base, 'required=true');
    });
  });

  group(
    'mutation scope delta (dart twin: deleted manifests and command order)',
    () {
      late Directory root;
      late String base;

      setUp(() {
        root = Directory.systemTemp.createTempSync('zmg_delta_twin_');
        _git(root, ['init', '-q']);
        _git(root, ['config', 'user.email', 'test@example.com']);
        _git(root, ['config', 'user.name', 'Test']);
        _write(root, 'README.md', '# base\n');
        _write(root, 'lib/src/aaa.dart', '// aaa\n');
        _write(root, 'mutation-scope.xml', _twoCommandManifest());
        _git(root, ['add', '-A']);
        _git(root, ['commit', '-q', '-m', 'base']);
        base = _run(root, ['git', 'rev-parse', 'HEAD']);
      });

      tearDown(() => root.deleteSync(recursive: true));

      /// Commits the current working tree and returns the new HEAD sha.
      String commitChange(String message) {
        _git(root, ['add', '-A']);
        _git(root, ['commit', '-q', '-m', message]);
        return _run(root, ['git', 'rev-parse', 'HEAD']);
      }

      /// Runs the Dart delta with the DEFAULT manifest list (no explicit
      /// manifests) against [baseSha] and returns its verdict line.
      Future<String> dartVerdict(String baseSha) async {
        final logs = <String>[];
        final code = await GateCommand(log: logs.add)
            .run(['--root', root.path, 'delta', baseSha]);
        final verdict = logs.where((l) => l.startsWith('required=')).lastOrNull;
        if (verdict == null) {
          fail(
            'zmutation_gate delta printed no verdict (exit $code): '
            '${logs.join(' | ')}',
          );
        }
        return verdict;
      }

      test('deleting the default manifest requires the sweep', () async {
        File('${root.path}/mutation-scope.xml').deleteSync();
        commitChange('delete the scope manifest');

        expect(
          await dartVerdict(base),
          'required=true',
          reason:
              'a deleted default manifest is a scope change the sweep '
              'must re-judge, even with no lib/ edit',
        );
      });

      test('reordering <command> children requires the sweep', () async {
        _write(root, 'mutation-scope.xml', _twoCommandManifest(swap: true));
        commitChange('swap the command order');

        expect(
          await dartVerdict(base),
          'required=true',
          reason:
              '<commands> is an ordered list: swapping the sweep and the '
              'analyze command changes what the gate runs',
        );
      });

      test('deleting a 0-byte default manifest requires the sweep', () async {
        _write(root, 'mutation-scope.xml', '');
        final emptyBase = commitChange('empty the manifest');
        File('${root.path}/mutation-scope.xml').deleteSync();
        commitChange('delete the empty manifest');

        expect(
          await dartVerdict(emptyBase),
          'required=true',
          reason:
              'deleting an (invalid) empty manifest must be judged, not '
              'silently read as empty-vs-empty no-change',
        );
      });
    },
  );
}

/// The package root, resolved from the package URI rather than the process
/// working directory.
/// `dart test` runs suites concurrently and `Directory.current` is process-wide:
/// `gate_command_test.dart` points it at a throwaway project to exercise
/// `--root`, which is legitimate for that test and lethal for any sibling that
/// reads `mutation-scope.xml` by relative path. Resolving the root once here makes
/// these tests immune to it.
Future<String> _packageRoot() async {
  final resolved = await Isolate.resolvePackageUri(
    Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
  );
  // .../lib/zuraffa_mutation_gate.dart -> .../lib -> the package root.
  return Directory(resolved!.toFilePath()).parent.parent.path;
}

/// A manifest whose `<commands>` block carries TWO commands, so swapping
/// their order is representable (the single-command manifests above cannot
/// express a reorder).
String _twoCommandManifest({bool swap = false}) =>
    '<mutations version="1.2">\n'
    '<files>\n'
    '<file>lib/src/aaa.dart</file>\n'
    '</files>\n'
    '<commands>\n'
    '${swap ? '<command group="ci">dart analyze --fatal-infos</command>\n'
              '<command group="test">bash ../scripts/mutation_test_command.sh</command>\n' : '<command group="test">bash ../scripts/mutation_test_command.sh</command>\n'
              '<command group="ci">dart analyze --fatal-infos</command>\n'}'
    '</commands>\n'
    '</mutations>\n';
