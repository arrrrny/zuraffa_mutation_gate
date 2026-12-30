part of '../gate_command.dart';

/// The caller workflow `init` scaffolds: ten lines, one shared gate.
///
/// It calls the reusable workflow by ref; the ref is the version the consumer
/// pins, and `master` is this repository's default branch.
String _callerWorkflow({required bool workspace, String ref = 'master'}) =>
    'name: mutation\n'
    'on: [pull_request]\n'
    'permissions:\n'
    '  contents: read\n'
    'jobs:\n'
    '  mutation:\n'
    '    uses: arrrrny/zuraffa_mutation_gate/.github/workflows/'
    'reusable-mutation.yml@$ref\n'
    '    with:\n'
    '      mode: diff\n'
    '      auto-scope: true\n'
    '${workspace ? '      auto-workspace: true\n' : ''}';

/// The post-merge + daily caller `init` scaffolds beside the PR one.
///
/// One workflow certifies the cumulative default-branch HEAD after every merge
/// and runs daily as the backstop; the shared concurrency group cancels a
/// superseded run on the same ref (a canceled run is never success evidence),
/// and the reusable workflow decides from the exact HEAD's statuses whether a
/// full sweep is still owed.
String _certificationCallerWorkflow({
  required bool workspace,
  String ref = 'master',
}) =>
    r'''name: mutation certification
on:
  push:
    branches: [master]
  schedule:
    - cron: '17 4 * * *'
  workflow_dispatch:
permissions:
  contents: read
  statuses: write
concurrency:
  group: mutation-certification-${{ github.repository }}-${{ github.ref }}
  cancel-in-progress: true
jobs:
  certify:
    uses: arrrrny/zuraffa_mutation_gate/.github/workflows/reusable-certification.yml@'''
    '$ref\n'
    r'''
    with:
      mode: ${{ github.event_name == 'push' && 'post-merge' || 'daily' }}
      auto-scope: true
'''
    '${workspace ? '      auto-workspace: true\n' : ''}';

/// The `init` subcommand's argument surface.
///
/// It lives beside the handler that reads it, in the same part module, so the
/// CLI parser stays under its module ceiling and an option cannot drift from
/// the code that consumes it.
ArgParser _initParser() => ArgParser()
  ..addOption(
    'ref',
    defaultsTo: 'master',
    help: 'Git tag or commit SHA to pin reusable workflow uses: refs to.',
  )
  ..addFlag(
    'workspace',
    negatable: false,
    help: 'Discover the federated packages under packages/ too.',
  )
  ..addFlag(
    'weights',
    negatable: false,
    help:
        'Census the new scope and write mutation-weights.txt beside the '
        'manifest.',
  )
  ..addFlag(
    'workflow',
    defaultsTo: true,
    help:
        'Write the .github/workflows/mutation.yml caller (--no-workflow '
        'skips it).',
  )
  ..addFlag(
    'force',
    negatable: false,
    help: 'Overwrite files that already exist.',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

extension _GateCommandInit on GateCommand {
  /// `zmutation_gate init`: scaffold the zero-config scope.
  ///
  ///     zmutation_gate init [--workspace] [--weights] [--no-workflow] [--force]
  ///
  /// Writes the canonical manifest (hand-written sources only), optionally the
  /// measured weights table and the caller workflow. Idempotent with `--force`:
  /// the same tree writes the same bytes.
  Future<int> _init(ArgResults command, ArgResults global, String root) async {
    final configPath = global.option('config')!;
    final workspace = command.flag('workspace');
    final force = command.flag('force');
    final ref = (command.option('ref') ?? 'master').trim();
    if (ref.isEmpty || RegExp(r'\s').hasMatch(ref)) {
      return _usage(
        '--ref needs a non-empty tag or commit SHA without whitespace',
      );
    }
    final manifestFile = File(_rooted(root, configPath));
    if (manifestFile.existsSync() && !force) {
      return _usage('$configPath already exists; pass --force to overwrite it');
    }
    final workflow = File(_rooted(root, '.github/workflows/mutation.yml'));
    final certification = File(
      _rooted(root, '.github/workflows/mutation-certification.yml'),
    );
    if (command.flag('workflow')) {
      for (final target in <File>[workflow, certification]) {
        if (target.existsSync() && !force) {
          return _usage(
            '${target.path} already exists; pass --force to overwrite it',
          );
        }
      }
    }
    final files = _autoScopeFiles(root: root, workspace: workspace);
    if (files.isEmpty) {
      return _usage('no hand-written Dart sources discovered under lib/');
    }
    final packages = workspace
        ? Workspace.discover(root: root).packages
        : const <WorkspacePackage>[];
    manifestFile.parent.createSync(recursive: true);
    manifestFile.writeAsStringSync(
      _autoScopeManifest(
        files: files,
        packages: packages,
        rootCommand: _rootTestCommand(root),
      ),
    );
    log('mutation_gate: init wrote $configPath (${files.length} source(s))');

    if (command.flag('weights')) {
      final work = Directory.systemTemp.createTempSync('mutation_init_');
      try {
        final code = await _measureWeights(
          files,
          _rooted(root, 'mutation-weights.txt'),
          work.path,
          _rooted(root, configPath),
          allowDirty: true,
          packageDir: root,
          root: root,
        );
        if (code != 0) return code;
      } finally {
        work.deleteSync(recursive: true);
      }
    }

    if (command.flag('workflow')) {
      workflow.parent.createSync(recursive: true);
      workflow.writeAsStringSync(
        _callerWorkflow(workspace: workspace, ref: ref),
      );
      log('mutation_gate: init wrote .github/workflows/mutation.yml');
      certification.parent.createSync(recursive: true);
      certification.writeAsStringSync(
        _certificationCallerWorkflow(workspace: workspace, ref: ref),
      );
      log(
        'mutation_gate: init wrote '
        '.github/workflows/mutation-certification.yml',
      );
    }
    return 0;
  }
}
