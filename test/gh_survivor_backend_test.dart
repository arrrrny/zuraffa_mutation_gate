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

  Future<ProcessResult> call(String executable, List<String> arguments) async {
    calls.add(<String>[executable, ...arguments]);
    if (answers.isEmpty) return _result(0, '[]');
    return answers.removeAt(0);
  }
}

ProcessResult _result(int code, String stdout, [String stderr = '']) =>
    ProcessResult(0, code, stdout, stderr);

const String _marker = '<!-- mutation-survivor: 0123456789abcdef -->';

void main() {
  test(
    'B1: openMarkers asks for the label\'s open bodies and reads markers',
    () async {
      final gh = ScriptedGh(<ProcessResult>[
        _result(0, '[{"body":"$_marker\\n\\nbody"},{"body":"no marker here"}]'),
      ]);

      final markers = await GhSurvivorIssueBackend(runner: gh.call)
          .openMarkers('mutation-survivor');

      expect(gh.calls.single, <String>[
        'gh',
        'issue',
        'list',
        '--label',
        'mutation-survivor',
        '--state',
        'open',
        '--limit',
        '1000',
        '--json',
        'body',
      ]);
      expect(markers, <String>{_marker});
    },
  );

  test('B2: a failed listing is an error, never an empty set', () async {
    final gh = ScriptedGh(<ProcessResult>[_result(1, '', 'no auth')]);

    await expectLater(
      GhSurvivorIssueBackend(runner: gh.call).openMarkers('mutation-survivor'),
      throwsA(
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          allOf(contains('gh issue list failed'), contains('no auth')),
        ),
      ),
    );
  });

  test(
    'B3: create makes the label first, then one issue with a body file',
    () async {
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
      // The body reaches `gh` through a file named for the marker, so a rerun
      // finds the record it wrote even if the run dies mid-upload.
      final bodyFile = create[6];
      // Under the temp dir AND named for the marker: a mutated separator
      // builds a path that is neither.
      expect(bodyFile, startsWith(Directory.systemTemp.path));
      expect(bodyFile, endsWith('/mutation-survivor-0123456789abcdef.md'));
      expect(File(bodyFile).readAsStringSync(), '$_marker\n\nthe body');
    },
  );

  test('B4: a body with no marker still files, under a `new` name', () async {
    final gh = ScriptedGh(<ProcessResult>[_result(0, ''), _result(0, '')]);

    await GhSurvivorIssueBackend(runner: gh.call)
        .create(title: 't', body: 'no marker', label: 'l');

    expect(gh.calls.last[6], endsWith('mutation-survivor-new.md'));
  });

  test('B5: a failed create is an error', () async {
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
          contains('gh issue create failed'),
        ),
      ),
    );
  });

  test(
    'B6: comment finds the issue carrying the marker and comments on it',
    () async {
      final gh = ScriptedGh(<ProcessResult>[
        _result(
          0,
          '[{"number":7,"body":"other"},'
          '{"number":42,"body":"$_marker"}]',
        ),
        _result(0, ''),
      ]);

      await GhSurvivorIssueBackend(runner: gh.call)
          .comment(_marker, body: 'still alive');

      expect(gh.calls, hasLength(2));
      expect(gh.calls.first, <String>[
        'gh',
        'issue',
        'list',
        '--state',
        'open',
        '--limit',
        '1000',
        '--json',
        'number,body',
      ]);
      final comment = gh.calls.last;
      expect(comment.take(4), <String>['gh', 'issue', 'comment', '42']);
      expect(comment[4], '--body-file');
      expect(comment[5], startsWith(Directory.systemTemp.path));
      expect(comment[5], endsWith('/mutation-survivor-comment-42.md'));
      expect(File(comment[5]).readAsStringSync(), 'still alive');
    },
  );

  test('B7: no issue carries the marker, so nothing is commented', () async {
    final gh = ScriptedGh(<ProcessResult>[
      _result(0, '[{"number":7,"body":"other"}]'),
    ]);

    await GhSurvivorIssueBackend(runner: gh.call)
        .comment(_marker, body: 'still alive');

    expect(gh.calls, hasLength(1));
  });

  test('B8: a failed comment is an error', () async {
    final gh = ScriptedGh(<ProcessResult>[
      _result(0, '[{"number":42,"body":"$_marker"}]'),
      _result(1, '', 'locked'),
    ]);

    await expectLater(
      GhSurvivorIssueBackend(runner: gh.call).comment(_marker, body: 'b'),
      throwsA(
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          allOf(contains('gh issue comment failed'), contains('locked')),
        ),
      ),
    );
  });
}
