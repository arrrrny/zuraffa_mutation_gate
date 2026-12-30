import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

void main() {
  test(
    '--require-cover defaults to true: every scoped file must appear (E1)',
    () {
      final options = GateCommand(log: (_) {}).buildParser().parse(<String>[
        'run',
        '--config',
        'mutation-scope.xml',
        '--weights',
        'mutation-weights.txt',
        '--report',
        'mutation-test.xunit.xml',
      ]);
      expect(
        options['require-cover'],
        isTrue,
        reason:
            'a shard that drops a scoped file must not grade green by default',
      );
    },
  );
}
