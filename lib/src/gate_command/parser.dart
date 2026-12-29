part of '../gate_command.dart';

ArgParser _buildParser() => ArgParser()
  ..addOption(
    'root',
    help:
        'Repository root every path is resolved against. Lets a package run '
        'this gate against another checkout (its own pubspec supplies it).',
  )
  ..addOption(
    'config',
    defaultsTo: 'mutation-scope.xml',
    help: 'The scope manifest to sweep or partition.',
  )
  ..addOption(
    'scope',
    help: 'Alias for --config (the zorphy/zuraffa_core spelling).',
  )
  ..addOption(
    'base',
    help: 'Diff base ref. Gates only when the diff touches the scope.',
  )
  ..addOption('head', defaultsTo: 'HEAD', help: 'Diff head ref.')
  ..addOption(
    'changed-since',
    help:
        'Git ref proving the changed slice a local sweep runs: the files '
        'changed from its merge base through HEAD. Local automation is '
        'changed-scope by default; this is the ref that proves the slice, the '
        'gate counterpart of the engine\'s --changed-since.',
  )
  ..addFlag(
    'allow-local-full',
    negatable: false,
    help:
        'Explicitly permit a full-scope local mutation run. Without it a local '
        'sweep of the whole scope (or a shard of it) is refused before any '
        'source is mutated or test starts; hosted CI needs no opt-in. Never '
        'read from config or environment: one invocation, one consent.',
  )
  ..addFlag(
    'changed-only',
    negatable: false,
    help:
        'Sweep only the scoped files the --base/--head diff touches. A PR '
        'gate then costs the diff, not the scope; master and nightly keep the '
        'full sweep by omitting it.',
  )
  ..addMultiOption(
    'lib-path',
    help:
        'Library tree a change must fall under to fire the gate. Repeatable. '
        'When none is given the diff gate defaults to lib/, while a manifest '
        'promotion is unbounded: with no declaration there is no namespace '
        'to bound it to.',
  )
  ..addMultiOption(
    'exclude',
    help:
        'Repo-relative glob a changed path must not match to fire the gate. '
        'Repeatable. This is the diff-side counterpart of the manifest: it '
        'names the trees a change is exempt from, never the files swept.',
  )
  ..addFlag(
    'require-cover',
    negatable: false,
    help: 'Every scoped file must appear in the report.',
  )
  ..addFlag(
    'allow-zero-mutants',
    negatable: false,
    help:
        'A sweep that produced no mutants may pass when the evidence file '
        'lists every scoped file (a shard of pure barrels).',
  )
  ..addOption(
    'zero-mutant-evidence',
    help: 'HTML completeness report backing --allow-zero-mutants.',
  )
  ..addOption(
    'head-marker',
    help: 'File whose contents must equal the current HEAD sha.',
  )
  ..addFlag(
    'require-report',
    negatable: false,
    help: 'A report is mandatory evidence; a missing one fails the gate.',
  )
  ..addOption(
    'report',
    help: 'Grade an existing mutation_test xunit report instead of sweeping.',
  )
  ..addOption(
    'out',
    defaultsTo: 'mutation-out',
    help: 'Directory for the sweep output and the emitted shard manifest.',
  )
  ..addOption(
    'shard',
    help:
        'Gate one slice only, as `<index>/<count>`. A slice that owns no '
        'files sweeps with 0/0 evidence and exits 0.',
  )
  ..addOption(
    'command-timeout',
    help:
        'Bound the test command a mutant runs to this many seconds in the '
        'manifest this run emits. Defaults to the timeout the scope manifest '
        'itself declares, and falls back to \$MUTATION_COMMAND_TIMEOUT when '
        'the flag is absent.',
  )
  ..addOption(
    'emit-shard-config',
    help:
        'Emit the manifest for one slice, as `<index>/<count>`. Exits 3 when '
        'the slice owns no files.',
  )
  ..addOption(
    'emit-out',
    help: 'Write the emitted shard manifest here instead of to stdout.',
  )
  ..addOption(
    'weights',
    help: 'Mass-weight manifest used to partition the scope.',
  )
  ..addOption(
    'shard-budget',
    help:
        'Cap the mutant mass of one shard. A file heavier than the budget is '
        'divided into line-range units from the per-line census '
        '`--measure-weights` records, and the emitted shard manifest narrows '
        'it with a `<lines begin end/>` whitelist. Exits 2 when the budget '
        'cannot be met or the table carries no per-line mass to split by.',
  )
  ..addFlag(
    'auto-workspace',
    negatable: false,
    help:
        'Discover the root package and every federated sub-package '
        '(`workspace:` entries and `packages/*` with a `pubspec.yaml`) and '
        'route each changed file to its nearest enclosing package test '
        'command. Explicit `<package>` blocks in the scope manifest win per '
        'root.',
  )
  ..addFlag(
    'auto-scope',
    negatable: false,
    help:
        'Discover the scope from the tree instead of a manifest: every '
        'hand-written Dart source under lib/ (or each package\'s lib/ with '
        '--auto-workspace), excluding generated files and export-only '
        'barrels.',
  )
  ..addFlag(
    'fail-fast',
    negatable: false,
    help:
        'Stop at the first failing package of a federated sweep. Without it '
        'every package still runs and the whole report is printed.',
  )
  ..addOption(
    'min-kill-rate',
    defaultsTo: '100',
    help:
        'Minimum percentage of mutants that must be killed for the gate to '
        'pass, 0..100. Defaults to 100 (the Tier 1 gate); a diff-only Tier '
        '2/3 PR gate may pass a lower floor.',
  )
  ..addFlag(
    'include-generated',
    negatable: false,
    help:
        'Sweep generated outputs too (default: `*.zorphy.dart`, `*.g.dart`, '
        '`*.zfa.dart` are excluded — a survivor there is a generator defect '
        'and the contract suites cover them).',
  )
  ..addOption(
    'measure-weights',
    help:
        'Count the mutants each scoped file contributes and write the '
        '`<path> <count>` table `--weights` reads. Sweeps with '
        '`mutation_test --dry`, so it counts instead of grading: no test '
        'process runs and no mutated source is written.',
  )
  ..addFlag(
    'allow-dirty',
    negatable: false,
    help:
        'Skip the working-tree guard for --measure-weights. The ratchet '
        'promotes scope entries (a dirty tree by design) and then '
        're-measures; a census writes no source, so nothing needs '
        'restoring. A graded sweep still refuses a dirty tree.',
  )
  ..addOption(
    'emit-shard-plan',
    help:
        'Print the files and mutant mass of one slice, as `<index>/<count>`. '
        'Run against the same `--weights` table the shards use. Exits 2 when '
        'the slice owns no files.',
  )
  ..addFlag(
    'list-scope',
    negatable: false,
    help: 'Print the resolved scope files, one per line, and exit.',
  )
  ..addFlag(
    'inert-exclusions',
    negatable: false,
    help:
        'List the <exclude><regex> proofs that no longer match any scoped '
        'source, and exit. With --strict, exit 1 when any proof is inert.',
  )
  ..addOption(
    'run',
    help:
        'Run `mutation_test` against this config and grade the report it '
        'writes. The package owns the sweep, so a repo does not need its own '
        'runner.',
  )
  ..addMultiOption(
    'engine-arg',
    help:
        'One extra mutation_test argument, forwarded verbatim and in order '
        '(e.g. --engine-arg=--concurrency=4). Repeatable. A forwarded '
        '-f/--format replaces the default -f all; -d and -o stay gate-owned.',
  )
  ..addOption(
    'emit-changed-config',
    help:
        'Write a manifest of the scoped files the `--base`/`--head` diff '
        'touches, and exit. A push sweep then costs the diff, not the scope.',
  )
  ..addFlag(
    'survey',
    negatable: false,
    help:
        'Report the survivors in `--file` (or the whole scope) with the text '
        'each mutant changed, and grade nothing. Exits 1 when any survive.',
  )
  ..addMultiOption(
    'file',
    help:
        'A source to survey. Repeatable. Defaults to every file the scope '
        'manifest lists.',
  )
  ..addMultiOption(
    'command',
    help:
        'Test command the survey runs for each mutant. Repeatable, and run in '
        'the order given. Defaults to every `<command>` the scope manifest '
        'declares, in the same order.',
  )
  ..addFlag(
    'strict',
    negatable: false,
    help:
        'Fail on a scoped file that produced no mutant. With '
        '--aggregate-shards, judged from each shard report\'s per-mutant '
        'rows intersected with the files that shard swept.',
  )
  ..addOption(
    'aggregate-shards',
    help:
        'Grade a sharded sweep: the directory holding every shard artifact '
        '(`mutation-test.xunit.xml`, `mutation-shard-files` and '
        '`mutation-run.head` per subdirectory). Prints one row per shard, '
        'then the totals, and fails on a missing shard, a stale one, a union '
        'that is not the scope manifest, or any surviving mutant.',
  )
  ..addOption(
    'shards',
    help:
        'Shard count the matrix declared. Read with --aggregate-shards: '
        'more artifacts than N is suspicious, while fewer is fine when the '
        'union covers the manifest (a slice that owns no file uploads '
        'nothing) and every file it missed is named.',
  )
  ..addOption(
    'expect-head',
    help:
        'The commit the shard reports must have been swept at. Defaults to '
        'HEAD. Read with --aggregate-shards.',
  )
  ..addFlag('json', negatable: false, help: 'Print the verdict as JSON.')
  // Named subcommands: the same answers the fleet's shell scripts give, from
  // the one package that owns them, so a consumer repo calls
  // `zmutation_gate <command>` instead of keeping a forked copy.
  ..addCommand(
    'delta',
    ArgParser()
      ..addMultiOption(
        'gated-prefix',
        help:
            'Restrict "a gated file changed" to these trees (repeatable). '
            'A change under a sibling package must not fire this gate.',
      )
      ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.'),
  )
  ..addCommand(
    'tree-guard',
    ArgParser()
      ..addMultiOption(
        'path',
        help:
            'A swept path, repo-relative, the guard is scoped to (repeatable). '
            'Empty means the whole work tree.',
      )
      ..addFlag(
        'restore',
        negatable: false,
        help: 'Put every tracked file back the way HEAD has it.',
      )
      ..addFlag(
        'exec',
        negatable: false,
        help:
            'Check, run the command given after `--`, restore, and exit with '
            'that command\'s status.',
      )
      ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.'),
  )
  ..addCommand(
    'issues',
    ArgParser()
      ..addOption(
        'report',
        help:
            'The mutation_test xunit report to read survivors from. One issue '
            'is filed per distinct survivor.',
      )
      ..addOption(
        'label',
        defaultsTo: 'mutation-survivor',
        help: 'Issue label the survivor queue carries.',
      )
      ..addFlag(
        'dry-run',
        negatable: false,
        help: 'Print the survivors a real run would file, and file nothing.',
      )
      ..addFlag(
        'json',
        negatable: false,
        help: 'Print the survivor documents without filing.',
      )
      ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.'),
  )
  ..addCommand(
    'exclusions',
    ArgParser()
      ..addOption(
        'budget',
        defaultsTo: '0',
        help:
            'Unprobed exclusions allowed. Defaults to 0: every declared '
            'exclusion needs a probe behind it, so the queue only shrinks.',
      )
      ..addOption(
        'probe',
        help:
            'Probe one declared exclusion: sweep that file alone, bounded by '
            '--probe-timeout, record the verdict, and promote it into the '
            'manifest when nothing survived.',
      )
      ..addOption(
        'probe-timeout',
        defaultsTo: '900',
        help: 'Seconds one probe may run before it is a `timeout` verdict.',
      )
      ..addFlag(
        'strict',
        negatable: false,
        help:
            'Exit 1 when more exclusions are unprobed than --budget allows, or '
            'a declared row names a file that is gone.',
      )
      ..addFlag(
        'dry-run',
        negatable: false,
        help: 'Print the verdict a probe would record, and record nothing.',
      )
      ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.'),
  )
  ..addCommand('certify', _certifyParser())
  ..addCommand(
    'ratchet',
    ArgParser()
      ..addOption(
        'budget',
        defaultsTo: '60',
        help: 'Mutants allowed in one batch.',
      )
      ..addOption(
        'max-files',
        defaultsTo: '2',
        help: 'Files allowed in one batch.',
      )
      ..addOption(
        'registry',
        defaultsTo: _ratchetDefaultRegistry,
        help:
            'The backlog registry: one `<path><TAB><reason>` row per file a repo '
            'declares out of the sweep. A clean batch promotes the file into the '
            'manifest and drops its row.',
      )
      ..addOption(
        'inventory',
        defaultsTo: _ratchetDefaultInventory,
        help:
            'The test file that declares the budget constant the landed batch '
            'lowers. zorphy keeps it at `test/`, codegen at `test/release/`.',
      )
      ..addOption(
        'budget-constant',
        defaultsTo: 'mutationBacklogBudget',
        help:
            'The Dart constant the landed batch lowers, by name. A registry '
            'queue lowers `mutationBacklogBudget`; a swept ledger lowers the '
            'ceiling that counts scoped-but-ungraded files, so each queue has '
            'its own number and neither can stand in for the other.',
      )
      ..addOption(
        'swept',
        help:
            'A swept ledger: one repo-root-relative path per scoped file '
            'already graded with zero survivors. The queue then becomes every '
            'SCOPED file the ledger does not name (plus the registry\'s rows), '
            'and a clean batch appends itself to the ledger. This is what lets '
            'a repo drop its own ratchet script.',
      )
      ..addFlag(
        'dry-run',
        negatable: false,
        help: 'Print the batch and change nothing.',
      )
      ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.'),
  )
  ..addCommand(
    'init',
    ArgParser()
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
      ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.'),
  )
  ..addCommand(
    'sync',
    ArgParser()
      ..addFlag(
        'workspace',
        negatable: false,
        help: 'Discover the federated packages under packages/ too.',
      )
      ..addFlag(
        'workflow',
        negatable: false,
        help:
            'Also reconcile the canonical caller workflows '
            '(.github/workflows/mutation.yml and '
            'mutation-certification.yml).',
      )
      ..addFlag(
        'dry-run',
        negatable: false,
        help: 'Print the entries that would change and write nothing.',
      )
      ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.'),
  )
  ..addCommand(
    'measure',
    ArgParser()
      ..addMultiOption(
        'package',
        help:
            'A package to measure. Repeatable, and measured strictly one after '
            'another: two sweeps beside each other split the box\'s cores. '
            'Defaults to the --root checkout.',
      )
      ..addOption(
        'shards',
        defaultsTo: '4',
        help:
            'Shards to split the scope into. Four is the documented ceiling on '
            'a twelve-core box; eight saturated one hard enough to reboot it.',
      )
      ..addOption('parallel', defaultsTo: '4', help: 'Shards sweeping at once.')
      ..addOption(
        'worktree-root',
        help:
            'Where the per-shard worktrees and artifacts live. Defaults to '
            '\$HOME/sweeps — a durable path, never /tmp, which this host reaps '
            'mid-sweep.',
      )
      ..addFlag(
        'force',
        negatable: false,
        help: 'Re-sweep shards whose report is already on disk.',
      )
      ..addFlag(
        'progress',
        negatable: false,
        help:
            'Report how far each shard of an existing measurement has got, and '
            'sweep nothing.',
      )
      ..addFlag(
        'grade',
        defaultsTo: true,
        help:
            'Print the per-shard totals and name the --aggregate-shards '
            'invocation that grades them (--no-grade prints only the sweep).',
      )
      ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.'),
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

/// The `--engine-arg` tokens, validated, in the order given.
///
/// The gate owns the census/grade switch (`-d`), the output directory (`-o`)
/// and the positional config; a forwarded token that would override one of
/// them is refused instead of silently changing what the report means. Every
/// other `mutation_test` flag (`--concurrency`, `--fail-fast-tests`,
/// `--select-tests`, `--cache`, `--schemata`, `-f json`, …) is forwarded.
List<String> _engineArguments(ArgResults options) {
  final forwarded = options.multiOption('engine-arg');
  for (final arg in forwarded) {
    if (arg.isEmpty || !arg.startsWith('-')) {
      throw FormatException(
        '--engine-arg needs a flag, not "$arg": the config is passed by the gate',
      );
    }
    final name = arg.split('=').first;
    if (name == '-d' ||
        name == '--dry' ||
        name == '-o' ||
        name == '--output' ||
        (name.startsWith('-o') && !name.startsWith('--'))) {
      throw FormatException(
        '--engine-arg $arg is gate-owned: the gate decides the census/grade '
        'switch and the output directory it reads',
      );
    }
  }
  return forwarded;
}

/// The engine arguments a child sweep must run with: every `--engine-arg`,
/// plus the gate-level `--allow-local-full` consent forwarded to the child.
///
/// The gate's flags never reach the child — it enforces its own scope policy
/// — so a full local sweep the gate just permitted would still be refused by
/// the engine unless the consent is forwarded here too (issue #101). A changed
/// slice is already bounded and hosted CI needs neither, so neither adds the
/// flag; a duplicate `--allow-local-full` already in `--engine-arg` is not
/// added twice.
List<String> _sweepEngineArguments(
  ArgResults options, {
  required bool hostedCi,
}) {
  final forwarded = <String>[..._engineArguments(options)];
  final changedSlice =
      options.flag('changed-only') || options.option('changed-since') != null;
  if (options.flag('allow-local-full') &&
      !changedSlice &&
      !hostedCi &&
      !forwarded.contains('--allow-local-full')) {
    forwarded.add('--allow-local-full');
  }
  return forwarded;
}
