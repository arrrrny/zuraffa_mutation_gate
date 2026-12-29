/// Tests for the `gh`-backed survivor backend.
///
/// The backend is the one place the gate talks to a tracker, so every branch
/// here is a decision about an external process: the argv it builds, and what a
/// non-zero exit means. `gh` never runs — [GhRunner] is replaced by a scripted
/// one that records the argv and returns a real `ProcessResult`.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// Records each `gh` invocation and answers from [answers], in order.
class ScriptedGh {
  ScriptedGh(this.answers);

  final List<ProcessResult> answers;
  final List<List<String>> calls = <List<String>>[];

  /// Body contents the scripted `gh` received, captured while the file still
  /// existed (the backend deletes the temp dir in its `finally`).
  final List<String> bodies = <String>[];
  final List<String> bodyFiles = <String>[];

  Future<ProcessResult> call(String executable, List<String> arguments) async {
    calls.add(<String>[executable, ...arguments]);
    final idx = arguments.indexOf('--body-file');
    if (idx != -1 && idx + 1 < arguments.length) {
      final path = arguments[idx + 1];
      bodyFiles.add(path);
      if (File(path).existsSync()) bodies.add(File(path).readAsStringSync());
    }
    if (answers.isEmpty) return _result(0, '[]');
    return answers.removeAt(0);
  }
}

ProcessResult _result(int code, String stdout, [String stderr = '']) =>
    ProcessResult(0, code, stdout, stderr);

const String _marker = '<!-- mutation-survivor: 0123456789abcdef -->';
const String _marker2 = '<!-- mutation-survivor: fedcba0987654321 -->';

/// The repo-scoped listing argv: `gh api --paginate --slurp` over the repo, the
/// label as a query, one item per page, PRs skipped by the implementation.
const List<String> _apiListing = <String>[
  'gh',
  'api',
  '--paginate',
  '--slurp',
  'repos/owner/repo/issues?state=open&labels=mutation-survivor&per_page=100',
];

/// The cwd-scoped listing argv: the repo-placeholder form, which gh expands
/// from the working directory. `gh issue list` has no `--paginate`, so the
/// placeholder api form is the only real-gh-valid listing.
const List<String> _cwdApiListing = <String>[
  'gh',
  'api',
  '--paginate',
  '--slurp',
  'repos/{owner}/{repo}/issues?state=open&labels=mutation-survivor&per_page=100',
];

void main() {
  test('B1: openMarkers asks for the label\'s open bodies, paginated, and reads markers', () async {
    final gh = ScriptedGh(<ProcessResult>[
      _result(0, '[{"body":"$_marker\\n\\nbody"},{"body":"no marker here"}]'),
    ]);

    final markers = await GhSurvivorIssueBackend(runner: gh.call)
        .openMarkers('mutation-survivor');

    // Paginated (--paginate, no --limit 1000), label-filtered, and the cwd
    // path uses the repo-placeholder api form (gh issue list has no
    // --paginate), with the label in the query.
    expect(gh.calls.single, _cwdApiListing);
    expect(markers, <String>{_marker});
  });

  test('B2: a failed listing is an error, never an empty set', () async {
    final gh = ScriptedGh(<ProcessResult>[_result(1, '', 'no auth')]);

    await expectLater(
      GhSurvivorIssueBackend(runner: gh.call).openMarkers('mutation-survivor'),
      throwsA(
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          allOf(contains('gh api failed'), contains('no auth')),
        ),
      ),
    );
  });

  test('B3: create makes the label first, then one issue with a temp body file, cleaned up', () async {
    final gh = ScriptedGh(<ProcessResult>[_result(0, ''), _result(0, '')]);

    await GhSurvivorIssueBackend(runner: gh.call).create(
      title: 'mutation survivor: lib/a.dart:12 builtin.op.leq_0',
      body: '$_marker\n\nthe body',
      label: 'mutation-survivor',
    );

    expect(gh.calls, hasLength(2));
    expect(gh.calls.first, <String>[
      'gh',
      'label',
      'create',
      'mutation-survivor',
      '--force',
    ]);
    final create = gh.calls.last;
    expect(create.take(6), <String>[
      'gh',
      'issue',
      'create',
      '--title',
      'mutation survivor: lib/a.dart:12 builtin.op.leq_0',
      '--body-file',
    ]);
    expect(create.sublist(7), <String>['--label', 'mutation-survivor']);
    final bodyFile = create[6];
    // A unique temp dir (never a fixed path) holding body.md, removed after.
    expect(bodyFile, startsWith(Directory.systemTemp.path));
    expect(bodyFile, contains('mutation_survivor_'));
    expect(bodyFile, endsWith('/body.md'));
    expect(gh.bodies, ['$_marker\n\nthe body']);
    expect(File(bodyFile).parent.existsSync(), isFalse);
  });

  test(
    'B4: a body with no marker still files, through a temp file cleaned up',
    () async {
      final gh = ScriptedGh(<ProcessResult>[_result(0, ''), _result(0, '')]);

      await GhSurvivorIssueBackend(runner: gh.call)
          .create(title: 't', body: 'no marker', label: 'l');

      expect(gh.calls, hasLength(2));
      final create = gh.calls.last;
      expect(create[6], startsWith(Directory.systemTemp.path));
      expect(create[6], endsWith('/body.md'));
      expect(gh.bodies, ['no marker']);
      expect(File(create[6]).parent.existsSync(), isFalse);
    },
  );

  test('B5: a failed create is an error and leaves no temp file', () async {
    final gh = ScriptedGh(<ProcessResult>[
      _result(0, ''),
      _result(1, '', 'label not found'),
    ]);

    await expectLater(
      GhSurvivorIssueBackend(runner: gh.call)
          .create(title: 't', body: _marker, label: 'l'),
      throwsA(
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          allOf(
            contains('gh issue create failed'),
            contains('label not found'),
          ),
        ),
      ),
    );
    // The body file written before the failing upload is removed in `finally`.
    final bodyFile = gh.calls.last[6];
    expect(File(bodyFile).parent.existsSync(), isFalse);
  });

  test('B6: comment filters by label, finds the marker issue, comments, cleaned up', () async {
    final gh = ScriptedGh(<ProcessResult>[
      _result(
        0,
        '[{"number":7,"body":"other"},'
        '{"number":42,"body":"$_marker"}]',
      ),
      _result(0, ''),
    ]);

    await GhSurvivorIssueBackend(
      runner: gh.call,
      label: 'mutation-survivor',
    ).comment(_marker, body: 'still alive');

    expect(gh.calls, hasLength(2));
    // The listing carries the label in the query (bug: it used to list every
    // open issue, unfiltered) and paginates via --slurp (no --limit 1000),
    // through the repo-placeholder api form real gh accepts.
    expect(gh.calls.first, _cwdApiListing);
    final comment = gh.calls.last;
    expect(comment.take(4), <String>['gh', 'issue', 'comment', '42']);
    expect(comment[4], '--body-file');
    expect(comment[5], startsWith(Directory.systemTemp.path));
    expect(comment[5], contains('mutation_survivor_'));
    expect(comment[5], endsWith('/body.md'));
    expect(gh.bodies, ['still alive']);
    expect(File(comment[5]).parent.existsSync(), isFalse);
  });

  test('B7: no issue carries the marker, so nothing is commented', () async {
    final gh = ScriptedGh(<ProcessResult>[
      _result(0, '[{"number":7,"body":"other"}]'),
    ]);

    await GhSurvivorIssueBackend(
      runner: gh.call,
      label: 'mutation-survivor',
    ).comment(_marker, body: 'still alive');

    expect(gh.calls, hasLength(1));
    expect(gh.calls.single, _cwdApiListing);
    expect(gh.calls.single.contains('comment'), isFalse);
  });

  test('B8: a failed comment is an error and leaves no temp file', () async {
    final gh = ScriptedGh(<ProcessResult>[
      _result(0, '[{"number":42,"body":"$_marker"}]'),
      _result(1, '', 'locked'),
    ]);

    await expectLater(
      GhSurvivorIssueBackend(
        runner: gh.call,
        label: 'mutation-survivor',
      ).comment(_marker, body: 'b'),
      throwsA(
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          allOf(contains('gh issue comment failed'), contains('locked')),
        ),
      ),
    );
    final bodyFile = gh.calls.last[5];
    expect(File(bodyFile).parent.existsSync(), isFalse);
  });

  test('B9: a repo-scoped listing paginates via gh api --slurp and skips pull requests', () async {
    // Two pages (beyond any --limit), the first carrying a pull-request item
    // that must be skipped, markers on both pages.
    final gh = ScriptedGh(<ProcessResult>[
      _result(
        0,
        '[[{"number":1,"body":"$_marker"},'
        '{"number":2,"body":"pr","pull_request":{}},'
        '{"number":3,"body":"no marker"}],'
        '[{"number":4,"body":"$_marker2"}]]',
      ),
    ]);

    final markers = await GhSurvivorIssueBackend(
      runner: gh.call,
      repo: 'owner/repo',
      label: 'mutation-survivor',
    ).openMarkers('mutation-survivor');

    expect(gh.calls.single, _apiListing);
    // Both pages read (no 1000 truncation); the pull request (#2) skipped.
    expect(markers, <String>{_marker, _marker2});
  });

  test('B10: a repo-scoped create and comment pass --repo', () async {
    final gh = ScriptedGh(<ProcessResult>[_result(0, ''), _result(0, '')]);

    await GhSurvivorIssueBackend(
      runner: gh.call,
      repo: 'owner/repo',
      label: 'mutation-survivor',
    ).create(title: 't', body: _marker, label: 'mutation-survivor');

    expect(gh.calls.first, <String>[
      'gh',
      'label',
      'create',
      'mutation-survivor',
      '--force',
      '--repo',
      'owner/repo',
    ]);
    expect(gh.calls.last.sublist(7), <String>[
      '--label',
      'mutation-survivor',
      '--repo',
      'owner/repo',
    ]);

    // The comment listing uses gh api with the repo in the path, and the
    // comment itself is scoped with --repo.
    final gh2 = ScriptedGh(<ProcessResult>[
      _result(0, '[[{"number":42,"body":"$_marker"}]]'),
      _result(0, ''),
    ]);
    await GhSurvivorIssueBackend(
      runner: gh2.call,
      repo: 'owner/repo',
      label: 'mutation-survivor',
    ).comment(_marker, body: 'b');

    expect(gh2.calls.first, _apiListing);
    expect(gh2.calls.last.sublist(4), <String>[
      '--body-file',
      gh2.calls.last[5],
      '--repo',
      'owner/repo',
    ]);
  });

  test(
    'B11: the cwd listing argv parses under the real gh (no unknown flag)',
    () async {
      // The review's regression: `gh issue list --paginate` exits 1 with
      // `unknown flag: --paginate`. The shipped cwd argv must parse under real
      // gh. Only a flag-parse error fails; an auth/network error is not a flag
      // error, and gh being absent skips the check.
      if (Process.runSync('bash', ['-c', 'command -v gh']).exitCode != 0) {
        return;
      }
      final result = await Process.run('gh', _cwdApiListing.sublist(1)).timeout(
        const Duration(seconds: 20),
        onTimeout: () => ProcessResult(0, 124, '', 'timeout'),
      );
      if (result.exitCode == 124) {
        return; // offline/unreachable: not a flag error
      }
      final err = '${result.stderr}';
      expect(err.contains('unknown flag'), isFalse, reason: err);
      expect(err.contains('unknown command'), isFalse, reason: err);
    },
  );
}
