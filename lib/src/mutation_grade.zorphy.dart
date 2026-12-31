// dart format width=80
part of 'mutation_grade.dart';

// ignore_for_file: type=lint
final class _ZorphyCopyWithSentinel {
  const _ZorphyCopyWithSentinel();
}

const Object _sentinel = _ZorphyCopyWithSentinel();
bool _zorphyCopyWithIdentical(Object? a, Object? b) {
  return identical(a, b);
}

final class SurvivorWire
    implements ZorphyValueBase, ZorphyBoundedWireEncodable {
  const SurvivorWire.fromTrusted({
    required this.file,
    this.line,
    required this.mutator,
  });

  final String file;

  final int? line;

  final String mutator;

  static const SurvivorWireLenses lenses = SurvivorWireLenses();

  static const ZorphyValueDescriptor<SurvivorWire> descriptor =
      _SurvivorWireDescriptor._();

  static const String filePointer = '/file';

  static const String linePointer = '/line';

  static const String mutatorPointer = '/mutator';

  SurvivorWireCopyWith get copyWith => _SurvivorWireCopyWith(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SurvivorWire &&
        this.file == other.file &&
        this.line == other.line &&
        this.mutator == other.mutator;
  }

  @override
  int get hashCode => Object.hashAll([file, line, mutator]);

  @override
  String toString() =>
      'SurvivorWire(file: ${file}, line: ${line}, mutator: ${mutator})';

  static ZorphyBoundaryResult<SurvivorWire> fromWire(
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
      return BoundaryErr<SurvivorWire>(
        targetType: 'SurvivorWire',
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
        if (!<String>{'file', 'line', 'mutator'}.contains(key)) {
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
    final Object? raw_file = rawMap['file'];
    final String? _file = _boundaryAs<String>(
      raw_file,
      filePointer,
      violations,
    );
    final Object? raw_line = rawMap['line'];
    int? _line;
    if (raw_line != null) {
      _line = _boundaryAs<int>(raw_line, linePointer, violations);
    }
    final Object? raw_mutator = rawMap['mutator'];
    final String? _mutator = _boundaryAs<String>(
      raw_mutator,
      mutatorPointer,
      violations,
    );
    if (violations.isNotEmpty) {
      return BoundaryErr<SurvivorWire>(
        targetType: 'SurvivorWire',
        violations: violations,
      );
    }
    return BoundaryOk<SurvivorWire>(
      SurvivorWire.fromTrusted(file: _file!, line: _line, mutator: _mutator!),
    );
  }

  Map<String, Object?> toWire({int depth = 0, int maxDepth = 64}) {
    if (depth > maxDepth) {
      throw StateError(
        'max_depth_exceeded: depth $depth > maxDepth $maxDepth while encoding SurvivorWire',
      );
    }
    final map = <String, Object?>{};
    map['file'] = this.file;
    final _line = this.line;
    if (_line != null) {
      map['line'] = _line;
    }
    map['mutator'] = this.mutator;
    return map;
  }

  static ZorphyBoundaryResult<SurvivorWire> fromJson(
    Map<String, dynamic> json,
  ) {
    return SurvivorWire.fromWire(json);
  }

  Map<String, dynamic> toJson() {
    return toWire();
  }

  /// Resolves a JSON Pointer into a [ZorphyLens] over [SurvivorWire].
  ///
  /// One switch step per segment, so a pointer costs O(depth)
  /// — no regex, no mirrors, no reflective lookup.
  ///
  /// A pointer this node does not carry answers `null`.
  static ZorphyLens<SurvivorWire, Object?>? resolvePath(String pointer) {
    return switch (pointer) {
      filePointer => ZorphyLens<SurvivorWire, Object?>(
        path: filePointer,
        get: (root) => root.file,
        set: (root, value) => root.copyWith(file: value as String),
      ),
      linePointer => ZorphyLens<SurvivorWire, Object?>(
        path: linePointer,
        get: (root) => root.line,
        set: (root, value) => root.copyWith(line: value as int?),
      ),
      mutatorPointer => ZorphyLens<SurvivorWire, Object?>(
        path: mutatorPointer,
        get: (root) => root.mutator,
        set: (root, value) => root.copyWith(mutator: value as String),
      ),
      _ => null,
    };
  }
}

abstract interface class SurvivorWireCopyWith {
  SurvivorWire call({String? file, Object? line = _sentinel, String? mutator});
}

final class _SurvivorWireCopyWith implements SurvivorWireCopyWith {
  const _SurvivorWireCopyWith(this._value);

  final SurvivorWire _value;

  @override
  SurvivorWire call({Object? file, Object? line = _sentinel, Object? mutator}) {
    _value;
    return SurvivorWire.fromTrusted(
      file: file == null ? _value.file : file as String,
      line: _zorphyCopyWithIdentical(line, _sentinel)
          ? _value.line
          : line as int?,
      mutator: mutator == null ? _value.mutator : mutator as String,
    );
  }
}

class SurvivorWireMockData {
  SurvivorWireMockData._();

  static SurvivorWire single({int seed = 0, int depth = 0}) {
    return SurvivorWire.fromTrusted(
      file: 'file-${seed}',
      line: seed % 97 + 844,
      mutator: 'mutator-${seed}',
    );
  }

  static SurvivorWire? maybeSingle({int seed = 0, int depth = 0}) {
    try {
      return single(seed: seed, depth: depth);
    } on UnsupportedError {
      return null;
    }
  }

  static List<SurvivorWire> list({int count = 10}) {
    return List<SurvivorWire>.generate(count, (index) => single(seed: index));
  }
}

final class MutationSummary
    implements ZorphyValueBase, ZorphyBoundedWireEncodable {
  MutationSummary.fromTrusted({
    required this.passed,
    required this.total,
    required this.killed,
    required this.excluded,
    required this.blocked,
    required this.survived,
    required List<String> zeroMutantFiles,
    required List<SurvivorWire> survivors,
  }) : zeroMutantFiles = List<String>.unmodifiable(zeroMutantFiles),
       survivors = List<SurvivorWire>.unmodifiable(survivors);

  final bool passed;

  final int total;

  final int killed;

  final int excluded;

  final int blocked;

  final int survived;

  final List<String> zeroMutantFiles;

  final List<SurvivorWire> survivors;

  static const MutationSummaryLenses lenses = MutationSummaryLenses();

  static const ZorphyValueDescriptor<MutationSummary> descriptor =
      _MutationSummaryDescriptor._();

  static const String passedPointer = '/passed';

  static const String totalPointer = '/total';

  static const String killedPointer = '/killed';

  static const String excludedPointer = '/excluded';

  static const String blockedPointer = '/blocked';

  static const String survivedPointer = '/survived';

  static const String zeroMutantFilesPointer = '/zeroMutantFiles';

  static const String survivorsPointer = '/survivors';

  MutationSummaryCopyWith get copyWith => _MutationSummaryCopyWith(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MutationSummary &&
        this.passed == other.passed &&
        this.total == other.total &&
        this.killed == other.killed &&
        this.excluded == other.excluded &&
        this.blocked == other.blocked &&
        this.survived == other.survived &&
        ZorphyCollections.equals(this.zeroMutantFiles, other.zeroMutantFiles) &&
        ZorphyCollections.equals(this.survivors, other.survivors);
  }

  @override
  int get hashCode => Object.hashAll([
    passed,
    total,
    killed,
    excluded,
    blocked,
    survived,
    ZorphyCollections.hash(zeroMutantFiles),
    ZorphyCollections.hash(survivors),
  ]);

  @override
  String toString() =>
      'MutationSummary(passed: ${passed}, total: ${total}, killed: ${killed}, excluded: ${excluded}, blocked: ${blocked}, survived: ${survived}, zeroMutantFiles: ${zeroMutantFiles}, survivors: ${survivors})';

  static ZorphyBoundaryResult<MutationSummary> fromWire(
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
      return BoundaryErr<MutationSummary>(
        targetType: 'MutationSummary',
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
          'excluded',
          'blocked',
          'survived',
          'zeroMutantFiles',
          'survivors',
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
    final Object? raw_excluded = rawMap['excluded'];
    final int? _excluded = _boundaryAs<int>(
      raw_excluded,
      excludedPointer,
      violations,
    );
    final Object? raw_blocked = rawMap['blocked'];
    final int? _blocked = _boundaryAs<int>(
      raw_blocked,
      blockedPointer,
      violations,
    );
    final Object? raw_survived = rawMap['survived'];
    final int? _survived = _boundaryAs<int>(
      raw_survived,
      survivedPointer,
      violations,
    );
    final Object? raw_zeroMutantFiles = rawMap['zeroMutantFiles'];
    List<String>? _zeroMutantFiles;
    final list_zeroMutantFiles = _boundaryList(
      raw_zeroMutantFiles,
      zeroMutantFilesPointer,
      violations,
    );
    if (list_zeroMutantFiles != null) {
      final decoded_zeroMutantFiles = <String>[];
      for (var i = 0; i < list_zeroMutantFiles.length; i++) {
        final path_zeroMutantFiles = zeroMutantFilesPointer + '[$i]';
        final element_zeroMutantFiles = _boundaryAs<String>(
          list_zeroMutantFiles[i],
          path_zeroMutantFiles,
          violations,
        );
        if (element_zeroMutantFiles != null) {
          decoded_zeroMutantFiles.add(element_zeroMutantFiles);
        }
      }
      _zeroMutantFiles = decoded_zeroMutantFiles;
    }
    final Object? raw_survivors = rawMap['survivors'];
    List<SurvivorWire>? _survivors;
    final list_survivors = _boundaryList(
      raw_survivors,
      survivorsPointer,
      violations,
    );
    if (list_survivors != null) {
      final decoded_survivors = <SurvivorWire>[];
      for (var i = 0; i < list_survivors.length; i++) {
        final path_survivors = survivorsPointer + '[$i]';
        final element_survivors = _boundaryObject(
          list_survivors[i],
          path_survivors,
          violations,
        );
        if (element_survivors != null) {
          SurvivorWire.fromWire(
            element_survivors,
            mode: mode,
            depth: depth + 1,
            maxDepth: maxDepth,
          ).fold(
            (value) => decoded_survivors.add(value),
            (error) => violations.addAll(
              _boundaryPrefix(error.violations, path_survivors),
            ),
          );
        }
      }
      _survivors = decoded_survivors;
    }
    if (violations.isNotEmpty) {
      return BoundaryErr<MutationSummary>(
        targetType: 'MutationSummary',
        violations: violations,
      );
    }
    return BoundaryOk<MutationSummary>(
      MutationSummary.fromTrusted(
        passed: _passed!,
        total: _total!,
        killed: _killed!,
        excluded: _excluded!,
        blocked: _blocked!,
        survived: _survived!,
        zeroMutantFiles: _zeroMutantFiles!,
        survivors: _survivors!,
      ),
    );
  }

  Map<String, Object?> toWire({int depth = 0, int maxDepth = 64}) {
    if (depth > maxDepth) {
      throw StateError(
        'max_depth_exceeded: depth $depth > maxDepth $maxDepth while encoding MutationSummary',
      );
    }
    final map = <String, Object?>{};
    map['passed'] = this.passed;
    map['total'] = this.total;
    map['killed'] = this.killed;
    map['excluded'] = this.excluded;
    map['blocked'] = this.blocked;
    map['survived'] = this.survived;
    map['zeroMutantFiles'] = this.zeroMutantFiles;
    map['survivors'] = this.survivors
        .map((e) => e.toWire(depth: depth + 1, maxDepth: maxDepth))
        .toList();
    return map;
  }

  static ZorphyBoundaryResult<MutationSummary> fromJson(
    Map<String, dynamic> json,
  ) {
    return MutationSummary.fromWire(json);
  }

  Map<String, dynamic> toJson() {
    return toWire();
  }

  /// Resolves a JSON Pointer into a [ZorphyLens] over [MutationSummary].
  ///
  /// One switch step per segment, so a pointer costs O(depth)
  /// — no regex, no mirrors, no reflective lookup.
  ///
  /// A pointer this node does not carry answers `null`.
  static ZorphyLens<MutationSummary, Object?>? resolvePath(String pointer) {
    return switch (pointer) {
      passedPointer => ZorphyLens<MutationSummary, Object?>(
        path: passedPointer,
        get: (root) => root.passed,
        set: (root, value) => root.copyWith(passed: value as bool),
      ),
      totalPointer => ZorphyLens<MutationSummary, Object?>(
        path: totalPointer,
        get: (root) => root.total,
        set: (root, value) => root.copyWith(total: value as int),
      ),
      killedPointer => ZorphyLens<MutationSummary, Object?>(
        path: killedPointer,
        get: (root) => root.killed,
        set: (root, value) => root.copyWith(killed: value as int),
      ),
      excludedPointer => ZorphyLens<MutationSummary, Object?>(
        path: excludedPointer,
        get: (root) => root.excluded,
        set: (root, value) => root.copyWith(excluded: value as int),
      ),
      blockedPointer => ZorphyLens<MutationSummary, Object?>(
        path: blockedPointer,
        get: (root) => root.blocked,
        set: (root, value) => root.copyWith(blocked: value as int),
      ),
      survivedPointer => ZorphyLens<MutationSummary, Object?>(
        path: survivedPointer,
        get: (root) => root.survived,
        set: (root, value) => root.copyWith(survived: value as int),
      ),
      zeroMutantFilesPointer => ZorphyLens<MutationSummary, Object?>(
        path: zeroMutantFilesPointer,
        get: (root) => root.zeroMutantFiles,
        set: (root, value) =>
            root.copyWith(zeroMutantFiles: value as List<String>),
      ),
      survivorsPointer => ZorphyLens<MutationSummary, Object?>(
        path: survivorsPointer,
        get: (root) => root.survivors,
        set: (root, value) =>
            root.copyWith(survivors: value as List<SurvivorWire>),
      ),
      _ => null,
    };
  }
}

abstract interface class MutationSummaryCopyWith {
  MutationSummary call({
    bool? passed,
    int? total,
    int? killed,
    int? excluded,
    int? blocked,
    int? survived,
    List<String>? zeroMutantFiles,
    List<SurvivorWire>? survivors,
  });
}

final class _MutationSummaryCopyWith implements MutationSummaryCopyWith {
  const _MutationSummaryCopyWith(this._value);

  final MutationSummary _value;

  @override
  MutationSummary call({
    Object? passed,
    Object? total,
    Object? killed,
    Object? excluded,
    Object? blocked,
    Object? survived,
    Object? zeroMutantFiles,
    Object? survivors,
  }) {
    _value;
    return MutationSummary.fromTrusted(
      passed: passed == null ? _value.passed : passed as bool,
      total: total == null ? _value.total : total as int,
      killed: killed == null ? _value.killed : killed as int,
      excluded: excluded == null ? _value.excluded : excluded as int,
      blocked: blocked == null ? _value.blocked : blocked as int,
      survived: survived == null ? _value.survived : survived as int,
      zeroMutantFiles: zeroMutantFiles == null
          ? _value.zeroMutantFiles
          : zeroMutantFiles as List<String>,
      survivors: survivors == null
          ? _value.survivors
          : survivors as List<SurvivorWire>,
    );
  }
}

class MutationSummaryMockData {
  MutationSummaryMockData._();

  static MutationSummary single({int seed = 0, int depth = 0}) {
    if (depth > 8) {
      throw UnsupportedError(
        'MutationSummaryMockData cannot seed a cyclic contract graph: the nested chain is deeper than 8 levels',
      );
    }
    return MutationSummary.fromTrusted(
      passed: seed.isEven,
      total: seed % 97 + 828,
      killed: seed % 97 + 309,
      excluded: seed % 97 + 26,
      blocked: seed % 97 + 244,
      survived: seed % 97 + 818,
      zeroMutantFiles: ['zeromutantfiles-${seed}'],
      survivors: [
        ?SurvivorWireMockData.maybeSingle(seed: seed, depth: depth + 1),
      ],
    );
  }

  static MutationSummary? maybeSingle({int seed = 0, int depth = 0}) {
    try {
      return single(seed: seed, depth: depth);
    } on UnsupportedError {
      return null;
    }
  }

  static List<MutationSummary> list({int count = 10}) {
    return List<MutationSummary>.generate(
      count,
      (index) => single(seed: index),
    );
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

List<Object?>? _boundaryList(
  Object? value,
  String path,
  List<FieldViolation> violations,
) {
  if (value is List<Object?>) {
    return value;
  }
  if (value is List) {
    return List<Object?>.of(value);
  }
  violations.add(
    FieldViolation(
      path: path,
      expected: 'List<Object?>',
      actual: _boundaryDescribe(value),
    ),
  );
  return null;
}

/// Typed lenses over [SurvivorWire] — one per writable field.
///
/// Compose with `then` to reach a nested value:
/// `SurvivorWire.lenses.<field>.then(<Nested>.lenses.<leaf>)`.
final class SurvivorWireLenses {
  const SurvivorWireLenses();

  ZorphyLens<SurvivorWire, String> get file =>
      const ZorphyLens<SurvivorWire, String>(
        path: SurvivorWire.filePointer,
        get: _getFile,
        set: _setFile,
      );

  static String _getFile(SurvivorWire root) => root.file;

  static SurvivorWire _setFile(SurvivorWire root, String value) =>
      root.copyWith(file: value);

  ZorphyLens<SurvivorWire, int?> get line =>
      const ZorphyLens<SurvivorWire, int?>(
        path: SurvivorWire.linePointer,
        get: _getLine,
        set: _setLine,
      );

  static int? _getLine(SurvivorWire root) => root.line;

  static SurvivorWire _setLine(SurvivorWire root, int? value) =>
      root.copyWith(line: value);

  ZorphyLens<SurvivorWire, String> get mutator =>
      const ZorphyLens<SurvivorWire, String>(
        path: SurvivorWire.mutatorPointer,
        get: _getMutator,
        set: _setMutator,
      );

  static String _getMutator(SurvivorWire root) => root.mutator;

  static SurvivorWire _setMutator(SurvivorWire root, String value) =>
      root.copyWith(mutator: value);
}

/// Typed lenses over [MutationSummary] — one per writable field.
///
/// Compose with `then` to reach a nested value:
/// `MutationSummary.lenses.<field>.then(<Nested>.lenses.<leaf>)`.
final class MutationSummaryLenses {
  const MutationSummaryLenses();

  ZorphyLens<MutationSummary, bool> get passed =>
      const ZorphyLens<MutationSummary, bool>(
        path: MutationSummary.passedPointer,
        get: _getPassed,
        set: _setPassed,
      );

  static bool _getPassed(MutationSummary root) => root.passed;

  static MutationSummary _setPassed(MutationSummary root, bool value) =>
      root.copyWith(passed: value);

  ZorphyLens<MutationSummary, int> get total =>
      const ZorphyLens<MutationSummary, int>(
        path: MutationSummary.totalPointer,
        get: _getTotal,
        set: _setTotal,
      );

  static int _getTotal(MutationSummary root) => root.total;

  static MutationSummary _setTotal(MutationSummary root, int value) =>
      root.copyWith(total: value);

  ZorphyLens<MutationSummary, int> get killed =>
      const ZorphyLens<MutationSummary, int>(
        path: MutationSummary.killedPointer,
        get: _getKilled,
        set: _setKilled,
      );

  static int _getKilled(MutationSummary root) => root.killed;

  static MutationSummary _setKilled(MutationSummary root, int value) =>
      root.copyWith(killed: value);

  ZorphyLens<MutationSummary, int> get excluded =>
      const ZorphyLens<MutationSummary, int>(
        path: MutationSummary.excludedPointer,
        get: _getExcluded,
        set: _setExcluded,
      );

  static int _getExcluded(MutationSummary root) => root.excluded;

  static MutationSummary _setExcluded(MutationSummary root, int value) =>
      root.copyWith(excluded: value);

  ZorphyLens<MutationSummary, int> get blocked =>
      const ZorphyLens<MutationSummary, int>(
        path: MutationSummary.blockedPointer,
        get: _getBlocked,
        set: _setBlocked,
      );

  static int _getBlocked(MutationSummary root) => root.blocked;

  static MutationSummary _setBlocked(MutationSummary root, int value) =>
      root.copyWith(blocked: value);

  ZorphyLens<MutationSummary, int> get survived =>
      const ZorphyLens<MutationSummary, int>(
        path: MutationSummary.survivedPointer,
        get: _getSurvived,
        set: _setSurvived,
      );

  static int _getSurvived(MutationSummary root) => root.survived;

  static MutationSummary _setSurvived(MutationSummary root, int value) =>
      root.copyWith(survived: value);

  ZorphyLens<MutationSummary, List<String>> get zeroMutantFiles =>
      const ZorphyLens<MutationSummary, List<String>>(
        path: MutationSummary.zeroMutantFilesPointer,
        get: _getZeroMutantFiles,
        set: _setZeroMutantFiles,
      );

  static List<String> _getZeroMutantFiles(MutationSummary root) =>
      root.zeroMutantFiles;

  static MutationSummary _setZeroMutantFiles(
    MutationSummary root,
    List<String> value,
  ) => root.copyWith(zeroMutantFiles: value);

  ZorphyLens<MutationSummary, List<SurvivorWire>> get survivors =>
      const ZorphyLens<MutationSummary, List<SurvivorWire>>(
        path: MutationSummary.survivorsPointer,
        get: _getSurvivors,
        set: _setSurvivors,
      );

  static List<SurvivorWire> _getSurvivors(MutationSummary root) =>
      root.survivors;

  static MutationSummary _setSurvivors(
    MutationSummary root,
    List<SurvivorWire> value,
  ) => root.copyWith(survivors: value);
}

/// Typed field descriptors over [SurvivorWire] — one
/// `ZorphyField` per payload field, inherited fields
/// included (issue #247).
///
/// Query with the predicate methods, sort with `asc` /
/// `desc`, resolve wire pointers through
/// `SurvivorWireFields.all`.
abstract final class SurvivorWireFields {
  static const ZorphyField<SurvivorWire, String> file =
      ZorphyField<SurvivorWire, String>(
        name: 'file',
        jsonKey: 'file',
        pointer: SurvivorWire.filePointer,
        get: _getFile,
        set: _setFile,
      );

  static const ZorphyField<SurvivorWire, int?> line =
      ZorphyField<SurvivorWire, int?>(
        name: 'line',
        jsonKey: 'line',
        pointer: SurvivorWire.linePointer,
        get: _getLine,
        set: _setLine,
      );

  static const ZorphyField<SurvivorWire, String> mutator =
      ZorphyField<SurvivorWire, String>(
        name: 'mutator',
        jsonKey: 'mutator',
        pointer: SurvivorWire.mutatorPointer,
        get: _getMutator,
        set: _setMutator,
      );

  static final List<ZorphyField<SurvivorWire, Object?>> all = List.unmodifiable(
    [file.asObject, line.asObject, mutator.asObject],
  );

  static String _getFile(SurvivorWire root) => root.file;

  static SurvivorWire _setFile(SurvivorWire root, String value) =>
      root.copyWith(file: value);

  static int? _getLine(SurvivorWire root) => root.line;

  static SurvivorWire _setLine(SurvivorWire root, int? value) =>
      root.copyWith(line: value);

  static String _getMutator(SurvivorWire root) => root.mutator;

  static SurvivorWire _setMutator(SurvivorWire root, String value) =>
      root.copyWith(mutator: value);
}

/// Typed field descriptors over [MutationSummary] — one
/// `ZorphyField` per payload field, inherited fields
/// included (issue #247).
///
/// Query with the predicate methods, sort with `asc` /
/// `desc`, resolve wire pointers through
/// `MutationSummaryFields.all`.
abstract final class MutationSummaryFields {
  static const ZorphyField<MutationSummary, bool> passed =
      ZorphyField<MutationSummary, bool>(
        name: 'passed',
        jsonKey: 'passed',
        pointer: MutationSummary.passedPointer,
        get: _getPassed,
        set: _setPassed,
      );

  static const ZorphyField<MutationSummary, int> total =
      ZorphyField<MutationSummary, int>(
        name: 'total',
        jsonKey: 'total',
        pointer: MutationSummary.totalPointer,
        get: _getTotal,
        set: _setTotal,
      );

  static const ZorphyField<MutationSummary, int> killed =
      ZorphyField<MutationSummary, int>(
        name: 'killed',
        jsonKey: 'killed',
        pointer: MutationSummary.killedPointer,
        get: _getKilled,
        set: _setKilled,
      );

  static const ZorphyField<MutationSummary, int> excluded =
      ZorphyField<MutationSummary, int>(
        name: 'excluded',
        jsonKey: 'excluded',
        pointer: MutationSummary.excludedPointer,
        get: _getExcluded,
        set: _setExcluded,
      );

  static const ZorphyField<MutationSummary, int> blocked =
      ZorphyField<MutationSummary, int>(
        name: 'blocked',
        jsonKey: 'blocked',
        pointer: MutationSummary.blockedPointer,
        get: _getBlocked,
        set: _setBlocked,
      );

  static const ZorphyField<MutationSummary, int> survived =
      ZorphyField<MutationSummary, int>(
        name: 'survived',
        jsonKey: 'survived',
        pointer: MutationSummary.survivedPointer,
        get: _getSurvived,
        set: _setSurvived,
      );

  static const ZorphyField<MutationSummary, List<String>> zeroMutantFiles =
      ZorphyField<MutationSummary, List<String>>(
        name: 'zeroMutantFiles',
        jsonKey: 'zeroMutantFiles',
        pointer: MutationSummary.zeroMutantFilesPointer,
        get: _getZeroMutantFiles,
        set: _setZeroMutantFiles,
      );

  static const ZorphyField<MutationSummary, List<SurvivorWire>> survivors =
      ZorphyField<MutationSummary, List<SurvivorWire>>(
        name: 'survivors',
        jsonKey: 'survivors',
        pointer: MutationSummary.survivorsPointer,
        get: _getSurvivors,
        set: _setSurvivors,
      );

  static final List<ZorphyField<MutationSummary, Object?>> all =
      List.unmodifiable([
        passed.asObject,
        total.asObject,
        killed.asObject,
        excluded.asObject,
        blocked.asObject,
        survived.asObject,
        zeroMutantFiles.asObject,
        survivors.asObject,
      ]);

  static bool _getPassed(MutationSummary root) => root.passed;

  static MutationSummary _setPassed(MutationSummary root, bool value) =>
      root.copyWith(passed: value);

  static int _getTotal(MutationSummary root) => root.total;

  static MutationSummary _setTotal(MutationSummary root, int value) =>
      root.copyWith(total: value);

  static int _getKilled(MutationSummary root) => root.killed;

  static MutationSummary _setKilled(MutationSummary root, int value) =>
      root.copyWith(killed: value);

  static int _getExcluded(MutationSummary root) => root.excluded;

  static MutationSummary _setExcluded(MutationSummary root, int value) =>
      root.copyWith(excluded: value);

  static int _getBlocked(MutationSummary root) => root.blocked;

  static MutationSummary _setBlocked(MutationSummary root, int value) =>
      root.copyWith(blocked: value);

  static int _getSurvived(MutationSummary root) => root.survived;

  static MutationSummary _setSurvived(MutationSummary root, int value) =>
      root.copyWith(survived: value);

  static List<String> _getZeroMutantFiles(MutationSummary root) =>
      root.zeroMutantFiles;

  static MutationSummary _setZeroMutantFiles(
    MutationSummary root,
    List<String> value,
  ) => root.copyWith(zeroMutantFiles: value);

  static List<SurvivorWire> _getSurvivors(MutationSummary root) =>
      root.survivors;

  static MutationSummary _setSurvivors(
    MutationSummary root,
    List<SurvivorWire> value,
  ) => root.copyWith(survivors: value);
}

/// The reflection-free value descriptor for [SurvivorWire] (arrrrny/zorphy#1167).
final class _SurvivorWireDescriptor
    implements ZorphyValueDescriptor<SurvivorWire> {
  const _SurvivorWireDescriptor._();

  String get typeName {
    return 'SurvivorWire';
  }

  List<Field<SurvivorWire, Object?>> get fields {
    return [
      Field<SurvivorWire, Object?>(
        'file',
        (entity) => entity.file,
        (entity, value) => entity.copyWith(file: value as String),
      ),
      Field<SurvivorWire, Object?>(
        'line',
        (entity) => entity.line,
        (entity, value) => entity.copyWith(line: value as int?),
      ),
      Field<SurvivorWire, Object?>(
        'mutator',
        (entity) => entity.mutator,
        (entity, value) => entity.copyWith(mutator: value as String),
      ),
    ];
  }

  Map<String, Object?> toWire(SurvivorWire entity) {
    return entity.toWire();
  }

  ZorphyBoundaryResult<SurvivorWire> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
  }) {
    return SurvivorWire.fromWire(raw, mode: mode);
  }

  Field<SurvivorWire, Object?>? fieldByPath(String jsonPointer) {
    final name = jsonPointer.startsWith('/')
        ? jsonPointer.substring(1)
        : jsonPointer;
    for (final field in fields) {
      if (field.name == name) return field;
    }
    return null;
  }
}

/// The reflection-free value descriptor for [MutationSummary] (arrrrny/zorphy#1167).
final class _MutationSummaryDescriptor
    implements ZorphyValueDescriptor<MutationSummary> {
  const _MutationSummaryDescriptor._();

  String get typeName {
    return 'MutationSummary';
  }

  List<Field<MutationSummary, Object?>> get fields {
    return [
      Field<MutationSummary, Object?>(
        'passed',
        (entity) => entity.passed,
        (entity, value) => entity.copyWith(passed: value as bool),
      ),
      Field<MutationSummary, Object?>(
        'total',
        (entity) => entity.total,
        (entity, value) => entity.copyWith(total: value as int),
      ),
      Field<MutationSummary, Object?>(
        'killed',
        (entity) => entity.killed,
        (entity, value) => entity.copyWith(killed: value as int),
      ),
      Field<MutationSummary, Object?>(
        'excluded',
        (entity) => entity.excluded,
        (entity, value) => entity.copyWith(excluded: value as int),
      ),
      Field<MutationSummary, Object?>(
        'blocked',
        (entity) => entity.blocked,
        (entity, value) => entity.copyWith(blocked: value as int),
      ),
      Field<MutationSummary, Object?>(
        'survived',
        (entity) => entity.survived,
        (entity, value) => entity.copyWith(survived: value as int),
      ),
      Field<MutationSummary, Object?>(
        'zeroMutantFiles',
        (entity) => entity.zeroMutantFiles,
        (entity, value) =>
            entity.copyWith(zeroMutantFiles: value as List<String>),
      ),
      Field<MutationSummary, Object?>(
        'survivors',
        (entity) => entity.survivors,
        (entity, value) =>
            entity.copyWith(survivors: value as List<SurvivorWire>),
      ),
    ];
  }

  Map<String, Object?> toWire(MutationSummary entity) {
    return entity.toWire();
  }

  ZorphyBoundaryResult<MutationSummary> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
  }) {
    return MutationSummary.fromWire(raw, mode: mode);
  }

  Field<MutationSummary, Object?>? fieldByPath(String jsonPointer) {
    final name = jsonPointer.startsWith('/')
        ? jsonPointer.substring(1)
        : jsonPointer;
    for (final field in fields) {
      if (field.name == name) return field;
    }
    return null;
  }
}
