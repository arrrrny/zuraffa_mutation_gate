part of '../gate_command.dart';

/// Where survivor issues are read and written.
///
/// A seam, not a detail: filing an issue is an external effect that no test may
/// perform, and every behaviour worth asserting here — create when the marker
/// is new, comment when it is not, touch nothing under `--dry-run` — is a
/// decision about that effect. The GitHub implementation is one class behind
/// it; a test is another.
abstract interface class SurvivorIssueBackend {
  /// The dedupe markers carried by the OPEN issues labelled [label].
  Future<Set<String>> openMarkers(String label);

  /// Opens one issue.
  Future<void> create({
    required String title,
    required String body,
    required String label,
  });

  /// Comments on the open issue carrying [marker].
  Future<void> comment(String marker, {required String body});
}

/// How the `gh` backend invokes `gh`.
///
/// A seam, because every branch worth asserting here is a decision about an
/// external process: the argv it builds, and what a non-zero exit means. The
/// production value is `Process.run`; a test supplies its own and reads back the
/// argv, so `gh` never runs in a suite.
typedef GhRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

Future<ProcessResult> _runGh(String executable, List<String> arguments) =>
    Process.run(executable, arguments);

/// The `gh`-backed implementation every repo uses.
final class GhSurvivorIssueBackend implements SurvivorIssueBackend {
  const GhSurvivorIssueBackend({this.runner = _runGh});

  /// The process seam; `Process.run` unless a test supplies its own.
  final GhRunner runner;

  @override
  Future<Set<String>> openMarkers(String label) async {
    final result = await runner('gh', <String>[
      'issue',
      'list',
      '--label',
      label,
      '--state',
      'open',
      '--limit',
      '1000',
      '--json',
      'body',
    ]);
    if (result.exitCode != 0) {
      throw StateError('gh issue list failed: ${result.stderr}'.trim());
    }
    final bodies = jsonDecode(result.stdout as String) as List<Object?>;
    final markers = <String>{};
    for (final body in bodies) {
      final text = (body as Map<String, Object?>)['body'] as String? ?? '';
      for (final match in RegExp(
        r'<!-- mutation-survivor: [0-9a-f]{16} -->',
      ).allMatches(text)) {
        markers.add(match.group(0)!);
      }
    }
    return markers;
  }

  @override
  Future<void> create({
    required String title,
    required String body,
    required String label,
  }) async {
    // `--label` fails the whole call when the label does not exist yet, and the
    // survivor record — the artifact the next pass reads — is then lost. Create
    // it first, tolerating "already exists".
    await runner('gh', <String>['label', 'create', label, '--force']);
    final marker =
        RegExp(r'<!-- mutation-survivor: [0-9a-f]{16} -->')
            .firstMatch(body)
            ?.group(0)
            ?.split(': ')
            .last
            .replaceAll(' -->', '') ??
        'new';
    final file = File(
      '${Directory.systemTemp.path}/mutation-survivor-$marker.md',
    )..writeAsStringSync(body);
    final result = await runner('gh', <String>[
      'issue',
      'create',
      '--title',
      title,
      '--body-file',
      file.path,
      '--label',
      label,
    ]);
    if (result.exitCode != 0) {
      throw StateError('gh issue create failed: ${result.stderr}'.trim());
    }
  }

  @override
  Future<void> comment(String marker, {required String body}) async {
    final result = await runner('gh', <String>[
      'issue',
      'list',
      '--state',
      'open',
      '--limit',
      '1000',
      '--json',
      'number,body',
    ]);
    if (result.exitCode != 0) {
      throw StateError('gh issue list failed: ${result.stderr}'.trim());
    }
    final issues = jsonDecode(result.stdout as String) as List<Object?>;
    for (final raw in issues) {
      final issue = raw as Map<String, Object?>;
      final text = issue['body'] as String? ?? '';
      if (!text.contains(marker)) continue;
      final file = File(
        '${Directory.systemTemp.path}/mutation-survivor-comment-'
        '${issue['number']}.md',
      )..writeAsStringSync(body);
      final comment = await runner('gh', <String>[
        'issue',
        'comment',
        '${issue['number']}',
        '--body-file',
        file.path,
      ]);
      if (comment.exitCode != 0) {
        throw StateError('gh issue comment failed: ${comment.stderr}'.trim());
      }
      return;
    }
  }
}

/// Files one issue per distinct survivor of a sweep's report.
///
///     zmutation_gate issues --report <xunit> [--label <name>] [--dry-run]
///                            [--json]
///
/// The lane every repo that wants a survivor queue runs: codegen's nightly
/// `mutation-secondary.yaml` was the first, and it hands the same report shape
/// here. Reruns converge — an existing marker is commented on, not duplicated —
/// so a nightly job is idempotent.
///
/// The exit code is not a mutation verdict: filing is reporting. 0 means the
/// report was read and every survivor was accounted for, 2 means the inputs were
/// unusable (no report, unparseable report, no `gh`), never a silent pass.
extension _GateCommandIssues on GateCommand {
  Future<int> _fileIssues(ArgResults command, String root) async {
    final reportPath = command.option('report');
    if (reportPath == null || reportPath.isEmpty) {
      return _usage('issues needs --report <mutation-test.xunit.xml>');
    }
    final file = File(_rooted(root, reportPath));
    if (!file.existsSync()) {
      return _usage('no report at $reportPath');
    }
    final MutationGrade grade;
    try {
      grade = MutationGrade.parse(file.readAsStringSync());
    } on FormatException catch (error) {
      return _usage(error.message);
    }

    final label = command.option('label')!;
    final issues = survivorIssues(grade, label: label);
    final dryRun = command.flag('dry-run');
    if (command.flag('json')) {
      log(
        const JsonEncoder.withIndent('  ').convert(<String, Object?>{
          'label': label,
          'survivors': <Object?>[
            for (final issue in issues)
              <String, Object?>{
                'marker': issue.marker,
                'title': issue.title,
                'file': issue.mutant.file,
                'line': issue.mutant.line,
                'mutator': mutatorLabel(issue.mutant),
              },
          ],
        }),
      );
      return 0;
    }
    if (dryRun) {
      log(
        'mutation_issues: ${issues.length} survivor(s) would be filed '
        'under $label (dry run)',
      );
      for (final issue in issues) {
        log('  ${issue.title}');
      }
      return 0;
    }
    if (issues.isEmpty) {
      log('mutation_issues: no survivors — nothing to file');
      return 0;
    }

    final Set<String> existing;
    try {
      existing = await issueBackend.openMarkers(label);
    } on Object catch (error) {
      return _usage('cannot read open issues: $error');
    }
    var opened = 0;
    var updated = 0;
    for (final issue in issues) {
      try {
        if (existing.contains(issue.marker)) {
          await issueBackend.comment(
            issue.marker,
            body:
                'Still surviving after the latest sweep — see the marker '
                'in the opening post for identity.',
          );
          updated++;
        } else {
          await issueBackend.create(
            title: issue.title,
            body: issue.body,
            label: label,
          );
          opened++;
        }
      } on Object catch (error) {
        return _usage('filing ${issue.title} failed: $error');
      }
    }
    log(
      'mutation_issues: ${issues.length} survivor(s) — $opened opened, '
      '$updated updated',
    );
    return 0;
  }
}
