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
  const GhSurvivorIssueBackend({this.runner = _runGh, this.repo, this.label});

  /// The process seam; `Process.run` unless a test supplies its own.
  final GhRunner runner;

  /// The `owner/name` every gh call is scoped to, or null to let gh resolve the
  /// repository from the working directory (`--root .` default). `_fileIssues`
  /// fills it from `git -C <root> remote get-url origin` when `--root` points
  /// outside the cwd, so `zmutation_gate --root /other issues` files in `/other`.
  final String? repo;

  /// The label this backend files under; `comment` filters the listing by it.
  /// The interface keeps `comment(marker, body)` clean — the label is set on
  /// the instance by `_fileIssues`, never on the call.
  final String? label;

  /// The open issues carrying [label], paginated and pull-request free.
  ///
  /// Both scopes read the same way: `gh api --paginate --slurp` over
  /// `repos/<repo>/issues` — the repo-placeholder form, which gh expands from
  /// the working directory when the backend is not scoped — with the label as
  /// a query and one item per page. The `/issues` feed carries pull requests,
  /// so they are skipped by [_flattenIssues]. The argv uses only flags real
  /// `gh` accepts (`gh issue list` has no `--paginate`; this never did).
  Future<List<Map<String, Object?>>> _openIssues(String? label) async {
    final scoped = repo != null && repo!.isNotEmpty;
    final target = scoped ? repo! : '{owner}/{repo}';
    final query =
        'repos/$target/issues?state=open'
        '${label == null ? '' : '&labels=${Uri.encodeComponent(label)}'}'
        '&per_page=100';
    final result = await runner('gh', <String>[
      'api',
      '--paginate',
      '--slurp',
      query,
    ]);
    if (result.exitCode != 0) {
      throw StateError('gh api failed: ${result.stderr}'.trim());
    }
    return _flattenIssues(jsonDecode(result.stdout as String));
  }

  /// Flattens a slurped `gh api --paginate` payload (an array of pages) into
  /// issues, dropping pull requests. Handles a flat single page and `[]`.
  List<Map<String, Object?>> _flattenIssues(Object? decoded) {
    final List<Object?> pages;
    if (decoded is! List<Object?>) {
      pages = <Object?>[decoded];
    } else if (decoded.isEmpty) {
      pages = <Object?>[];
    } else if (decoded.first is List<Object?>) {
      pages = decoded; // --slurp wraps each page
    } else {
      pages = <Object?>[decoded]; // a single flat page
    }
    final items = <Map<String, Object?>>[];
    for (final page in pages) {
      if (page is! List<Object?>) continue;
      for (final item in page) {
        if (item is! Map<String, Object?>) continue;
        if (item.containsKey('pull_request')) {
          continue; // /issues feed: skip PRs
        }
        items.add(item);
      }
    }
    return items;
  }

  /// The `--repo` pair, or empty when the backend is cwd-scoped.
  List<String> _scopedArgs() => (repo != null && repo!.isNotEmpty)
      ? <String>['--repo', repo!]
      : <String>[];

  /// Writes [body] to a unique temp file and runs [write] with it, always
  /// removing the temp dir — on success and on failure. No fixed paths, no leaks.
  Future<void> _withBodyFile(
    String body,
    Future<void> Function(File file) write,
  ) async {
    final temp = Directory.systemTemp.createTempSync('mutation_survivor_');
    try {
      final file = File('${temp.path}/body.md')..writeAsStringSync(body);
      await write(file);
    } finally {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    }
  }

  @override
  Future<Set<String>> openMarkers(String label) async {
    final markers = <String>{};
    for (final issue in await _openIssues(label)) {
      final text = issue['body'] as String? ?? '';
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
    await runner('gh', <String>[
      'label',
      'create',
      label,
      '--force',
      ..._scopedArgs(),
    ]);
    await _withBodyFile(body, (File file) async {
      final result = await runner('gh', <String>[
        'issue',
        'create',
        '--title',
        title,
        '--body-file',
        file.path,
        '--label',
        label,
        ..._scopedArgs(),
      ]);
      if (result.exitCode != 0) {
        throw StateError('gh issue create failed: ${result.stderr}'.trim());
      }
    });
  }

  @override
  Future<void> comment(String marker, {required String body}) async {
    for (final issue in await _openIssues(label)) {
      final text = issue['body'] as String? ?? '';
      if (!text.contains(marker)) continue;
      final number = issue['number'];
      if (number is! int) continue;
      await _withBodyFile(body, (File file) async {
        final result = await runner('gh', <String>[
          'issue',
          'comment',
          '$number',
          '--body-file',
          file.path,
          ..._scopedArgs(),
        ]);
        if (result.exitCode != 0) {
          throw StateError('gh issue comment failed: ${result.stderr}'.trim());
        }
      });
      return;
    }
  }
}

/// The configured backend, scoped to [root]'s repository and [label] when it
/// is the `gh` one; a custom backend (a test double) passes through untouched.
///
/// With no `--root` the backend stays cwd-scoped (`root` is the `.` sentinel —
/// gh resolves the repository from the working directory, and the listing uses
/// the `{owner}/{repo}` placeholder form). Any explicit `--root` must resolve
/// to a GitHub origin — the root is absolutized, so the sentinel means only
/// "not passed" — and filing a root that resolves to nothing throws
/// [_UnresolvableRoot] (exit 2) instead of falling back to the cwd repo.
SurvivorIssueBackend _scopedIssueBackend(
  SurvivorIssueBackend configured,
  String root,
  String label,
) {
  if (configured is! GhSurvivorIssueBackend) return configured;
  final current = configured.repo;
  if (root != '.' && (current == null || current.isEmpty)) {
    final resolved = _githubRepoFromRoot(root);
    if (resolved == null) throw _UnresolvableRoot(root);
    return GhSurvivorIssueBackend(
      runner: configured.runner,
      repo: resolved,
      label: label,
    );
  }
  return GhSurvivorIssueBackend(
    runner: configured.runner,
    repo: current,
    label: label,
  );
}

/// The root could not be resolved to a GitHub repository.
class _UnresolvableRoot implements Exception {
  const _UnresolvableRoot(this.root);

  /// The `--root` value that failed to resolve.
  final String root;

  @override
  String toString() => 'cannot resolve a GitHub repository from --root $root';
}

/// `owner/name` from `git -C [root] remote get-url origin`, or null when the
/// remote is absent or not a GitHub URL, or when git cannot run (absent binary,
/// non-git directory). The caller rejects such a root instead of falling back
/// to the cwd.
String? _githubRepoFromRoot(String root) {
  final ProcessResult result;
  try {
    result = Process.runSync('git', [
      '-C',
      root,
      'remote',
      'get-url',
      'origin',
    ]);
  } on ProcessException {
    // git not on PATH: an unresolvable root, not an uncaught crash.
    return null;
  }
  if (result.exitCode != 0) return null;
  final url = (result.stdout as String).trim();
  final https = RegExp(
    r'^https?://(?:www\.)?github\.com/([^/]+)/([^/#]+?)(?:\.git)?/?$',
  );
  final ssh = RegExp(r'^git@github\.com:([^/]+)/([^/#]+?)(?:\.git)?/?$');
  final match = https.firstMatch(url) ?? ssh.firstMatch(url);
  if (match == null) return null;
  return '${match.group(1)}/${match.group(2)}';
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
    final text = file.readAsStringSync();
    try {
      // The mutation engines publish either xunit XML or the JSON report; both
      // grade to the same [MutationGrade]. Read once, dispatch on the shape.
      grade = text.trimLeft().startsWith('{')
          ? JsonMutationReport.parse(text, origin: file.path).grade
          : MutationGrade.parse(text);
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
    // Resolve the backend only when filing, so --json/--dry-run previews and a
    // no-survivor run never need the repository; a root that does not resolve
    // is a configuration error (exit 2), not a silent cwd fallback.
    final SurvivorIssueBackend backend;
    try {
      backend = _scopedIssueBackend(issueBackend, root, label);
    } on _UnresolvableRoot {
      return _usage('cannot resolve a GitHub repository from --root $root');
    }

    final Set<String> existing;
    try {
      existing = await backend.openMarkers(label);
    } on Object catch (error) {
      return _usage('cannot read open issues: $error');
    }
    var opened = 0;
    var updated = 0;
    for (final issue in issues) {
      try {
        if (existing.contains(issue.marker)) {
          await backend.comment(
            issue.marker,
            body:
                'Still surviving after the latest sweep — see the marker '
                'in the opening post for identity.',
          );
          updated++;
        } else {
          await backend.create(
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
