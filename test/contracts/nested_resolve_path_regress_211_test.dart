import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/src/shard_aggregate.dart';

// Regression for #211: the generated codec must resolve JSON pointers INTO a
// nullable nested object (CertificationDecision.evidence: CertificationEvidence?),
// not only the top-level /evidence. The zorphy 5.0.0 emitter omitted those
// nested arms (issue #1755; fixed upstream by #1757). Regeneration with the
// fixed emitter must restore them.
void main() {
  group('CertificationDecision nested nullable resolvePath (#211)', () {
    late CertificationDecision root;

    setUp(() {
      root = CertificationDecision.fromTrusted(
        run: true,
        reason: 'reason-alpha-1',
        evidence: CertificationEvidence.fromTrusted(
          head: 'head-alpha-0',
          scope: 'scope-alpha-1',
          conclusion: 'conclusion-alpha-2',
          complete: true,
          shards: 104,
          expectedShards: 105,
          killRate: 106,
        ),
      );
    });

    test('resolves every pointer nested under the nullable evidence field', () {
      for (final pointer in [
        '/evidence/head',
        '/evidence/scope',
        '/evidence/conclusion',
        '/evidence/complete',
        '/evidence/shards',
        '/evidence/expectedShards',
        '/evidence/killRate',
        '/evidence/completedAt',
      ]) {
        final lens = CertificationDecision.resolvePath(pointer);
        expect(lens, isNotNull, reason: 'missing resolvePath arm for $pointer');
        expect(lens!.path, equals(pointer));
      }
    });

    test('reads the nested value through the composed lens', () {
      final lens = CertificationDecision.resolvePath('/evidence/head');
      expect(lens, isNotNull);
      expect(lens!.get(root), equals('head-alpha-0'));
    });
  });
}
