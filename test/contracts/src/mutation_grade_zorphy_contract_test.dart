// GENERATED CONTRACT TEST - DO NOT MODIFY BY HAND.
// Kills ==, !=, hashCode, copyWith, toWire/fromWire BoundaryErr and resolvePath mutants in the generated part.

import 'package:test/test.dart';
import 'package:zorphy_annotation/zorphy_annotation.dart';
import 'package:zuraffa_mutation_gate/src/mutation_grade.dart';

void main() {
  group('MutantResult generated contract', () {
    test('round-trips, compares structurally, and renders every field', () {
      final baseline = MutantResult.fromTrusted(
        file: 'file-alpha-0',
        mutator: 'mutator-alpha-1',
        killed: true,
        excluded: true,
        detail: 'detail-alpha-5',
        blocked: true,
      );
      final clone = MutantResult.fromTrusted(
        file: 'file-alpha-0',
        mutator: 'mutator-alpha-1',
        killed: true,
        excluded: true,
        detail: 'detail-alpha-5',
        blocked: true,
      );
      expect(baseline, equals(clone));
      expect(clone, equals(baseline));
      expect(baseline.hashCode, equals(clone.hashCode));
      expect(baseline, isNot(equals(Object())));
      expect(baseline.copyWith(), equals(baseline));
      final wire = baseline.toWire();
      final decoded = MutantResult.fromWire(Map<String, Object?>.of(wire));
      expect(decoded.isOk, isTrue);
      expect(decoded.valueOrNull, equals(baseline));
      expect(decoded.getOrThrow().hashCode, equals(baseline.hashCode));
      final trusted = MutantResult.fromTrusted(
        file: 'file-alpha-0',
        mutator: 'mutator-alpha-0',
        killed: true,
        excluded: true,
        detail: 'detail-alpha-0',
        blocked: true,
      );
      expect(trusted, isA<MutantResult>());
      final rendered = baseline.toString();
      expect(rendered, contains('MutantResult'));
      expect(rendered, contains('file'));
      expect(rendered, contains('mutator'));
      expect(rendered, contains('line'));
      expect(rendered, contains('killed'));
      expect(rendered, contains('excluded'));
      expect(rendered, contains('detail'));
      expect(rendered, contains('blocked'));
    });
    test('resolves every declared JSON pointer', () {
      final lensFile = MutantResult.resolvePath('/file');
      expect(lensFile, isNotNull);
      expect(lensFile!.path, equals('/file'));
      final lensMutator = MutantResult.resolvePath('/mutator');
      expect(lensMutator, isNotNull);
      expect(lensMutator!.path, equals('/mutator'));
      final lensLine = MutantResult.resolvePath('/line');
      expect(lensLine, isNotNull);
      expect(lensLine!.path, equals('/line'));
      final lensKilled = MutantResult.resolvePath('/killed');
      expect(lensKilled, isNotNull);
      expect(lensKilled!.path, equals('/killed'));
      final lensExcluded = MutantResult.resolvePath('/excluded');
      expect(lensExcluded, isNotNull);
      expect(lensExcluded!.path, equals('/excluded'));
      final lensDetail = MutantResult.resolvePath('/detail');
      expect(lensDetail, isNotNull);
      expect(lensDetail!.path, equals('/detail'));
      final lensBlocked = MutantResult.resolvePath('/blocked');
      expect(lensBlocked, isNotNull);
      expect(lensBlocked!.path, equals('/blocked'));
    });
    test('isolates every field in ==, hashCode and copyWith', () {
      final baseline = MutantResult.fromTrusted(
        file: 'file-alpha-0',
        mutator: 'mutator-alpha-1',
        killed: true,
        excluded: true,
        detail: 'detail-alpha-5',
        blocked: true,
      );
      final updated0 = baseline.copyWith(file: 'file-beta-1');
      expect(updated0.file, equals('file-beta-1'));
      expect(updated0, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated0)));
      expect(updated0 != baseline, isTrue);
      expect(baseline != updated0, isTrue);
      expect(updated0.hashCode, isNot(equals(baseline.hashCode)));
      final updated1 = baseline.copyWith(mutator: 'mutator-beta-2');
      expect(updated1.mutator, equals('mutator-beta-2'));
      expect(updated1, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated1)));
      expect(updated1 != baseline, isTrue);
      expect(baseline != updated1, isTrue);
      expect(updated1.hashCode, isNot(equals(baseline.hashCode)));
      final updated2 = baseline.copyWith(line: 202);
      expect(updated2.line, equals(202));
      expect(updated2, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated2)));
      expect(updated2 != baseline, isTrue);
      expect(baseline != updated2, isTrue);
      expect(updated2.hashCode, isNot(equals(baseline.hashCode)));
      final cleared2 = updated2.copyWith(line: null);
      expect(cleared2.line, isNull);
      expect(cleared2 != updated2, isTrue);
      expect(cleared2, isNot(equals(updated2)));
      final updated3 = baseline.copyWith(killed: false);
      expect(updated3.killed, equals(false));
      expect(updated3, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated3)));
      expect(updated3 != baseline, isTrue);
      expect(baseline != updated3, isTrue);
      expect(updated3.hashCode, isNot(equals(baseline.hashCode)));
      final updated4 = baseline.copyWith(excluded: false);
      expect(updated4.excluded, equals(false));
      expect(updated4, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated4)));
      expect(updated4 != baseline, isTrue);
      expect(baseline != updated4, isTrue);
      expect(updated4.hashCode, isNot(equals(baseline.hashCode)));
      final updated5 = baseline.copyWith(detail: 'detail-beta-6');
      expect(updated5.detail, equals('detail-beta-6'));
      expect(updated5, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated5)));
      expect(updated5 != baseline, isTrue);
      expect(baseline != updated5, isTrue);
      expect(updated5.hashCode, isNot(equals(baseline.hashCode)));
      final updated6 = baseline.copyWith(blocked: false);
      expect(updated6.blocked, equals(false));
      expect(updated6, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated6)));
      expect(updated6 != baseline, isTrue);
      expect(baseline != updated6, isTrue);
      expect(updated6.hashCode, isNot(equals(baseline.hashCode)));
    });
    test('names the offending pointer on a bad wire field', () {
      final baseline = MutantResult.fromTrusted(
        file: 'file-alpha-0',
        mutator: 'mutator-alpha-1',
        killed: true,
        excluded: true,
        detail: 'detail-alpha-5',
        blocked: true,
      );
      final validWire = baseline.toWire();
      final bad0Wire = Map<String, Object?>.of(validWire);
      bad0Wire['file'] = Object();
      final bad0 = MutantResult.fromWire(bad0Wire);
      expect(bad0.isOk, isFalse);
      expect(bad0, isA<BoundaryErr<MutantResult>>());
      expect(
        (bad0 as BoundaryErr<MutantResult>).violations.any(
          (FieldViolation v) =>
              v.path == '/file' && v.expected.isNotEmpty && v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad0.getOrThrow(), throwsStateError);
      final bad1Wire = Map<String, Object?>.of(validWire);
      bad1Wire['mutator'] = Object();
      final bad1 = MutantResult.fromWire(bad1Wire);
      expect(bad1.isOk, isFalse);
      expect(bad1, isA<BoundaryErr<MutantResult>>());
      expect(
        (bad1 as BoundaryErr<MutantResult>).violations.any(
          (FieldViolation v) =>
              v.path == '/mutator' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad1.getOrThrow(), throwsStateError);
      final bad2Wire = Map<String, Object?>.of(validWire);
      bad2Wire['line'] = Object();
      final bad2 = MutantResult.fromWire(bad2Wire);
      expect(bad2.isOk, isFalse);
      expect(bad2, isA<BoundaryErr<MutantResult>>());
      expect(
        (bad2 as BoundaryErr<MutantResult>).violations.any(
          (FieldViolation v) =>
              v.path == '/line' && v.expected.isNotEmpty && v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad2.getOrThrow(), throwsStateError);
      final omittedNullable_2Wire = Map<String, Object?>.of(validWire);
      omittedNullable_2Wire.remove('line');
      final omittedNullable_2 = MutantResult.fromWire(omittedNullable_2Wire);
      expect(omittedNullable_2.isOk, isTrue);
      expect(omittedNullable_2.valueOrNull?.line, isNull);
      final nullNullable_2Wire = Map<String, Object?>.of(validWire);
      nullNullable_2Wire['line'] = null;
      final nullNullable_2 = MutantResult.fromWire(nullNullable_2Wire);
      expect(nullNullable_2.isOk, isTrue);
      expect(nullNullable_2.valueOrNull?.line, isNull);
      final bad3Wire = Map<String, Object?>.of(validWire);
      bad3Wire['killed'] = Object();
      final bad3 = MutantResult.fromWire(bad3Wire);
      expect(bad3.isOk, isFalse);
      expect(bad3, isA<BoundaryErr<MutantResult>>());
      expect(
        (bad3 as BoundaryErr<MutantResult>).violations.any(
          (FieldViolation v) =>
              v.path == '/killed' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad3.getOrThrow(), throwsStateError);
      final bad4Wire = Map<String, Object?>.of(validWire);
      bad4Wire['excluded'] = Object();
      final bad4 = MutantResult.fromWire(bad4Wire);
      expect(bad4.isOk, isFalse);
      expect(bad4, isA<BoundaryErr<MutantResult>>());
      expect(
        (bad4 as BoundaryErr<MutantResult>).violations.any(
          (FieldViolation v) =>
              v.path == '/excluded' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad4.getOrThrow(), throwsStateError);
      final bad5Wire = Map<String, Object?>.of(validWire);
      bad5Wire['detail'] = Object();
      final bad5 = MutantResult.fromWire(bad5Wire);
      expect(bad5.isOk, isFalse);
      expect(bad5, isA<BoundaryErr<MutantResult>>());
      expect(
        (bad5 as BoundaryErr<MutantResult>).violations.any(
          (FieldViolation v) =>
              v.path == '/detail' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad5.getOrThrow(), throwsStateError);
      final bad6Wire = Map<String, Object?>.of(validWire);
      bad6Wire['blocked'] = Object();
      final bad6 = MutantResult.fromWire(bad6Wire);
      expect(bad6.isOk, isFalse);
      expect(bad6, isA<BoundaryErr<MutantResult>>());
      expect(
        (bad6 as BoundaryErr<MutantResult>).violations.any(
          (FieldViolation v) =>
              v.path == '/blocked' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad6.getOrThrow(), throwsStateError);
    });
    test('describes every field with its own wire key and pointer', () {
      expect(MutantResultFields.file.name, equals('file'));
      expect(MutantResultFields.file.jsonKey, equals('file'));
      expect(MutantResultFields.file.pointer, equals('/file'));
      expect(MutantResultFields.mutator.name, equals('mutator'));
      expect(MutantResultFields.mutator.jsonKey, equals('mutator'));
      expect(MutantResultFields.mutator.pointer, equals('/mutator'));
      expect(MutantResultFields.line.name, equals('line'));
      expect(MutantResultFields.line.jsonKey, equals('line'));
      expect(MutantResultFields.line.pointer, equals('/line'));
      expect(MutantResultFields.killed.name, equals('killed'));
      expect(MutantResultFields.killed.jsonKey, equals('killed'));
      expect(MutantResultFields.killed.pointer, equals('/killed'));
      expect(MutantResultFields.excluded.name, equals('excluded'));
      expect(MutantResultFields.excluded.jsonKey, equals('excluded'));
      expect(MutantResultFields.excluded.pointer, equals('/excluded'));
      expect(MutantResultFields.detail.name, equals('detail'));
      expect(MutantResultFields.detail.jsonKey, equals('detail'));
      expect(MutantResultFields.detail.pointer, equals('/detail'));
      expect(MutantResultFields.blocked.name, equals('blocked'));
      expect(MutantResultFields.blocked.jsonKey, equals('blocked'));
      expect(MutantResultFields.blocked.pointer, equals('/blocked'));
      expect(MutantResultFields.all.length, 7);
      expect(MutantResultFields.all.first.name, equals('file'));
      expect(
        MutantResultFields.all.map((f) => f.name).toSet(),
        equals(<String>{
          'file',
          'mutator',
          'line',
          'killed',
          'excluded',
          'detail',
          'blocked',
        }),
      );
    });
    test('seeds deterministic, list-agreeing mock fixtures', () {
      final seededOnce = MutantResultMockData.single(seed: 3);
      expect(seededOnce, equals(MutantResultMockData.single(seed: 3)));
      final seededList = MutantResultMockData.list(count: 4);
      expect(seededList.length, 4);
      expect(
        seededList.elementAt(0),
        equals(MutantResultMockData.single(seed: 0)),
      );
      expect(
        seededList.elementAt(1),
        equals(MutantResultMockData.single(seed: 1)),
      );
      expect(
        seededList.elementAt(2),
        equals(MutantResultMockData.single(seed: 2)),
      );
      expect(
        seededList.elementAt(3),
        equals(MutantResultMockData.single(seed: 3)),
      );
      expect(
        MutantResultMockData.single(seed: 3),
        isNot(equals(MutantResultMockData.single(seed: 9))),
      );
    });
  });
  group('MutationGrade generated contract', () {
    test('round-trips, compares structurally, and renders every field', () {
      final baseline = MutationGrade.fromTrusted(
        mutants: <MutantResult>[
          MutantResult.fromTrusted(
            file: 'file-alpha-2',
            mutator: 'mutator-alpha-3',
            killed: true,
            excluded: true,
            detail: 'detail-alpha-7',
            blocked: true,
          ),
        ],
        zeroMutantFiles: <String>['zeroMutantFilesItem-alpha-2'],
      );
      final clone = MutationGrade.fromTrusted(
        mutants: <MutantResult>[
          MutantResult.fromTrusted(
            file: 'file-alpha-2',
            mutator: 'mutator-alpha-3',
            killed: true,
            excluded: true,
            detail: 'detail-alpha-7',
            blocked: true,
          ),
        ],
        zeroMutantFiles: <String>['zeroMutantFilesItem-alpha-2'],
      );
      expect(baseline, equals(clone));
      expect(clone, equals(baseline));
      expect(baseline.hashCode, equals(clone.hashCode));
      expect(baseline, isNot(equals(Object())));
      expect(baseline.copyWith(), equals(baseline));
      final wire = baseline.toWire();
      final decoded = MutationGrade.fromWire(Map<String, Object?>.of(wire));
      expect(decoded.isOk, isTrue);
      expect(decoded.valueOrNull, equals(baseline));
      expect(decoded.getOrThrow().hashCode, equals(baseline.hashCode));
      final trusted = MutationGrade.fromTrusted(
        mutants: <MutantResult>[
          MutantResult.fromTrusted(
            file: 'file-alpha-2',
            mutator: 'mutator-alpha-3',
            killed: true,
            excluded: true,
            detail: 'detail-alpha-7',
            blocked: true,
          ),
        ],
        zeroMutantFiles: <String>['zeroMutantFilesItem-alpha-1'],
      );
      expect(trusted, isA<MutationGrade>());
      final rendered = baseline.toString();
      expect(rendered, contains('MutationGrade'));
      expect(rendered, contains('mutants'));
      expect(rendered, contains('zeroMutantFiles'));
    });
    test('resolves every declared JSON pointer', () {
      final lensMutants = MutationGrade.resolvePath('/mutants');
      expect(lensMutants, isNotNull);
      expect(lensMutants!.path, equals('/mutants'));
      final lensZeroMutantFiles = MutationGrade.resolvePath('/zeroMutantFiles');
      expect(lensZeroMutantFiles, isNotNull);
      expect(lensZeroMutantFiles!.path, equals('/zeroMutantFiles'));
    });
    test('isolates every field in ==, hashCode and copyWith', () {
      final baseline = MutationGrade.fromTrusted(
        mutants: <MutantResult>[
          MutantResult.fromTrusted(
            file: 'file-alpha-2',
            mutator: 'mutator-alpha-3',
            killed: true,
            excluded: true,
            detail: 'detail-alpha-7',
            blocked: true,
          ),
        ],
        zeroMutantFiles: <String>['zeroMutantFilesItem-alpha-2'],
      );
      final updated0 = baseline.copyWith(
        mutants: <MutantResult>[
          MutantResult.fromTrusted(
            file: 'file-alpha-2',
            mutator: 'mutator-alpha-3',
            killed: true,
            excluded: true,
            detail: 'detail-alpha-7',
            blocked: true,
          ),
          MutantResult.fromTrusted(
            file: 'file-beta-5',
            mutator: 'mutator-beta-6',
            killed: false,
            excluded: false,
            detail: 'detail-beta-10',
            blocked: false,
          ),
        ],
      );
      expect(
        updated0.mutants,
        equals(<MutantResult>[
          MutantResult.fromTrusted(
            file: 'file-alpha-2',
            mutator: 'mutator-alpha-3',
            killed: true,
            excluded: true,
            detail: 'detail-alpha-7',
            blocked: true,
          ),
          MutantResult.fromTrusted(
            file: 'file-beta-5',
            mutator: 'mutator-beta-6',
            killed: false,
            excluded: false,
            detail: 'detail-beta-10',
            blocked: false,
          ),
        ]),
      );
      expect(updated0, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated0)));
      expect(updated0 != baseline, isTrue);
      expect(baseline != updated0, isTrue);
      expect(updated0.hashCode, isNot(equals(baseline.hashCode)));
      final updated1 = baseline.copyWith(
        zeroMutantFiles: <String>[
          'zeroMutantFilesItem-alpha-2',
          'zeroMutantFilesItem-beta-3',
        ],
      );
      expect(
        updated1.zeroMutantFiles,
        equals(<String>[
          'zeroMutantFilesItem-alpha-2',
          'zeroMutantFilesItem-beta-3',
        ]),
      );
      expect(updated1, isNot(equals(baseline)));
      expect(baseline, isNot(equals(updated1)));
      expect(updated1 != baseline, isTrue);
      expect(baseline != updated1, isTrue);
      expect(updated1.hashCode, isNot(equals(baseline.hashCode)));
    });
    test('names the offending pointer on a bad wire field', () {
      final baseline = MutationGrade.fromTrusted(
        mutants: <MutantResult>[
          MutantResult.fromTrusted(
            file: 'file-alpha-2',
            mutator: 'mutator-alpha-3',
            killed: true,
            excluded: true,
            detail: 'detail-alpha-7',
            blocked: true,
          ),
        ],
        zeroMutantFiles: <String>['zeroMutantFilesItem-alpha-2'],
      );
      final validWire = baseline.toWire();
      final bad0Wire = Map<String, Object?>.of(validWire);
      bad0Wire['mutants'] = Object();
      final bad0 = MutationGrade.fromWire(bad0Wire);
      expect(bad0.isOk, isFalse);
      expect(bad0, isA<BoundaryErr<MutationGrade>>());
      expect(
        (bad0 as BoundaryErr<MutationGrade>).violations.any(
          (FieldViolation v) =>
              v.path == '/mutants' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad0.getOrThrow(), throwsStateError);
      final bad1Wire = Map<String, Object?>.of(validWire);
      bad1Wire['zeroMutantFiles'] = Object();
      final bad1 = MutationGrade.fromWire(bad1Wire);
      expect(bad1.isOk, isFalse);
      expect(bad1, isA<BoundaryErr<MutationGrade>>());
      expect(
        (bad1 as BoundaryErr<MutationGrade>).violations.any(
          (FieldViolation v) =>
              v.path == '/zeroMutantFiles' &&
              v.expected.isNotEmpty &&
              v.actual.isNotEmpty,
        ),
        isTrue,
      );
      expect(() => bad1.getOrThrow(), throwsStateError);
    });
    test('describes every field with its own wire key and pointer', () {
      expect(MutationGradeFields.mutants.name, equals('mutants'));
      expect(MutationGradeFields.mutants.jsonKey, equals('mutants'));
      expect(MutationGradeFields.mutants.pointer, equals('/mutants'));
      expect(
        MutationGradeFields.zeroMutantFiles.name,
        equals('zeroMutantFiles'),
      );
      expect(
        MutationGradeFields.zeroMutantFiles.jsonKey,
        equals('zeroMutantFiles'),
      );
      expect(
        MutationGradeFields.zeroMutantFiles.pointer,
        equals('/zeroMutantFiles'),
      );
      expect(MutationGradeFields.all.length, 2);
      expect(MutationGradeFields.all.first.name, equals('mutants'));
      expect(
        MutationGradeFields.all.map((f) => f.name).toSet(),
        equals(<String>{'mutants', 'zeroMutantFiles'}),
      );
    });
    test('seeds deterministic, list-agreeing mock fixtures', () {
      final seededOnce = MutationGradeMockData.single(seed: 3);
      expect(seededOnce, equals(MutationGradeMockData.single(seed: 3)));
      final seededList = MutationGradeMockData.list(count: 4);
      expect(seededList.length, 4);
      expect(
        seededList.elementAt(0),
        equals(MutationGradeMockData.single(seed: 0)),
      );
      expect(
        seededList.elementAt(1),
        equals(MutationGradeMockData.single(seed: 1)),
      );
      expect(
        seededList.elementAt(2),
        equals(MutationGradeMockData.single(seed: 2)),
      );
      expect(
        seededList.elementAt(3),
        equals(MutationGradeMockData.single(seed: 3)),
      );
    });
  });
}
