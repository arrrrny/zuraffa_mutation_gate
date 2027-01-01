// dart format width=80
part of 'shard_aggregate.dart';

// ignore_for_file: type=lint
final class _ZorphyCopyWithSentinel {
  const _ZorphyCopyWithSentinel();
}

const Object _sentinel = _ZorphyCopyWithSentinel();
bool _zorphyCopyWithIdentical(Object? a, Object? b) {
  return identical(a, b);
}

final class CertificationEvidence
    implements ZorphyValueBase, ZorphyBoundedWireEncodable {
  const CertificationEvidence.fromTrusted({
    required this.head,
    required this.scope,
    required this.conclusion,
    required this.complete,
    required this.shards,
    required this.expectedShards,
    required this.killRate,
    this.completedAt,
  });

  final String head;

  final String scope;

  final String conclusion;

  final bool complete;

  final int shards;

  final int expectedShards;

  final int killRate;

  final DateTime? completedAt;

  static const CertificationEvidenceLenses lenses =
      CertificationEvidenceLenses();

  static const ZorphyValueDescriptor<CertificationEvidence> descriptor =
      _CertificationEvidenceDescriptor._();

  static const String headPointer = '/head';

  static const String scopePointer = '/scope';

  static const String conclusionPointer = '/conclusion';

  static const String completePointer = '/complete';

  static const String shardsPointer = '/shards';

  static const String expectedShardsPointer = '/expectedShards';

  static const String killRatePointer = '/killRate';

  static const String completedAtPointer = '/completedAt';

  CertificationEvidenceCopyWith get copyWith =>
      _CertificationEvidenceCopyWith(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CertificationEvidence &&
        this.head == other.head &&
        this.scope == other.scope &&
        this.conclusion == other.conclusion &&
        this.complete == other.complete &&
        this.shards == other.shards &&
        this.expectedShards == other.expectedShards &&
        this.killRate == other.killRate &&
        this.completedAt == other.completedAt;
  }

  @override
  int get hashCode => Object.hashAll([
    head,
    scope,
    conclusion,
    complete,
    shards,
    expectedShards,
    killRate,
    completedAt,
  ]);

  @override
  String toString() =>
      'CertificationEvidence(head: ${head}, scope: ${scope}, conclusion: ${conclusion}, complete: ${complete}, shards: ${shards}, expectedShards: ${expectedShards}, killRate: ${killRate}, completedAt: ${completedAt})';

  static ZorphyBoundaryResult<CertificationEvidence> fromWire(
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
      return BoundaryErr<CertificationEvidence>(
        targetType: 'CertificationEvidence',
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
          'head',
          'scope',
          'conclusion',
          'complete',
          'shards',
          'expectedShards',
          'killRate',
          'completedAt',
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
    final Object? raw_head = rawMap['head'];
    final String? _head = _boundaryAs<String>(
      raw_head,
      headPointer,
      violations,
    );
    final Object? raw_scope = rawMap['scope'];
    final String? _scope = _boundaryAs<String>(
      raw_scope,
      scopePointer,
      violations,
    );
    final Object? raw_conclusion = rawMap['conclusion'];
    final String? _conclusion = _boundaryAs<String>(
      raw_conclusion,
      conclusionPointer,
      violations,
    );
    final Object? raw_complete = rawMap['complete'];
    final bool? _complete = _boundaryAs<bool>(
      raw_complete,
      completePointer,
      violations,
    );
    final Object? raw_shards = rawMap['shards'];
    final int? _shards = _boundaryAs<int>(
      raw_shards,
      shardsPointer,
      violations,
    );
    final Object? raw_expectedShards = rawMap['expectedShards'];
    final int? _expectedShards = _boundaryAs<int>(
      raw_expectedShards,
      expectedShardsPointer,
      violations,
    );
    final Object? raw_killRate = rawMap['killRate'];
    final int? _killRate = _boundaryAs<int>(
      raw_killRate,
      killRatePointer,
      violations,
    );
    final Object? raw_completedAt = rawMap['completedAt'];
    DateTime? _completedAt;
    if (raw_completedAt != null) {
      _completedAt = _boundaryDateTime(
        raw_completedAt,
        completedAtPointer,
        violations,
      );
    }
    if (violations.isNotEmpty) {
      return BoundaryErr<CertificationEvidence>(
        targetType: 'CertificationEvidence',
        violations: violations,
      );
    }
    return BoundaryOk<CertificationEvidence>(
      CertificationEvidence.fromTrusted(
        head: _head!,
        scope: _scope!,
        conclusion: _conclusion!,
        complete: _complete!,
        shards: _shards!,
        expectedShards: _expectedShards!,
        killRate: _killRate!,
        completedAt: _completedAt,
      ),
    );
  }

  Map<String, Object?> toWire({int depth = 0, int maxDepth = 64}) {
    if (depth > maxDepth) {
      throw StateError(
        'max_depth_exceeded: depth $depth > maxDepth $maxDepth while encoding CertificationEvidence',
      );
    }
    final map = <String, Object?>{};
    map['head'] = this.head;
    map['scope'] = this.scope;
    map['conclusion'] = this.conclusion;
    map['complete'] = this.complete;
    map['shards'] = this.shards;
    map['expectedShards'] = this.expectedShards;
    map['killRate'] = this.killRate;
    final _completedAt = this.completedAt;
    if (_completedAt != null) {
      map['completedAt'] = _completedAt.toIso8601String();
    }
    return map;
  }

  static ZorphyBoundaryResult<CertificationEvidence> fromJson(
    Map<String, dynamic> json,
  ) {
    return CertificationEvidence.fromWire(json);
  }

  Map<String, dynamic> toJson() {
    return toWire();
  }

  /// Resolves a JSON Pointer into a [ZorphyLens] over [CertificationEvidence].
  ///
  /// One switch step per segment, so a pointer costs O(depth)
  /// — no regex, no mirrors, no reflective lookup.
  ///
  /// A pointer this node does not carry answers `null`.
  static ZorphyLens<CertificationEvidence, Object?>? resolvePath(
    String pointer,
  ) {
    return switch (pointer) {
      headPointer => ZorphyLens<CertificationEvidence, Object?>(
        path: headPointer,
        get: (root) => root.head,
        set: (root, value) => root.copyWith(head: value as String),
      ),
      scopePointer => ZorphyLens<CertificationEvidence, Object?>(
        path: scopePointer,
        get: (root) => root.scope,
        set: (root, value) => root.copyWith(scope: value as String),
      ),
      conclusionPointer => ZorphyLens<CertificationEvidence, Object?>(
        path: conclusionPointer,
        get: (root) => root.conclusion,
        set: (root, value) => root.copyWith(conclusion: value as String),
      ),
      completePointer => ZorphyLens<CertificationEvidence, Object?>(
        path: completePointer,
        get: (root) => root.complete,
        set: (root, value) => root.copyWith(complete: value as bool),
      ),
      shardsPointer => ZorphyLens<CertificationEvidence, Object?>(
        path: shardsPointer,
        get: (root) => root.shards,
        set: (root, value) => root.copyWith(shards: value as int),
      ),
      expectedShardsPointer => ZorphyLens<CertificationEvidence, Object?>(
        path: expectedShardsPointer,
        get: (root) => root.expectedShards,
        set: (root, value) => root.copyWith(expectedShards: value as int),
      ),
      killRatePointer => ZorphyLens<CertificationEvidence, Object?>(
        path: killRatePointer,
        get: (root) => root.killRate,
        set: (root, value) => root.copyWith(killRate: value as int),
      ),
      completedAtPointer => ZorphyLens<CertificationEvidence, Object?>(
        path: completedAtPointer,
        get: (root) => root.completedAt,
        set: (root, value) => root.copyWith(completedAt: value as DateTime?),
      ),
      _ => null,
    };
  }
}

abstract interface class CertificationEvidenceCopyWith {
  CertificationEvidence call({
    String? head,
    String? scope,
    String? conclusion,
    bool? complete,
    int? shards,
    int? expectedShards,
    int? killRate,
    Object? completedAt = _sentinel,
  });
}

final class _CertificationEvidenceCopyWith
    implements CertificationEvidenceCopyWith {
  const _CertificationEvidenceCopyWith(this._value);

  final CertificationEvidence _value;

  @override
  CertificationEvidence call({
    Object? head,
    Object? scope,
    Object? conclusion,
    Object? complete,
    Object? shards,
    Object? expectedShards,
    Object? killRate,
    Object? completedAt = _sentinel,
  }) {
    _value;
    return CertificationEvidence.fromTrusted(
      head: head == null ? _value.head : head as String,
      scope: scope == null ? _value.scope : scope as String,
      conclusion: conclusion == null ? _value.conclusion : conclusion as String,
      complete: complete == null ? _value.complete : complete as bool,
      shards: shards == null ? _value.shards : shards as int,
      expectedShards: expectedShards == null
          ? _value.expectedShards
          : expectedShards as int,
      killRate: killRate == null ? _value.killRate : killRate as int,
      completedAt: _zorphyCopyWithIdentical(completedAt, _sentinel)
          ? _value.completedAt
          : completedAt as DateTime?,
    );
  }
}

class CertificationEvidenceMockData {
  CertificationEvidenceMockData._();

  static CertificationEvidence single({int seed = 0, int depth = 0}) {
    return CertificationEvidence.fromTrusted(
      head: 'head-${seed}',
      scope: 'scope-${seed}',
      conclusion: 'conclusion-${seed}',
      complete: (seed + 577) % 2 == 0,
      shards: seed % 97 + 45,
      expectedShards: seed % 97 + 93,
      killRate: seed % 97 + 734,
      completedAt: DateTime.utc(2026, 1, 1).add(Duration(hours: seed + 638)),
    );
  }

  static CertificationEvidence? maybeSingle({int seed = 0, int depth = 0}) {
    try {
      return single(seed: seed, depth: depth);
    } on UnsupportedError {
      return null;
    }
  }

  static List<CertificationEvidence> list({int count = 10}) {
    return List<CertificationEvidence>.generate(
      count,
      (index) => single(seed: index),
    );
  }
}

class CertificationEvidenceWireFixtures {
  CertificationEvidenceWireFixtures._();

  static Map<String, Object?> validMap({int seed = 0}) {
    return CertificationEvidenceMockData.single(seed: seed).toWire();
  }

  static List<Map<String, Object?>> corruptMaps() {
    final base = validMap();
    final maps = <Map<String, Object?>>[];
    maps.add(Map<String, Object?>.of(base)..remove('head'));
    maps.add(Map<String, Object?>.of(base)..['head'] = 12345);
    maps.add(Map<String, Object?>.of(base)..remove('scope'));
    maps.add(Map<String, Object?>.of(base)..['scope'] = 12345);
    maps.add(Map<String, Object?>.of(base)..remove('conclusion'));
    maps.add(Map<String, Object?>.of(base)..['conclusion'] = 12345);
    maps.add(Map<String, Object?>.of(base)..remove('complete'));
    maps.add(Map<String, Object?>.of(base)..['complete'] = 'not-a-bool');
    maps.add(Map<String, Object?>.of(base)..remove('shards'));
    maps.add(Map<String, Object?>.of(base)..['shards'] = 'not-an-int');
    maps.add(Map<String, Object?>.of(base)..remove('expectedShards'));
    maps.add(Map<String, Object?>.of(base)..['expectedShards'] = 'not-an-int');
    maps.add(Map<String, Object?>.of(base)..remove('killRate'));
    maps.add(Map<String, Object?>.of(base)..['killRate'] = 'not-an-int');
    maps.add(Map<String, Object?>.of(base)..['completedAt'] = 'not-a-datetime');
    return maps;
  }
}

final class CertificationDecision
    implements ZorphyValueBase, ZorphyBoundedWireEncodable {
  const CertificationDecision.fromTrusted({
    required this.run,
    required this.reason,
    this.evidence,
  });

  final bool run;

  final String reason;

  final CertificationEvidence? evidence;

  static const CertificationDecisionLenses lenses =
      CertificationDecisionLenses();

  static const ZorphyValueDescriptor<CertificationDecision> descriptor =
      _CertificationDecisionDescriptor._();

  static const String runPointer = '/run';

  static const String reasonPointer = '/reason';

  static const String evidencePointer = '/evidence';

  CertificationDecisionCopyWith get copyWith =>
      _CertificationDecisionCopyWith(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CertificationDecision &&
        this.run == other.run &&
        this.reason == other.reason &&
        this.evidence == other.evidence;
  }

  @override
  int get hashCode => Object.hashAll([run, reason, evidence]);

  @override
  String toString() =>
      'CertificationDecision(run: ${run}, reason: ${reason}, evidence: ${evidence})';

  static ZorphyBoundaryResult<CertificationDecision> fromWire(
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
      return BoundaryErr<CertificationDecision>(
        targetType: 'CertificationDecision',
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
        if (!<String>{'run', 'reason', 'evidence'}.contains(key)) {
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
    final Object? raw_run = rawMap['run'];
    final bool? _run = _boundaryAs<bool>(raw_run, runPointer, violations);
    final Object? raw_reason = rawMap['reason'];
    final String? _reason = _boundaryAs<String>(
      raw_reason,
      reasonPointer,
      violations,
    );
    final Object? raw_evidence = rawMap['evidence'];
    CertificationEvidence? _evidence;
    if (raw_evidence != null) {
      final map_evidence = _boundaryObject(
        raw_evidence,
        evidencePointer,
        violations,
      );
      if (map_evidence != null) {
        CertificationEvidence.fromWire(
          map_evidence,
          mode: mode,
          depth: depth + 1,
          maxDepth: maxDepth,
        ).fold(
          (value) {
            _evidence = value;
          },
          (error) => violations.addAll(
            _boundaryPrefix(error.violations, evidencePointer),
          ),
        );
      }
    }
    if (violations.isNotEmpty) {
      return BoundaryErr<CertificationDecision>(
        targetType: 'CertificationDecision',
        violations: violations,
      );
    }
    return BoundaryOk<CertificationDecision>(
      CertificationDecision.fromTrusted(
        run: _run!,
        reason: _reason!,
        evidence: _evidence,
      ),
    );
  }

  Map<String, Object?> toWire({int depth = 0, int maxDepth = 64}) {
    if (depth > maxDepth) {
      throw StateError(
        'max_depth_exceeded: depth $depth > maxDepth $maxDepth while encoding CertificationDecision',
      );
    }
    final map = <String, Object?>{};
    map['run'] = this.run;
    map['reason'] = this.reason;
    final _evidence = this.evidence;
    if (_evidence != null) {
      map['evidence'] = _evidence.toWire(depth: depth + 1, maxDepth: maxDepth);
    }
    return map;
  }

  static ZorphyBoundaryResult<CertificationDecision> fromJson(
    Map<String, dynamic> json,
  ) {
    return CertificationDecision.fromWire(json);
  }

  Map<String, dynamic> toJson() {
    return toWire();
  }

  /// Resolves a JSON Pointer into a [ZorphyLens] over [CertificationDecision].
  ///
  /// One switch step per segment, so a pointer costs O(depth)
  /// — no regex, no mirrors, no reflective lookup.
  ///
  /// A pointer this node does not carry answers `null`.
  static ZorphyLens<CertificationDecision, Object?>? resolvePath(
    String pointer,
  ) {
    final separator = pointer.indexOf('/', 1);
    if (separator > 0) {
      final remainder = pointer.substring(separator);
      if (pointer.startsWith('/evidence/')) {
        final nested = CertificationEvidence.resolvePath(remainder);
        if (nested == null) return null;
        return ZorphyLens<CertificationDecision, Object?>(
          path: evidencePointer + nested.path,
          get: (root) {
            final evidence = root.evidence;
            return evidence == null ? null : nested.get(evidence);
          },
          set: (root, value) {
            final evidence = root.evidence;
            if (evidence == null) return root;
            if (value == null) return root;
            return root.copyWith(evidence: nested.set(evidence, value));
          },
        );
      }
    }
    return switch (pointer) {
      runPointer => ZorphyLens<CertificationDecision, Object?>(
        path: runPointer,
        get: (root) => root.run,
        set: (root, value) => root.copyWith(run: value as bool),
      ),
      reasonPointer => ZorphyLens<CertificationDecision, Object?>(
        path: reasonPointer,
        get: (root) => root.reason,
        set: (root, value) => root.copyWith(reason: value as String),
      ),
      evidencePointer => ZorphyLens<CertificationDecision, Object?>(
        path: evidencePointer,
        get: (root) => root.evidence,
        set: (root, value) =>
            root.copyWith(evidence: value as CertificationEvidence?),
      ),
      _ => null,
    };
  }
}

abstract interface class CertificationDecisionCopyWith {
  CertificationDecision call({
    bool? run,
    String? reason,
    Object? evidence = _sentinel,
  });
}

final class _CertificationDecisionCopyWith
    implements CertificationDecisionCopyWith {
  const _CertificationDecisionCopyWith(this._value);

  final CertificationDecision _value;

  @override
  CertificationDecision call({
    Object? run,
    Object? reason,
    Object? evidence = _sentinel,
  }) {
    _value;
    return CertificationDecision.fromTrusted(
      run: run == null ? _value.run : run as bool,
      reason: reason == null ? _value.reason : reason as String,
      evidence: _zorphyCopyWithIdentical(evidence, _sentinel)
          ? _value.evidence
          : evidence as CertificationEvidence?,
    );
  }
}

class CertificationDecisionMockData {
  CertificationDecisionMockData._();

  static CertificationDecision single({int seed = 0, int depth = 0}) {
    if (depth > 8) {
      throw UnsupportedError(
        'CertificationDecisionMockData cannot seed a cyclic contract graph: the nested chain is deeper than 8 levels',
      );
    }
    return CertificationDecision.fromTrusted(
      run: (seed + 291) % 2 == 0,
      reason: 'reason-${seed}',
      evidence: CertificationEvidenceMockData.maybeSingle(
        seed: seed,
        depth: depth + 1,
      ),
    );
  }

  static CertificationDecision? maybeSingle({int seed = 0, int depth = 0}) {
    try {
      return single(seed: seed, depth: depth);
    } on UnsupportedError {
      return null;
    }
  }

  static List<CertificationDecision> list({int count = 10}) {
    return List<CertificationDecision>.generate(
      count,
      (index) => single(seed: index),
    );
  }
}

class CertificationDecisionWireFixtures {
  CertificationDecisionWireFixtures._();

  static Map<String, Object?> validMap({int seed = 0}) {
    return CertificationDecisionMockData.single(seed: seed).toWire();
  }

  static List<Map<String, Object?>> corruptMaps() {
    final base = validMap();
    final maps = <Map<String, Object?>>[];
    maps.add(Map<String, Object?>.of(base)..remove('run'));
    maps.add(Map<String, Object?>.of(base)..['run'] = 'not-a-bool');
    maps.add(Map<String, Object?>.of(base)..remove('reason'));
    maps.add(Map<String, Object?>.of(base)..['reason'] = 12345);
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

List<FieldViolation> _boundaryPrefix(
  List<FieldViolation> violations,
  String path,
) {
  return violations
      .map(
        (violation) => FieldViolation(
          path: path + violation.path,
          expected: violation.expected,
          actual: violation.actual,
          code: violation.code,
        ),
      )
      .toList();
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

Map<String, Object?>? _boundaryObject(
  Object? value,
  String path,
  List<FieldViolation> violations,
) {
  if (value is Map<String, Object?>) {
    return value;
  }
  violations.add(
    FieldViolation(
      path: path,
      expected: 'Map<String, Object?>',
      actual: _boundaryDescribe(value),
    ),
  );
  return null;
}

DateTime? _boundaryDateTime(
  Object? value,
  String path,
  List<FieldViolation> violations,
) {
  if (value is DateTime) {
    return value;
  }
  if (value is String) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) {
      return parsed;
    }
  }
  violations.add(
    FieldViolation(
      path: path,
      expected: 'DateTime (ISO-8601 String)',
      actual: _boundaryDescribe(value),
    ),
  );
  return null;
}

/// Typed lenses over [CertificationEvidence] — one per writable field.
///
/// Compose with `then` to reach a nested value:
/// `CertificationEvidence.lenses.<field>.then(<Nested>.lenses.<leaf>)`.
final class CertificationEvidenceLenses {
  const CertificationEvidenceLenses();

  ZorphyLens<CertificationEvidence, String> get head =>
      const ZorphyLens<CertificationEvidence, String>(
        path: CertificationEvidence.headPointer,
        get: _getHead,
        set: _setHead,
      );

  static String _getHead(CertificationEvidence root) => root.head;

  static CertificationEvidence _setHead(
    CertificationEvidence root,
    String value,
  ) => root.copyWith(head: value);

  ZorphyLens<CertificationEvidence, String> get scope =>
      const ZorphyLens<CertificationEvidence, String>(
        path: CertificationEvidence.scopePointer,
        get: _getScope,
        set: _setScope,
      );

  static String _getScope(CertificationEvidence root) => root.scope;

  static CertificationEvidence _setScope(
    CertificationEvidence root,
    String value,
  ) => root.copyWith(scope: value);

  ZorphyLens<CertificationEvidence, String> get conclusion =>
      const ZorphyLens<CertificationEvidence, String>(
        path: CertificationEvidence.conclusionPointer,
        get: _getConclusion,
        set: _setConclusion,
      );

  static String _getConclusion(CertificationEvidence root) => root.conclusion;

  static CertificationEvidence _setConclusion(
    CertificationEvidence root,
    String value,
  ) => root.copyWith(conclusion: value);

  ZorphyLens<CertificationEvidence, bool> get complete =>
      const ZorphyLens<CertificationEvidence, bool>(
        path: CertificationEvidence.completePointer,
        get: _getComplete,
        set: _setComplete,
      );

  static bool _getComplete(CertificationEvidence root) => root.complete;

  static CertificationEvidence _setComplete(
    CertificationEvidence root,
    bool value,
  ) => root.copyWith(complete: value);

  ZorphyLens<CertificationEvidence, int> get shards =>
      const ZorphyLens<CertificationEvidence, int>(
        path: CertificationEvidence.shardsPointer,
        get: _getShards,
        set: _setShards,
      );

  static int _getShards(CertificationEvidence root) => root.shards;

  static CertificationEvidence _setShards(
    CertificationEvidence root,
    int value,
  ) => root.copyWith(shards: value);

  ZorphyLens<CertificationEvidence, int> get expectedShards =>
      const ZorphyLens<CertificationEvidence, int>(
        path: CertificationEvidence.expectedShardsPointer,
        get: _getExpectedShards,
        set: _setExpectedShards,
      );

  static int _getExpectedShards(CertificationEvidence root) =>
      root.expectedShards;

  static CertificationEvidence _setExpectedShards(
    CertificationEvidence root,
    int value,
  ) => root.copyWith(expectedShards: value);

  ZorphyLens<CertificationEvidence, int> get killRate =>
      const ZorphyLens<CertificationEvidence, int>(
        path: CertificationEvidence.killRatePointer,
        get: _getKillRate,
        set: _setKillRate,
      );

  static int _getKillRate(CertificationEvidence root) => root.killRate;

  static CertificationEvidence _setKillRate(
    CertificationEvidence root,
    int value,
  ) => root.copyWith(killRate: value);

  ZorphyLens<CertificationEvidence, DateTime?> get completedAt =>
      const ZorphyLens<CertificationEvidence, DateTime?>(
        path: CertificationEvidence.completedAtPointer,
        get: _getCompletedAt,
        set: _setCompletedAt,
      );

  static DateTime? _getCompletedAt(CertificationEvidence root) =>
      root.completedAt;

  static CertificationEvidence _setCompletedAt(
    CertificationEvidence root,
    DateTime? value,
  ) => root.copyWith(completedAt: value);
}

/// Typed lenses over [CertificationDecision] — one per writable field.
///
/// Compose with `then` to reach a nested value:
/// `CertificationDecision.lenses.<field>.then(<Nested>.lenses.<leaf>)`.
final class CertificationDecisionLenses {
  const CertificationDecisionLenses();

  ZorphyLens<CertificationDecision, bool> get run =>
      const ZorphyLens<CertificationDecision, bool>(
        path: CertificationDecision.runPointer,
        get: _getRun,
        set: _setRun,
      );

  static bool _getRun(CertificationDecision root) => root.run;

  static CertificationDecision _setRun(
    CertificationDecision root,
    bool value,
  ) => root.copyWith(run: value);

  ZorphyLens<CertificationDecision, String> get reason =>
      const ZorphyLens<CertificationDecision, String>(
        path: CertificationDecision.reasonPointer,
        get: _getReason,
        set: _setReason,
      );

  static String _getReason(CertificationDecision root) => root.reason;

  static CertificationDecision _setReason(
    CertificationDecision root,
    String value,
  ) => root.copyWith(reason: value);

  ZorphyLens<CertificationDecision, CertificationEvidence?> get evidence =>
      const ZorphyLens<CertificationDecision, CertificationEvidence?>(
        path: CertificationDecision.evidencePointer,
        get: _getEvidence,
        set: _setEvidence,
      );

  static CertificationEvidence? _getEvidence(CertificationDecision root) =>
      root.evidence;

  static CertificationDecision _setEvidence(
    CertificationDecision root,
    CertificationEvidence? value,
  ) => root.copyWith(evidence: value);
}

/// Typed field descriptors over [CertificationEvidence] — one
/// `ZorphyField` per payload field, inherited fields
/// included (issue #247).
///
/// Query with the predicate methods, sort with `asc` /
/// `desc`, resolve wire pointers through
/// `CertificationEvidenceFields.all`.
abstract final class CertificationEvidenceFields {
  static const ZorphyField<CertificationEvidence, String> head =
      ZorphyField<CertificationEvidence, String>(
        name: 'head',
        jsonKey: 'head',
        pointer: CertificationEvidence.headPointer,
        get: _getHead,
        set: _setHead,
      );

  static const ZorphyField<CertificationEvidence, String> scope =
      ZorphyField<CertificationEvidence, String>(
        name: 'scope',
        jsonKey: 'scope',
        pointer: CertificationEvidence.scopePointer,
        get: _getScope,
        set: _setScope,
      );

  static const ZorphyField<CertificationEvidence, String> conclusion =
      ZorphyField<CertificationEvidence, String>(
        name: 'conclusion',
        jsonKey: 'conclusion',
        pointer: CertificationEvidence.conclusionPointer,
        get: _getConclusion,
        set: _setConclusion,
      );

  static const ZorphyField<CertificationEvidence, bool> complete =
      ZorphyField<CertificationEvidence, bool>(
        name: 'complete',
        jsonKey: 'complete',
        pointer: CertificationEvidence.completePointer,
        get: _getComplete,
        set: _setComplete,
      );

  static const ZorphyField<CertificationEvidence, int> shards =
      ZorphyField<CertificationEvidence, int>(
        name: 'shards',
        jsonKey: 'shards',
        pointer: CertificationEvidence.shardsPointer,
        get: _getShards,
        set: _setShards,
      );

  static const ZorphyField<CertificationEvidence, int> expectedShards =
      ZorphyField<CertificationEvidence, int>(
        name: 'expectedShards',
        jsonKey: 'expectedShards',
        pointer: CertificationEvidence.expectedShardsPointer,
        get: _getExpectedShards,
        set: _setExpectedShards,
      );

  static const ZorphyField<CertificationEvidence, int> killRate =
      ZorphyField<CertificationEvidence, int>(
        name: 'killRate',
        jsonKey: 'killRate',
        pointer: CertificationEvidence.killRatePointer,
        get: _getKillRate,
        set: _setKillRate,
      );

  static const ZorphyField<CertificationEvidence, DateTime?> completedAt =
      ZorphyField<CertificationEvidence, DateTime?>(
        name: 'completedAt',
        jsonKey: 'completedAt',
        pointer: CertificationEvidence.completedAtPointer,
        get: _getCompletedAt,
        set: _setCompletedAt,
      );

  static final List<ZorphyField<CertificationEvidence, Object?>> all =
      List.unmodifiable([
        head.asObject,
        scope.asObject,
        conclusion.asObject,
        complete.asObject,
        shards.asObject,
        expectedShards.asObject,
        killRate.asObject,
        completedAt.asObject,
      ]);

  static String _getHead(CertificationEvidence root) => root.head;

  static CertificationEvidence _setHead(
    CertificationEvidence root,
    String value,
  ) => root.copyWith(head: value);

  static String _getScope(CertificationEvidence root) => root.scope;

  static CertificationEvidence _setScope(
    CertificationEvidence root,
    String value,
  ) => root.copyWith(scope: value);

  static String _getConclusion(CertificationEvidence root) => root.conclusion;

  static CertificationEvidence _setConclusion(
    CertificationEvidence root,
    String value,
  ) => root.copyWith(conclusion: value);

  static bool _getComplete(CertificationEvidence root) => root.complete;

  static CertificationEvidence _setComplete(
    CertificationEvidence root,
    bool value,
  ) => root.copyWith(complete: value);

  static int _getShards(CertificationEvidence root) => root.shards;

  static CertificationEvidence _setShards(
    CertificationEvidence root,
    int value,
  ) => root.copyWith(shards: value);

  static int _getExpectedShards(CertificationEvidence root) =>
      root.expectedShards;

  static CertificationEvidence _setExpectedShards(
    CertificationEvidence root,
    int value,
  ) => root.copyWith(expectedShards: value);

  static int _getKillRate(CertificationEvidence root) => root.killRate;

  static CertificationEvidence _setKillRate(
    CertificationEvidence root,
    int value,
  ) => root.copyWith(killRate: value);

  static DateTime? _getCompletedAt(CertificationEvidence root) =>
      root.completedAt;

  static CertificationEvidence _setCompletedAt(
    CertificationEvidence root,
    DateTime? value,
  ) => root.copyWith(completedAt: value);
}

/// Typed field descriptors over [CertificationDecision] — one
/// `ZorphyField` per payload field, inherited fields
/// included (issue #247).
///
/// Query with the predicate methods, sort with `asc` /
/// `desc`, resolve wire pointers through
/// `CertificationDecisionFields.all`.
abstract final class CertificationDecisionFields {
  static const ZorphyField<CertificationDecision, bool> run =
      ZorphyField<CertificationDecision, bool>(
        name: 'run',
        jsonKey: 'run',
        pointer: CertificationDecision.runPointer,
        get: _getRun,
        set: _setRun,
      );

  static const ZorphyField<CertificationDecision, String> reason =
      ZorphyField<CertificationDecision, String>(
        name: 'reason',
        jsonKey: 'reason',
        pointer: CertificationDecision.reasonPointer,
        get: _getReason,
        set: _setReason,
      );

  static const ZorphyField<CertificationDecision, CertificationEvidence?>
  evidence = ZorphyField<CertificationDecision, CertificationEvidence?>(
    name: 'evidence',
    jsonKey: 'evidence',
    pointer: CertificationDecision.evidencePointer,
    get: _getEvidence,
    set: _setEvidence,
  );

  static final List<ZorphyField<CertificationDecision, Object?>> all =
      List.unmodifiable([run.asObject, reason.asObject, evidence.asObject]);

  static bool _getRun(CertificationDecision root) => root.run;

  static CertificationDecision _setRun(
    CertificationDecision root,
    bool value,
  ) => root.copyWith(run: value);

  static String _getReason(CertificationDecision root) => root.reason;

  static CertificationDecision _setReason(
    CertificationDecision root,
    String value,
  ) => root.copyWith(reason: value);

  static CertificationEvidence? _getEvidence(CertificationDecision root) =>
      root.evidence;

  static CertificationDecision _setEvidence(
    CertificationDecision root,
    CertificationEvidence? value,
  ) => root.copyWith(evidence: value);
}

/// The reflection-free value descriptor for [CertificationEvidence] (arrrrny/zorphy#1167).
final class _CertificationEvidenceDescriptor
    implements ZorphyValueDescriptor<CertificationEvidence> {
  const _CertificationEvidenceDescriptor._();

  static final List<ZorphyDescriptorField<CertificationEvidence, Object?>>
  _descriptorAllFields = [
    (ZorphyDescriptorField<CertificationEvidence, Object?>(
      'head',
      (entity) => entity.head,
      (entity, value) => entity.copyWith(head: value as String),
    )),
    (ZorphyDescriptorField<CertificationEvidence, Object?>(
      'scope',
      (entity) => entity.scope,
      (entity, value) => entity.copyWith(scope: value as String),
    )),
    (ZorphyDescriptorField<CertificationEvidence, Object?>(
      'conclusion',
      (entity) => entity.conclusion,
      (entity, value) => entity.copyWith(conclusion: value as String),
    )),
    (ZorphyDescriptorField<CertificationEvidence, Object?>(
      'complete',
      (entity) => entity.complete,
      (entity, value) => entity.copyWith(complete: value as bool),
    )),
    (ZorphyDescriptorField<CertificationEvidence, Object?>(
      'shards',
      (entity) => entity.shards,
      (entity, value) => entity.copyWith(shards: value as int),
    )),
    (ZorphyDescriptorField<CertificationEvidence, Object?>(
      'expectedShards',
      (entity) => entity.expectedShards,
      (entity, value) => entity.copyWith(expectedShards: value as int),
    )),
    (ZorphyDescriptorField<CertificationEvidence, Object?>(
      'killRate',
      (entity) => entity.killRate,
      (entity, value) => entity.copyWith(killRate: value as int),
    )),
    (ZorphyDescriptorField<CertificationEvidence, Object?>(
      'completedAt',
      (entity) => entity.completedAt,
      (entity, value) => entity.copyWith(completedAt: value as DateTime?),
    )),
  ];

  static final List<String> _descriptorPointers = [
    CertificationEvidence.headPointer,
    CertificationEvidence.scopePointer,
    CertificationEvidence.conclusionPointer,
    CertificationEvidence.completePointer,
    CertificationEvidence.shardsPointer,
    CertificationEvidence.expectedShardsPointer,
    CertificationEvidence.killRatePointer,
    CertificationEvidence.completedAtPointer,
  ];

  static final List<String> _descriptorWirePointers = [
    CertificationEvidence.headPointer,
    CertificationEvidence.scopePointer,
    CertificationEvidence.conclusionPointer,
    CertificationEvidence.completePointer,
    CertificationEvidence.shardsPointer,
    CertificationEvidence.expectedShardsPointer,
    CertificationEvidence.killRatePointer,
    CertificationEvidence.completedAtPointer,
  ];

  String get typeName {
    return 'CertificationEvidence';
  }

  List<ZorphyDescriptorField<CertificationEvidence, Object?>> get fields {
    return [
      ZorphyDescriptorField<CertificationEvidence, Object?>(
        'head',
        (entity) => entity.head,
        (entity, value) => entity.copyWith(head: value as String),
      ),
      ZorphyDescriptorField<CertificationEvidence, Object?>(
        'scope',
        (entity) => entity.scope,
        (entity, value) => entity.copyWith(scope: value as String),
      ),
      ZorphyDescriptorField<CertificationEvidence, Object?>(
        'conclusion',
        (entity) => entity.conclusion,
        (entity, value) => entity.copyWith(conclusion: value as String),
      ),
      ZorphyDescriptorField<CertificationEvidence, Object?>(
        'complete',
        (entity) => entity.complete,
        (entity, value) => entity.copyWith(complete: value as bool),
      ),
      ZorphyDescriptorField<CertificationEvidence, Object?>(
        'shards',
        (entity) => entity.shards,
        (entity, value) => entity.copyWith(shards: value as int),
      ),
      ZorphyDescriptorField<CertificationEvidence, Object?>(
        'expectedShards',
        (entity) => entity.expectedShards,
        (entity, value) => entity.copyWith(expectedShards: value as int),
      ),
      ZorphyDescriptorField<CertificationEvidence, Object?>(
        'killRate',
        (entity) => entity.killRate,
        (entity, value) => entity.copyWith(killRate: value as int),
      ),
      ZorphyDescriptorField<CertificationEvidence, Object?>(
        'completedAt',
        (entity) => entity.completedAt,
        (entity, value) => entity.copyWith(completedAt: value as DateTime?),
      ),
    ];
  }

  Map<String, Object?> toWire(CertificationEvidence entity) {
    return entity.toWire();
  }

  ZorphyBoundaryResult<CertificationEvidence> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
  }) {
    return CertificationEvidence.fromWire(raw, mode: mode);
  }

  ZorphyDescriptorField<CertificationEvidence, Object?>? fieldByPath(
    String jsonPointer,
  ) {
    return _descriptorByPointer(jsonPointer);
  }

  static ZorphyDescriptorField<CertificationEvidence, Object?>?
  _descriptorByPointer(String pointer) {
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

/// The reflection-free value descriptor for [CertificationDecision] (arrrrny/zorphy#1167).
final class _CertificationDecisionDescriptor
    implements ZorphyValueDescriptor<CertificationDecision> {
  const _CertificationDecisionDescriptor._();

  static final List<ZorphyDescriptorField<CertificationDecision, Object?>>
  _descriptorAllFields = [
    (ZorphyDescriptorField<CertificationDecision, Object?>(
      'run',
      (entity) => entity.run,
      (entity, value) => entity.copyWith(run: value as bool),
    )),
    (ZorphyDescriptorField<CertificationDecision, Object?>(
      'reason',
      (entity) => entity.reason,
      (entity, value) => entity.copyWith(reason: value as String),
    )),
    (ZorphyDescriptorField<CertificationDecision, Object?>(
      'evidence',
      (entity) => entity.evidence,
      (entity, value) =>
          entity.copyWith(evidence: value as CertificationEvidence?),
    )),
  ];

  static final List<String> _descriptorPointers = [
    CertificationDecision.runPointer,
    CertificationDecision.reasonPointer,
    CertificationDecision.evidencePointer,
  ];

  static final List<String> _descriptorWirePointers = [
    CertificationDecision.runPointer,
    CertificationDecision.reasonPointer,
    CertificationDecision.evidencePointer,
  ];

  String get typeName {
    return 'CertificationDecision';
  }

  List<ZorphyDescriptorField<CertificationDecision, Object?>> get fields {
    return [
      ZorphyDescriptorField<CertificationDecision, Object?>(
        'run',
        (entity) => entity.run,
        (entity, value) => entity.copyWith(run: value as bool),
      ),
      ZorphyDescriptorField<CertificationDecision, Object?>(
        'reason',
        (entity) => entity.reason,
        (entity, value) => entity.copyWith(reason: value as String),
      ),
      ZorphyDescriptorField<CertificationDecision, Object?>(
        'evidence',
        (entity) => entity.evidence,
        (entity, value) =>
            entity.copyWith(evidence: value as CertificationEvidence?),
      ),
    ];
  }

  Map<String, Object?> toWire(CertificationDecision entity) {
    return entity.toWire();
  }

  ZorphyBoundaryResult<CertificationDecision> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
  }) {
    return CertificationDecision.fromWire(raw, mode: mode);
  }

  ZorphyDescriptorField<CertificationDecision, Object?>? fieldByPath(
    String jsonPointer,
  ) {
    return _descriptorByPointer(jsonPointer);
  }

  static ZorphyDescriptorField<CertificationDecision, Object?>?
  _descriptorByPointer(String pointer) {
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
