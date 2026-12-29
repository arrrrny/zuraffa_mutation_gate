part of '../gate_command.dart';

/// The child process a sweep runs, and the only code that owns its lifetime.
///
/// This is here rather than in `gate_command.dart` because it is a separate
/// responsibility with its own failure modes — a signal, a timeout, a
/// descendant that outlives its parent — and because the command file sits at
/// the package's 600-line ceiling, which is a signal to split, never to shave.
///
/// Library-private: a part shares this library's scope, so `GateCommand`'s
/// constructor can still name these, while the package exports only the two
/// statics on `GateCommand` itself.

/// Whether this process runs as hosted CI.
///
/// The same signal the mutation engine reads. A local shell never sets it, so
/// a full local run has to be asked for by the person running it.
bool get _hostedCi => Platform.environment['GITHUB_ACTIONS'] == 'true';

/// The one refusal text for a local full-scope run without consent.
///
/// It names both ways out, because "refused" without an action is a dead end:
/// prove a changed slice with `--changed-since`, or deliberately take the full
/// run with `--allow-local-full`.
const String _localFullRefusal =
    'Local mutation is changed-scope by default. Pass --changed-since <ref> '
    'for a Git-proven changed slice, or --allow-local-full to explicitly '
    'permit this full local run. Hosted CI needs neither option.';

/// POSIX `timeout(1)` exit code: the child was killed by a wall-clock bound,
/// not by a configuration error. A probe whose child was killed this way is a
/// `timeout`; a child that exits 2 on its own is a config error and must never
/// be recorded as one. The public `GateCommand.runChildProcess` keeps `2` on
/// timeout unchanged; only the probe path (which asks for a bound) uses 124.
const int exitProbeTimeout = 124;

/// The changed-slice/consent pair one sweep invocation is judged by.
///
/// A changed slice (`--changed-only`, `--changed-since`) is already bounded.
/// A real full-scope sweep -- the whole scope, a shard of it, a measurement --
/// needs an explicit per-invocation opt-in locally. A test's injected runner
/// mutates nothing, so it is exempt; hosted CI sets GITHUB_ACTIONS and needs
/// nothing.
(bool, bool) _localScope(
  ArgResults options, {
  required List<String> engineArgs,
  required bool injectedSweep,
  required bool hostedCi,
}) {
  final changedSlice =
      options.flag('changed-only') || options.option('changed-since') != null;
  final needsLocalConsent =
      !changedSlice &&
      !hostedCi &&
      !options.flag('allow-local-full') &&
      (engineArgs.isNotEmpty || !injectedSweep);
  return (changedSlice, needsLocalConsent);
}

/// Authorizes a child sweep over a gate-emitted changed-slice manifest.
///
/// The gate already computed the Git-proven slice into `changed-scope.xml`
/// (or a shard of it); the child engine only sees that manifest and cannot
/// distinguish it from a full local scope without explicit authorization.
/// Without this, a local `--changed-since` / `--changed-only` sweep spawns the
/// engine against the slice with neither consent flag and the engine refuses
/// with `localFullRefusal` (exit 2) — the gate handed the child a slice it
/// could not prove. Hosted CI is exempt and needs no flag; an invocation that
/// already carries an authorization (`--allow-local-full` or `--changed-since`)
/// is left untouched, because the engine treats the two as mutually exclusive.
List<String> _changedSliceEngineArgs(
  List<String> engineArgs, {
  required bool changedSlice,
  required bool hostedCi,
}) {
  if (!changedSlice || hostedCi) return engineArgs;
  final alreadyAuthorized = engineArgs.any(
    (String arg) =>
        arg == '--allow-local-full' ||
        arg == '--changed-since' ||
        arg.startsWith('--changed-since='),
  );
  if (alreadyAuthorized) return engineArgs;
  return <String>[...engineArgs, '--allow-local-full'];
}

/// The invocation that runs [executable] with [arguments] isolated in its own
/// process group, so a teardown can signal the whole tree at once.
///
/// `setsid --wait` execs the target when it is not already a group leader (a
/// fresh child never is), so the pid and the exit code stay the target's own.
/// Without `setsid` (Windows, or a host without util-linux) the invocation is
/// unchanged and [_signalTree]'s descendant walk covers teardown instead.
(String, List<String>) _isolatedChildInvocation(
  String executable,
  List<String> arguments,
) {
  final setsid = _setsid;
  return setsid == null
      ? (executable, arguments)
      : (setsid, <String>['--wait', executable, ...arguments]);
}

Future<int> _sweep(
  String configPath,
  String outputDir,
  String packageDir, {
  bool dry = false,
  List<String> engineArgs = const <String>[],

  /// When non-null, this is an explicit probe bound: a child killed by it
  /// returns [exitProbeTimeout] (124) so the caller can tell a real timeout
  /// from a configuration error (exit 2). When null, the environment's
  /// `MUTATION_SWEEP_TIMEOUT_SECONDS` bound applies and a timeout keeps the
  /// historical exit 2.
  Duration? timeout,
}) {
  final arguments = _sweepArguments(
    configPath,
    outputDir,
    dry: dry,
    engineArgs: engineArgs,
  );
  final (executable, isolated) = _isolatedChildInvocation(
    Platform.resolvedExecutable,
    arguments,
  );
  return _runChildProcessWithTimeoutFlag(
    executable,
    isolated,
    workingDirectory: packageDir,
    timeout: timeout ?? _sweepTimeout(),
    timeoutExitCode: timeout != null ? exitProbeTimeout : 2,
  );
}

/// `setsid` when this host has one, resolved once.
///
/// It is util-linux-only, so macOS falls back to the snapshot teardown in
/// [_signalTree].
final String? _setsid = _findSetsid();

String? _findSetsid() {
  if (Platform.isWindows) return null;
  try {
    // `--version` only proves the binary exists. Probe the exact capability
    // the call site needs, or an older util-linux (or another implementation)
    // passes here and every sweep then dies with setsid's usage error.
    final probe = Process.runSync('setsid', const <String>['--wait', 'true']);
    return probe.exitCode == 0 ? 'setsid' : null;
  } on ProcessException {
    return null;
  }
}

/// The hard bound on one sweep, from `MUTATION_SWEEP_TIMEOUT_SECONDS`.
///
/// Unset means unbounded, which is what every sweep did before the bound
/// existed: a legitimately long shard must not be killed by a default nobody
/// asked for. CI (or a dispatcher sharing the host) sets it so an orphaned
/// sweep cannot hold a lane forever.
Duration? _sweepTimeout() {
  final raw = Platform.environment['MUTATION_SWEEP_TIMEOUT_SECONDS'];
  final seconds = raw == null ? null : int.tryParse(raw.trim());
  return seconds == null || seconds < 1 ? null : Duration(seconds: seconds);
}

/// The public child runner: a sweep timeout is a configuration failure and
/// answers `2`, exactly as before the probe path got its own bound.
Future<int> _runChildProcess(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Duration? timeout,
}) => _runChildProcessWithTimeoutFlag(
  executable,
  arguments,
  workingDirectory: workingDirectory,
  timeout: timeout,
  timeoutExitCode: 2,
);

/// The internal child runner the probe path drives: when [timeout] fires the
/// child's exit is reported as [timeoutExitCode] so the caller can distinguish
/// a wall-clock kill (124) from a configuration error (2). Every other exit
/// code is the child's own.
///
/// Runs [executable] and streams its output, instead of buffering it.
///
/// The sweep is a long mutation run: `Process.run` held every line in RAM
/// until it exited, so a hung sweep printed nothing, could not be bounded,
/// and a killed gate left `mutation_test` and its `dart test` workers running
/// against a half-mutated tree. This starts the child, forwards
/// `SIGINT`/`SIGTERM` to it and its descendants, and bounds it with
/// [timeout] when one is given.
Future<int> _runChildProcessWithTimeoutFlag(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Duration? timeout,
  int timeoutExitCode = 2,
}) async {
  final Process process;
  try {
    process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
    );
  } on ProcessException catch (error) {
    stderr.writeln('mutation_gate: cannot start $executable: ${error.message}');
    return 2;
  }
  // Malformed bytes are replaced, not thrown: a child that prints binary
  // output must still answer with its exit code, which is the verdict.
  final stdoutDone = process.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .listen(stdout.write)
      .asFuture<void>();
  final stderrDone = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .listen(stderr.write)
      .asFuture<void>();

  var timedOut = false;
  Timer? killTimer;
  final Set<int> signalled = <int>{};
  final timeoutTimer = timeout == null
      ? null
      : Timer(timeout, () {
          timedOut = true;
          // Union, not replace: a delivered signal may already have collected
          // descendants this snapshot cannot see any more (re-parented ones).
          signalled.addAll(_signalTree(process.pid, ProcessSignal.sigterm));
          // A child that ignores SIGTERM must not outlive the bound.
          killTimer = Timer(const Duration(seconds: 5), () {
            // The remembered set survives re-parenting, so a descendant that
            // ignored SIGTERM is still named after its parent died.
            for (final child in signalled) {
              Process.killPid(child, ProcessSignal.sigkill);
            }
            _signalTree(process.pid, ProcessSignal.sigkill);
          });
        });

  ProcessSignal? received;
  final signals = <StreamSubscription<ProcessSignal>>[];
  if (!Platform.isWindows) {
    for (final signal in <ProcessSignal>[
      ProcessSignal.sigint,
      ProcessSignal.sigterm,
    ]) {
      try {
        signals.add(
          signal.watch().listen((ProcessSignal delivered) {
            received ??= delivered;
            signalled.addAll(_signalTree(process.pid, delivered));
          }),
        );
      } on SignalException {
        // A host that cannot watch this signal keeps the default
        // disposition: the sweep still dies with the gate.
      }
    }
  }

  final int code;
  try {
    code = await process.exitCode;
  } finally {
    timeoutTimer?.cancel();
    killTimer?.cancel();
    for (final subscription in signals) {
      await subscription.cancel();
    }
    // A run that was cut short may still have descendants: SIGKILL them
    // before draining, or a survivor holding the pipe costs the drain bound
    // and outlives the gate anyway.
    if (timedOut || received != null) {
      await _reapTree(process.pid, signalled);
    }
    // Concurrently: two pipes held by the same descendant cost one bound,
    // not two.
    await Future.wait(<Future<void>>[_drain(stdoutDone), _drain(stderrDone)]);
  }

  if (timedOut) {
    stderr.writeln(
      'mutation_gate: the sweep timed out after ${timeout!.inSeconds}s and '
      'was killed',
    );
    return timeoutExitCode;
  }
  if (received == ProcessSignal.sigint) return 130;
  if (received == ProcessSignal.sigterm) return 143;
  return code;
}

/// How long the pipes of an exited child may take to close.
///
/// A pipe closes only when every writer closes it, and a descendant that
/// inherited stdout can outlive the child that spawned it (an orphaned
/// `dart test` worker after a crashed `mutation_test`, or one that ignored
/// the SIGTERM sent on timeout). Awaiting such a pipe forever would undo the
/// bound the sweep just enforced.
const Duration _drainTimeout = Duration(seconds: 5);

/// Waits for one pipe to close, but never past [_drainTimeout].
///
/// Abandoning the pipe is not a failure: the child is gone and its exit code
/// is the verdict, so a descendant still holding the write end must not hold
/// the gate.
Future<void> _drain(Future<void> done) async {
  await done.timeout(_drainTimeout, onTimeout: () {});
}

/// Sends [signal] to [pid], its process group when it owns one, and every
/// descendant, and answers the descendants it signalled.
///
/// The tree is snapshotted BEFORE any signal: once the parent dies its
/// children are re-parented to init and `pgrep -P <parent>` can no longer find
/// them, so a walk that starts after the first kill misses exactly the workers
/// this teardown exists for. The group is tried first (`kill(-pid)`), which
/// reaches the whole tree at once when the sweep was started under `setsid`;
/// the snapshot covers the hosts where it was not. The set is returned so a
/// later SIGKILL pass can name a descendant that ignored the first signal.
Set<int> _signalTree(int pid, ProcessSignal signal) {
  final tree = _descendants(pid).toSet();
  Process.killPid(-pid, signal);
  for (final child in tree) {
    Process.killPid(child, signal);
  }
  Process.killPid(pid, signal);
  return tree;
}

/// SIGKILLs what is left of a sweep that was cut short.
///
/// A descendant that ignored SIGTERM can outlive both its parent and the
/// signal pass, and once re-parented it is invisible to `pgrep -P`. The
/// process group and [remembered] both survive re-parenting; a fresh walk
/// picks up anything that appeared since. Bounded because a SIGKILL cannot be
/// ignored: the process table settles.
Future<void> _reapTree(int pid, Set<int> remembered) async {
  Process.killPid(-pid, ProcessSignal.sigkill);
  for (var attempt = 0; attempt < 20; attempt++) {
    for (final child in remembered) {
      Process.killPid(child, ProcessSignal.sigkill);
    }
    final left = _descendants(pid);
    if (left.isEmpty) return;
    remembered.addAll(left);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

/// Every descendant of [pid], deepest first, via `pgrep -P`.
List<int> _descendants(int pid) {
  final found = <int>[];
  void walk(int parent) {
    final List<String> lines;
    try {
      final result = Process.runSync('pgrep', <String>['-P', '$parent']);
      if (result.exitCode != 0) return;
      lines = (result.stdout as String).split('\n');
    } on ProcessException {
      return;
    }
    for (final line in lines) {
      final child = int.tryParse(line.trim());
      if (child == null) continue;
      walk(child);
      found.add(child);
    }
  }

  walk(pid);
  return found;
}

/// The `mutation_test` argv a sweep runs, with `-d` for the census.
///
/// Named and separate so the one thing that makes a census a census — the
/// flag, not a substituted command — is asserted by a test rather than only
/// reached through a real process.
///
/// [engineArgs] are forwarded verbatim, in the order the caller gave them, just
/// before the config. The gate's own `-f all` is dropped when the caller
/// forwards a format: two format flags would make the report's shape depend on
/// which one `mutation_test` happens to honour last.
List<String> _sweepArguments(
  String configPath,
  String outputDir, {
  bool dry = false,
  List<String> engineArgs = const <String>[],
}) => <String>[
  'run',
  'zuraffa_mutation_test',
  if (dry) '-d',
  if (!engineArgs.any(_isFormatArgument)) ...<String>['-f', 'all'],
  '-o',
  outputDir,
  ...engineArgs,
  configPath,
];

/// Whether [arg] sets `mutation_test`'s report format.
///
/// A short option takes its value joined (`-fjson`) or as the next token, and
/// a long one takes it joined (`--format=json`) or after a space; all four
/// spellings are the same decision, so all four are recognized. `--fail-fast-
/// tests` and friends are not formats: only `-f` and `--format` match.
bool _isFormatArgument(String arg) =>
    arg == '-f' ||
    (arg.startsWith('-f') && !arg.startsWith('--')) ||
    arg == '--format' ||
    arg.startsWith('--format=');
