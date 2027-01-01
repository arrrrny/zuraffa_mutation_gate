import 'package:test/test.dart';
import 'package:zuraffa_mutation_gate/src/shard_aggregate.dart';

// Regression for #211: the generated codec must resolve JSON pointers INTO the
// nullable nested CertificationDecision.evidence object — /evidence/head,
// /evidence/scope, /evidence/conclusion, /evidence/complete, /evidence/shards,
// /evidence/expectedShards, /evidence/killRate, /evidence/completedAt — and not
// only the top-level /evidence. The zorphy 5.0.0 emitter skipped nullable
// nested fields during descent (issue #1755), so a committed part generated
// with it omits these arms and resolvePath answers null for every nested
// pointer. The upstream fix (#1757, commit 15e9e7fa) restores them.
void main() {
  group('CertificationDecision nested nullable resolvePath (#211)', () {
    late CertificationDecision root;
    final completedAt = DateTime.utc(2027, 1, 1, 12, 0, 0);

    setUp(() {
      root = CertificationDecision.fromTrusted(
        run: true,
        reason: 'reason-alpha-1',
        evidence: CertificationEvidence.fromTrusted(
          head: 'head-alpha-0',
          scope: 'scope-alpha-1',
          conclusion: 'conclusion-alpha-2',
          complete: true,
          shards: 11,
          expectedShards: 22,
          killRate: 33,
          completedAt: completedAt,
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

    test('reads the nested value through each composed lens', () {
      expect(
        CertificationDecision.resolvePath('/evidence/head')!.get(root),
        equals('head-alpha-0'),
      );
      expect(
        CertificationDecision.resolvePath('/evidence/scope')!.get(root),
        equals('scope-alpha-1'),
      );
      expect(
        CertificationDecision.resolvePath('/evidence/conclusion')!.get(root),
        equals('conclusion-alpha-2'),
      );
      expect(
        CertificationDecision.resolvePath('/evidence/complete')!.get(root),
        equals(true),
      );
      expect(
        CertificationDecision.resolvePath('/evidence/shards')!.get(root),
        equals(11),
      );
      expect(
        CertificationDecision.resolvePath('/evidence/expectedShards')!
            .get(root),
        equals(22),
      );
      expect(
        CertificationDecision.resolvePath('/evidence/killRate')!.get(root),
        equals(33),
      );
      expect(
        CertificationDecision.resolvePath('/evidence/completedAt')!.get(root),
        equals(completedAt),
      );
    });
  });
}
