// GENERATED CONTRACT TEST - DO NOT MODIFY BY HAND.
// Kills ==, !=, hashCode, copyWith, toWire/fromWire BoundaryErr and resolvePath mutants in the generated part.

import 'package:test/test.dart';
import 'package:zorphy_annotation/zorphy_annotation.dart';
import 'package:zuraffa_mutation_gate/src/shard_aggregate.dart';

void main() {
  group('CertificationEvidence generated contract', () {
    test('round-trips, compares structurally, and renders every field', () {
      final baseline = CertificationEvidence.fromTrusted(
        head: 'head-alpha-0',
        scope: 'scope-alpha-1',
        conclusion: 'conclusion-alpha-2',
        complete: true,
        shards: 104,
        expectedShards: 105,
        killRate: 106,
      );
      final clone = CertificationEvidence.fromTrusted(
        head: 'head-alpha-0',
        scope: 'scope-alpha-1',
        conclusion: 'conclusion-alpha-2',
        complete: true,
        shards: 104,
        expectedShards: 105,
        killRate: 106,
      );
      expect(baseline, equals(clone));
      expect(clone, equals(baseline));
      expect(baseline.hashCode, equals(clone.hashCode));
      expect(baseline, isNot(equals(Object())));
      expect(baseline.copyWith(), equals(baseline));
      final wire = baseline.toWire();
      final decoded = CertificationEvidence.fromWire(
        Map<String, Object?>.of(wire),
      );
      expect(decoded.isOk, isTrue);
      expect(decoded.valueOrNull, equals(baseline));
      expect(decoded.getOrThrow().hashCode, equals(baseline.hashCode));
      final trusted = CertificationEvidence.fromTrusted(
        head: 'head-alpha-0',
        scope: 'scope-alpha-0',
        conclusion: 'conclusion-alpha-0',
        complete: true,
        shards: 100,
        expectedShards: 100,
        killRate: 100,
      );
      expect(trusted, isA<CertificationEvidence>());
      final rendered = baseline.toString();
      expect(rendered, contains('CertificationEvidence'));
      expect(rendered, contains('head'));
      expect(rendered, contains('scope'));
      expect(rendered, contains('conclusion'));
      expect(rendered, contains('complete'));
      expect(rendered, contains('shards'));
      expect(rendered, contains('expectedShards'));
      expect(rendered, contains('killRate'));
      expect(rendered, contains('completedAt'));
    });
    test('resolves every declared JSON pointer', () {
      final lensHead = CertificationEvidence.resolvePath('/head');
      expect(lensHead, isNotNull);
      expect(lensHead!.path, equals('/head'));
      final lensScope = CertificationEvidence.resolvePath('/scope');
      expect(lensScope, isNotNull);
      expect(lensScope!.path, equals('/scope'));
      final lensConclusion = CertificationEvidence.resolvePath('/conclusion');
      expect(lensConclusion, isNotNull);
      expect(lensConclusion!.path, equals('/conclusion'));
      final lensComplete = CertificationEvidence.resolvePath('/complete');
      expect(lensComplete, isNotNull);
      expect(lensComplete!.path, equals('/complete'));
      final lensShards = CertificationEvidence.resolvePath('/shards');
      expect(lensShards, isNotNull);
      expect(lensShards!.path, equals('/shards'));
      final lensExpectedShards = CertificationEvidence.resolvePath(
        '/expectedShards',
      );
      expect(lensExpectedShards, isNotNull);
      expect(lensExpectedShards!.path, equals('/expectedShards'));
      final lensKillRate = CertificationEvidence.resolvePath('/killRate');
      expect(lensKillRate, isNotNull);
      expect(lensKillRate!.path, equals('/killRate'));
      final lensCompletedAt = CertificationEvidence.resolvePath('/completedAt');
      expect(lensCompletedAt, isNotNull);
      expect(lensCompletedAt!.path, equals('/completedAt'));
    });
    test('isolates every field in ==, hashCode and copyWith', () {
      final baseline = CertificationEvidence.fromTrusted(
        head: 'head-alpha-0',
        scope: 'scope-alpha-1',
        conclusion: 'conclusion-alpha-2',
        complete: true,
        shards: 104,
        expectedShards: 105,
        killRate: 106,
      );
      final updated0 = baseline.copyWith(head: 'head-beta-1');
      expect(updated0.head, equals('head-beta-1'));
      expect(updated0, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated0)));
      expect(updated0 != baseline, isTrue);
      expect(baseline != updated0, isTrue);
      expect(updated0.hashCode, isNot(equals(baseline.hashCode)));
      final updated1 = baseline.copyWith(scope: 'scope-beta-2');
      expect(updated1.scope, equals('scope-beta-2'));
      expect(updated1, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated1)));
      expect(updated1 != baseline, isTrue);
      expect(baseline != updated1, isTrue);
      expect(updated1.hashCode, isNot(equals(baseline.hashCode)));
      final updated2 = baseline.copyWith(conclusion: 'conclusion-beta-3');
      expect(updated2.conclusion, equals('conclusion-beta-3'));
      expect(updated2, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated2)));
      expect(updated2 != baseline, isTrue);
      expect(baseline != updated2, isTrue);
      expect(updated2.hashCode, isNot(equals(baseline.hashCode)));
      final updated3 = baseline.copyWith(complete: false);
      expect(updated3.complete, equals(false));
      expect(updated3, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated3)));
      expect(updated3 != baseline, isTrue);
      expect(baseline != updated3, isTrue);
      expect(updated3.hashCode, isNot(equals(baseline.hashCode)));
      final updated4 = baseline.copyWith(shards: 204);
      expect(updated4.shards, equals(204));
      expect(updated4, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated4)));
      expect(updated4 != baseline, isTrue);
      expect(baseline != updated4, isTrue);
      expect(updated4.hashCode, isNot(equals(baseline.hashCode)));
      final updated5 = baseline.copyWith(expectedShards: 205);
      expect(updated5.expectedShards, equals(205));
      expect(updated5, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated5)));
      expect(updated5 != baseline, isTrue);
      expect(baseline != updated5, isTrue);
      expect(updated5.hashCode, isNot(equals(baseline.hashCode)));
      final updated6 = baseline.copyWith(killRate: 206);
      expect(updated6.killRate, equals(206));
      expect(updated6, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated6)));
      expect(updated6 != baseline, isTrue);
      expect(baseline != updated6, isTrue);
      expect(updated6.hashCode, isNot(equals(baseline.hashCode)));
      final updated7 = baseline.copyWith(completedAt: DateTime.utc(2026, 6, 9));
      expect(updated7.completedAt, equals(DateTime.utc(2026, 6, 9)));
      expect(updated7, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated7)));
      expect(updated7 != baseline, isTrue);
      expect(baseline != updated7, isTrue);
      expect(updated7.hashCode, isNot(equals(baseline.hashCode)));
      final cleared7 = updated7.copyWith(completedAt: null);
      expect(cleared7.completedAt, isNull);
      expect(cleared7 != updated7, isTrue);
      expect(cleared7, isNot(equals(updated7)));
    });
    test('names the offending pointer on a bad wire field', () {
      final baseline = CertificationEvidence.fromTrusted(
        head: 'head-alpha-0',
        scope: 'scope-alpha-1',
        conclusion: 'conclusion-alpha-2',
        complete: true,
        shards: 104,
        expectedShards: 105,
        killRate: 106,
      );
      final validWire = baseline.toWire();
      final bad0Wire = Map<String, Object?>.of(validWire);
      bad0Wire['head'] = Object();
      final bad0 = CertificationEvidence.fromWire(bad0Wire);
      expect(bad0.isOk, isFalse);
      expect(bad0, isA<BoundaryErr<CertificationEvidence>>());
      expect(
        (bad0 as BoundaryErr<CertificationEvidence>).violations.any(
          (FieldViolation v) =>
              v.path == '/head' && v.expected.isNotEmpty && v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad0.getOrThrow(), throwsStateError);
      final bad1Wire = Map<String, Object?>.of(validWire);
      bad1Wire['scope'] = Object();
      final bad1 = CertificationEvidence.fromWire(bad1Wire);
      expect(bad1.isOk, isFalse);
      expect(bad1, isA<BoundaryErr<CertificationEvidence>>());
      expect(
        (bad1 as BoundaryErr<CertificationEvidence>).violations.any(
          (FieldViolation v) =>
              v.path == '/scope' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad1.getOrThrow(), throwsStateError);
      final bad2Wire = Map<String, Object?>.of(validWire);
      bad2Wire['conclusion'] = Object();
      final bad2 = CertificationEvidence.fromWire(bad2Wire);
      expect(bad2.isOk, isFalse);
      expect(bad2, isA<BoundaryErr<CertificationEvidence>>());
      expect(
        (bad2 as BoundaryErr<CertificationEvidence>).violations.any(
          (FieldViolation v) =>
              v.path == '/conclusion' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad2.getOrThrow(), throwsStateError);
      final bad3Wire = Map<String, Object?>.of(validWire);
      bad3Wire['complete'] = Object();
      final bad3 = CertificationEvidence.fromWire(bad3Wire);
      expect(bad3.isOk, isFalse);
      expect(bad3, isA<BoundaryErr<CertificationEvidence>>());
      expect(
        (bad3 as BoundaryErr<CertificationEvidence>).violations.any(
          (FieldViolation v) =>
              v.path == '/complete' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad3.getOrThrow(), throwsStateError);
      final bad4Wire = Map<String, Object?>.of(validWire);
      bad4Wire['shards'] = Object();
      final bad4 = CertificationEvidence.fromWire(bad4Wire);
      expect(bad4.isOk, isFalse);
      expect(bad4, isA<BoundaryErr<CertificationEvidence>>());
      expect(
        (bad4 as BoundaryErr<CertificationEvidence>).violations.any(
          (FieldViolation v) =>
              v.path == '/shards' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad4.getOrThrow(), throwsStateError);
      final bad5Wire = Map<String, Object?>.of(validWire);
      bad5Wire['expectedShards'] = Object();
      final bad5 = CertificationEvidence.fromWire(bad5Wire);
      expect(bad5.isOk, isFalse);
      expect(bad5, isA<BoundaryErr<CertificationEvidence>>());
      expect(
        (bad5 as BoundaryErr<CertificationEvidence>).violations.any(
          (FieldViolation v) =>
              v.path == '/expectedShards' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad5.getOrThrow(), throwsStateError);
      final bad6Wire = Map<String, Object?>.of(validWire);
      bad6Wire['killRate'] = Object();
      final bad6 = CertificationEvidence.fromWire(bad6Wire);
      expect(bad6.isOk, isFalse);
      expect(bad6, isA<BoundaryErr<CertificationEvidence>>());
      expect(
        (bad6 as BoundaryErr<CertificationEvidence>).violations.any(
          (FieldViolation v) =>
              v.path == '/killRate' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad6.getOrThrow(), throwsStateError);
      final bad7Wire = Map<String, Object?>.of(validWire);
      bad7Wire['completedAt'] = Object();
      final bad7 = CertificationEvidence.fromWire(bad7Wire);
      expect(bad7.isOk, isFalse);
      expect(bad7, isA<BoundaryErr<CertificationEvidence>>());
      expect(
        (bad7 as BoundaryErr<CertificationEvidence>).violations.any(
          (FieldViolation v) =>
              v.path == '/completedAt' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad7.getOrThrow(), throwsStateError);
      final omittedNullable_7Wire = Map<String, Object?>.of(validWire);
      omittedNullable_7Wire.remove('completedAt');
      final omittedNullable_7 = CertificationEvidence.fromWire(
        omittedNullable_7Wire,
      );
      expect(omittedNullable_7.isOk, isTrue);
      expect(omittedNullable_7.valueOrNull?.completedAt, isNull);
      final nullNullable_7Wire = Map<String, Object?>.of(validWire);
      nullNullable_7Wire['completedAt'] = null;
      final nullNullable_7 = CertificationEvidence.fromWire(nullNullable_7Wire);
      expect(nullNullable_7.isOk, isTrue);
      expect(nullNullable_7.valueOrNull?.completedAt, isNull);
    });
    test('describes every field with its own wire key and pointer', () {
      expect(CertificationEvidenceFields.head.name, equals('head'));
      expect(CertificationEvidenceFields.head.jsonKey, equals('head'));
      expect(CertificationEvidenceFields.head.pointer, equals('/head'));
      expect(CertificationEvidenceFields.scope.name, equals('scope'));
      expect(CertificationEvidenceFields.scope.jsonKey, equals('scope'));
      expect(CertificationEvidenceFields.scope.pointer, equals('/scope'));
      expect(CertificationEvidenceFields.conclusion.name, equals('conclusion'));
      expect(
        CertificationEvidenceFields.conclusion.jsonKey,
        equals('conclusion'),
      );
      expect(
        CertificationEvidenceFields.conclusion.pointer,
        equals('/conclusion'),
      );
      expect(CertificationEvidenceFields.complete.name, equals('complete'));
      expect(CertificationEvidenceFields.complete.jsonKey, equals('complete'));
      expect(CertificationEvidenceFields.complete.pointer, equals('/complete'));
      expect(CertificationEvidenceFields.shards.name, equals('shards'));
      expect(CertificationEvidenceFields.shards.jsonKey, equals('shards'));
      expect(CertificationEvidenceFields.shards.pointer, equals('/shards'));
      expect(
        CertificationEvidenceFields.expectedShards.name,
        equals('expectedShards'),
      );
      expect(
        CertificationEvidenceFields.expectedShards.jsonKey,
        equals('expectedShards'),
      );
      expect(
        CertificationEvidenceFields.expectedShards.pointer,
        equals('/expectedShards'),
      );
      expect(CertificationEvidenceFields.killRate.name, equals('killRate'));
      expect(CertificationEvidenceFields.killRate.jsonKey, equals('killRate'));
      expect(CertificationEvidenceFields.killRate.pointer, equals('/killRate'));
      expect(
        CertificationEvidenceFields.completedAt.name,
        equals('completedAt'),
      );
      expect(
        CertificationEvidenceFields.completedAt.jsonKey,
        equals('completedAt'),
      );
      expect(
        CertificationEvidenceFields.completedAt.pointer,
        equals('/completedAt'),
      );
      expect(CertificationEvidenceFields.all.length, 8);
      expect(CertificationEvidenceFields.all.first.name, equals('head'));
      expect(
        CertificationEvidenceFields.all.map((f) => f.name).toSet(),
        equals(<String>{
          'head',
          'scope',
          'conclusion',
          'complete',
          'shards',
          'expectedShards',
          'killRate',
          'completedAt',
        }),
      );
    });
    test('seeds deterministic, list-agreeing mock fixtures', () {
      final seededOnce = CertificationEvidenceMockData.single(seed: 3);
      expect(seededOnce, equals(CertificationEvidenceMockData.single(seed: 3)));
      final seededList = CertificationEvidenceMockData.list(count: 4);
      expect(seededList.length, 4);
      expect(
        seededList.elementAt(0),
        equals(CertificationEvidenceMockData.single(seed: 0)),
      );
      expect(
        seededList.elementAt(1),
        equals(CertificationEvidenceMockData.single(seed: 1)),
      );
      expect(
        seededList.elementAt(2),
        equals(CertificationEvidenceMockData.single(seed: 2)),
      );
      expect(
        seededList.elementAt(3),
        equals(CertificationEvidenceMockData.single(seed: 3)),
      );
      expect(
        CertificationEvidenceMockData.single(seed: 3),
        isNot(equals(CertificationEvidenceMockData.single(seed: 9))),
      );
    });
  });
  group('CertificationDecision generated contract', () {
    test('round-trips, compares structurally, and renders every field', () {
      final baseline = CertificationDecision.fromTrusted(
        run: true,
        reason: 'reason-alpha-1',
      );
      final clone = CertificationDecision.fromTrusted(
        run: true,
        reason: 'reason-alpha-1',
      );
      expect(baseline, equals(clone));
      expect(clone, equals(baseline));
      expect(baseline.hashCode, equals(clone.hashCode));
      expect(baseline, isNot(equals(Object())));
      expect(baseline.copyWith(), equals(baseline));
      final wire = baseline.toWire();
      final decoded = CertificationDecision.fromWire(
        Map<String, Object?>.of(wire),
      );
      expect(decoded.isOk, isTrue);
      expect(decoded.valueOrNull, equals(baseline));
      expect(decoded.getOrThrow().hashCode, equals(baseline.hashCode));
      final trusted = CertificationDecision.fromTrusted(
        run: true,
        reason: 'reason-alpha-0',
      );
      expect(trusted, isA<CertificationDecision>());
      final rendered = baseline.toString();
      expect(rendered, contains('CertificationDecision'));
      expect(rendered, contains('run'));
      expect(rendered, contains('reason'));
      expect(rendered, contains('evidence'));
    });
    test('resolves every declared JSON pointer', () {
      final lensRun = CertificationDecision.resolvePath('/run');
      expect(lensRun, isNotNull);
      expect(lensRun!.path, equals('/run'));
      final lensReason = CertificationDecision.resolvePath('/reason');
      expect(lensReason, isNotNull);
      expect(lensReason!.path, equals('/reason'));
      final lensEvidence = CertificationDecision.resolvePath('/evidence');
      expect(lensEvidence, isNotNull);
      expect(lensEvidence!.path, equals('/evidence'));
      final lensEvidenceHead = CertificationDecision.resolvePath(
        '/evidence/head',
      );
      expect(lensEvidenceHead, isNotNull);
      expect(lensEvidenceHead!.path, equals('/evidence/head'));
      final lensEvidenceScope = CertificationDecision.resolvePath(
        '/evidence/scope',
      );
      expect(lensEvidenceScope, isNotNull);
      expect(lensEvidenceScope!.path, equals('/evidence/scope'));
      final lensEvidenceConclusion = CertificationDecision.resolvePath(
        '/evidence/conclusion',
      );
      expect(lensEvidenceConclusion, isNotNull);
      expect(lensEvidenceConclusion!.path, equals('/evidence/conclusion'));
      final lensEvidenceComplete = CertificationDecision.resolvePath(
        '/evidence/complete',
      );
      expect(lensEvidenceComplete, isNotNull);
      expect(lensEvidenceComplete!.path, equals('/evidence/complete'));
      final lensEvidenceShards = CertificationDecision.resolvePath(
        '/evidence/shards',
      );
      expect(lensEvidenceShards, isNotNull);
      expect(lensEvidenceShards!.path, equals('/evidence/shards'));
      final lensEvidenceExpectedShards = CertificationDecision.resolvePath(
        '/evidence/expectedShards',
      );
      expect(lensEvidenceExpectedShards, isNotNull);
      expect(
        lensEvidenceExpectedShards!.path,
        equals('/evidence/expectedShards'),
      );
      final lensEvidenceKillRate = CertificationDecision.resolvePath(
        '/evidence/killRate',
      );
      expect(lensEvidenceKillRate, isNotNull);
      expect(lensEvidenceKillRate!.path, equals('/evidence/killRate'));
      final lensEvidenceCompletedAt = CertificationDecision.resolvePath(
        '/evidence/completedAt',
      );
      expect(lensEvidenceCompletedAt, isNotNull);
      expect(lensEvidenceCompletedAt!.path, equals('/evidence/completedAt'));
    });
    test('isolates every field in ==, hashCode and copyWith', () {
      final baseline = CertificationDecision.fromTrusted(
        run: true,
        reason: 'reason-alpha-1',
      );
      final updated0 = baseline.copyWith(run: false);
      expect(updated0.run, equals(false));
      expect(updated0, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated0)));
      expect(updated0 != baseline, isTrue);
      expect(baseline != updated0, isTrue);
      expect(updated0.hashCode, isNot(equals(baseline.hashCode)));
      final updated1 = baseline.copyWith(reason: 'reason-beta-2');
      expect(updated1.reason, equals('reason-beta-2'));
      expect(updated1, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated1)));
      expect(updated1 != baseline, isTrue);
      expect(baseline != updated1, isTrue);
      expect(updated1.hashCode, isNot(equals(baseline.hashCode)));
      final updated2 = baseline.copyWith(
        evidence: CertificationEvidence.fromTrusted(
          head: 'head-beta-6',
          scope: 'scope-beta-7',
          conclusion: 'conclusion-beta-8',
          complete: false,
          shards: 209,
          expectedShards: 210,
          killRate: 211,
        ),
      );
      expect(
        updated2.evidence,
        equals(
          CertificationEvidence.fromTrusted(
            head: 'head-beta-6',
            scope: 'scope-beta-7',
            conclusion: 'conclusion-beta-8',
            complete: false,
            shards: 209,
            expectedShards: 210,
            killRate: 211,
          ),
        ),
      );
      expect(updated2, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated2)));
      expect(updated2 != baseline, isTrue);
      expect(baseline != updated2, isTrue);
      expect(updated2.hashCode, isNot(equals(baseline.hashCode)));
      final cleared2 = updated2.copyWith(evidence: null);
      expect(cleared2.evidence, isNull);
      expect(cleared2 != updated2, isTrue);
      expect(cleared2, isNot(equals(updated2)));
    });
    test('names the offending pointer on a bad wire field', () {
      final baseline = CertificationDecision.fromTrusted(
        run: true,
        reason: 'reason-alpha-1',
      );
      final validWire = baseline.toWire();
      final bad0Wire = Map<String, Object?>.of(validWire);
      bad0Wire['run'] = Object();
      final bad0 = CertificationDecision.fromWire(bad0Wire);
      expect(bad0.isOk, isFalse);
      expect(bad0, isA<BoundaryErr<CertificationDecision>>());
      expect(
        (bad0 as BoundaryErr<CertificationDecision>).violations.any(
          (FieldViolation v) =>
              v.path == '/run' && v.expected.isNotEmpty && v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad0.getOrThrow(), throwsStateError);
      final bad1Wire = Map<String, Object?>.of(validWire);
      bad1Wire['reason'] = Object();
      final bad1 = CertificationDecision.fromWire(bad1Wire);
      expect(bad1.isOk, isFalse);
      expect(bad1, isA<BoundaryErr<CertificationDecision>>());
      expect(
        (bad1 as BoundaryErr<CertificationDecision>).violations.any(
          (FieldViolation v) =>
              v.path == '/reason' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad1.getOrThrow(), throwsStateError);
      final bad2Wire = Map<String, Object?>.of(validWire);
      bad2Wire['evidence'] = Object();
      final bad2 = CertificationDecision.fromWire(bad2Wire);
      expect(bad2.isOk, isFalse);
      expect(bad2, isA<BoundaryErr<CertificationDecision>>());
      expect(
        (bad2 as BoundaryErr<CertificationDecision>).violations.any(
          (FieldViolation v) =>
              v.path == '/evidence' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad2.getOrThrow(), throwsStateError);
      final omittedNullable_2Wire = Map<String, Object?>.of(validWire);
      omittedNullable_2Wire.remove('evidence');
      final omittedNullable_2 = CertificationDecision.fromWire(
        omittedNullable_2Wire,
      );
      expect(omittedNullable_2.isOk, isTrue);
      expect(omittedNullable_2.valueOrNull?.evidence, isNull);
      final nullNullable_2Wire = Map<String, Object?>.of(validWire);
      nullNullable_2Wire['evidence'] = null;
      final nullNullable_2 = CertificationDecision.fromWire(nullNullable_2Wire);
      expect(nullNullable_2.isOk, isTrue);
      expect(nullNullable_2.valueOrNull?.evidence, isNull);
    });
    test('describes every field with its own wire key and pointer', () {
      expect(CertificationDecisionFields.run.name, equals('run'));
      expect(CertificationDecisionFields.run.jsonKey, equals('run'));
      expect(CertificationDecisionFields.run.pointer, equals('/run'));
      expect(CertificationDecisionFields.reason.name, equals('reason'));
      expect(CertificationDecisionFields.reason.jsonKey, equals('reason'));
      expect(CertificationDecisionFields.reason.pointer, equals('/reason'));
      expect(CertificationDecisionFields.evidence.name, equals('evidence'));
      expect(CertificationDecisionFields.evidence.jsonKey, equals('evidence'));
      expect(CertificationDecisionFields.evidence.pointer, equals('/evidence'));
      expect(CertificationDecisionFields.all.length, 3);
      expect(CertificationDecisionFields.all.first.name, equals('run'));
      expect(
        CertificationDecisionFields.all.map((f) => f.name).toSet(),
        equals(<String>{'run', 'reason', 'evidence'}),
      );
    });
    test('seeds deterministic, list-agreeing mock fixtures', () {
      final seededOnce = CertificationDecisionMockData.single(seed: 3);
      expect(seededOnce, equals(CertificationDecisionMockData.single(seed: 3)));
      final seededList = CertificationDecisionMockData.list(count: 4);
      expect(seededList.length, 4);
      expect(
        seededList.elementAt(0),
        equals(CertificationDecisionMockData.single(seed: 0)),
      );
      expect(
        seededList.elementAt(1),
        equals(CertificationDecisionMockData.single(seed: 1)),
      );
      expect(
        seededList.elementAt(2),
        equals(CertificationDecisionMockData.single(seed: 2)),
      );
      expect(
        seededList.elementAt(3),
        equals(CertificationDecisionMockData.single(seed: 3)),
      );
      expect(
        CertificationDecisionMockData.single(seed: 3),
        isNot(equals(CertificationDecisionMockData.single(seed: 9))),
      );
    });
  });
}
