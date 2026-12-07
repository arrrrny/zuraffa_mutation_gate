import 'dart:io';

import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

Future<void> main(List<String> arguments) async {
  final code = await GateCommand().run(arguments);
  exit(code);
}
