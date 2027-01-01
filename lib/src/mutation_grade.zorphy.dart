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

final class MutantResult
    implements ZorphyValueBase, ZorphyBoundedWireEncodable {
  const MutantResult.fromTrusted({
    required this.file,
    required this.mutator,
    this.line,
    required this.killed,
    required this.excluded,
    required this.detail,
    required this.blocked,
  });

  final String file;

  final String mutator;

  final int? line;

  final bool killed;

  final bool excluded;

  final String detail;

  final bool blocked;

  static const MutantResultLenses lenses = MutantResultLenses();

  static const ZorphyValueDescriptor<MutantResult> descriptor =
      _MutantResultDescriptor._();

  static const String filePointer = '/file';

  static const String mutatorPointer = '/mutator';

  static const String linePointer = '/line';

  static const String killedPointer = '/killed';

  static const String excludedPointer = '/excluded';

  static const String detailPointer = '/detail';

  static const String blockedPointer = '/blocked';

  MutantResultCopyWith get copyWith => _MutantResultCopyWith(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MutantResult &&
        this.file == other.file &&
        this.mutator == other.mutator &&
        this.line == other.line &&
        this.killed == other.killed &&
        this.excluded == other.excluded &&
        this.detail == other.detail &&
        this.blocked == other.blocked;
  }

  @override
  int get hashCode =>
      Object.hashAll([file, mutator, line, killed, excluded, detail, blocked]);

  @override
  String toString() =>
      'MutantResult(file: ${file}, mutator: ${mutator}, line: ${line}, killed: ${killed}, excluded: ${excluded}, detail: ${detail}, blocked: ${blocked})';

  static ZorphyBoundaryResult<MutantResult> fromWire(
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
      return BoundaryErr<MutantResult>(
        targetType: 'MutantResult',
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
          'file',
          'mutator',
          'line',
          'killed',
          'excluded',
          'detail',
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
    final Object? raw_file = rawMap['file'];
    final String? _file = _boundaryAs<String>(
      raw_file,
      filePointer,
      violations,
    );
    final Object? raw_mutator = rawMap['mutator'];
    final String? _mutator = _boundaryAs<String>(
      raw_mutator,
      mutatorPointer,
      violations,
    );
    final Object? raw_line = rawMap['line'];
    int? _line;
    if (raw_line != null) {
      _line = _boundaryAs<int>(raw_line, linePointer, violations);
    }
    final Object? raw_killed = rawMap['killed'];
    final bool? _killed = _boundaryAs<bool>(
      raw_killed,
      killedPointer,
      violations,
    );
    final Object? raw_excluded = rawMap['excluded'];
    final bool? _excluded = _boundaryAs<bool>(
      raw_excluded,
      excludedPointer,
      violations,
    );
    final Object? raw_detail = rawMap['detail'];
    final String? _detail = _boundaryAs<String>(
      raw_detail,
      detailPointer,
      violations,
    );
    final Object? raw_blocked = rawMap['blocked'];
    final bool? _blocked = _boundaryAs<bool>(
      raw_blocked,
      blockedPointer,
      violations,
    );
    if (violations.isNotEmpty) {
      return BoundaryErr<MutantResult>(
        targetType: 'MutantResult',
        violations: violations,
      );
    }
    return BoundaryOk<MutantResult>(
      MutantResult.fromTrusted(
        file: _file!,
        mutator: _mutator!,
        line: _line,
        killed: _killed!,
        excluded: _excluded!,
        detail: _detail!,
        blocked: _blocked!,
      ),
    );
  }

  Map<String, Object?> toWire({int depth = 0, int maxDepth = 64}) {
    if (depth > maxDepth) {
      throw StateError(
        'max_depth_exceeded: depth $depth > maxDepth $maxDepth while encoding MutantResult',
      );
    }
    final map = <String, Object?>{};
    map['file'] = this.file;
    map['mutator'] = this.mutator;
    final _line = this.line;
    if (_line != null) {
      map['line'] = _line;
    }
    map['killed'] = this.killed;
    map['excluded'] = this.excluded;
    map['detail'] = this.detail;
    map['blocked'] = this.blocked;
    return map;
  }

  static ZorphyBoundaryResult<MutantResult> fromJson(
    Map<String, dynamic> json,
  ) {
    return MutantResult.fromWire(json);
  }

  Map<String, dynamic> toJson() {
    return toWire();
  }

  /// Resolves a JSON Pointer into a [ZorphyLens] over [MutantResult].
  ///
  /// One switch step per segment, so a pointer costs O(depth)
  /// — no regex, no mirrors, no reflective lookup.
  ///
  /// A pointer this node does not carry answers `null`.
  static ZorphyLens<MutantResult, Object?>? resolvePath(String pointer) {
    return switch (pointer) {
      filePointer => ZorphyLens<MutantResult, Object?>(
        path: filePointer,
        get: (root) => root.file,
        set: (root, value) => root.copyWith(file: value as String),
      ),
      mutatorPointer => ZorphyLens<MutantResult, Object?>(
        path: mutatorPointer,
        get: (root) => root.mutator,
        set: (root, value) => root.copyWith(mutator: value as String),
      ),
      linePointer => ZorphyLens<MutantResult, Object?>(
        path: linePointer,
        get: (root) => root.line,
        set: (root, value) => root.copyWith(line: value as int?),
      ),
      killedPointer => ZorphyLens<MutantResult, Object?>(
        path: killedPointer,
        get: (root) => root.killed,
        set: (root, value) => root.copyWith(killed: value as bool),
      ),
      excludedPointer => ZorphyLens<MutantResult, Object?>(
        path: excludedPointer,
        get: (root) => root.excluded,
        set: (root, value) => root.copyWith(excluded: value as bool),
      ),
      detailPointer => ZorphyLens<MutantResult, Object?>(
        path: detailPointer,
        get: (root) => root.detail,
        set: (root, value) => root.copyWith(detail: value as String),
      ),
      blockedPointer => ZorphyLens<MutantResult, Object?>(
        path: blockedPointer,
        get: (root) => root.blocked,
        set: (root, value) => root.copyWith(blocked: value as bool),
      ),
      _ => null,
    };
  }
}

abstract interface class MutantResultCopyWith {
  MutantResult call({
    String? file,
    String? mutator,
    Object? line = _sentinel,
    bool? killed,
    bool? excluded,
    String? detail,
    bool? blocked,
  });
}

final class _MutantResultCopyWith implements MutantResultCopyWith {
  const _MutantResultCopyWith(this._value);

  final MutantResult _value;

  @override
  MutantResult call({
    Object? file,
    Object? mutator,
    Object? line = _sentinel,
    Object? killed,
    Object? excluded,
    Object? detail,
    Object? blocked,
  }) {
    _value;
    return MutantResult.fromTrusted(
      file: file == null ? _value.file : file as String,
      mutator: mutator == null ? _value.mutator : mutator as String,
      line: _zorphyCopyWithIdentical(line, _sentinel)
          ? _value.line
          : line as int?,
      killed: killed == null ? _value.killed : killed as bool,
      excluded: excluded == null ? _value.excluded : excluded as bool,
      detail: detail == null ? _value.detail : detail as String,
      blocked: blocked == null ? _value.blocked : blocked as bool,
    );
  }
}

class MutantResultMockData {
  MutantResultMockData._();

  static MutantResult single({int seed = 0, int depth = 0}) {
    return MutantResult.fromTrusted(
      file: 'file-${seed}',
      mutator: 'mutator-${seed}',
      line: seed % 97 + 844,
      killed: (seed + 309) % 2 == 0,
      excluded: seed.isEven,
      detail: 'detail-${seed}',
      blocked: seed.isEven,
    );
  }

  static MutantResult? maybeSingle({int seed = 0, int depth = 0}) {
    try {
      return single(seed: seed, depth: depth);
    } on UnsupportedError {
      return null;
    }
  }

  static List<MutantResult> list({int count = 10}) {
    return List<MutantResult>.generate(count, (index) => single(seed: index));
  }
}

class MutantResultWireFixtures {
  MutantResultWireFixtures._();

  static Map<String, Object?> validMap({int seed = 0}) {
    return MutantResultMockData.single(seed: seed).toWire();
  }

  static List<Map<String, Object?>> corruptMaps() {
    final base = validMap();
    final maps = <Map<String, Object?>>[];
    maps.add(Map<String, Object?>.of(base)..remove('file'));
    maps.add(Map<String, Object?>.of(base)..['file'] = 12345);
    maps.add(Map<String, Object?>.of(base)..remove('mutator'));
    maps.add(Map<String, Object?>.of(base)..['mutator'] = 12345);
    maps.add(Map<String, Object?>.of(base)..['line'] = 'not-an-int');
    maps.add(Map<String, Object?>.of(base)..remove('killed'));
    maps.add(Map<String, Object?>.of(base)..['killed'] = 'not-a-bool');
    maps.add(Map<String, Object?>.of(base)..remove('excluded'));
    maps.add(Map<String, Object?>.of(base)..['excluded'] = 'not-a-bool');
    maps.add(Map<String, Object?>.of(base)..remove('detail'));
    maps.add(Map<String, Object?>.of(base)..['detail'] = 12345);
    maps.add(Map<String, Object?>.of(base)..remove('blocked'));
    maps.add(Map<String, Object?>.of(base)..['blocked'] = 'not-a-bool');
    return maps;
  }
}

final class MutationGrade
    implements ZorphyValueBase, ZorphyBoundedWireEncodable {
  MutationGrade.fromTrusted({
    required List<MutantResult> mutants,
    required List<String> zeroMutantFiles,
  }) : mutants = List<MutantResult>.unmodifiable(mutants),
       zeroMutantFiles = List<String>.unmodifiable(zeroMutantFiles);

  final List<MutantResult> mutants;

  final List<String> zeroMutantFiles;

  static const MutationGradeLenses lenses = MutationGradeLenses();

  static const ZorphyValueDescriptor<MutationGrade> descriptor =
      _MutationGradeDescriptor._();

  static const String mutantsPointer = '/mutants';

  static const String zeroMutantFilesPointer = '/zeroMutantFiles';

  MutationGradeCopyWith get copyWith => _MutationGradeCopyWith(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MutationGrade &&
        ZorphyCollections.equals(this.mutants, other.mutants) &&
        ZorphyCollections.equals(this.zeroMutantFiles, other.zeroMutantFiles);
  }

  @override
  int get hashCode => Object.hashAll([
    ZorphyCollections.hash(mutants),
    ZorphyCollections.hash(zeroMutantFiles),
  ]);

  @override
  String toString() =>
      'MutationGrade(mutants: ${mutants}, zeroMutantFiles: ${zeroMutantFiles})';

  static ZorphyBoundaryResult<MutationGrade> fromWire(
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
      return BoundaryErr<MutationGrade>(
        targetType: 'MutationGrade',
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
        if (!<String>{'mutants', 'zeroMutantFiles'}.contains(key)) {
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
    final Object? raw_mutants = rawMap['mutants'];
    List<MutantResult>? _mutants;
    final list_mutants = _boundaryList(raw_mutants, mutantsPointer, violations);
    if (list_mutants != null) {
      final decoded_mutants = <MutantResult>[];
      for (var i = 0; i < list_mutants.length; i++) {
        final path_mutants = mutantsPointer + '[$i]';
        final element_mutants = _boundaryObject(
          list_mutants[i],
          path_mutants,
          violations,
        );
        if (element_mutants != null) {
          MutantResult.fromWire(
            element_mutants,
            mode: mode,
            depth: depth + 1,
            maxDepth: maxDepth,
          ).fold(
            (value) => decoded_mutants.add(value),
            (error) => violations.addAll(
              _boundaryPrefix(error.violations, path_mutants),
            ),
          );
        }
      }
      _mutants = decoded_mutants;
    }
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
    if (violations.isNotEmpty) {
      return BoundaryErr<MutationGrade>(
        targetType: 'MutationGrade',
        violations: violations,
      );
    }
    return BoundaryOk<MutationGrade>(
      MutationGrade.fromTrusted(
        mutants: _mutants!,
        zeroMutantFiles: _zeroMutantFiles!,
      ),
    );
  }

  Map<String, Object?> toWire({int depth = 0, int maxDepth = 64}) {
    if (depth > maxDepth) {
      throw StateError(
        'max_depth_exceeded: depth $depth > maxDepth $maxDepth while encoding MutationGrade',
      );
    }
    final map = <String, Object?>{};
    map['mutants'] = this.mutants
        .map((e) => e.toWire(depth: depth + 1, maxDepth: maxDepth))
        .toList();
    map['zeroMutantFiles'] = this.zeroMutantFiles;
    return map;
  }

  static ZorphyBoundaryResult<MutationGrade> fromJson(
    Map<String, dynamic> json,
  ) {
    return MutationGrade.fromWire(json);
  }

  Map<String, dynamic> toJson() {
    return toWire();
  }

  /// Resolves a JSON Pointer into a [ZorphyLens] over [MutationGrade].
  ///
  /// One switch step per segment, so a pointer costs O(depth)
  /// — no regex, no mirrors, no reflective lookup.
  ///
  /// A pointer this node does not carry answers `null`.
  static ZorphyLens<MutationGrade, Object?>? resolvePath(String pointer) {
    return switch (pointer) {
      mutantsPointer => ZorphyLens<MutationGrade, Object?>(
        path: mutantsPointer,
        get: (root) => root.mutants,
        set: (root, value) =>
            root.copyWith(mutants: value as List<MutantResult>),
      ),
      zeroMutantFilesPointer => ZorphyLens<MutationGrade, Object?>(
        path: zeroMutantFilesPointer,
        get: (root) => root.zeroMutantFiles,
        set: (root, value) =>
            root.copyWith(zeroMutantFiles: value as List<String>),
      ),
      _ => null,
    };
  }
}

abstract interface class MutationGradeCopyWith {
  MutationGrade call({
    List<MutantResult>? mutants,
    List<String>? zeroMutantFiles,
  });
}

final class _MutationGradeCopyWith implements MutationGradeCopyWith {
  const _MutationGradeCopyWith(this._value);

  final MutationGrade _value;

  @override
  MutationGrade call({Object? mutants, Object? zeroMutantFiles}) {
    _value;
    return MutationGrade.fromTrusted(
      mutants: mutants == null ? _value.mutants : mutants as List<MutantResult>,
      zeroMutantFiles: zeroMutantFiles == null
          ? _value.zeroMutantFiles
          : zeroMutantFiles as List<String>,
    );
  }
}

class MutationGradeMockData {
  MutationGradeMockData._();

  static MutationGrade single({int seed = 0, int depth = 0}) {
    if (depth > 8) {
      throw UnsupportedError(
        'MutationGradeMockData cannot seed a cyclic contract graph: the nested chain is deeper than 8 levels',
      );
    }
    return MutationGrade.fromTrusted(
      mutants: [
        ?MutantResultMockData.maybeSingle(seed: seed, depth: depth + 1),
      ],
      zeroMutantFiles: ['zeromutantfiles-${seed}'],
    );
  }

  static MutationGrade? maybeSingle({int seed = 0, int depth = 0}) {
    try {
      return single(seed: seed, depth: depth);
    } on UnsupportedError {
      return null;
    }
  }

  static List<MutationGrade> list({int count = 10}) {
    return List<MutationGrade>.generate(count, (index) => single(seed: index));
  }
}

class MutationGradeWireFixtures {
  MutationGradeWireFixtures._();

  static Map<String, Object?> validMap({int seed = 0}) {
    return MutationGradeMockData.single(seed: seed).toWire();
  }

  static List<Map<String, Object?>> corruptMaps() {
    final base = validMap();
    final maps = <Map<String, Object?>>[];
    maps.add(Map<String, Object?>.of(base)..remove('mutants'));
    maps.add(Map<String, Object?>.of(base)..['mutants'] = 'not-a-list');
    maps.add(Map<String, Object?>.of(base)..remove('zeroMutantFiles'));
    maps.add(Map<String, Object?>.of(base)..['zeroMutantFiles'] = 'not-a-list');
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

/// Typed lenses over [MutantResult] — one per writable field.
///
/// Compose with `then` to reach a nested value:
/// `MutantResult.lenses.<field>.then(<Nested>.lenses.<leaf>)`.
final class MutantResultLenses {
  const MutantResultLenses();

  ZorphyLens<MutantResult, String> get file =>
      const ZorphyLens<MutantResult, String>(
        path: MutantResult.filePointer,
        get: _getFile,
        set: _setFile,
      );

  static String _getFile(MutantResult root) => root.file;

  static MutantResult _setFile(MutantResult root, String value) =>
      root.copyWith(file: value);

  ZorphyLens<MutantResult, String> get mutator =>
      const ZorphyLens<MutantResult, String>(
        path: MutantResult.mutatorPointer,
        get: _getMutator,
        set: _setMutator,
      );

  static String _getMutator(MutantResult root) => root.mutator;

  static MutantResult _setMutator(MutantResult root, String value) =>
      root.copyWith(mutator: value);

  ZorphyLens<MutantResult, int?> get line =>
      const ZorphyLens<MutantResult, int?>(
        path: MutantResult.linePointer,
        get: _getLine,
        set: _setLine,
      );

  static int? _getLine(MutantResult root) => root.line;

  static MutantResult _setLine(MutantResult root, int? value) =>
      root.copyWith(line: value);

  ZorphyLens<MutantResult, bool> get killed =>
      const ZorphyLens<MutantResult, bool>(
        path: MutantResult.killedPointer,
        get: _getKilled,
        set: _setKilled,
      );

  static bool _getKilled(MutantResult root) => root.killed;

  static MutantResult _setKilled(MutantResult root, bool value) =>
      root.copyWith(killed: value);

  ZorphyLens<MutantResult, bool> get excluded =>
      const ZorphyLens<MutantResult, bool>(
        path: MutantResult.excludedPointer,
        get: _getExcluded,
        set: _setExcluded,
      );

  static bool _getExcluded(MutantResult root) => root.excluded;

  static MutantResult _setExcluded(MutantResult root, bool value) =>
      root.copyWith(excluded: value);

  ZorphyLens<MutantResult, String> get detail =>
      const ZorphyLens<MutantResult, String>(
        path: MutantResult.detailPointer,
        get: _getDetail,
        set: _setDetail,
      );

  static String _getDetail(MutantResult root) => root.detail;

  static MutantResult _setDetail(MutantResult root, String value) =>
      root.copyWith(detail: value);

  ZorphyLens<MutantResult, bool> get blocked =>
      const ZorphyLens<MutantResult, bool>(
        path: MutantResult.blockedPointer,
        get: _getBlocked,
        set: _setBlocked,
      );

  static bool _getBlocked(MutantResult root) => root.blocked;

  static MutantResult _setBlocked(MutantResult root, bool value) =>
      root.copyWith(blocked: value);
}

/// Typed lenses over [MutationGrade] — one per writable field.
///
/// Compose with `then` to reach a nested value:
/// `MutationGrade.lenses.<field>.then(<Nested>.lenses.<leaf>)`.
final class MutationGradeLenses {
  const MutationGradeLenses();

  ZorphyLens<MutationGrade, List<MutantResult>> get mutants =>
      const ZorphyLens<MutationGrade, List<MutantResult>>(
        path: MutationGrade.mutantsPointer,
        get: _getMutants,
        set: _setMutants,
      );

  static List<MutantResult> _getMutants(MutationGrade root) => root.mutants;

  static MutationGrade _setMutants(
    MutationGrade root,
    List<MutantResult> value,
  ) => root.copyWith(mutants: value);

  ZorphyLens<MutationGrade, List<String>> get zeroMutantFiles =>
      const ZorphyLens<MutationGrade, List<String>>(
        path: MutationGrade.zeroMutantFilesPointer,
        get: _getZeroMutantFiles,
        set: _setZeroMutantFiles,
      );

  static List<String> _getZeroMutantFiles(MutationGrade root) =>
      root.zeroMutantFiles;

  static MutationGrade _setZeroMutantFiles(
    MutationGrade root,
    List<String> value,
  ) => root.copyWith(zeroMutantFiles: value);
}

/// Typed field descriptors over [MutantResult] — one
/// `ZorphyField` per payload field, inherited fields
/// included (issue #247).
///
/// Query with the predicate methods, sort with `asc` /
/// `desc`, resolve wire pointers through
/// `MutantResultFields.all`.
abstract final class MutantResultFields {
  static const ZorphyField<MutantResult, String> file =
      ZorphyField<MutantResult, String>(
        name: 'file',
        jsonKey: 'file',
        pointer: MutantResult.filePointer,
        get: _getFile,
        set: _setFile,
      );

  static const ZorphyField<MutantResult, String> mutator =
      ZorphyField<MutantResult, String>(
        name: 'mutator',
        jsonKey: 'mutator',
        pointer: MutantResult.mutatorPointer,
        get: _getMutator,
        set: _setMutator,
      );

  static const ZorphyField<MutantResult, int?> line =
      ZorphyField<MutantResult, int?>(
        name: 'line',
        jsonKey: 'line',
        pointer: MutantResult.linePointer,
        get: _getLine,
        set: _setLine,
      );

  static const ZorphyField<MutantResult, bool> killed =
      ZorphyField<MutantResult, bool>(
        name: 'killed',
        jsonKey: 'killed',
        pointer: MutantResult.killedPointer,
        get: _getKilled,
        set: _setKilled,
      );

  static const ZorphyField<MutantResult, bool> excluded =
      ZorphyField<MutantResult, bool>(
        name: 'excluded',
        jsonKey: 'excluded',
        pointer: MutantResult.excludedPointer,
        get: _getExcluded,
        set: _setExcluded,
      );

  static const ZorphyField<MutantResult, String> detail =
      ZorphyField<MutantResult, String>(
        name: 'detail',
        jsonKey: 'detail',
        pointer: MutantResult.detailPointer,
        get: _getDetail,
        set: _setDetail,
      );

  static const ZorphyField<MutantResult, bool> blocked =
      ZorphyField<MutantResult, bool>(
        name: 'blocked',
        jsonKey: 'blocked',
        pointer: MutantResult.blockedPointer,
        get: _getBlocked,
        set: _setBlocked,
      );

  static final List<ZorphyField<MutantResult, Object?>> all = List.unmodifiable(
    [
      file.asObject,
      mutator.asObject,
      line.asObject,
      killed.asObject,
      excluded.asObject,
      detail.asObject,
      blocked.asObject,
    ],
  );

  static String _getFile(MutantResult root) => root.file;

  static MutantResult _setFile(MutantResult root, String value) =>
      root.copyWith(file: value);

  static String _getMutator(MutantResult root) => root.mutator;

  static MutantResult _setMutator(MutantResult root, String value) =>
      root.copyWith(mutator: value);

  static int? _getLine(MutantResult root) => root.line;

  static MutantResult _setLine(MutantResult root, int? value) =>
      root.copyWith(line: value);

  static bool _getKilled(MutantResult root) => root.killed;

  static MutantResult _setKilled(MutantResult root, bool value) =>
      root.copyWith(killed: value);

  static bool _getExcluded(MutantResult root) => root.excluded;

  static MutantResult _setExcluded(MutantResult root, bool value) =>
      root.copyWith(excluded: value);

  static String _getDetail(MutantResult root) => root.detail;

  static MutantResult _setDetail(MutantResult root, String value) =>
      root.copyWith(detail: value);

  static bool _getBlocked(MutantResult root) => root.blocked;

  static MutantResult _setBlocked(MutantResult root, bool value) =>
      root.copyWith(blocked: value);
}

/// Typed field descriptors over [MutationGrade] — one
/// `ZorphyField` per payload field, inherited fields
/// included (issue #247).
///
/// Query with the predicate methods, sort with `asc` /
/// `desc`, resolve wire pointers through
/// `MutationGradeFields.all`.
abstract final class MutationGradeFields {
  static const ZorphyField<MutationGrade, List<MutantResult>> mutants =
      ZorphyField<MutationGrade, List<MutantResult>>(
        name: 'mutants',
        jsonKey: 'mutants',
        pointer: MutationGrade.mutantsPointer,
        get: _getMutants,
        set: _setMutants,
      );

  static const ZorphyField<MutationGrade, List<String>> zeroMutantFiles =
      ZorphyField<MutationGrade, List<String>>(
        name: 'zeroMutantFiles',
        jsonKey: 'zeroMutantFiles',
        pointer: MutationGrade.zeroMutantFilesPointer,
        get: _getZeroMutantFiles,
        set: _setZeroMutantFiles,
      );

  static final List<ZorphyField<MutationGrade, Object?>> all =
      List.unmodifiable([mutants.asObject, zeroMutantFiles.asObject]);

  static List<MutantResult> _getMutants(MutationGrade root) => root.mutants;

  static MutationGrade _setMutants(
    MutationGrade root,
    List<MutantResult> value,
  ) => root.copyWith(mutants: value);

  static List<String> _getZeroMutantFiles(MutationGrade root) =>
      root.zeroMutantFiles;

  static MutationGrade _setZeroMutantFiles(
    MutationGrade root,
    List<String> value,
  ) => root.copyWith(zeroMutantFiles: value);
}

/// The reflection-free value descriptor for [MutantResult] (arrrrny/zorphy#1167).
final class _MutantResultDescriptor
    implements ZorphyValueDescriptor<MutantResult> {
  const _MutantResultDescriptor._();

  static final List<ZorphyDescriptorField<MutantResult, Object?>>
  _descriptorAllFields = [
    (ZorphyDescriptorField<MutantResult, Object?>(
      'file',
      (entity) => entity.file,
      (entity, value) => entity.copyWith(file: value as String),
    )),
    (ZorphyDescriptorField<MutantResult, Object?>(
      'mutator',
      (entity) => entity.mutator,
      (entity, value) => entity.copyWith(mutator: value as String),
    )),
    (ZorphyDescriptorField<MutantResult, Object?>(
      'line',
      (entity) => entity.line,
      (entity, value) => entity.copyWith(line: value as int?),
    )),
    (ZorphyDescriptorField<MutantResult, Object?>(
      'killed',
      (entity) => entity.killed,
      (entity, value) => entity.copyWith(killed: value as bool),
    )),
    (ZorphyDescriptorField<MutantResult, Object?>(
      'excluded',
      (entity) => entity.excluded,
      (entity, value) => entity.copyWith(excluded: value as bool),
    )),
    (ZorphyDescriptorField<MutantResult, Object?>(
      'detail',
      (entity) => entity.detail,
      (entity, value) => entity.copyWith(detail: value as String),
    )),
    (ZorphyDescriptorField<MutantResult, Object?>(
      'blocked',
      (entity) => entity.blocked,
      (entity, value) => entity.copyWith(blocked: value as bool),
    )),
  ];

  static final List<String> _descriptorPointers = [
    MutantResult.filePointer,
    MutantResult.mutatorPointer,
    MutantResult.linePointer,
    MutantResult.killedPointer,
    MutantResult.excludedPointer,
    MutantResult.detailPointer,
    MutantResult.blockedPointer,
  ];

  static final List<String> _descriptorWirePointers = [
    MutantResult.filePointer,
    MutantResult.mutatorPointer,
    MutantResult.linePointer,
    MutantResult.killedPointer,
    MutantResult.excludedPointer,
    MutantResult.detailPointer,
    MutantResult.blockedPointer,
  ];

  String get typeName {
    return 'MutantResult';
  }

  List<ZorphyDescriptorField<MutantResult, Object?>> get fields {
    return [
      ZorphyDescriptorField<MutantResult, Object?>(
        'file',
        (entity) => entity.file,
        (entity, value) => entity.copyWith(file: value as String),
      ),
      ZorphyDescriptorField<MutantResult, Object?>(
        'mutator',
        (entity) => entity.mutator,
        (entity, value) => entity.copyWith(mutator: value as String),
      ),
      ZorphyDescriptorField<MutantResult, Object?>(
        'line',
        (entity) => entity.line,
        (entity, value) => entity.copyWith(line: value as int?),
      ),
      ZorphyDescriptorField<MutantResult, Object?>(
        'killed',
        (entity) => entity.killed,
        (entity, value) => entity.copyWith(killed: value as bool),
      ),
      ZorphyDescriptorField<MutantResult, Object?>(
        'excluded',
        (entity) => entity.excluded,
        (entity, value) => entity.copyWith(excluded: value as bool),
      ),
      ZorphyDescriptorField<MutantResult, Object?>(
        'detail',
        (entity) => entity.detail,
        (entity, value) => entity.copyWith(detail: value as String),
      ),
      ZorphyDescriptorField<MutantResult, Object?>(
        'blocked',
        (entity) => entity.blocked,
        (entity, value) => entity.copyWith(blocked: value as bool),
      ),
    ];
  }

  Map<String, Object?> toWire(MutantResult entity) {
    return entity.toWire();
  }

  ZorphyBoundaryResult<MutantResult> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
  }) {
    return MutantResult.fromWire(raw, mode: mode);
  }

  ZorphyDescriptorField<MutantResult, Object?>? fieldByPath(
    String jsonPointer,
  ) {
    return _descriptorByPointer(jsonPointer);
  }

  static ZorphyDescriptorField<MutantResult, Object?>? _descriptorByPointer(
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

/// The reflection-free value descriptor for [MutationGrade] (arrrrny/zorphy#1167).
final class _MutationGradeDescriptor
    implements ZorphyValueDescriptor<MutationGrade> {
  const _MutationGradeDescriptor._();

  static final List<ZorphyDescriptorField<MutationGrade, Object?>>
  _descriptorAllFields = [
    (ZorphyDescriptorField<MutationGrade, Object?>(
      'mutants',
      (entity) => entity.mutants,
      (entity, value) => entity.copyWith(mutants: value as List<MutantResult>),
    )),
    (ZorphyDescriptorField<MutationGrade, Object?>(
      'zeroMutantFiles',
      (entity) => entity.zeroMutantFiles,
      (entity, value) =>
          entity.copyWith(zeroMutantFiles: value as List<String>),
    )),
  ];

  static final List<String> _descriptorPointers = [
    MutationGrade.mutantsPointer,
    MutationGrade.zeroMutantFilesPointer,
  ];

  static final List<String> _descriptorWirePointers = [
    MutationGrade.mutantsPointer,
    MutationGrade.zeroMutantFilesPointer,
  ];

  String get typeName {
    return 'MutationGrade';
  }

  List<ZorphyDescriptorField<MutationGrade, Object?>> get fields {
    return [
      ZorphyDescriptorField<MutationGrade, Object?>(
        'mutants',
        (entity) => entity.mutants,
        (entity, value) =>
            entity.copyWith(mutants: value as List<MutantResult>),
      ),
      ZorphyDescriptorField<MutationGrade, Object?>(
        'zeroMutantFiles',
        (entity) => entity.zeroMutantFiles,
        (entity, value) =>
            entity.copyWith(zeroMutantFiles: value as List<String>),
      ),
    ];
  }

  Map<String, Object?> toWire(MutationGrade entity) {
    return entity.toWire();
  }

  ZorphyBoundaryResult<MutationGrade> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
  }) {
    return MutationGrade.fromWire(raw, mode: mode);
  }

  ZorphyDescriptorField<MutationGrade, Object?>? fieldByPath(
    String jsonPointer,
  ) {
    return _descriptorByPointer(jsonPointer);
  }

  static ZorphyDescriptorField<MutationGrade, Object?>? _descriptorByPointer(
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
