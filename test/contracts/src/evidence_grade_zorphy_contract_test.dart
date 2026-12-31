// GENERATED CONTRACT TEST - DO NOT MODIFY BY HAND.
// Kills ==, !=, hashCode, copyWith, toWire/fromWire BoundaryErr and resolvePath mutants in the generated part.

import 'package:test/test.dart';
import 'package:zorphy_annotation/zorphy_annotation.dart';
import 'package:zuraffa_mutation_gate/src/evidence_grade.dart';

void main() {
  group('EvidenceGrade generated contract', () {
    test('round-trips, compares structurally, and renders every field', () {
      final baseline = EvidenceGrade.fromTrusted(
        passed: true,
        total: 101,
        killed: 102,
        undetected: 103,
        blocked: 104,
      );
      final clone = EvidenceGrade.fromTrusted(
        passed: true,
        total: 101,
        killed: 102,
        undetected: 103,
        blocked: 104,
      );
      expect(baseline, equals(clone));
      expect(clone, equals(baseline));
      expect(baseline.hashCode, equals(clone.hashCode));
      expect(baseline, isNot(equals(Object())));
      expect(baseline.copyWith(), equals(baseline));
      final wire = baseline.toWire();
      final decoded = EvidenceGrade.fromWire(Map<String, Object?>.of(wire));
      expect(decoded.isOk, isTrue);
      expect(decoded.valueOrNull, equals(baseline));
      expect(decoded.getOrThrow().hashCode, equals(baseline.hashCode));
      final trusted = EvidenceGrade.fromTrusted(
        passed: true,
        total: 100,
        killed: 100,
        undetected: 100,
        blocked: 100,
      );
      expect(trusted, isA<EvidenceGrade>());
      final rendered = baseline.toString();
      expect(rendered, contains('EvidenceGrade'));
      expect(rendered, contains('passed'));
      expect(rendered, contains('total'));
      expect(rendered, contains('killed'));
      expect(rendered, contains('undetected'));
      expect(rendered, contains('blocked'));
    });
    test('resolves every declared JSON pointer', () {
      final lensPassed = EvidenceGrade.resolvePath('/passed');
      expect(lensPassed, isNotNull);
      expect(lensPassed!.path, equals('/passed'));
      final lensTotal = EvidenceGrade.resolvePath('/total');
      expect(lensTotal, isNotNull);
      expect(lensTotal!.path, equals('/total'));
      final lensKilled = EvidenceGrade.resolvePath('/killed');
      expect(lensKilled, isNotNull);
      expect(lensKilled!.path, equals('/killed'));
      final lensUndetected = EvidenceGrade.resolvePath('/undetected');
      expect(lensUndetected, isNotNull);
      expect(lensUndetected!.path, equals('/undetected'));
      final lensBlocked = EvidenceGrade.resolvePath('/blocked');
      expect(lensBlocked, isNotNull);
      expect(lensBlocked!.path, equals('/blocked'));
    });
    test('isolates every field in ==, hashCode and copyWith', () {
      final baseline = EvidenceGrade.fromTrusted(
        passed: true,
        total: 101,
        killed: 102,
        undetected: 103,
        blocked: 104,
      );
      final updated0 = baseline.copyWith(passed: false);
      expect(updated0.passed, equals(false));
      expect(updated0, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated0)));
      expect(updated0 != baseline, isTrue);
      expect(baseline != updated0, isTrue);
      expect(updated0.hashCode, isNot(equals(baseline.hashCode)));
      final updated1 = baseline.copyWith(total: 201);
      expect(updated1.total, equals(201));
      expect(updated1, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated1)));
      expect(updated1 != baseline, isTrue);
      expect(baseline != updated1, isTrue);
      expect(updated1.hashCode, isNot(equals(baseline.hashCode)));
      final updated2 = baseline.copyWith(killed: 202);
      expect(updated2.killed, equals(202));
      expect(updated2, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated2)));
      expect(updated2 != baseline, isTrue);
      expect(baseline != updated2, isTrue);
      expect(updated2.hashCode, isNot(equals(baseline.hashCode)));
      final updated3 = baseline.copyWith(undetected: 203);
      expect(updated3.undetected, equals(203));
      expect(updated3, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated3)));
      expect(updated3 != baseline, isTrue);
      expect(baseline != updated3, isTrue);
      expect(updated3.hashCode, isNot(equals(baseline.hashCode)));
      final updated4 = baseline.copyWith(blocked: 204);
      expect(updated4.blocked, equals(204));
      expect(updated4, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated4)));
      expect(updated4 != baseline, isTrue);
      expect(baseline != updated4, isTrue);
      expect(updated4.hashCode, isNot(equals(baseline.hashCode)));
    });
    test('names the offending pointer on a bad wire field', () {
      final baseline = EvidenceGrade.fromTrusted(
        passed: true,
        total: 101,
        killed: 102,
        undetected: 103,
        blocked: 104,
      );
      final validWire = baseline.toWire();
      final bad0Wire = Map<String, Object?>.of(validWire);
      bad0Wire['passed'] = Object();
      final bad0 = EvidenceGrade.fromWire(bad0Wire);
      expect(bad0.isOk, isFalse);
      expect(bad0, isA<BoundaryErr<EvidenceGrade>>());
      expect(
        (bad0 as BoundaryErr<EvidenceGrade>).violations.any(
          (FieldViolation v) =>
              v.path == '/passed' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad0.getOrThrow(), throwsStateError);
      final bad1Wire = Map<String, Object?>.of(validWire);
      bad1Wire['total'] = Object();
      final bad1 = EvidenceGrade.fromWire(bad1Wire);
      expect(bad1.isOk, isFalse);
      expect(bad1, isA<BoundaryErr<EvidenceGrade>>());
      expect(
        (bad1 as BoundaryErr<EvidenceGrade>).violations.any(
          (FieldViolation v) =>
              v.path == '/total' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad1.getOrThrow(), throwsStateError);
      final bad2Wire = Map<String, Object?>.of(validWire);
      bad2Wire['killed'] = Object();
      final bad2 = EvidenceGrade.fromWire(bad2Wire);
      expect(bad2.isOk, isFalse);
      expect(bad2, isA<BoundaryErr<EvidenceGrade>>());
      expect(
        (bad2 as BoundaryErr<EvidenceGrade>).violations.any(
          (FieldViolation v) =>
              v.path == '/killed' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad2.getOrThrow(), throwsStateError);
      final bad3Wire = Map<String, Object?>.of(validWire);
      bad3Wire['undetected'] = Object();
      final bad3 = EvidenceGrade.fromWire(bad3Wire);
      expect(bad3.isOk, isFalse);
      expect(bad3, isA<BoundaryErr<EvidenceGrade>>());
      expect(
        (bad3 as BoundaryErr<EvidenceGrade>).violations.any(
          (FieldViolation v) =>
              v.path == '/undetected' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad3.getOrThrow(), throwsStateError);
      final bad4Wire = Map<String, Object?>.of(validWire);
      bad4Wire['blocked'] = Object();
      final bad4 = EvidenceGrade.fromWire(bad4Wire);
      expect(bad4.isOk, isFalse);
      expect(bad4, isA<BoundaryErr<EvidenceGrade>>());
      expect(
        (bad4 as BoundaryErr<EvidenceGrade>).violations.any(
          (FieldViolation v) =>
              v.path == '/blocked' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad4.getOrThrow(), throwsStateError);
    });
    test('describes every field with its own wire key and pointer', () {
      expect(EvidenceGradeFields.passed.name, equals('passed'));
      expect(EvidenceGradeFields.passed.jsonKey, equals('passed'));
      expect(EvidenceGradeFields.passed.pointer, equals('/passed'));
      expect(EvidenceGradeFields.total.name, equals('total'));
      expect(EvidenceGradeFields.total.jsonKey, equals('total'));
      expect(EvidenceGradeFields.total.pointer, equals('/total'));
      expect(EvidenceGradeFields.killed.name, equals('killed'));
      expect(EvidenceGradeFields.killed.jsonKey, equals('killed'));
      expect(EvidenceGradeFields.killed.pointer, equals('/killed'));
      expect(EvidenceGradeFields.undetected.name, equals('undetected'));
      expect(EvidenceGradeFields.undetected.jsonKey, equals('undetected'));
      expect(EvidenceGradeFields.undetected.pointer, equals('/undetected'));
      expect(EvidenceGradeFields.blocked.name, equals('blocked'));
      expect(EvidenceGradeFields.blocked.jsonKey, equals('blocked'));
      expect(EvidenceGradeFields.blocked.pointer, equals('/blocked'));
      expect(EvidenceGradeFields.all.length, 5);
      expect(EvidenceGradeFields.all.first.name, equals('passed'));
      expect(
        EvidenceGradeFields.all.map((f) => f.name).toSet(),
        equals(<String>{'passed', 'total', 'killed', 'undetected', 'blocked'}),
      );
    });
    test('seeds deterministic, list-agreeing mock fixtures', () {
      final seededOnce = EvidenceGradeMockData.single(seed: 3);
      expect(seededOnce, equals(EvidenceGradeMockData.single(seed: 3)));
      final seededList = EvidenceGradeMockData.list(count: 4);
      expect(seededList.length, 4);
      expect(
        seededList.elementAt(0),
        equals(EvidenceGradeMockData.single(seed: 0)),
      );
      expect(
        seededList.elementAt(1),
        equals(EvidenceGradeMockData.single(seed: 1)),
      );
      expect(
        seededList.elementAt(2),
        equals(EvidenceGradeMockData.single(seed: 2)),
      );
      expect(
        seededList.elementAt(3),
        equals(EvidenceGradeMockData.single(seed: 3)),
      );
      expect(
        EvidenceGradeMockData.single(seed: 3),
        isNot(equals(EvidenceGradeMockData.single(seed: 9))),
      );
    });
  });
}
