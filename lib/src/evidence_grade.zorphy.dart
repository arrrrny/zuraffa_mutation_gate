// dart format width=80
part of 'evidence_grade.dart';

// ignore_for_file: type=lint
final class EvidenceGrade
    implements ZorphyValueBase, ZorphyBoundedWireEncodable {
  const EvidenceGrade.fromTrusted({
    required this.passed,
    required this.total,
    required this.killed,
    required this.undetected,
    required this.blocked,
  });

  final bool passed;

  final int total;

  final int killed;

  final int undetected;

  final int blocked;

  static const EvidenceGradeLenses lenses = EvidenceGradeLenses();

  static const ZorphyValueDescriptor<EvidenceGrade> descriptor =
      _EvidenceGradeDescriptor._();

  static const String passedPointer = '/passed';

  static const String totalPointer = '/total';

  static const String killedPointer = '/killed';

  static const String undetectedPointer = '/undetected';

  static const String blockedPointer = '/blocked';

  EvidenceGradeCopyWith get copyWith => _EvidenceGradeCopyWith(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is EvidenceGrade &&
        this.passed == other.passed &&
        this.total == other.total &&
        this.killed == other.killed &&
        this.undetected == other.undetected &&
        this.blocked == other.blocked;
  }

  @override
  int get hashCode =>
      Object.hashAll([passed, total, killed, undetected, blocked]);

  @override
  String toString() =>
      'EvidenceGrade(passed: ${passed}, total: ${total}, killed: ${killed}, undetected: ${undetected}, blocked: ${blocked})';

  static ZorphyBoundaryResult<EvidenceGrade> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
    int depth = 0,
    int maxDepth = 64,
  }) {
    final violations = <FieldViolation>[];
    var rawMap = raw;
    final persistedVersion = rawMap['schemaVersion'] ?? 1;
    if (persistedVersion is! int) {
      violations.add(
        FieldViolation(
          path: '/schemaVersion',
          expected: 'int',
          actual: _boundaryDescribe(persistedVersion),
        ),
      );
    } else if (persistedVersion > 1) {
      violations.add(
        FieldViolation(
          path: '/schemaVersion',
          expected: 'int <= 1',
          actual: _boundaryDescribe(persistedVersion),
        ),
      );
    } else if (persistedVersion < 1) {
      rawMap = rawMap;
    }
    if (rawMap.containsKey('schemaVersion')) {
      rawMap = Map<String, Object?>.of(rawMap)..remove('schemaVersion');
    }
    if (depth > maxDepth) {
      return BoundaryErr<EvidenceGrade>(
        targetType: 'EvidenceGrade',
        violations: <FieldViolation>[
          FieldViolation(
            path: '',
            expected: 'depth <= $maxDepth',
            actual: 'depth $depth',
            code: 'max_depth_exceeded',
          ),
        ],
      );
    }
    if (mode == ZorphyWireMode.strict) {
      for (final key in rawMap.keys) {
        if (!<String>{
          'passed',
          'total',
          'killed',
          'undetected',
          'blocked',
        }.contains(key)) {
          violations.add(
            FieldViolation(
              path: '/${ZorphyPatchWire.pointerToken(key)}',
              expected: 'a declared field',
              actual: 'unknown key',
              code: 'unknown_field',
            ),
          );
        }
      }
    }
    final Object? raw_passed = rawMap['passed'];
    final bool? _passed = _boundaryAs<bool>(
      raw_passed,
      passedPointer,
      violations,
    );
    final Object? raw_total = rawMap['total'];
    final int? _total = _boundaryAs<int>(raw_total, totalPointer, violations);
    final Object? raw_killed = rawMap['killed'];
    final int? _killed = _boundaryAs<int>(
      raw_killed,
      killedPointer,
      violations,
    );
    final Object? raw_undetected = rawMap['undetected'];
    final int? _undetected = _boundaryAs<int>(
      raw_undetected,
      undetectedPointer,
      violations,
    );
    final Object? raw_blocked = rawMap['blocked'];
    final int? _blocked = _boundaryAs<int>(
      raw_blocked,
      blockedPointer,
      violations,
    );
    if (violations.isNotEmpty) {
      return BoundaryErr<EvidenceGrade>(
        targetType: 'EvidenceGrade',
        violations: violations,
      );
    }
    return BoundaryOk<EvidenceGrade>(
      EvidenceGrade.fromTrusted(
        passed: _passed!,
        total: _total!,
        killed: _killed!,
        undetected: _undetected!,
        blocked: _blocked!,
      ),
    );
  }

  Map<String, Object?> toWire({int depth = 0, int maxDepth = 64}) {
    if (depth > maxDepth) {
      throw StateError(
        'max_depth_exceeded: depth $depth > maxDepth $maxDepth while encoding EvidenceGrade',
      );
    }
    final map = <String, Object?>{};
    map['passed'] = this.passed;
    map['total'] = this.total;
    map['killed'] = this.killed;
    map['undetected'] = this.undetected;
    map['blocked'] = this.blocked;
    return map;
  }

  static ZorphyBoundaryResult<EvidenceGrade> fromJson(
    Map<String, dynamic> json,
  ) {
    return EvidenceGrade.fromWire(json);
  }

  Map<String, dynamic> toJson() {
    return toWire();
  }

  /// Resolves a JSON Pointer into a [ZorphyLens] over [EvidenceGrade].
  ///
  /// One switch step per segment, so a pointer costs O(depth)
  /// — no regex, no mirrors, no reflective lookup.
  ///
  /// A pointer this node does not carry answers `null`.
  static ZorphyLens<EvidenceGrade, Object?>? resolvePath(String pointer) {
    return switch (pointer) {
      passedPointer => ZorphyLens<EvidenceGrade, Object?>(
        path: passedPointer,
        get: (root) => root.passed,
        set: (root, value) => root.copyWith(passed: value as bool),
      ),
      totalPointer => ZorphyLens<EvidenceGrade, Object?>(
        path: totalPointer,
        get: (root) => root.total,
        set: (root, value) => root.copyWith(total: value as int),
      ),
      killedPointer => ZorphyLens<EvidenceGrade, Object?>(
        path: killedPointer,
        get: (root) => root.killed,
        set: (root, value) => root.copyWith(killed: value as int),
      ),
      undetectedPointer => ZorphyLens<EvidenceGrade, Object?>(
        path: undetectedPointer,
        get: (root) => root.undetected,
        set: (root, value) => root.copyWith(undetected: value as int),
      ),
      blockedPointer => ZorphyLens<EvidenceGrade, Object?>(
        path: blockedPointer,
        get: (root) => root.blocked,
        set: (root, value) => root.copyWith(blocked: value as int),
      ),
      _ => null,
    };
  }
}

abstract interface class EvidenceGradeCopyWith {
  EvidenceGrade call({
    bool? passed,
    int? total,
    int? killed,
    int? undetected,
    int? blocked,
  });
}

final class _EvidenceGradeCopyWith implements EvidenceGradeCopyWith {
  const _EvidenceGradeCopyWith(this._value);

  final EvidenceGrade _value;

  @override
  EvidenceGrade call({
    Object? passed,
    Object? total,
    Object? killed,
    Object? undetected,
    Object? blocked,
  }) {
    _value;
    return EvidenceGrade.fromTrusted(
      passed: passed == null ? _value.passed : passed as bool,
      total: total == null ? _value.total : total as int,
      killed: killed == null ? _value.killed : killed as int,
      undetected: undetected == null ? _value.undetected : undetected as int,
      blocked: blocked == null ? _value.blocked : blocked as int,
    );
  }
}

class EvidenceGradeMockData {
  EvidenceGradeMockData._();

  static EvidenceGrade single({int seed = 0, int depth = 0}) {
    return EvidenceGrade.fromTrusted(
      passed: seed.isEven,
      total: seed % 97 + 828,
      killed: seed % 97 + 309,
      undetected: seed % 97 + 51,
      blocked: seed % 97 + 244,
    );
  }

  static EvidenceGrade? maybeSingle({int seed = 0, int depth = 0}) {
    try {
      return single(seed: seed, depth: depth);
    } on UnsupportedError {
      return null;
    }
  }

  static List<EvidenceGrade> list({int count = 10}) {
    return List<EvidenceGrade>.generate(count, (index) => single(seed: index));
  }
}

class EvidenceGradeWireFixtures {
  EvidenceGradeWireFixtures._();

  static Map<String, Object?> validMap({int seed = 0}) {
    return EvidenceGradeMockData.single(seed: seed).toWire();
  }

  static List<Map<String, Object?>> corruptMaps() {
    final base = validMap();
    final maps = <Map<String, Object?>>[];
    maps.add(Map<String, Object?>.of(base)..remove('passed'));
    maps.add(Map<String, Object?>.of(base)..['passed'] = 'not-a-bool');
    maps.add(Map<String, Object?>.of(base)..remove('total'));
    maps.add(Map<String, Object?>.of(base)..['total'] = 'not-an-int');
    maps.add(Map<String, Object?>.of(base)..remove('killed'));
    maps.add(Map<String, Object?>.of(base)..['killed'] = 'not-an-int');
    maps.add(Map<String, Object?>.of(base)..remove('undetected'));
    maps.add(Map<String, Object?>.of(base)..['undetected'] = 'not-an-int');
    maps.add(Map<String, Object?>.of(base)..remove('blocked'));
    maps.add(Map<String, Object?>.of(base)..['blocked'] = 'not-an-int');
    return maps;
  }
}

String _boundaryDescribe(Object? value) {
  if (value == null) {
    return 'null';
  }
  final text = value.toString();
  final clipped = text.length > 60 ? '${text.substring(0, 60)}…' : text;
  return '${value.runtimeType} ("$clipped")';
}

T? _boundaryAs<T>(Object? value, String path, List<FieldViolation> violations) {
  if (value is T) {
    return value;
  }
  violations.add(
    FieldViolation(
      path: path,
      expected: '$T',
      actual: _boundaryDescribe(value),
    ),
  );
  return null;
}

/// Typed lenses over [EvidenceGrade] — one per writable field.
///
/// Compose with `then` to reach a nested value:
/// `EvidenceGrade.lenses.<field>.then(<Nested>.lenses.<leaf>)`.
final class EvidenceGradeLenses {
  const EvidenceGradeLenses();

  ZorphyLens<EvidenceGrade, bool> get passed =>
      const ZorphyLens<EvidenceGrade, bool>(
        path: EvidenceGrade.passedPointer,
        get: _getPassed,
        set: _setPassed,
      );

  static bool _getPassed(EvidenceGrade root) => root.passed;

  static EvidenceGrade _setPassed(EvidenceGrade root, bool value) =>
      root.copyWith(passed: value);

  ZorphyLens<EvidenceGrade, int> get total =>
      const ZorphyLens<EvidenceGrade, int>(
        path: EvidenceGrade.totalPointer,
        get: _getTotal,
        set: _setTotal,
      );

  static int _getTotal(EvidenceGrade root) => root.total;

  static EvidenceGrade _setTotal(EvidenceGrade root, int value) =>
      root.copyWith(total: value);

  ZorphyLens<EvidenceGrade, int> get killed =>
      const ZorphyLens<EvidenceGrade, int>(
        path: EvidenceGrade.killedPointer,
        get: _getKilled,
        set: _setKilled,
      );

  static int _getKilled(EvidenceGrade root) => root.killed;

  static EvidenceGrade _setKilled(EvidenceGrade root, int value) =>
      root.copyWith(killed: value);

  ZorphyLens<EvidenceGrade, int> get undetected =>
      const ZorphyLens<EvidenceGrade, int>(
        path: EvidenceGrade.undetectedPointer,
        get: _getUndetected,
        set: _setUndetected,
      );

  static int _getUndetected(EvidenceGrade root) => root.undetected;

  static EvidenceGrade _setUndetected(EvidenceGrade root, int value) =>
      root.copyWith(undetected: value);

  ZorphyLens<EvidenceGrade, int> get blocked =>
      const ZorphyLens<EvidenceGrade, int>(
        path: EvidenceGrade.blockedPointer,
        get: _getBlocked,
        set: _setBlocked,
      );

  static int _getBlocked(EvidenceGrade root) => root.blocked;

  static EvidenceGrade _setBlocked(EvidenceGrade root, int value) =>
      root.copyWith(blocked: value);
}

/// Typed field descriptors over [EvidenceGrade] — one
/// `ZorphyField` per payload field, inherited fields
/// included (issue #247).
///
/// Query with the predicate methods, sort with `asc` /
/// `desc`, resolve wire pointers through
/// `EvidenceGradeFields.all`.
abstract final class EvidenceGradeFields {
  static const ZorphyField<EvidenceGrade, bool> passed =
      ZorphyField<EvidenceGrade, bool>(
        name: 'passed',
        jsonKey: 'passed',
        pointer: EvidenceGrade.passedPointer,
        get: _getPassed,
        set: _setPassed,
      );

  static const ZorphyField<EvidenceGrade, int> total =
      ZorphyField<EvidenceGrade, int>(
        name: 'total',
        jsonKey: 'total',
        pointer: EvidenceGrade.totalPointer,
        get: _getTotal,
        set: _setTotal,
      );

  static const ZorphyField<EvidenceGrade, int> killed =
      ZorphyField<EvidenceGrade, int>(
        name: 'killed',
        jsonKey: 'killed',
        pointer: EvidenceGrade.killedPointer,
        get: _getKilled,
        set: _setKilled,
      );

  static const ZorphyField<EvidenceGrade, int> undetected =
      ZorphyField<EvidenceGrade, int>(
        name: 'undetected',
        jsonKey: 'undetected',
        pointer: EvidenceGrade.undetectedPointer,
        get: _getUndetected,
        set: _setUndetected,
      );

  static const ZorphyField<EvidenceGrade, int> blocked =
      ZorphyField<EvidenceGrade, int>(
        name: 'blocked',
        jsonKey: 'blocked',
        pointer: EvidenceGrade.blockedPointer,
        get: _getBlocked,
        set: _setBlocked,
      );

  static final List<ZorphyField<EvidenceGrade, Object?>> all =
      List.unmodifiable([
        passed.asObject,
        total.asObject,
        killed.asObject,
        undetected.asObject,
        blocked.asObject,
      ]);

  static bool _getPassed(EvidenceGrade root) => root.passed;

  static EvidenceGrade _setPassed(EvidenceGrade root, bool value) =>
      root.copyWith(passed: value);

  static int _getTotal(EvidenceGrade root) => root.total;

  static EvidenceGrade _setTotal(EvidenceGrade root, int value) =>
      root.copyWith(total: value);

  static int _getKilled(EvidenceGrade root) => root.killed;

  static EvidenceGrade _setKilled(EvidenceGrade root, int value) =>
      root.copyWith(killed: value);

  static int _getUndetected(EvidenceGrade root) => root.undetected;

  static EvidenceGrade _setUndetected(EvidenceGrade root, int value) =>
      root.copyWith(undetected: value);

  static int _getBlocked(EvidenceGrade root) => root.blocked;

  static EvidenceGrade _setBlocked(EvidenceGrade root, int value) =>
      root.copyWith(blocked: value);
}

/// The reflection-free value descriptor for [EvidenceGrade] (arrrrny/zorphy#1167).
final class _EvidenceGradeDescriptor
    implements ZorphyValueDescriptor<EvidenceGrade> {
  const _EvidenceGradeDescriptor._();

  static final List<ZorphyDescriptorField<EvidenceGrade, Object?>>
  _descriptorAllFields = [
    (ZorphyDescriptorField<EvidenceGrade, Object?>(
      'passed',
      (entity) => entity.passed,
      (entity, value) => entity.copyWith(passed: value as bool),
    )),
    (ZorphyDescriptorField<EvidenceGrade, Object?>(
      'total',
      (entity) => entity.total,
      (entity, value) => entity.copyWith(total: value as int),
    )),
    (ZorphyDescriptorField<EvidenceGrade, Object?>(
      'killed',
      (entity) => entity.killed,
      (entity, value) => entity.copyWith(killed: value as int),
    )),
    (ZorphyDescriptorField<EvidenceGrade, Object?>(
      'undetected',
      (entity) => entity.undetected,
      (entity, value) => entity.copyWith(undetected: value as int),
    )),
    (ZorphyDescriptorField<EvidenceGrade, Object?>(
      'blocked',
      (entity) => entity.blocked,
      (entity, value) => entity.copyWith(blocked: value as int),
    )),
  ];

  static final List<String> _descriptorPointers = [
    EvidenceGrade.passedPointer,
    EvidenceGrade.totalPointer,
    EvidenceGrade.killedPointer,
    EvidenceGrade.undetectedPointer,
    EvidenceGrade.blockedPointer,
  ];

  static final List<String> _descriptorWirePointers = [
    EvidenceGrade.passedPointer,
    EvidenceGrade.totalPointer,
    EvidenceGrade.killedPointer,
    EvidenceGrade.undetectedPointer,
    EvidenceGrade.blockedPointer,
  ];

  String get typeName {
    return 'EvidenceGrade';
  }

  List<ZorphyDescriptorField<EvidenceGrade, Object?>> get fields {
    return [
      ZorphyDescriptorField<EvidenceGrade, Object?>(
        'passed',
        (entity) => entity.passed,
        (entity, value) => entity.copyWith(passed: value as bool),
      ),
      ZorphyDescriptorField<EvidenceGrade, Object?>(
        'total',
        (entity) => entity.total,
        (entity, value) => entity.copyWith(total: value as int),
      ),
      ZorphyDescriptorField<EvidenceGrade, Object?>(
        'killed',
        (entity) => entity.killed,
        (entity, value) => entity.copyWith(killed: value as int),
      ),
      ZorphyDescriptorField<EvidenceGrade, Object?>(
        'undetected',
        (entity) => entity.undetected,
        (entity, value) => entity.copyWith(undetected: value as int),
      ),
      ZorphyDescriptorField<EvidenceGrade, Object?>(
        'blocked',
        (entity) => entity.blocked,
        (entity, value) => entity.copyWith(blocked: value as int),
      ),
    ];
  }

  Map<String, Object?> toWire(EvidenceGrade entity) {
    return entity.toWire();
  }

  ZorphyBoundaryResult<EvidenceGrade> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
  }) {
    return EvidenceGrade.fromWire(raw, mode: mode);
  }

  ZorphyDescriptorField<EvidenceGrade, Object?>? fieldByPath(
    String jsonPointer,
  ) {
    return _descriptorByPointer(jsonPointer);
  }

  static ZorphyDescriptorField<EvidenceGrade, Object?>? _descriptorByPointer(
    String pointer,
  ) {
    final trimmed = pointer.startsWith('/') ? pointer.substring(1) : pointer;
    final tokens = trimmed
        .split('/')
        .map((t) => t.replaceAll('~1', '/').replaceAll('~0', '~'))
        .toList();
    final canonical = '/${tokens.join('/')}';
    for (var i = 0; i < _descriptorAllFields.length; i++) {
      if (_descriptorPointers[i] == canonical ||
          _descriptorWirePointers[i] == canonical) {
        return _descriptorAllFields[i];
      }
    }
    return null;
  }
}
