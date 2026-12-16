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
  final sweep = GateCommand.runChildProcess('/bin/sh', <String>[
    '-c',
    "trap 'echo handled > ${marker.path}; exit 7' INT TERM; "
        'echo ready > ${ready.path}; sleep 3',
  ]);
  for (var i = 0; i < 500 && !ready.existsSync(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  // The watcher is registered after the child starts; the marker proves the
  // child is up, the pause gives the registration its turn.
  await Future<void>.delayed(const Duration(milliseconds: 100));
  Process.killPid(pid, signal);
  stdout.writeln('CODE=${await sweep}');
}
