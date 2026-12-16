import 'dart:io';

import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

/// Delivers a real signal to this process while [GateCommand.runChildProcess]
/// runs a child that traps it, then prints the exit code the gate answered.
///
/// A separate process, because the signal must be real: SIGINT delivered to the
/// `dart test` runner would cancel the suite, and only the gate's own watcher is
/// meant to consume it.
Future<void> main(List<String> args) async {
  final signal = args.first == 'int'
      ? ProcessSignal.sigint
      : ProcessSignal.sigterm;
  final marker = File(args[1]);
  final ready = File('${marker.path}.ready');
  // Hold the signal from before the child starts: a watcher turns the default
  // action (terminate) into a stream event, so the signal can never kill the
  // probe itself, and no pause is needed to let the gate's watcher register.
  final hold = signal.watch().listen((_) {});
  final sweep = GateCommand.runChildProcess('/bin/sh', <String>[
    '-c',
    "trap 'echo handled > ${marker.path}; exit 7' INT TERM; "
        'echo ready > ${ready.path}; sleep 3',
  ]);
  for (var i = 0; i < 500 && !ready.existsSync(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  if (!ready.existsSync()) {
    stderr.writeln(
      'mutation_gate: the probe child never started; '
      '${ready.path} was not written',
    );
    await hold.cancel();
    exit(1);
  }
  Process.killPid(pid, signal);
  stdout.writeln('CODE=${await sweep}');
  await hold.cancel();
}
