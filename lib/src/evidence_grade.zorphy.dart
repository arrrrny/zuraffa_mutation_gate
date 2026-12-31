// dart format width=80
part of 'evidence_grade.dart';

// ignore_for_file: type=lint
final class EvidenceWire
    implements ZorphyValueBase, ZorphyBoundedWireEncodable {
  const EvidenceWire.fromTrusted({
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

  static const EvidenceWireLenses lenses = EvidenceWireLenses();

  static const ZorphyValueDescriptor<EvidenceWire> descriptor =
      _EvidenceWireDescriptor._();

  static const String passedPointer = '/passed';

  static const String totalPointer = '/total';

  static const String killedPointer = '/killed';

  static const String undetectedPointer = '/undetected';

  static const String blockedPointer = '/blocked';

  EvidenceWireCopyWith get copyWith => _EvidenceWireCopyWith(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is EvidenceWire &&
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
      'EvidenceWire(passed: ${passed}, total: ${total}, killed: ${killed}, undetected: ${undetected}, blocked: ${blocked})';

  static ZorphyBoundaryResult<EvidenceWire> fromWire(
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
      return BoundaryErr<EvidenceWire>(
        targetType: 'EvidenceWire',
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
      return BoundaryErr<EvidenceWire>(
        targetType: 'EvidenceWire',
        violations: violations,
      );
    }
    return BoundaryOk<EvidenceWire>(
      EvidenceWire.fromTrusted(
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
        'max_depth_exceeded: depth $depth > maxDepth $maxDepth while encoding EvidenceWire',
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

  static ZorphyBoundaryResult<EvidenceWire> fromJson(
    Map<String, dynamic> json,
  ) {
    return EvidenceWire.fromWire(json);
  }

  Map<String, dynamic> toJson() {
    return toWire();
  }

  /// Resolves a JSON Pointer into a [ZorphyLens] over [EvidenceWire].
  ///
  /// One switch step per segment, so a pointer costs O(depth)
  /// — no regex, no mirrors, no reflective lookup.
  ///
  /// A pointer this node does not carry answers `null`.
  static ZorphyLens<EvidenceWire, Object?>? resolvePath(String pointer) {
    return switch (pointer) {
      passedPointer => ZorphyLens<EvidenceWire, Object?>(
        path: passedPointer,
        get: (root) => root.passed,
        set: (root, value) => root.copyWith(passed: value as bool),
      ),
      totalPointer => ZorphyLens<EvidenceWire, Object?>(
        path: totalPointer,
        get: (root) => root.total,
        set: (root, value) => root.copyWith(total: value as int),
      ),
      killedPointer => ZorphyLens<EvidenceWire, Object?>(
        path: killedPointer,
        get: (root) => root.killed,
        set: (root, value) => root.copyWith(killed: value as int),
      ),
      undetectedPointer => ZorphyLens<EvidenceWire, Object?>(
        path: undetectedPointer,
        get: (root) => root.undetected,
        set: (root, value) => root.copyWith(undetected: value as int),
      ),
      blockedPointer => ZorphyLens<EvidenceWire, Object?>(
        path: blockedPointer,
        get: (root) => root.blocked,
        set: (root, value) => root.copyWith(blocked: value as int),
      ),
      _ => null,
    };
  }
}

abstract interface class EvidenceWireCopyWith {
  EvidenceWire call({
    bool? passed,
    int? total,
    int? killed,
    int? undetected,
    int? blocked,
  });
}

final class _EvidenceWireCopyWith implements EvidenceWireCopyWith {
  const _EvidenceWireCopyWith(this._value);

  final EvidenceWire _value;

  @override
  EvidenceWire call({
    Object? passed,
    Object? total,
    Object? killed,
    Object? undetected,
    Object? blocked,
  }) {
    _value;
    return EvidenceWire.fromTrusted(
      passed: passed == null ? _value.passed : passed as bool,
      total: total == null ? _value.total : total as int,
      killed: killed == null ? _value.killed : killed as int,
      undetected: undetected == null ? _value.undetected : undetected as int,
      blocked: blocked == null ? _value.blocked : blocked as int,
    );
  }
}

class EvidenceWireMockData {
  EvidenceWireMockData._();

  static EvidenceWire single({int seed = 0, int depth = 0}) {
    return EvidenceWire.fromTrusted(
      passed: seed.isEven,
      total: seed % 97 + 828,
      killed: seed % 97 + 309,
      undetected: seed % 97 + 51,
      blocked: seed % 97 + 244,
    );
  }

  static EvidenceWire? maybeSingle({int seed = 0, int depth = 0}) {
    try {
      return single(seed: seed, depth: depth);
    } on UnsupportedError {
      return null;
    }
  }

  static List<EvidenceWire> list({int count = 10}) {
    return List<EvidenceWire>.generate(count, (index) => single(seed: index));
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

/// Typed lenses over [EvidenceWire] — one per writable field.
///
/// Compose with `then` to reach a nested value:
/// `EvidenceWire.lenses.<field>.then(<Nested>.lenses.<leaf>)`.
final class EvidenceWireLenses {
  const EvidenceWireLenses();

  ZorphyLens<EvidenceWire, bool> get passed =>
      const ZorphyLens<EvidenceWire, bool>(
        path: EvidenceWire.passedPointer,
        get: _getPassed,
        set: _setPassed,
      );

  static bool _getPassed(EvidenceWire root) => root.passed;

  static EvidenceWire _setPassed(EvidenceWire root, bool value) =>
      root.copyWith(passed: value);

  ZorphyLens<EvidenceWire, int> get total =>
      const ZorphyLens<EvidenceWire, int>(
        path: EvidenceWire.totalPointer,
        get: _getTotal,
        set: _setTotal,
      );

  static int _getTotal(EvidenceWire root) => root.total;

  static EvidenceWire _setTotal(EvidenceWire root, int value) =>
      root.copyWith(total: value);

  ZorphyLens<EvidenceWire, int> get killed =>
      const ZorphyLens<EvidenceWire, int>(
        path: EvidenceWire.killedPointer,
        get: _getKilled,
        set: _setKilled,
      );

  static int _getKilled(EvidenceWire root) => root.killed;

  static EvidenceWire _setKilled(EvidenceWire root, int value) =>
      root.copyWith(killed: value);

  ZorphyLens<EvidenceWire, int> get undetected =>
      const ZorphyLens<EvidenceWire, int>(
        path: EvidenceWire.undetectedPointer,
        get: _getUndetected,
        set: _setUndetected,
      );

  static int _getUndetected(EvidenceWire root) => root.undetected;

  static EvidenceWire _setUndetected(EvidenceWire root, int value) =>
      root.copyWith(undetected: value);

  ZorphyLens<EvidenceWire, int> get blocked =>
      const ZorphyLens<EvidenceWire, int>(
        path: EvidenceWire.blockedPointer,
        get: _getBlocked,
        set: _setBlocked,
      );

  static int _getBlocked(EvidenceWire root) => root.blocked;

  static EvidenceWire _setBlocked(EvidenceWire root, int value) =>
      root.copyWith(blocked: value);
}

/// Typed field descriptors over [EvidenceWire] — one
/// `ZorphyField` per payload field, inherited fields
/// included (issue #247).
///
/// Query with the predicate methods, sort with `asc` /
/// `desc`, resolve wire pointers through
/// `EvidenceWireFields.all`.
abstract final class EvidenceWireFields {
  static const ZorphyField<EvidenceWire, bool> passed =
      ZorphyField<EvidenceWire, bool>(
        name: 'passed',
        jsonKey: 'passed',
        pointer: EvidenceWire.passedPointer,
        get: _getPassed,
        set: _setPassed,
      );

  static const ZorphyField<EvidenceWire, int> total =
      ZorphyField<EvidenceWire, int>(
        name: 'total',
        jsonKey: 'total',
        pointer: EvidenceWire.totalPointer,
        get: _getTotal,
        set: _setTotal,
      );

  static const ZorphyField<EvidenceWire, int> killed =
      ZorphyField<EvidenceWire, int>(
        name: 'killed',
        jsonKey: 'killed',
        pointer: EvidenceWire.killedPointer,
        get: _getKilled,
        set: _setKilled,
      );

  static const ZorphyField<EvidenceWire, int> undetected =
      ZorphyField<EvidenceWire, int>(
        name: 'undetected',
        jsonKey: 'undetected',
        pointer: EvidenceWire.undetectedPointer,
        get: _getUndetected,
        set: _setUndetected,
      );

  static const ZorphyField<EvidenceWire, int> blocked =
      ZorphyField<EvidenceWire, int>(
        name: 'blocked',
        jsonKey: 'blocked',
        pointer: EvidenceWire.blockedPointer,
        get: _getBlocked,
        set: _setBlocked,
      );

  static final List<ZorphyField<EvidenceWire, Object?>> all = List.unmodifiable(
    [
      passed.asObject,
      total.asObject,
      killed.asObject,
      undetected.asObject,
      blocked.asObject,
    ],
  );

  static bool _getPassed(EvidenceWire root) => root.passed;

  static EvidenceWire _setPassed(EvidenceWire root, bool value) =>
      root.copyWith(passed: value);

  static int _getTotal(EvidenceWire root) => root.total;

  static EvidenceWire _setTotal(EvidenceWire root, int value) =>
      root.copyWith(total: value);

  static int _getKilled(EvidenceWire root) => root.killed;

  static EvidenceWire _setKilled(EvidenceWire root, int value) =>
      root.copyWith(killed: value);

  static int _getUndetected(EvidenceWire root) => root.undetected;

  static EvidenceWire _setUndetected(EvidenceWire root, int value) =>
      root.copyWith(undetected: value);

  static int _getBlocked(EvidenceWire root) => root.blocked;

  static EvidenceWire _setBlocked(EvidenceWire root, int value) =>
      root.copyWith(blocked: value);
}

/// The reflection-free value descriptor for [EvidenceWire] (arrrrny/zorphy#1167).
final class _EvidenceWireDescriptor
    implements ZorphyValueDescriptor<EvidenceWire> {
  const _EvidenceWireDescriptor._();

  String get typeName {
    return 'EvidenceWire';
  }

  List<Field<EvidenceWire, Object?>> get fields {
    return [
      Field<EvidenceWire, Object?>(
        'passed',
        (entity) => entity.passed,
        (entity, value) => entity.copyWith(passed: value as bool),
      ),
      Field<EvidenceWire, Object?>(
        'total',
        (entity) => entity.total,
        (entity, value) => entity.copyWith(total: value as int),
      ),
      Field<EvidenceWire, Object?>(
        'killed',
        (entity) => entity.killed,
        (entity, value) => entity.copyWith(killed: value as int),
      ),
      Field<EvidenceWire, Object?>(
        'undetected',
        (entity) => entity.undetected,
        (entity, value) => entity.copyWith(undetected: value as int),
      ),
      Field<EvidenceWire, Object?>(
        'blocked',
        (entity) => entity.blocked,
        (entity, value) => entity.copyWith(blocked: value as int),
      ),
    ];
  }

  Map<String, Object?> toWire(EvidenceWire entity) {
    return entity.toWire();
  }

  ZorphyBoundaryResult<EvidenceWire> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
  }) {
    return EvidenceWire.fromWire(raw, mode: mode);
  }

  Field<EvidenceWire, Object?>? fieldByPath(String jsonPointer) {
    final name = jsonPointer.startsWith('/')
        ? jsonPointer.substring(1)
        : jsonPointer;
    for (final field in fields) {
      if (field.name == name) return field;
    }
    return null;
  }
}
