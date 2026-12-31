import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

final String _dartExecutable = Platform.resolvedExecutable;

Future<String> _resolveRepoRoot() async {
  final resolved = await Isolate.resolvePackageUri(
    Uri.parse('package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart'),
  );
  if (resolved == null) {
    throw StateError('Could not resolve package:zuraffa_mutation_gate.');
  }
  return File.fromUri(resolved).parent.parent.path;
}

Future<void> main() async {
  final results = <String>[];
  await _runReq(
    'REQ-01',
    'Scope Parsing & Comment Validation',
    _req01,
    results,
  );
  await _runReq(
    'REQ-02',
    'Mutant Mass Weights & Line/Span Census',
    _req02,
    results,
  );
  await _runReq(
    'REQ-03',
    'Deterministic Sharding & Budget Splitting',
    _req03,
    results,
  );
  await _runReq(
    'REQ-04',
    'Report Grading & Survivor Inspection',
    _req04,
    results,
  );
  await _runReq(
    'REQ-05',
    'Shard Aggregation & Certification Evidence',
    _req05,
    results,
  );
  await _runReq('REQ-06', 'Workspace Discovery & Routing', _req06, results);
  await _runReq('REQ-07', 'Measurement Plan & Progress', _req07, results);
  await _runReq('REQ-08', 'Exclusion Registry & Probes', _req08, results);
  await _runReq(
    'REQ-09',
    'Survivor Issue Deduplication & gh Backend',
    _req09,
    results,
  );
  await _runReq(
    'REQ-10',
    'GateCommand Sweep, Dry Census & Probe Runners',
    _req10,
    results,
  );
  await _runReq('REQ-11', 'GateCommand Lifecycle Subcommands', _req11, results);
  await _runReq('REQ-12', 'zmutation_gate CLI Subprocess', _req12, results);

  stdout.writeln('');
  stdout.writeln('Completed ${results.length} requirement(s).');
  stdout.writeln('ALL CHECKS PASSED');
}

Future<void> _runReq(
  String id,
  String title,
  Future<void> Function() body,
  List<String> results,
) async {
  try {
    await body();
    results.add(id);
    stdout.writeln('[PASS] $id: $title');
  } on Object catch (error, stackTrace) {
    stderr.writeln('[FAIL] $id: $title');
    stderr.writeln(error);
    stderr.writeln(stackTrace);
    exitCode = 1;
    rethrow;
  }
}

void _expect(bool condition, String message) {
  if (!condition) {
    throw StateError('Assertion failed: $message');
  }
}

void _expectEqual<T>(T actual, T expected, String label) {
  if (actual != expected) {
    throw StateError(
      'Assertion failed ($label): expected <$expected>, got <$actual>',
    );
  }
}

void _expectListEqual<T>(List<T> actual, List<T> expected, String label) {
  if (actual.length != expected.length) {
    throw StateError(
      'Assertion failed ($label): expected length ${expected.length} '
      '($expected), got ${actual.length} ($actual)',
    );
  }
  for (var i = 0; i < actual.length; i++) {
    if (actual[i] != expected[i]) {
      throw StateError(
        'Assertion failed ($label) at index $i: expected <${expected[i]}>, '
        'got <${actual[i]}>',
      );
    }
  }
}

T _expectThrows<T extends Object>(Object? Function() action, String label) {
  try {
    action();
  } on T catch (error) {
    return error;
  } on Object catch (error) {
    throw StateError(
      'Assertion failed ($label): expected $T, got ${error.runtimeType}: $error',
    );
  }
  throw StateError('Assertion failed ($label): expected $T, nothing thrown');
}

T _withTempDir<T>(String prefix, T Function(Directory dir) body) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  try {
    return body(dir);
  } finally {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  }
}

Future<T> _withTempDirAsync<T>(
  String prefix,
  Future<T> Function(Directory dir) body,
) async {
  final dir = Directory.systemTemp.createTempSync(prefix);
  try {
    return await body(dir);
  } finally {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  }
}

// ---------------------------------------------------------------------------
// REQ-01: Scope Parsing & Comment Validation
// ---------------------------------------------------------------------------
Future<void> _req01() async {
  const xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<!-- Example scope supporting --strict and trailing- -->
<mutations version="1.2">
  <files>
    <file>lib/src/b.dart</file>
    <file>lib/src/a.dart</file>
    <file>lib/src/a.dart</file>
    <file>../other_pkg/lib/a.dart</file>
    <file>lib/src/a&amp;b.dart</file>
    <file>lib/src/gen.g.dart</file>
  </files>
  <exclude>
    <regex pattern="assert\\(true\\)" reason="dead debug guard" owner="@qa"/>
    <regex pattern="never_matches_token" reason="stale proof" owner="@qa"/>
    <regex pattern="foo.*bar" dotAll="true" reason="multiline equivalence"/>
    <file>lib/generated/**</file>
    <directory>lib/experimental</directory>
  </exclude>
  <commands>
    <command group="test"><![CDATA[dart test --reporter=expanded && echo --ok]]></command>
  </commands>
</mutations>
''';

  final scope = MutationScope.parse(xml);
  _expect(scope.rawSource == xml, 'rawSource should be preserved');
  _expectEqual(
    scope.exclusions.length,
    5,
    '3 regex + 1 file + 1 directory exclusions',
  );
  final first = scope.exclusions.first;
  _expectEqual(first.pattern, r'assert\(true\)', 'exclusion pattern');
  _expectEqual(first.reason, 'dead debug guard', 'exclusion reason');
  _expectEqual(first.owner, '@qa', 'exclusion owner');
  _expect(
    first.toString().contains('reason: dead debug guard') &&
        first.toString().contains('owner: @qa'),
    'ScopeExclusion.toString includes metadata',
  );
  final multiline = scope.exclusions[2];
  _expect(multiline.dotAll, 'dotAll attribute parsed');
  _expect(
    multiline.compile().hasMatch('foo\nbar'),
    'dotAll regex matches across lines',
  );
  _expect(
    scope.isExcluded('lib/generated/part.dart'),
    'glob <exclude><file> excludes nested generated file',
  );
  _expect(
    scope.isExcluded('lib/experimental/sub/x.dart'),
    '<exclude><directory> excludes subtree',
  );

  // Generated suffixes policy
  _expectListEqual(MutationScope.generatedSuffixes, const <String>[
    '.zorphy.dart',
    '.g.dart',
    '.zfa.dart',
    '.freezed.dart',
  ], 'generatedSuffixes');
  _expect(
    MutationScope.isGenerated('lib/src/foo.zorphy.dart'),
    'isGenerated detects .zorphy.dart',
  );
  _expect(
    !scope.admits('lib/src/gen.g.dart'),
    'default scope excludes generated file',
  );
  _expect(
    scope.withGenerated(include: true).admits('lib/src/gen.g.dart'),
    'withGenerated(include: true) admits generated file',
  );

  // Resolve, deduplication, sorting, cross-package identity, ghosts
  final candidates = <String>[
    'lib/src/b.dart',
    'lib/src/a.dart',
    'lib/src/a.dart',
    '../other_pkg/lib/a.dart',
    'lib/src/a&b.dart',
    'lib/src/gen.g.dart',
    'lib/generated/x.dart',
  ];
  _expectListEqual(scope.resolve(candidates), const <String>[
    '../other_pkg/lib/a.dart',
    'lib/src/a&b.dart',
    'lib/src/a.dart',
    'lib/src/b.dart',
  ], 'resolve deduplicates, sorts, excludes generated, keeps cross-pkg');
  _expectListEqual(
    scope.withGenerated(include: true).resolve(candidates),
    const <String>[
      '../other_pkg/lib/a.dart',
      'lib/src/a&b.dart',
      'lib/src/a.dart',
      'lib/src/b.dart',
      'lib/src/gen.g.dart',
    ],
    'resolve with generated included',
  );
  _expectListEqual(
    scope.ghostEntries(<String>['lib/src/a.dart']),
    const <String>[
      '../other_pkg/lib/a.dart',
      'lib/src/a&b.dart',
      'lib/src/b.dart',
      'lib/src/gen.g.dart',
    ],
    'ghostEntries lists missing explicit files sorted',
  );

  // Inert exclusions: file/dir proofs stay live when candidateFiles match
  final inert = scope.inertExclusions(
    <String, String>{
      'lib/src/a.dart': 'void f() { assert(true); }',
      'lib/src/b.dart': 'const s = "foo\\nbar";',
    },
    candidateFiles: <String>['lib/generated/x.dart', 'lib/experimental/y.dart'],
  );
  final inertPatterns = inert.map((ScopeExclusion e) => e.pattern).toList();
  _expect(
    inertPatterns.contains('never_matches_token') &&
        !inertPatterns.contains(r'assert\(true\)'),
    'inertExclusions reports stale proof and keeps active proof',
  );

  // emitSubset + escapeText + decodeText + rewriteFileEntries + wellFormedComments
  final subset = scope.emitSubset(<String>[
    '../other_pkg/lib/a.dart',
    'lib/src/a&b.dart',
  ]);
  final reparsedSubset = MutationScope.parse(subset);
  _expectListEqual(reparsedSubset.explicitFiles, const <String>[
    '../other_pkg/lib/a.dart',
    'lib/src/a&b.dart',
  ], 'emitSubset preserves cross-package and XML-escaped paths');
  _expect(
    subset.contains('<![CDATA[dart test --reporter=expanded && echo --ok]]>'),
    'wellFormedComments leaves CDATA byte-identical',
  );
  _expect(
    !RegExp(r'<!--[\s\S]*?--[\s\S]*?-->').hasMatch(subset) &&
        !subset.contains('--->'),
    'wellFormedComments removes -- and trailing - from XML comments',
  );

  final rewritten = MutationScope.rewriteFileEntries(
    '<mutations><files><file>lib/a.dart</file><file>lib/b.dart</file></files></mutations>',
    (String path, String entry) => path == 'lib/a.dart' ? entry : null,
  );
  _expect(
    rewritten.contains('<file>lib/a.dart</file>') &&
        !rewritten.contains('lib/b.dart'),
    'rewriteFileEntries filters entries cleanly',
  );
  _expectEqual(
    MutationScope.decodeText(MutationScope.escapeText('a&b<c>d')),
    'a&b<c>d',
    'escapeText/decodeText round-trip',
  );
  _expectEqual(
    MutationScope.normalizePath(r'.\lib\src\a.dart'),
    'lib/src/a.dart',
    'normalizePath',
  );
  _expect(
    MutationScope.globToRegExp('lib/**/*.dart').hasMatch('lib/a/b/c.dart') &&
        MutationScope.globToRegExp('lib/*.dart').hasMatch('lib/x.dart') &&
        !MutationScope.globToRegExp('lib/*.dart').hasMatch('lib/a/x.dart'),
    'globToRegExp handles ** and *',
  );

  // Glob-based include scope
  final globScope = MutationScope.parse(
    '<mutations><include>lib/**/*.dart</include></mutations>',
  );
  _expectListEqual(
    globScope.resolve(<String>['lib/z.dart', 'lib/a/b.dart', 'test/t.dart']),
    const <String>['lib/a/b.dart', 'lib/z.dart'],
    'include glob resolve is sorted',
  );
  _expect(
    globScope.covers('lib/a/b.dart') && !globScope.covers('test/t.dart'),
    'covers matches include glob',
  );

  // Synthesized Scope + packages routing
  const synthesized = MutationScope(
    explicitFiles: <String>['packages/core/lib/a.dart'],
    includePatterns: <String>[],
    exclusions: <ScopeExclusion>[],
  );
  final routed = synthesized.withPackages(const <WorkspacePackage>[
    WorkspacePackage(root: 'packages/core', testCommand: 'dart test -j 1'),
  ]);
  _expectEqual(
    routed.packageFor('packages/core/lib/a.dart')?.testCommand,
    'dart test -j 1',
    'withPackages/packageFor routes file to owning package',
  );
  _expect(
    routed
        .emitSubset(<String>['packages/core/lib/a.dart'])
        .contains(
          '<package root="packages/core" test-command="dart test -j 1"/>',
        ),
    'emitSubset emits package block when rawSource is null',
  );

  // resolveOnDisk on a real repo-relative file
  final repoRoot = await _resolveRepoRoot();
  final selfScope = MutationScope.parse(
    File('$repoRoot/mutation-scope.xml').readAsStringSync(),
  );
  _expect(selfScope.explicitFiles.isNotEmpty, 'repo scope parsed');
  _expect(
    selfScope.resolveOnDisk().length <= selfScope.explicitFiles.length,
    'resolveOnDisk returns subset of explicit files',
  );

  // wellFormedComments direct test
  final cleaned = wellFormedComments(
    '<!-- flag --strict end- --><!-- ok -->'
    '<![CDATA[keep -- here-]]>',
  );
  _expect(
    cleaned.contains('<!-- flag - -strict end- -->') &&
        cleaned.contains('<![CDATA[keep -- here-]]>'),
    'wellFormedComments fixes comment body and keeps CDATA',
  );

  // Malformed XML fails closed
  _expectThrows<FormatException>(
    () => MutationScope.parse('<mutations><unclosed>'),
    'malformed XML throws FormatException',
  );

  // Empty scope parses with zero files (GateCommand refuses it with exit 2).
  final empty = MutationScope.parse('<mutations/>');
  _expect(
    empty.explicitFiles.isEmpty && empty.includePatterns.isEmpty,
    'empty XML parses to empty scope',
  );
}

// ---------------------------------------------------------------------------
// REQ-02: Mutant Mass Weights & Line/Span Census
// ---------------------------------------------------------------------------
Future<void> _req02() async {
  const table = '''
# Mutant-mass weights for zmutation_gate
# comment line
lib/b.dart 12
lib/a.dart 10
lib/a.dart 5

# mutant-line lib/a.dart 10 8
# mutant-line lib/a.dart 20 7
# mutant-line lib/b.dart 3 12
# mutant-span lib/a.dart 10 15
# mutant-span lib/a.dart 20 20
# mutant-span lib/b.dart 3 3
''';

  final weights = MutationWeights.parse(table);
  _expectEqual(weights.byPath['lib/a.dart'], 15, 'additive file totals');
  _expectEqual(weights.byPath['lib/b.dart'], 12, 'single file total');
  _expectEqual(weights.linesByPath['lib/a.dart']?[10], 8, 'line 10 count');
  _expectEqual(weights.linesByPath['lib/a.dart']?[20], 7, 'line 20 count');
  _expectEqual(weights.spansByPath['lib/a.dart']?[10], 15, 'span 10..15');

  // Deterministic sorted encoding round-trip with no timestamps
  final encoded1 = weights.encode();
  final encoded2 = MutationWeights.parse(encoded1).encode();
  _expectEqual(encoded1, encoded2, 'encode round-trip is byte-identical');
  _expect(
    encoded1.startsWith('${MutationWeights.header}\n'),
    'header constant preserved',
  );
  _expect(
    encoded1.contains('${MutationWeights.linePrefix} lib/a.dart 10 8') &&
        encoded1.contains('${MutationWeights.spanPrefix} lib/a.dart 10 15'),
    'linePrefix and spanPrefix preserved',
  );
  _expect(
    encoded1.indexOf('lib/a.dart 15') < encoded1.indexOf('lib/b.dart 12'),
    'paths sorted deterministically',
  );

  // Merge adds totals and line counts, takes max span
  final other = MutationWeights.parse('''
lib/a.dart 3
# mutant-line lib/a.dart 10 3
# mutant-span lib/a.dart 10 18
''');
  final merged = weights.merged(other);
  _expectEqual(merged.byPath['lib/a.dart'], 18, 'merged total adds');
  _expectEqual(merged.linesByPath['lib/a.dart']?[10], 11, 'merged line adds');
  _expectEqual(merged.spansByPath['lib/a.dart']?[10], 18, 'merged span max');

  // Fail-closed malformed tables
  _expectThrows<FormatException>(
    () => MutationWeights.parse('lib/no_count.dart'),
    'missing separator rejected',
  );
  _expectThrows<FormatException>(
    () => MutationWeights.parse('lib/neg.dart -3'),
    'negative count rejected',
  );
  _expectThrows<FormatException>(
    () => MutationWeights.parse('lib/bad.dart abc'),
    'non-numeric count rejected',
  );
  _expectThrows<FormatException>(
    () => MutationWeights.parse('# mutant-line lib/a.dart 0 2'),
    'line 0 rejected',
  );
  _expectThrows<FormatException>(
    () => MutationWeights.parse('# mutant-span lib/a.dart 12 10'),
    'span end < start rejected',
  );

  // Mismatched per-line sum is rejected when partitioning under budget
  final mismatched = MutationWeights.parse('''
lib/heavy.dart 20
# mutant-line lib/heavy.dart 1 5
# mutant-span lib/heavy.dart 1 1
''');
  _expectThrows<FormatException>(
    () => ShardPlan.partition(
      files: <String>['lib/heavy.dart'],
      count: 2,
      weights: mismatched.byPath,
      lineWeights: mismatched.linesByPath,
      lineSpans: mismatched.spansByPath,
      budget: 10,
    ),
    'mismatched per-line sum rejected under budget',
  );

  // Heavy file lacking mutant-line / mutant-span rows rejected under budget
  _expectThrows<FormatException>(
    () => ShardPlan.partition(
      files: <String>['lib/heavy.dart'],
      count: 2,
      weights: const <String, int>{'lib/heavy.dart': 20},
      budget: 10,
    ),
    'heavy file without per-line mass rejected under budget',
  );
  _expectThrows<FormatException>(
    () => ShardPlan.partition(
      files: <String>['lib/heavy.dart'],
      count: 2,
      weights: const <String, int>{'lib/heavy.dart': 20},
      lineWeights: const <String, Map<int, int>>{
        'lib/heavy.dart': <int, int>{1: 10, 2: 10},
      },
      budget: 10,
    ),
    'heavy file without spans rejected under budget',
  );
}

// ---------------------------------------------------------------------------
// REQ-03: Deterministic Sharding & Budget Splitting
// ---------------------------------------------------------------------------
Future<void> _req03() async {
  final files = <String>[
    'lib/d.dart',
    'lib/c.dart',
    'lib/b.dart',
    'lib/a.dart',
  ];

  // (a) Unweighted round-robin
  final rr = ShardPlan.partition(files: files, count: 2);
  _expectEqual(rr.count, 2, 'round-robin shard count');
  _expectListEqual(rr.shards[0], const <String>[
    'lib/a.dart',
    'lib/c.dart',
  ], 'round-robin shard 0');
  _expectListEqual(rr.shards[1], const <String>[
    'lib/b.dart',
    'lib/d.dart',
  ], 'round-robin shard 1');
  _expectListEqual(rr.assigned, const <String>[
    'lib/a.dart',
    'lib/b.dart',
    'lib/c.dart',
    'lib/d.dart',
  ], 'union equals exact scope');

  // (b) LPT mass-weighted partitioning
  final lpt = ShardPlan.partition(
    files: files,
    count: 2,
    weights: const <String, int>{
      'lib/a.dart': 100,
      'lib/b.dart': 40,
      'lib/c.dart': 35,
      'lib/d.dart': 25,
    },
  );
  _expectListEqual(lpt.shards[0], const <String>[
    'lib/a.dart',
  ], 'heaviest file sits alone on shard 0');
  _expectListEqual(lpt.shards[1], const <String>[
    'lib/b.dart',
    'lib/c.dart',
    'lib/d.dart',
  ], 'lighter files balance on shard 1');

  // (c) Budget-capped splitting honoring multi-line mutant span 10..15
  const scopeXml = '''
<?xml version="1.0" encoding="UTF-8"?>
<mutations version="1.2">
  <files>
    <file>lib/big.dart</file>
    <file>lib/small.dart</file>
  </files>
  <commands>
    <command group="test" timeout="60">dart test</command>
  </commands>
</mutations>
''';
  final scope = MutationScope.parse(scopeXml);
  final bigWeights = MutationWeights.parse('''
lib/big.dart 20
lib/small.dart 4
# mutant-line lib/big.dart 5 6
# mutant-line lib/big.dart 10 4
# mutant-line lib/big.dart 12 4
# mutant-line lib/big.dart 18 6
# mutant-span lib/big.dart 5 5
# mutant-span lib/big.dart 10 15
# mutant-span lib/big.dart 12 12
# mutant-span lib/big.dart 18 18
# mutant-line lib/small.dart 1 4
# mutant-span lib/small.dart 1 1
''');

  // #97 fixed (PR #99): the unanchored interior span 10..15 splits cleanly and
  // is assigned as a whole range ending at line 15; no line-15 anchor needed.
  final unanchored = ShardPlan.partition(
    files: const <String>['lib/big.dart', 'lib/small.dart'],
    count: 3,
    weights: const <String, int>{'lib/big.dart': 20, 'lib/small.dart': 4},
    lineWeights: const <String, Map<int, int>>{
      'lib/big.dart': <int, int>{5: 6, 10: 4, 12: 4, 18: 6},
      'lib/small.dart': <int, int>{1: 4},
    },
    lineSpans: const <String, Map<int, int>>{
      'lib/big.dart': <int, int>{5: 5, 10: 15, 12: 12, 18: 18},
      'lib/small.dart': <int, int>{1: 1},
    },
    budget: 10,
  );
  final unanchoredUnits = <ShardUnit>[
    for (final shard in unanchored.units) ...shard,
  ];
  final span1015 = unanchoredUnits.where(
    (u) =>
        u.file == 'lib/big.dart' && u.isRange && u.begin == 10 && u.end == 15,
  );
  _expect(
    span1015.isNotEmpty,
    'unanchored interior span 10..15 assigned whole as a range ending at line 15',
  );
  for (final u in unanchoredUnits.where(
    (u) => u.file == 'lib/big.dart' && u.isRange,
  )) {
    final cutsInsideSpan =
        (u.end! >= 10 && u.end! < 15) || (u.begin! > 10 && u.begin! <= 15);
    _expect(
      !cutsInsideSpan,
      'range ${u.label} must not cut across span 10..15',
    );
  }

  final planA = ShardPlan.partition(
    files: const <String>['lib/big.dart', 'lib/small.dart'],
    count: 3,
    weights: bigWeights.byPath,
    lineWeights: bigWeights.linesByPath,
    lineSpans: bigWeights.spansByPath,
    budget: 10,
  );
  final planB = ShardPlan.partition(
    files: const <String>['lib/big.dart', 'lib/small.dart'],
    count: 3,
    weights: bigWeights.byPath,
    lineWeights: bigWeights.linesByPath,
    lineSpans: bigWeights.spansByPath,
    budget: 10,
  );

  final allUnits = <ShardUnit>[for (final shard in planA.units) ...shard];
  for (final unit in allUnits) {
    if (unit.file == 'lib/big.dart' && unit.isRange) {
      final cutsInsideSpan =
          (unit.end! >= 10 && unit.end! < 15) ||
          (unit.begin! > 10 && unit.begin! <= 15);
      _expect(
        !cutsInsideSpan,
        'range ${unit.label} must not cut across span 10..15',
      );
      _expect(unit.label.contains('lines '), 'ShardUnit.label format');
    }
  }
  _expectListEqual(planA.assigned, const <String>[
    'lib/big.dart',
    'lib/small.dart',
  ], 'split plan union equals scope');

  // Byte-identical manifests & command timeout rewrite
  for (var i = 0; i < planA.count; i++) {
    final cfgA = planA.emitConfig(
      scope: scope,
      shardIndex: i,
      commandTimeout: 120,
    );
    final cfgB = planB.emitConfig(
      scope: scope,
      shardIndex: i,
      commandTimeout: 120,
    );
    _expectEqual(cfgA, cfgB, 'shard $i emitted config byte-identical');
    _expect(
      cfgA.contains('timeout="120"'),
      'emitConfig applies commandTimeout',
    );
  }
  _expect(
    ShardPlan.withCommandTimeout(scopeXml, 45).contains('timeout="45"'),
    'withCommandTimeout updates command attribute',
  );

  // Direct ShardUnit & ShardPlan constructor
  const directUnit = ShardUnit('lib/u.dart', 7, begin: 1, end: 9);
  final directPlan = const ShardPlan(<List<ShardUnit>>[
    <ShardUnit>[directUnit],
  ]);
  _expectEqual(
    directPlan.units[0].single.label,
    'lib/u.dart lines 1-9',
    'label',
  );

  // Battle-test probes
  _expectThrows<FormatException>(
    () => ShardPlan.partition(
      files: const <String>['lib/big.dart'],
      count: 3,
      weights: const <String, int>{'lib/big.dart': 12},
      lineWeights: const <String, Map<int, int>>{
        'lib/big.dart': <int, int>{10: 4, 12: 4, 15: 4},
      },
      lineSpans: const <String, Map<int, int>>{
        'lib/big.dart': <int, int>{10: 15, 12: 12, 15: 15},
      },
      budget: 6,
    ),
    'budget smaller than indivisible multi-line mutant span rejected',
  );
  _expectThrows<FormatException>(
    () => ShardPlan.partition(
      files: const <String>['lib/a.dart'],
      count: 2,
      budget: 10,
    ),
    'budget with all-zero weights rejected',
  );
  _expectThrows<ArgumentError>(
    () => ShardPlan.partition(files: files, count: 0),
    'count 0 rejected',
  );
  _expectThrows<ArgumentError>(
    () => rr.emitConfig(scope: scope, shardIndex: -1),
    'negative shardIndex rejected',
  );
  _expectThrows<ArgumentError>(
    () => rr.emitConfig(scope: scope, shardIndex: 2),
    'out-of-range shardIndex rejected',
  );
}

// ---------------------------------------------------------------------------
// REQ-04: Report Grading & Survivor Inspection
// ---------------------------------------------------------------------------
Future<void> _req04() async {
  const cleanXml = '''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="builtin" tests="2" failures="0" errors="0">
    <testcase classname="lib/a.dart" name="Line10_builtin.op.add_0"/>
    <testcase classname="lib/b.dart" name="Line4_builtin.if_0"/>
  </testsuite>
</testsuites>
''';
  final clean = parseMutationGrade(cleanXml)
      .withScope(const <String>['lib/a.dart', 'lib/b.dart']);
  _expect(clean.passed, '100% killed report passes');
  _expectEqual(clean.killedCount, 2, 'killedCount');
  _expectEqual(clean.excludedCount, 0, 'excludedCount');
  _expectEqual(clean.survivors.length, 0, 'survivor count');

  const mixedXml = '''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="builtin" tests="5" failures="1" errors="2">
    <testcase classname="lib/a.dart" name="Line10_builtin.op.add_0"/>
    <testcase classname="lib/a.dart" name="Line12_builtin.op.eq_0">
      <failure type="undetected" message="mutant survived">
Original line: if (x == 1) {
Mutation: if (x != 1) {
      </failure>
    </testcase>
    <testcase classname="lib/a.dart" name="Line14_builtin.skip_0">
      <skipped/>
    </testcase>
    <testcase classname="lib/b.dart:20" name="legacy_timeout">
      <error type="timeout" message="command timed out"/>
    </testcase>
    <testcase classname="lib/b.dart" name="Line25_uncovered_0">
      <error type="not covered by tests" message="not covered"/>
    </testcase>
  </testsuite>
</testsuites>
''';
  final mixed = parseMutationGrade(mixedXml)
      .withScope(const <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart']);
  _expect(!mixed.passed, 'mixed report with survivors/missing fails');
  _expectEqual(mixed.killedCount, 1, 'only bare testcase is killed');
  _expectEqual(mixed.excludedCount, 1, 'skipped testcase is excluded');
  _expectEqual(
    mixed.survivors.length,
    3,
    'undetected + timeout + not-covered are all survivors',
  );
  _expectListEqual(mixed.zeroMutantFiles, const <String>[
    'lib/c.dart',
  ], 'missing scoped file recorded in zeroMutantFiles');
  _expectEqual(
    mixed.survivorMassByFile.first.key,
    'lib/b.dart',
    'survivorMassByFile sorts worst file first',
  );
  _expectEqual(mixed.survivorMassByFile.first.value, 2, 'lib/b.dart has 2');
  _expect(
    mixed.describe(strict: true).any((String l) => l.startsWith('missing:')),
    'strict describe marks missing file',
  );
  final wireMutants = mixed.toWire()['mutants'] as List;
  final wireSurvivorCount = wireMutants
      .where((m) => m['killed'] != true && m['excluded'] != true)
      .length;
  _expectEqual(wireSurvivorCount, 3, 'toWire survived count');
  _expectEqual(
    mixed.tally,
    'mutants: 5 (1 killed, 1 excluded by proof, 3 survived)',
    'tally',
  );

  // Empty report with scope fails
  final empty = parseMutationGrade('<testsuites/>')
      .withScope(const <String>['lib/a.dart']);
  _expect(!empty.passed, 'empty report with scoped file fails');

  // Kill-rate floor helper (Tier 3 ratchet)
  _expectEqual(GateCommand.killRate(4, 1), 75, 'killRate floor');
  _expectEqual(
    GateCommand.gradeKillRate(mixed),
    25,
    'gradeKillRate excludes proof',
  );

  // MutationSurvey formatting & XML escaping
  final survey = MutationSurvey(
    files: const <String>['lib/b.dart', 'lib/a.dart', 'lib/a.dart'],
    commands: const <String>['dart test 2>&1', 'dart test --tags slow'],
  );
  _expectListEqual(survey.files, const <String>[
    'lib/a.dart',
    'lib/b.dart',
  ], 'survey deduplicates and sorts files');
  _expect(
    survey.manifest.contains('dart test 2&gt;&amp;1'),
    'survey escapes XML characters in commands',
  );
  final rendered = survey.render(mixed);
  _expect(
    rendered.first.contains('lib/a.dart:12') &&
        rendered.first.contains('was: if (x == 1) {') &&
        rendered.first.contains('now: if (x != 1) {'),
    'MutationSurvey formats location, was, and now',
  );
  const directMutant = MutantResult.fromTrusted(
    file: 'lib/x.dart',
    mutator: 'Line3_op',
    line: 3,
    killed: false,
    detail: 'no marker',
    excluded: false,
    blocked: false,
  );
  _expect(directMutant.survived, 'MutantResult.survived');
  _expectEqual(directMutant.location, 'lib/x.dart:3', 'MutantResult.location');
  _expectEqual(
    MutationSurvey.renderOne(directMutant),
    '  lib/x.dart:3  Line3_op',
    'renderOne omits empty was/now when absent',
  );

  // Malformed XML fails closed
  _expectThrows<FormatException>(
    () => parseMutationGrade('<testsuite><testcase'),
    'truncated XML throws FormatException',
  );
}

// ---------------------------------------------------------------------------
// REQ-05: Shard Aggregation & Certification Evidence
// ---------------------------------------------------------------------------
Future<void> _req05() async {
  const head = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  final scopeFiles = const <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart'];

  final complete = ShardAggregate(const <ShardEvidence>[
    ShardEvidence(
      shard: 'mutation-shard-0',
      mutants: 10,
      undetected: 0,
      blocked: 0,
      head: head,
      files: <String>['lib/a.dart'],
    ),
    ShardEvidence(
      shard: 'mutation-shard-1',
      mutants: 12,
      undetected: 0,
      blocked: 0,
      head: head,
      files: <String>['lib/b.dart'],
    ),
    ShardEvidence(
      shard: 'mutation-shard-2',
      mutants: 8,
      undetected: 0,
      blocked: 0,
      head: head,
      files: <String>['lib/c.dart'],
    ),
  ]);
  _expectEqual(complete.mutants, 30, 'aggregate mutants');
  _expectEqual(complete.undetected, 0, 'aggregate undetected');
  _expectEqual(complete.blocked, 0, 'aggregate blocked');
  _expectListEqual(complete.unionOfFiles, scopeFiles, 'unionOfFiles sorted');
  _expect(
    complete
        .problems(expectedShards: 3, expectedHead: head, scopeFiles: scopeFiles)
        .isEmpty,
    'complete aggregate has no problems',
  );

  // Missing shard 2 -> missing file reported
  final missingShard = ShardAggregate(complete.shards.take(2).toList());
  _expect(
    missingShard
        .problems(expectedShards: 3, expectedHead: head, scopeFiles: scopeFiles)
        .any((String p) => p.contains('lib/c.dart')),
    'missing shard reports unswept file',
  );

  // Stale HEAD & missing HEAD
  final stale = ShardAggregate(const <ShardEvidence>[
    ShardEvidence(
      shard: 's0',
      mutants: 5,
      undetected: 0,
      blocked: 0,
      head: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      files: <String>['lib/a.dart'],
    ),
    ShardEvidence(
      shard: 's1',
      mutants: 5,
      undetected: 0,
      blocked: 0,
      head: '',
      files: <String>['lib/b.dart'],
    ),
  ]);
  final staleProblems = stale.problems(
    expectedShards: 1,
    expectedHead: head,
    scopeFiles: const <String>['lib/a.dart'],
  );
  _expect(
    staleProblems.any((String p) => p.contains('expected at most 1')) &&
        staleProblems.any((String p) => p.contains('bbbbbbbb')) &&
        staleProblems.any((String p) => p.contains('no mutation-run.head')) &&
        staleProblems.any(
          (String p) => p.contains('not in the scope manifest'),
        ),
    'stale aggregate reports count, stale head, missing head, extra file',
  );

  // EvidenceGrade sums across ALL <testsuite> elements
  final multiSuite = parseEvidenceGrade('''
<testsuites>
  <testsuite name="rule1" tests="10" failures="0" errors="0"/>
  <testsuite name="rule2" tests="5" failures="1" errors="2"/>
</testsuites>
''');
  _expectEqual(multiSuite.tests, 15, 'EvidenceGrade sums tests');
  _expectEqual(multiSuite.failures, 1, 'EvidenceGrade sums failures');
  _expectEqual(multiSuite.errors, 2, 'EvidenceGrade sums errors');
  _expectEqual(multiSuite.notKilled, 3, 'EvidenceGrade notKilled');
  _expect(!multiSuite.passed && !multiSuite.isEmpty, 'EvidenceGrade failed');
  _expectEqual(
    multiSuite.toWire()['killed'],
    12,
    'EvidenceGrade toJson killed',
  );
  _expect(
    multiSuite.describe().any((String l) => l.contains('FAIL')),
    'EvidenceGrade describe',
  );

  const emptyEvidence = EvidenceGrade.fromTrusted(
    passed: false,
    total: 0,
    killed: 0,
    undetected: 0,
    blocked: 0,
  );
  _expect(
    emptyEvidence.isEmpty && !emptyEvidence.passed,
    'empty EvidenceGrade',
  );

  _expectThrows<FormatException>(
    () =>
        parseEvidenceGrade('<testsuites><testsuite name="none"/></testsuites>'),
    'missing tests attribute rejected',
  );
  _expectThrows<FormatException>(
    () => parseEvidenceGrade('<testsuite tests="2" failures="2" errors="1"/>'),
    'failures + errors > tests rejected',
  );
  _expectThrows<FormatException>(
    () => parseEvidenceGrade('<testsuite tests="0x10"/>'),
    'non-decimal tests attribute rejected',
  );

  // Certification commit-status decisions via GateCommand certify
  await _withTempDirAsync('zmg_req05_', (Directory dir) async {
    Future<Map<String, Object?>> decide(
      List<Map<String, Object?>> statuses, {
      String now = '2026-12-27T12:00:00Z',
    }) async {
      final statusFile = File('${dir.path}/statuses.json')
        ..writeAsStringSync(jsonEncode(statuses));
      final lines = <String>[];
      final gate = GateCommand(log: lines.add);
      final code = await gate.run(<String>[
        '--root',
        dir.path,
        'certify',
        '--head',
        head,
        '--statuses',
        statusFile.path,
        '--max-age-hours',
        '24',
        '--now',
        now,
        '--json',
      ]);
      _expectEqual(code, 0, 'certify exits 0');
      return jsonDecode(lines.join('\n')) as Map<String, Object?>;
    }

    // Fresh full + newer changed-slice -> still skips using full
    final fresh = await decide(<Map<String, Object?>>[
      <String, Object?>{
        'context': 'mutation/certification',
        'state': 'success',
        'description':
            'scope=full shards=3/3 kill=100 head=$head complete=true',
        'created_at': '2026-12-27T08:00:00Z',
      },
      <String, Object?>{
        'context': 'mutation/certification',
        'state': 'success',
        'description':
            'scope=changed shards=1/1 kill=100 head=$head complete=true',
        'created_at': '2026-12-27T11:30:00Z',
      },
    ]);
    _expectEqual(fresh['run'], false, 'fresh full grade skips even after diff');

    // Expired full (>= 24h) + fresh changed-slice -> must run
    final expired = await decide(<Map<String, Object?>>[
      <String, Object?>{
        'context': 'mutation/certification',
        'state': 'success',
        'description':
            'scope=full shards=3/3 kill=100 head=$head complete=true',
        'created_at': '2026-12-26T12:00:00Z',
      },
      <String, Object?>{
        'context': 'mutation/certification',
        'state': 'success',
        'description':
            'scope=changed shards=1/1 kill=100 head=$head complete=true',
        'created_at': '2026-12-27T11:30:00Z',
      },
    ]);
    _expectEqual(expired['run'], true, 'expired full grade forces run');

    // Incomplete, kill=99, canceled, wrong head -> all force run
    for (final bad in <(String, Map<String, Object?>)>[
      (
        'complete=false',
        <String, Object?>{
          'context': 'mutation/certification',
          'state': 'success',
          'description':
              'scope=full shards=2/3 kill=100 head=$head complete=false',
          'created_at': '2026-12-27T11:00:00Z',
        },
      ),
      (
        'kill=99',
        <String, Object?>{
          'context': 'mutation/certification',
          'state': 'success',
          'description':
              'scope=full shards=3/3 kill=99 head=$head complete=true',
          'created_at': '2026-12-27T11:00:00Z',
        },
      ),
      (
        'canceled',
        <String, Object?>{
          'context': 'mutation/certification',
          'state': 'failure',
          'description':
              'scope=full shards=3/3 kill=100 head=$head complete=true',
          'created_at': '2026-12-27T11:00:00Z',
        },
      ),
      (
        'wrong head',
        <String, Object?>{
          'context': 'mutation/certification',
          'state': 'success',
          'description':
              'scope=full shards=3/3 kill=100 head=deadbeef complete=true',
          'created_at': '2026-12-27T11:00:00Z',
        },
      ),
    ]) {
      final res = await decide(<Map<String, Object?>>[bad.$2]);
      _expectEqual(res['run'], true, '${bad.$1} forces run');
    }
  });
}

// ---------------------------------------------------------------------------
// REQ-06: Workspace Discovery & Routing
// ---------------------------------------------------------------------------
Future<void> _req06() async {
  _withTempDir('zmg_req06_', (Directory dir) {
    File('${dir.path}/pubspec.yaml').writeAsStringSync('''
name: demo_ws
workspace:
  - packages/core_pkg
  - packages/ui_pkg
  - packages/missing_pkg # stale entry skipped cleanly
''');
    Directory('${dir.path}/packages/core_pkg').createSync(recursive: true);
    File('${dir.path}/packages/core_pkg/pubspec.yaml').writeAsStringSync('''
name: core_pkg
environment:
  sdk: ^3.13.0
  flutter: ">=3.0.0"
flutter:
  plugin:
    platforms: {}
''');
    Directory('${dir.path}/packages/ui_pkg').createSync(recursive: true);
    File('${dir.path}/packages/ui_pkg/pubspec.yaml').writeAsStringSync('''
name: ui_pkg
dependencies:
  flutter:
    sdk: flutter
''');
    Directory('${dir.path}/packages/test_only_pkg').createSync(recursive: true);
    File('${dir.path}/packages/test_only_pkg/pubspec.yaml')
        .writeAsStringSync('''
name: test_only_pkg
dev_dependencies:
  flutter_test:
    sdk: flutter
''');
    Directory('${dir.path}/packages/core_pkg_extra')
        .createSync(recursive: true);
    File('${dir.path}/packages/core_pkg_extra/pubspec.yaml')
        .writeAsStringSync('name: core_pkg_extra\n');
    Directory('${dir.path}/packages/not_a_package').createSync(recursive: true);
    File('${dir.path}/packages/not_a_package/README.md')
        .writeAsStringSync('no pubspec here');

    final ws = Workspace.discover(root: dir.path);
    final roots = ws.packages.map((WorkspacePackage p) => p.root).toList();
    _expectListEqual(roots, const <String>[
      '.',
      'packages/core_pkg',
      'packages/core_pkg_extra',
      'packages/test_only_pkg',
      'packages/ui_pkg',
    ], 'Workspace.discover skips missing pubspecs and sorts deterministically');
    _expectEqual(
      ws.ownerOf('packages/core_pkg/lib/a.dart')?.testCommand,
      'dart test -j 2',
      'environment.flutter + plugin block does NOT trigger Flutter test runner',
    );
    _expectEqual(
      ws.ownerOf('packages/core_pkg_extra/lib/a.dart')?.root,
      'packages/core_pkg_extra',
      'prefix-colliding package routed accurately',
    );
    _expectEqual(
      ws.ownerOf('packages/ui_pkg/lib/w.dart')?.testCommand,
      'flutter test --concurrency=2',
      'Flutter dependency uses flutter test --concurrency=2',
    );
    _expectEqual(
      ws.ownerOf('packages/test_only_pkg/lib/w.dart')?.testCommand,
      'flutter test --concurrency=2',
      'flutter_test dev_dependency uses flutter test --concurrency=2',
    );

    final grouped = ws.group(<String>[
      'lib/root.dart',
      'packages/core_pkg/lib/a.dart',
      'packages/ui_pkg/lib/w.dart',
    ]);
    _expectEqual(grouped.length, 3, 'Workspace.group splits across 3 packages');

    _expectEqual(
      WorkspacePackage.normalize(r'.\packages/core_pkg/'),
      'packages/core_pkg',
      'WorkspacePackage.normalize',
    );
    _expect(
      WorkspacePackage.dependsOnFlutter(
            'dependencies:\n  flutter:\n    sdk: flutter\n',
          ) &&
          !WorkspacePackage.dependsOnFlutter(
            'environment:\n  flutter: ">=3.0.0"\n',
          ),
      'dependsOnFlutter inspects dependency sections only',
    );
    _expectEqual(
      WorkspacePackage.commandFor('dependencies:\n  args: ^2.7.0\n'),
      'dart test -j 2',
      'WorkspacePackage.commandFor Dart default',
    );
    _expectListEqual(
      Workspace.workspaceEntries(
        'workspace:\n  - packages/a # comment\n  - "packages/b"\n',
      ),
      const <String>['packages/a', 'packages/b'],
      'Workspace.workspaceEntries strips comments and quotes',
    );

    // Explicit <package> override in manifest wins over auto-discovered defaults
    final scope = MutationScope.parse('''
<mutations>
  <files>
    <file>packages/core_pkg/lib/a.dart</file>
  </files>
  <package root="packages/core_pkg" test-command="dart test -j 1"/>
</mutations>
''');
    _expectEqual(
      scope.packageFor('packages/core_pkg/lib/a.dart')?.testCommand,
      'dart test -j 1',
      'explicit <package> overrides auto default',
    );
  });
  _expect(_dartExecutable.isNotEmpty, 'Platform.resolvedExecutable resolved');
}

// ---------------------------------------------------------------------------
// Shared fixture helpers for REQ-07..REQ-12
// ---------------------------------------------------------------------------
const String _cleanXunit = '''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="builtin" tests="2" failures="0" errors="0">
    <testcase classname="lib/a.dart" name="Line2_builtin.op.add_0"/>
    <testcase classname="lib/b.dart" name="Line2_builtin.op.sub_0"/>
  </testsuite>
</testsuites>
''';

const String _cleanXunitSingleA = '''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="builtin" tests="1" failures="0" errors="0">
    <testcase classname="lib/a.dart" name="Line2_builtin.op.add_0"/>
  </testsuite>
</testsuites>
''';

const String _cleanXunitSingleB = '''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="builtin" tests="1" failures="0" errors="0">
    <testcase classname="lib/b.dart" name="Line2_builtin.op.sub_0"/>
  </testsuite>
</testsuites>
''';

const String _survivingXunitA = '''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="builtin" tests="1" failures="1" errors="0">
    <testcase classname="lib/a.dart" name="Line2_builtin.op.add_0">
      <failure type="undetected" message="survived">
Original line: int add(int x) => x + 1;
Mutation: int add(int x) => x - 1;
      </failure>
    </testcase>
  </testsuite>
</testsuites>
''';

const String _survivingXunitB = '''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="builtin" tests="1" failures="1" errors="0">
    <testcase classname="lib/b.dart" name="Line2_builtin.op.sub_0">
      <failure type="undetected" message="survived">
Original line: int sub(int x) => x - 1;
Mutation: int sub(int x) => x + 1;
      </failure>
    </testcase>
  </testsuite>
</testsuites>
''';

const String _dryCensusXunit = '''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="builtin" tests="3" failures="3" errors="0">
    <testcase classname="lib/a.dart" name="Line2_builtin.op.add_0">
      <failure type="undetected" message="dry">
Original line: int add(int x) => x + 1;
Mutation: int add(int x) => x - 1;
      </failure>
    </testcase>
    <testcase classname="lib/b.dart" name="Line2_builtin.op.sub_0">
      <failure type="undetected" message="dry">
Original line: int sub(int x) => x - 1;
Mutation: int sub(int x) => x + 1;
      </failure>
    </testcase>
    <testcase classname="lib/b.dart" name="Line3_builtin.op.mul_0">
      <failure type="undetected" message="dry">
Original line: int mul(int x) => x * 2;
Mutation: int mul(int x) => x ~/ 2;
      </failure>
    </testcase>
  </testsuite>
</testsuites>
''';

Future<void> _git(Directory dir, List<String> args) async {
  final result = await Process.run('git', args, workingDirectory: dir.path);
  if (result.exitCode != 0) {
    throw StateError(
      'git ${args.join(' ')} failed (${result.exitCode}): ${result.stderr}',
    );
  }
}

Future<String> _initTempGitRepo(Directory dir) async {
  await _git(dir, const <String>['init']);
  await _git(dir, const <String>['config', 'user.email', 'example@zuzu.dev']);
  await _git(dir, const <String>['config', 'user.name', 'Example Runner']);
  await _git(dir, const <String>['config', 'commit.gpgsign', 'false']);
  await _git(dir, const <String>['add', '-A']);
  await _git(dir, const <String>['commit', '-m', 'init fixture']);
  final head = await Process.run('git', const <String>[
    'rev-parse',
    'HEAD',
  ], workingDirectory: dir.path);
  return (head.stdout as String).trim();
}

// ---------------------------------------------------------------------------
// REQ-07: Measurement Plan & Progress
// ---------------------------------------------------------------------------
Future<void> _req07() async {
  final planA = MeasurePlan.create(
    packageDir: 'packages/demo',
    name: 'packages-demo',
    artifactRoot: '/var/sweeps/demo',
    worktreeRoot: '/var/sweeps/worktrees',
    count: 3,
    parallel: 8,
  );
  final planB = MeasurePlan.create(
    packageDir: 'packages/demo',
    name: 'packages-demo',
    artifactRoot: '/var/sweeps/demo',
    worktreeRoot: '/var/sweeps/worktrees',
    count: 3,
    parallel: 8,
  );

  _expectEqual(planA.packageDir, 'packages/demo', 'packageDir');
  _expectEqual(planA.name, 'packages-demo', 'name');
  _expectEqual(planA.artifactRoot, '/var/sweeps/demo', 'artifactRoot');
  _expectEqual(planA.worktreeRoot, '/var/sweeps/worktrees', 'worktreeRoot');
  _expectEqual(planA.parallel, 3, 'parallel clamped to shard count');
  _expectEqual(planA.shards.length, 3, '3 shards created');

  for (var i = 0; i < planA.shards.length; i++) {
    final sA = planA.shards[i];
    final sB = planB.shards[i];
    _expectEqual(sA.index, i, 'shard index');
    _expectEqual(sA.worktree, sB.worktree, 'deterministic worktree');
    _expectEqual(sA.artifacts, sB.artifacts, 'deterministic artifacts');
    _expectEqual(sA.configPath, sB.configPath, 'deterministic configPath');
    _expect(
      sA.reportPath.endsWith('mutation-test.xunit.xml') &&
          sA.filesPath.endsWith('mutation-shard-files') &&
          sA.headPath.endsWith('mutation-run.head'),
      'shard evidence paths',
    );
  }

  // Pair MeasurePlan with ShardPlan to confirm every scoped file maps to one shard.
  final partition = ShardPlan.partition(
    files: const <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart'],
    count: planA.shards.length,
  );
  _expectListEqual(partition.assigned, const <String>[
    'lib/a.dart',
    'lib/b.dart',
    'lib/c.dart',
  ], 'every scoped file assigned to one MeasureShard slice');

  // Resume/idempotency tracking
  final existing = <String>{};
  _expectEqual(
    planA.pending(exists: existing.contains).length,
    3,
    'all shards pending initially',
  );
  existing.add(planA.shards[0].reportPath);
  _expect(planA.shards[0].finished(existing.contains), 'xunit marks finished');
  _expectEqual(
    planA.pending(exists: existing.contains).length,
    2,
    '2 shards remain after shard 0 finishes',
  );
  // Recording shard 0 again is idempotent.
  existing.add(planA.shards[0].reportPath);
  _expectEqual(
    planA.pending(exists: existing.contains).length,
    2,
    're-recording finished shard is idempotent',
  );
  // JSON report also marks a shard finished.
  existing.add('${planA.shards[1].artifacts}/mutation-test-report.json');
  _expectEqual(
    planA.pending(exists: existing.contains).single.index,
    2,
    'only shard 2 remains pending',
  );
  _expectEqual(
    planA.pending(exists: existing.contains, force: true).length,
    3,
    'force: true re-schedules all shards',
  );

  // Direct constructors
  const manualShard = MeasureShard(
    index: 0,
    worktree: 'wt/0',
    artifacts: 'art/0',
    configPath: 'art/0/shard-config.xml',
  );
  const manualPlan = MeasurePlan(
    packageDir: '.',
    name: 'manual',
    artifactRoot: 'art',
    worktreeRoot: 'wt',
    shards: <MeasureShard>[manualShard],
    parallel: 1,
  );
  _expectEqual(manualPlan.shards.single.index, 0, 'manual MeasurePlan');

  // Invalid args fail closed
  _expectThrows<ArgumentError>(
    () => MeasurePlan.create(
      packageDir: '.',
      name: 'bad',
      artifactRoot: 'a',
      worktreeRoot: 'w',
      count: 0,
      parallel: 1,
    ),
    'count 0 rejected',
  );
  _expectThrows<ArgumentError>(
    () => MeasurePlan.create(
      packageDir: '.',
      name: 'bad',
      artifactRoot: 'a',
      worktreeRoot: 'w',
      count: 2,
      parallel: 0,
    ),
    'parallel 0 rejected',
  );

  // MeasureProgress parsing
  final progress = MeasureProgress.parse(
    'Running (1/3)\rRunning (2/3)\rDone (2/4) ok (5/0)',
  );
  _expect(progress != null, 'progress parsed');
  _expectEqual(progress!.done, 2, 'progress done ignores /0');
  _expectEqual(progress.total, 4, 'progress total');
  _expectEqual(progress.percent, 50, 'progress percent');
  _expectEqual(
    const MeasureProgress(done: 1, total: 3).percent,
    33,
    'progress percent truncates',
  );
  _expectEqual(
    const MeasureProgress(done: 0, total: 0).percent,
    0,
    '0/0 progress percent is 0',
  );
  _expect(
    MeasureProgress.parse('no progress counter') == null,
    'missing progress returns null',
  );
}

// ---------------------------------------------------------------------------
// REQ-08: Exclusion Registry & Probes
// ---------------------------------------------------------------------------
Future<void> _req08() async {
  // All ExclusionVerdict values round-trip wire tokens.
  for (final verdict in ExclusionVerdict.values) {
    _expectEqual(
      ExclusionVerdict.parse(verdict.wire),
      verdict,
      'ExclusionVerdict round-trip for ${verdict.name}',
    );
  }
  _expect(
    ExclusionVerdict.parse('unknown') == null,
    'unknown verdict returns null',
  );

  // Render -> parse round-trip across all 4 verdicts.
  final probes = <ExclusionProbe>[
    const ExclusionProbe(
      path: 'lib/timeout.dart',
      verdict: ExclusionVerdict.timeout,
      mutants: 0,
      survivors: 0,
      seconds: 900,
    ),
    const ExclusionProbe(
      path: 'lib/excluded.dart',
      verdict: ExclusionVerdict.excluded,
      mutants: 20,
      survivors: 3,
      seconds: 42,
    ),
    const ExclusionProbe(
      path: 'lib/noreport.dart',
      verdict: ExclusionVerdict.noReport,
      mutants: 0,
      survivors: 0,
      seconds: 5,
    ),
    const ExclusionProbe(
      path: 'lib/promo.dart',
      verdict: ExclusionVerdict.promotable,
      mutants: 8,
      survivors: 0,
      seconds: 12,
    ),
  ];
  final ledgerLines = <String>[
    '# comment line',
    '',
    for (final probe in probes) renderProbe(probe),
  ].join('\n');
  final roundTripViolations = <ExclusionViolation>[];
  final roundTrip = parseExclusionProbes(ledgerLines, roundTripViolations);
  _expect(roundTripViolations.isEmpty, 'clean ledger has no violations');
  for (final expected in probes) {
    final actual = roundTrip[expected.path];
    _expect(actual != null, 'round-trip contains ${expected.path}');
    _expectEqual(actual!.verdict, expected.verdict, 'verdict');
    _expectEqual(actual.mutants, expected.mutants, 'mutants');
    _expectEqual(actual.survivors, expected.survivors, 'survivors');
    _expectEqual(actual.seconds, expected.seconds, 'seconds');
  }

  // Registry parsing with comments, blanks, unprobed, and ghost probe
  const registry = '''
# mutation-exclusions.txt

lib/timeout.dart\ttimes out under CI cap
lib/excluded.dart\tsurviving equivalent mutants
lib/unprobed.dart\tneeds measurement
''';
  final parsed = parseExclusions(registry, ledgerLines);
  _expect(parsed.violations.isEmpty, 'valid registry has zero violations');
  _expectEqual(parsed.entries.length, 3, '3 declared exclusions');
  _expectListEqual(parsed.unprobed, const <String>[
    'lib/unprobed.dart',
  ], 'unprobed lists missing probe');
  _expectListEqual(parsed.ghostProbes, const <String>[
    'lib/noreport.dart',
    'lib/promo.dart',
  ], 'ghostProbes lists probes not in registry sorted');

  // Reasonless row, duplicate row, malformed probe rows fail closed
  final bad = parseExclusions(
    'lib/no_reason.dart\nlib/dup.dart\tr1\nlib/dup.dart\tr2\n',
    'too\tfew\tcells\nlib/x.dart\tbadverdict\t1\t0\t2\n',
  );
  _expectEqual(bad.violations.length, 4, '4 violations reported');
  _expect(
    bad.violations.any(
      (ExclusionViolation v) => v.message.contains('no reason'),
    ),
    'reasonless row flagged',
  );
  _expect(
    bad.violations.any((ExclusionViolation v) => v.message.contains('twice')),
    'duplicate row flagged',
  );

  // Direct constructors
  const manualEx = MutationExclusion(path: 'lib/m.dart', reason: 'slow');
  const manualViolation = ExclusionViolation(line: 1, message: 'bad');
  const manualExclusions = Exclusions(
    entries: <MutationExclusion>[manualEx],
    violations: <ExclusionViolation>[manualViolation],
    probes: <String, ExclusionProbe>{},
  );
  _expectEqual(manualExclusions.entries.single.path, 'lib/m.dart', 'entry');

  // GateCommand exclusions --strict enforces budget
  await _withTempDirAsync('zmg_req08_', (Directory dir) async {
    Directory('${dir.path}/lib').createSync(recursive: true);
    File('${dir.path}/lib/unprobed.dart').writeAsStringSync('int f() => 1;\n');
    File('${dir.path}/mutation-exclusions.txt')
        .writeAsStringSync('lib/unprobed.dart\tneeds probe\n');
    final logs = <String>[];
    final gate = GateCommand(log: logs.add);
    final failBudget = await gate.run(<String>[
      '--root',
      dir.path,
      'exclusions',
      '--strict',
      '--budget',
      '0',
    ]);
    _expectEqual(failBudget, 1, 'unprobed > budget fails --strict');
    final passBudget = await gate.run(<String>[
      '--root',
      dir.path,
      'exclusions',
      '--strict',
      '--budget',
      '1',
    ]);
    _expectEqual(passBudget, 0, 'unprobed <= budget passes --strict');

    File('${dir.path}/mutation-exclusions.txt')
        .writeAsStringSync('lib/unprobed.dart\n');
    final badExit = await gate.run(<String>['--root', dir.path, 'exclusions']);
    _expectEqual(badExit, 2, 'reasonless registry exits 2');
  });
}

// ---------------------------------------------------------------------------
// REQ-09: Survivor Issue Deduplication & gh Backend
// ---------------------------------------------------------------------------
final class _MemorySurvivorBackend implements SurvivorIssueBackend {
  final Set<String> markers;
  final List<String> createdTitles = <String>[];
  final List<String> commentedMarkers = <String>[];

  _MemorySurvivorBackend({Set<String>? initialMarkers})
    : markers = initialMarkers ?? <String>{};

  @override
  Future<Set<String>> openMarkers(String label) async =>
      Set<String>.from(markers);

  @override
  Future<void> create({
    required String title,
    required String body,
    required String label,
  }) async {
    createdTitles.add(title);
  }

  @override
  Future<void> comment(String marker, {required String body}) async {
    commentedMarkers.add(marker);
  }
}

Future<void> _req09() async {
  _expectEqual(survivorIssueLabel, 'mutation-survivor', 'survivorIssueLabel');

  const survivorA = MutantResult.fromTrusted(
    file: 'lib/a.dart',
    mutator: 'Line12_builtin.function.arg3_0',
    line: 12,
    killed: false,
    detail: 'Original line: f(a)\nMutation: f(b)',
    excluded: false,
    blocked: false,
  );
  const survivorAOrdinal1 = MutantResult.fromTrusted(
    file: 'lib/a.dart',
    mutator: 'Line12_builtin.function.arg3_1',
    line: 12,
    killed: false,
    detail: 'Original line: f(a)\nMutation: f(c)',
    excluded: false,
    blocked: false,
  );
  const emptyMutator = MutantResult.fromTrusted(
    file: 'lib/b.dart',
    mutator: '',
    line: 4,
    killed: false,
    detail: '',
    excluded: false,
    blocked: false,
  );
  const killedMutant = MutantResult.fromTrusted(
    file: 'lib/a.dart',
    mutator: 'Line1_op_0',
    line: 1,
    killed: true,
    detail: '',
    excluded: false,
    blocked: false,
  );

  _expectEqual(
    mutatorLabel(survivorA),
    'builtin.function.arg3_0',
    'mutatorLabel strips Line<N>_ and preserves ordinal',
  );
  _expectEqual(mutatorLabel(emptyMutator), '', 'empty mutator handled safely');

  final key1 = mutantKey(survivorA);
  final key2 = mutantKey(survivorA);
  _expectEqual(key1, key2, 'mutantKey deterministic');
  final marker = survivorMarker(survivorA);
  _expect(
    RegExp(r'^<!-- mutation-survivor: [0-9a-f]{16} -->$').hasMatch(marker),
    'survivorMarker has 16 lowercase hex chars: $marker',
  );
  _expectEqual(marker, survivorMarker(survivorA), 'survivorMarker stable');

  final issues = survivorIssues(
    MutationGrade.fromTrusted(
      mutants: <MutantResult>[
        survivorA,
        survivorA, // duplicate should be deduped
        survivorAOrdinal1,
        emptyMutator,
        killedMutant,
      ],
      zeroMutantFiles: const <String>[],
    ),
  );
  _expectEqual(issues.length, 3, 'dedupes exact survivor, keeps ordinal pair');
  final firstIssue = issues.first;
  _expectEqual(firstIssue.key, key1, 'SurvivorIssue.key');
  _expectEqual(firstIssue.marker, marker, 'SurvivorIssue.marker');
  _expect(firstIssue.body.startsWith(marker), 'marker leads issue body');
  _expect(
    firstIssue.title.contains('lib/a.dart:12 builtin.function.arg3_0'),
    'title includes location and mutatorLabel',
  );

  // Direct SurvivorIssue constructor
  const manualIssue = SurvivorIssue(
    mutant: survivorA,
    marker: '<!-- mutation-survivor: 0123456789abcdef -->',
    title: 'manual',
    body: 'body',
  );
  _expectEqual(manualIssue.title, 'manual', 'manual SurvivorIssue');

  // In-memory SurvivorIssueBackend
  final mem = _MemorySurvivorBackend(initialMarkers: <String>{marker});
  final open = await mem.openMarkers(survivorIssueLabel);
  _expect(open.contains(marker), 'memory backend returns seeded marker');
  await mem.create(title: 't', body: 'b', label: survivorIssueLabel);
  await mem.comment(marker, body: 'still surviving');
  _expectEqual(mem.createdTitles.length, 1, 'memory create');
  _expectEqual(mem.commentedMarkers.length, 1, 'memory comment');

  // GhSurvivorIssueBackend with fake GhRunner verifying argv & error handling
  final calls = <List<String>>[];
  final tempFilesToClean = <String>[];
  Future<ProcessResult> fakeGhImpl(String executable, List<String> args) async {
    _expectEqual(executable, 'gh', 'GhRunner invokes gh');
    calls.add(args);
    final bodyFileIndex = args.indexOf('--body-file');
    if (bodyFileIndex >= 0 && bodyFileIndex + 1 < args.length) {
      tempFilesToClean.add(args[bodyFileIndex + 1]);
    }
    if (args.isNotEmpty && args[0] == 'api') {
      final page = <Map<String, Object?>>[
        <String, Object?>{'number': 42, 'body': '$marker\nexisting'},
      ];
      return ProcessResult(1, 0, jsonEncode(<Object?>[page]), '');
    }
    return ProcessResult(1, 0, '', '');
  }

  final GhRunner fakeGh = fakeGhImpl;
  try {
    final ghBackend = GhSurvivorIssueBackend(runner: fakeGh);
    final markers = await ghBackend.openMarkers(survivorIssueLabel);
    _expect(markers.contains(marker), 'GhSurvivorIssueBackend reads markers');
    _expectListEqual(calls.last, const <String>[
      'api',
      '--paginate',
      '--slurp',
      'repos/{owner}/{repo}/issues?state=open&labels=mutation-survivor&per_page=100',
    ], 'gh api listing argv');

    await ghBackend.create(
      title: firstIssue.title,
      body: firstIssue.body,
      label: survivorIssueLabel,
    );
    _expect(
      calls.any(
        (List<String> c) =>
            c.length >= 3 && c[0] == 'label' && c[1] == 'create',
      ),
      'gh label create precedes issue create',
    );
    _expect(
      calls.any(
        (List<String> c) =>
            c.length >= 2 &&
            c[0] == 'issue' &&
            c[1] == 'create' &&
            c.contains('--body-file'),
      ),
      'gh issue create uses --body-file',
    );

    await ghBackend.comment(marker, body: 'Still surviving');
    _expect(
      calls.any(
        (List<String> c) =>
            c.length >= 3 &&
            c[0] == 'issue' &&
            c[1] == 'comment' &&
            c[2] == '42',
      ),
      'gh issue comment targets matching issue number',
    );
  } finally {
    for (final path in tempFilesToClean) {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    }
  }

  // Non-zero ProcessResult fails closed with StateError
  Future<ProcessResult> failingGhImpl(String _, List<String> _) async =>
      ProcessResult(1, 1, '', 'auth failed');
  final GhRunner failingGh = failingGhImpl;
  final failingBackend = GhSurvivorIssueBackend(runner: failingGh);
  try {
    await failingBackend.openMarkers(survivorIssueLabel);
    throw StateError('expected StateError on failing gh');
  } on StateError catch (error) {
    _expect(error.message.contains('gh api failed'), 'StateError text');
  }
}

// ---------------------------------------------------------------------------
// REQ-10: GateCommand Sweep, Dry Census & Probe Runners
// ---------------------------------------------------------------------------
Future<void> _req10() async {
  // Pure static helpers
  final dryArgs = GateCommand.sweepArguments(
    'mutation-scope.xml',
    'out',
    dry: true,
    engineArgs: const <String>['--concurrency=2'],
  );
  _expect(
    dryArgs.contains('-d') &&
        dryArgs.contains('--concurrency=2') &&
        dryArgs.contains('-o') &&
        dryArgs.last == 'mutation-scope.xml',
    'sweepArguments preserves -d and engineArgs',
  );
  _expectEqual(
    await GateCommand.runChildProcess(_dartExecutable, const <String>[
      '--version',
    ]),
    0,
    'runChildProcess returns child exit code',
  );

  await _withTempDirAsync('zmg_req10_', (Directory dir) async {
    Directory('${dir.path}/lib').createSync(recursive: true);
    File('${dir.path}/pubspec.yaml')
        .writeAsStringSync('name: fixture\nenvironment:\n  sdk: ^3.13.0\n');
    File('${dir.path}/lib/a.dart')
        .writeAsStringSync('int add(int x) => x + 1;\n');
    File(
      '${dir.path}/lib/b.dart',
    ).writeAsStringSync('int sub(int x) => x - 1;\nint mul(int x) => x * 2;\n');
    const manifest = '''
<?xml version="1.0" encoding="UTF-8"?>
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/b.dart</file>
  </files>
  <exclude>
    <regex pattern="x \\+ 1" reason="live proof" owner="@qa"/>
  </exclude>
  <commands>
    <command group="test" timeout="60">dart test</command>
  </commands>
</mutations>
''';
    final scopeFile = File('${dir.path}/mutation-scope.xml')
      ..writeAsStringSync(manifest);
    File('${dir.path}/mutation-weights.txt').writeAsStringSync('''
# Mutant-mass weights for zmutation_gate
lib/a.dart 1
lib/b.dart 2
''');
    File('${dir.path}/mutation-exclusions.txt')
        .writeAsStringSync('lib/b.dart\ttimeout check\n');
    await _initTempGitRepo(dir);

    final sweepCalls = <(String, String, String)>[];
    var sweepPayload = _cleanXunit;
    Future<int> fakeSweepImpl(
      String configPath,
      String outputDir,
      String packageDir,
    ) async {
      sweepCalls.add((configPath, outputDir, packageDir));
      Directory(outputDir).createSync(recursive: true);
      File('$outputDir/mutation-test.xunit.xml')
          .writeAsStringSync(sweepPayload);
      return sweepPayload == _cleanXunit ? 0 : 1;
    }

    final SweepRunner fakeSweep = fakeSweepImpl;

    final dryCalls = <(String, String, String)>[];
    Future<int> fakeDrySweepImpl(
      String configPath,
      String outputDir,
      String packageDir,
    ) async {
      dryCalls.add((configPath, outputDir, packageDir));
      Directory(outputDir).createSync(recursive: true);
      File('$outputDir/mutation-test.xunit.xml')
          .writeAsStringSync(_dryCensusXunit);
      return 1;
    }

    final SweepRunner fakeDrySweep = fakeDrySweepImpl;

    Future<int> fakePubGetImpl(String worktree, String sdk) async => 0;
    final PubGetRunner fakePubGet = fakePubGetImpl;

    final probeCalls = <(String, String, String, Duration)>[];
    var probeShouldTimeout = false;
    Future<int> fakeProbeImpl(
      String config,
      String out,
      String package,
      Duration timeout,
    ) async {
      probeCalls.add((config, out, package, timeout));
      if (probeShouldTimeout) {
        return 124;
      }
      Directory(out).createSync(recursive: true);
      File('$out/mutation-test.xunit.xml')
          .writeAsStringSync(_cleanXunitSingleB);
      return 0;
    }

    final ProbeRunner fakeProbe = fakeProbeImpl;

    final existingMarker = survivorMarker(
      parseMutationGrade(_survivingXunitA).survivors.single,
    );
    final issueBackend = _MemorySurvivorBackend(
      initialMarkers: <String>{existingMarker},
    );
    final logs = <String>[];
    final gate = GateCommand(
      sweepRunner: fakeSweep,
      drySweepRunner: fakeDrySweep,
      pubGetRunner: fakePubGet,
      probeRunner: fakeProbe,
      issueBackend: issueBackend,
      invocationDirectory: () => dir,
      log: logs.add,
      hostedCi: false,
    );

    // Touch injected getters and buildParser explicitly.
    _expect(identical(gate.sweepRunner, fakeSweep), 'sweepRunner getter');
    _expect(
      identical(gate.drySweepRunner, fakeDrySweep),
      'drySweepRunner getter',
    );
    _expect(identical(gate.pubGetRunner, fakePubGet), 'pubGetRunner getter');
    _expect(identical(gate.probeRunner, fakeProbe), 'probeRunner getter');
    _expect(identical(gate.issueBackend, issueBackend), 'issueBackend getter');
    _expect(identical(gate.invocationDirectory(), dir), 'invocationDirectory');
    _expect(!gate.hostedCi, 'hostedCi getter');
    _expect(gate.buildParser().options.containsKey('shard'), 'buildParser');

    // 1. --run clean (exit 0) and surviving (exit 1 + mutation-survivors.json)
    final cleanExit = await gate.run(<String>[
      '--root',
      dir.path,
      '--run',
      'mutation-scope.xml',
      '--out',
      'out-clean',
    ]);
    _expectEqual(cleanExit, 0, '--run clean exits 0');
    _expect(sweepCalls.isNotEmpty, 'fake sweepRunner invoked');

    sweepPayload = _survivingXunitA;
    final failExit = await gate.run(<String>[
      '--root',
      dir.path,
      '--run',
      'mutation-scope.xml',
      '--no-require-cover',
      '--out',
      'out-fail',
    ]);
    _expectEqual(failExit, 1, '--run surviving exits 1');
    _expect(
      File('${dir.path}/out-fail/mutation-survivors.json').existsSync(),
      'mutation-survivors.json emitted',
    );

    // 2. --command-timeout rewrites emitted copy without mutating source file
    sweepPayload = _cleanXunit;
    final timeoutExit = await gate.run(<String>[
      '--root',
      dir.path,
      '--run',
      'mutation-scope.xml',
      '--command-timeout',
      '120',
      '--out',
      'out-timeout',
    ]);
    _expectEqual(timeoutExit, 0, '--command-timeout 120 exits 0');
    _expect(
      File('${dir.path}/out-timeout/command-timeout-scope.xml')
          .readAsStringSync()
          .contains('timeout="120"'),
      'emitted copy carries timeout="120"',
    );
    _expectEqual(
      scopeFile.readAsStringSync(),
      manifest,
      'source mutation-scope.xml untouched',
    );
    _expectEqual(
      await gate.run(<String>['--root', dir.path, '--command-timeout', '0']),
      2,
      '--command-timeout 0 exits 2',
    );
    _expectEqual(
      await gate.run(<String>['--root', dir.path, '--command-timeout', 'abc']),
      2,
      '--command-timeout abc exits 2',
    );

    // 3. --shard 1/2 and --emit-shard-config 1/2
    sweepPayload = _cleanXunitSingleB;
    final shardExit = await gate.run(<String>[
      '--root',
      dir.path,
      '--shard',
      '1/2',
      '--weights',
      'mutation-weights.txt',
      '--no-require-cover',
      '--out',
      'out-shard',
    ]);
    _expectEqual(shardExit, 0, '--shard 1/2 exits 0');
    final emitExit = await gate.run(<String>[
      '--root',
      dir.path,
      '--emit-shard-config',
      '1/2',
      '--weights',
      'mutation-weights.txt',
      '--emit-out',
      'shard-1.xml',
    ]);
    _expectEqual(emitExit, 0, '--emit-shard-config 1/2 exits 0');
    _expect(
      File('${dir.path}/shard-1.xml').existsSync(),
      'emitted shard-1.xml exists',
    );

    // 4. --survey --file lib/a.dart --json (single valid JSON doc)
    logs.clear();
    sweepPayload = _survivingXunitA;
    final surveyExit = await gate.run(<String>[
      '--root',
      dir.path,
      '--survey',
      '--file',
      'lib/a.dart',
      '--out',
      'out-survey',
      '--json',
    ]);
    _expectEqual(surveyExit, 1, '--survey exits 1 when mutant survives');
    final surveyJson = jsonDecode(logs.join('\n')) as Map<String, Object?>;
    _expectEqual(surveyJson['mutants'], 1, 'survey JSON mutant count');
    _expectEqual(surveyJson['passed'], false, 'survey JSON passed=false');

    // 5. --inert-exclusions --strict
    final inertOk = await gate.run(<String>[
      '--root',
      dir.path,
      '--inert-exclusions',
      '--strict',
    ]);
    _expectEqual(inertOk, 0, '--inert-exclusions --strict passes when live');

    // 6. issues --dry-run and live filing (existing marker -> comment only)
    final reportA = File('${dir.path}/surviving-a.xunit.xml')
      ..writeAsStringSync(_survivingXunitA);
    logs.clear();
    final dryIssuesExit = await gate.run(<String>[
      '--root',
      dir.path,
      'issues',
      '--report',
      reportA.path,
      '--dry-run',
    ]);
    _expectEqual(dryIssuesExit, 0, 'issues --dry-run exits 0');
    _expect(issueBackend.createdTitles.isEmpty, 'dry-run creates no issues');

    final liveIssuesExit = await gate.run(<String>[
      '--root',
      dir.path,
      'issues',
      '--report',
      reportA.path,
    ]);
    _expectEqual(liveIssuesExit, 0, 'live issues exits 0');
    _expect(
      issueBackend.createdTitles.isEmpty &&
          issueBackend.commentedMarkers.contains(existingMarker),
      'existing marker triggers comment, not create',
    );

    // 7. exclusions --probe: timeout verdict first, then promotable promotion
    probeShouldTimeout = true;
    final timeoutProbeExit = await gate.run(<String>[
      '--root',
      dir.path,
      'exclusions',
      '--probe',
      'lib/b.dart',
      '--probe-timeout',
      '30',
    ]);
    _expectEqual(timeoutProbeExit, 0, 'timeout probe exits 0');
    _expectEqual(
      probeCalls.last.$4,
      const Duration(seconds: 30),
      'probe timeout forwarded',
    );
    _expect(
      File('${dir.path}/mutation-exclusion-probes.txt')
          .readAsStringSync()
          .contains('\ttimeout\t'),
      'timeout recorded in ledger',
    );

    probeShouldTimeout = false;
    final promoExit = await gate.run(<String>[
      '--root',
      dir.path,
      'exclusions',
      '--probe',
      'lib/b.dart',
      '--probe-timeout',
      '30',
    ]);
    _expectEqual(promoExit, 0, 'promotable probe exits 0');
    _expect(dryCalls.isNotEmpty, 'promotion re-measures weights via drySweep');
    _expect(
      File('${dir.path}/mutation-exclusion-probes.txt')
          .readAsStringSync()
          .contains('\tpromotable\t'),
      'promotable recorded in ledger',
    );
    _expect(
      !File('${dir.path}/mutation-exclusions.txt')
          .readAsStringSync()
          .contains('lib/b.dart'),
      'promoted file removed from exclusions registry',
    );
  });
}

// ---------------------------------------------------------------------------
// REQ-11: GateCommand Lifecycle Subcommands
// ---------------------------------------------------------------------------
Future<void> _req11() async {
  // 1. init & sync
  await _withTempDirAsync('zmg_req11_init_', (Directory dir) async {
    Directory('${dir.path}/lib').createSync(recursive: true);
    File('${dir.path}/pubspec.yaml')
        .writeAsStringSync('name: init_demo\nenvironment:\n  sdk: ^3.13.0\n');
    File('${dir.path}/lib/keep.dart')
        .writeAsStringSync('int keep(int x) => x + 1;\n');
    File('${dir.path}/lib/gen.g.dart').writeAsStringSync('// generated\n');
    File('${dir.path}/lib/barrel.dart')
        .writeAsStringSync("export 'keep.dart';\n");

    final logs = <String>[];
    final gate = GateCommand(log: logs.add);
    _expectEqual(
      await gate.run(<String>['--root', dir.path, 'init', '--no-workflow']),
      0,
      'init --no-workflow exits 0',
    );
    final manifestFile = File('${dir.path}/mutation-scope.xml');
    final firstBytes = manifestFile.readAsStringSync();
    _expect(
      firstBytes.contains('lib/keep.dart') &&
          !firstBytes.contains('lib/gen.g.dart') &&
          !firstBytes.contains('lib/barrel.dart'),
      'init excludes generated files and export-only barrels',
    );

    _expectEqual(
      await gate.run(<String>['--root', dir.path, 'init', '--no-workflow']),
      2,
      'init refuses overwrite without --force',
    );
    _expectEqual(
      await gate.run(<String>[
        '--root',
        dir.path,
        'init',
        '--no-workflow',
        '--force',
      ]),
      0,
      'init --force #1 exits 0',
    );
    final forceBytes1 = manifestFile.readAsStringSync();
    _expectEqual(
      await gate.run(<String>[
        '--root',
        dir.path,
        'init',
        '--no-workflow',
        '--force',
      ]),
      0,
      'init --force #2 exits 0',
    );
    _expectEqual(
      manifestFile.readAsStringSync(),
      forceBytes1,
      'init --force is byte-identical idempotent',
    );

    // sync --dry-run and sync after adding new file + deleting old file
    File('${dir.path}/lib/new_file.dart').writeAsStringSync('int n() => 2;\n');
    File('${dir.path}/lib/keep.dart').deleteSync();
    _expectEqual(
      await gate.run(<String>['--root', dir.path, 'sync', '--dry-run']),
      0,
      'sync --dry-run exits 0',
    );
    _expectEqual(
      manifestFile.readAsStringSync(),
      forceBytes1,
      'sync --dry-run does not modify manifest',
    );
    _expectEqual(
      await gate.run(<String>['--root', dir.path, 'sync']),
      0,
      'sync exits 0',
    );
    final synced = manifestFile.readAsStringSync();
    _expect(
      synced.contains('lib/new_file.dart') && !synced.contains('lib/keep.dart'),
      'sync adds new file and prunes deleted ghost',
    );
    _expectEqual(
      await gate.run(<String>['--root', dir.path, 'sync']),
      0,
      'second sync exits 0',
    );
    _expectEqual(
      manifestFile.readAsStringSync(),
      synced,
      'already-synced manifest is byte-identical',
    );
  });

  // 2. ratchet (clean batch promotes & lowers budget; surviving batch reverts)
  await _withTempDirAsync('zmg_req11_ratchet_', (Directory dir) async {
    Directory('${dir.path}/lib').createSync(recursive: true);
    Directory('${dir.path}/test').createSync(recursive: true);
    File('${dir.path}/pubspec.yaml')
        .writeAsStringSync('name: rdemo\nenvironment:\n  sdk: ^3.13.0\n');
    File('${dir.path}/lib/a.dart')
        .writeAsStringSync('int add(int x) => x + 1;\n');
    File(
      '${dir.path}/lib/b.dart',
    ).writeAsStringSync('int sub(int x) => x - 1;\nint mul(int x) => x * 2;\n');
    const manifest = '''
<?xml version="1.0" encoding="UTF-8"?>
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/b.dart</file>
  </files>
  <commands>
    <command group="test" expected-return="0" working-directory=".">dart test</command>
  </commands>
</mutations>
''';
    File('${dir.path}/mutation-scope.xml').writeAsStringSync(manifest);
    File('${dir.path}/mutation-sweep-backlog.txt')
        .writeAsStringSync('# backlog\n');
    File('${dir.path}/mutation-swept.txt').writeAsStringSync('# swept\n');
    File('${dir.path}/mutation-weights.txt')
        .writeAsStringSync('lib/a.dart 1\nlib/b.dart 2\n');
    File('${dir.path}/test/mutation_scope_inventory_test.dart')
        .writeAsStringSync('const int mutationUngradedBudget = 2;\n');
    await _initTempGitRepo(dir);

    var sweepReport = _cleanXunitSingleA;
    Future<int> fakeDryImpl(String config, String out, String pkg) async {
      Directory(out).createSync(recursive: true);
      File('$out/mutation-test.xunit.xml').writeAsStringSync(_dryCensusXunit);
      return 1;
    }

    final SweepRunner fakeDry = fakeDryImpl;
    Future<int> fakeSweepImpl(String config, String out, String pkg) async {
      Directory(out).createSync(recursive: true);
      File('$out/mutation-test.xunit.xml').writeAsStringSync(sweepReport);
      return sweepReport == _cleanXunitSingleA ? 0 : 1;
    }

    final SweepRunner fakeSweep = fakeSweepImpl;
    final logs = <String>[];
    final gate = GateCommand(
      sweepRunner: fakeSweep,
      drySweepRunner: fakeDry,
      log: logs.add,
    );

    final okExit = await gate.run(<String>[
      '--root',
      dir.absolute.path,
      'ratchet',
      '--swept',
      'mutation-swept.txt',
      '--budget-constant',
      'mutationUngradedBudget',
      '--budget',
      '10',
      '--max-files',
      '1',
    ]);
    _expectEqual(okExit, 0, 'clean ratchet batch exits 0');
    final sweptAfterOk = File('${dir.path}/mutation-swept.txt')
        .readAsStringSync();
    _expect(
      sweptAfterOk.contains('lib/a.dart'),
      'clean batch appended lib/a.dart to swept ledger',
    );
    _expect(
      File('${dir.path}/test/mutation_scope_inventory_test.dart')
          .readAsStringSync()
          .contains('const int mutationUngradedBudget = 1;'),
      'budget constant lowered from 2 to 1',
    );

    sweepReport = _survivingXunitB;
    final failExit = await gate.run(<String>[
      '--root',
      dir.absolute.path,
      'ratchet',
      '--swept',
      'mutation-swept.txt',
      '--budget-constant',
      'mutationUngradedBudget',
      '--budget',
      '10',
      '--max-files',
      '1',
    ]);
    _expectEqual(failExit, 1, 'surviving ratchet batch exits 1');
    _expectEqual(
      File('${dir.path}/mutation-swept.txt').readAsStringSync(),
      sweptAfterOk,
      'surviving batch appends nothing to swept ledger',
    );
    _expect(
      File('${dir.path}/test/mutation_scope_inventory_test.dart')
          .readAsStringSync()
          .contains('const int mutationUngradedBudget = 1;'),
      'surviving batch does not lower budget constant',
    );
    _expect(
      File('${dir.path}/mutation-ratchet-survivors.md').existsSync(),
      'surviving batch writes survivor markdown',
    );
  });

  // 3. certify, tree-guard (0/3/restore/--exec), and delta
  await _withTempDirAsync('zmg_req11_git_', (Directory dir) async {
    Directory('${dir.path}/lib').createSync(recursive: true);
    File('${dir.path}/README.md').writeAsStringSync('v1\n');
    File('${dir.path}/lib/a.dart').writeAsStringSync('int a() => 1;\n');
    File('${dir.path}/mutation-scope.xml').writeAsStringSync('''
<mutations version="1.2">
  <files><file>lib/a.dart</file></files>
</mutations>
''');
    final baseSha = await _initTempGitRepo(dir);

    final logs = <String>[];
    final gate = GateCommand(log: logs.add);

    // certify with --github-output
    final statusFile = File('${dir.path}/statuses.json')
      ..writeAsStringSync(
        jsonEncode(<Map<String, Object?>>[
          <String, Object?>{
            'context': 'mutation/certification',
            'state': 'success',
            'description':
                'scope=full shards=1/1 kill=100 head=$baseSha complete=true',
            'created_at': '2026-12-27T11:00:00Z',
          },
        ]),
      );
    final ghOut = File('${dir.path}/gh_out.txt');
    _expectEqual(
      await gate.run(<String>[
        '--root',
        dir.path,
        'certify',
        '--head',
        baseSha,
        '--statuses',
        statusFile.path,
        '--max-age-hours',
        '24',
        '--now',
        '2026-12-27T12:00:00Z',
        '--github-output',
        ghOut.path,
      ]),
      0,
      'certify exits 0',
    );
    _expect(
      ghOut.readAsStringSync().contains('run=false'),
      'certify writes run=false to github-output',
    );

    // tree-guard: clean (0), dirty (3), --restore (0), --exec forwards exit
    _expectEqual(
      await gate.run(<String>['--root', dir.path, 'tree-guard']),
      0,
      'tree-guard clean exits 0',
    );
    File('${dir.path}/lib/a.dart').writeAsStringSync('int a() => 99;\n');
    _expectEqual(
      await gate.run(<String>['--root', dir.path, 'tree-guard']),
      3,
      'tree-guard dirty exits 3',
    );
    _expectEqual(
      await gate.run(<String>['--root', dir.path, 'tree-guard', '--restore']),
      0,
      'tree-guard --restore exits 0',
    );
    _expectEqual(
      File('${dir.path}/lib/a.dart').readAsStringSync(),
      'int a() => 1;\n',
      'tree-guard --restore restored tracked file',
    );

    // tree-guard --exec forwards child exit code and restores tracked edits.
    final mutatorScript = File('${dir.path}/mutate.dart')
      ..writeAsStringSync('''
import 'dart:io';
void main() {
  File('${dir.path}/lib/a.dart').writeAsStringSync('int a() => 42;\\n');
  exit(7);
}
''');
    final execExit = await gate.run(<String>[
      '--root',
      dir.path,
      'tree-guard',
      '--path',
      'lib',
      '--exec',
      '--',
      _dartExecutable,
      mutatorScript.path,
    ]);
    _expectEqual(execExit, 7, 'tree-guard --exec forwards child exit code');
    _expectEqual(
      File('${dir.path}/lib/a.dart').readAsStringSync(),
      'int a() => 1;\n',
      'tree-guard --exec restores file mutated by child',
    );

    // delta: docs-only commit -> required=false; lib commit -> required=true
    File('${dir.path}/README.md').writeAsStringSync('v2\n');
    await _git(dir, const <String>['add', 'README.md']);
    await _git(dir, const <String>['commit', '-m', 'docs']);
    logs.clear();
    _expectEqual(
      await gate.run(<String>['--root', dir.path, 'delta', baseSha]),
      0,
      'delta docs-only exits 0',
    );
    _expect(
      logs.contains('required=false'),
      'docs-only delta reports required=false',
    );

    File('${dir.path}/lib/a.dart').writeAsStringSync('int a() => 2;\n');
    await _git(dir, const <String>['add', 'lib/a.dart']);
    await _git(dir, const <String>['commit', '-m', 'lib']);
    logs.clear();
    _expectEqual(
      await gate.run(<String>['--root', dir.path, 'delta', baseSha]),
      0,
      'delta lib exits 0',
    );
    _expect(logs.contains('required=true'), 'lib delta reports required=true');
  });
}

// ---------------------------------------------------------------------------
// REQ-12: zmutation_gate CLI Subprocess
// ---------------------------------------------------------------------------
Future<void> _req12() async {
  final repoRoot = await _resolveRepoRoot();
  final cliEntrypoint = '$repoRoot/bin/zmutation_gate.dart';
  final packageConfigUri = await Isolate.packageConfig;
  if (packageConfigUri == null) {
    throw StateError('Could not resolve Isolate.packageConfig.');
  }
  final packageConfigPath = File.fromUri(packageConfigUri).path;

  await _withTempDirAsync('zmg_req12_', (Directory dir) async {
    Directory('${dir.path}/lib').createSync(recursive: true);
    File('${dir.path}/lib/a.dart').writeAsStringSync('int a() => 1;\n');
    File('${dir.path}/lib/b.dart').writeAsStringSync('int b() => 2;\n');
    File('${dir.path}/lib/c.dart').writeAsStringSync('int c() => 3;\n');
    File('${dir.path}/mutation-scope.xml').writeAsStringSync('''
<?xml version="1.0" encoding="UTF-8"?>
<mutations version="1.2">
  <files>
    <file>lib/a.dart</file>
    <file>lib/b.dart</file>
    <file>lib/c.dart</file>
  </files>
  <commands>
    <command group="test" timeout="60">dart test</command>
  </commands>
</mutations>
''');
    File('${dir.path}/mutation-weights.txt').writeAsStringSync('''
lib/a.dart 10
lib/b.dart 20
lib/c.dart 30
''');
    final headSha = await _initTempGitRepo(dir);

    Future<ProcessResult> runCli(List<String> args) => Process.run(
      _dartExecutable,
      <String>['--packages=$packageConfigPath', cliEntrypoint, ...args],
      workingDirectory: dir.path,
      includeParentEnvironment: true,
      environment: const <String, String>{'GITHUB_ACTIONS': ''},
    );

    // 1. --list-scope --json
    final listRes = await runCli(const <String>['--list-scope', '--json']);
    _expectEqual(
      listRes.exitCode,
      0,
      '--list-scope --json exit 0 (stderr: ${listRes.stderr})',
    );
    final listJson =
        jsonDecode(listRes.stdout as String) as Map<String, Object?>;
    _expectListEqual(
      (listJson['files'] as List<Object?>).cast<String>(),
      const <String>['lib/a.dart', 'lib/b.dart', 'lib/c.dart'],
      '--list-scope files',
    );

    // 2. --emit-shard-plan 0/3 --weights ... --json
    final planRes = await runCli(const <String>[
      '--emit-shard-plan',
      '0/3',
      '--weights',
      'mutation-weights.txt',
      '--json',
    ]);
    _expectEqual(planRes.exitCode, 0, '--emit-shard-plan 0/3 exit 0');
    final planJson =
        jsonDecode(planRes.stdout as String) as Map<String, Object?>;
    _expectEqual(planJson['shard'], '0/3', 'shard plan label');

    // Emitted shard config contains no absolute temp path
    final emitRes = await runCli(const <String>[
      '--emit-shard-config',
      '0/3',
      '--weights',
      'mutation-weights.txt',
      '--emit-out',
      'shard-0.xml',
    ]);
    _expectEqual(emitRes.exitCode, 0, '--emit-shard-config exit 0');
    final shardXml = File('${dir.path}/shard-0.xml').readAsStringSync();
    _expect(
      !shardXml.contains(dir.path),
      'emitted shard manifest contains no absolute temp path',
    );

    // 3. --report clean (exit 0) and surviving (exit 1)
    // The clean report names every scoped file (a, b, c); the surviving report
    // is a single-file fixture and grades under the lenient default.
    File('${dir.path}/clean.xunit.xml').writeAsStringSync('''
<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="builtin" tests="3" failures="0" errors="0">
    <testcase classname="lib/a.dart" name="Line2_builtin.op.add_0"/>
    <testcase classname="lib/b.dart" name="Line2_builtin.op.sub_0"/>
    <testcase classname="lib/c.dart" name="Line2_builtin.op.mul_0"/>
  </testsuite>
</testsuites>
''');
    File('${dir.path}/surviving.xunit.xml').writeAsStringSync(_survivingXunitA);
    _expectEqual(
      (await runCli(const <String>['--report', 'clean.xunit.xml'])).exitCode,
      0,
      'clean report exits 0',
    );
    _expectEqual(
      (await runCli(const <String>[
        '--report',
        'surviving.xunit.xml',
        '--no-require-cover',
      ])).exitCode,
      1,
      'surviving report exits 1',
    );

    // 4. certify
    File('${dir.path}/statuses.json').writeAsStringSync(
      jsonEncode(<Map<String, Object?>>[
        <String, Object?>{
          'context': 'mutation/certification',
          'state': 'success',
          'description':
              'scope=full shards=3/3 kill=100 head=$headSha complete=true',
          'created_at': '2026-12-27T11:00:00Z',
        },
      ]),
    );
    final certifyRes = await runCli(<String>[
      'certify',
      '--head',
      headSha,
      '--statuses',
      'statuses.json',
      '--max-age-hours',
      '24',
      '--now',
      '2026-12-27T12:00:00Z',
    ]);
    _expectEqual(certifyRes.exitCode, 0, 'certify exits 0');
    _expect(
      (certifyRes.stdout as String).contains('run=false'),
      'certify prints run=false',
    );

    // 5. tree-guard --path lib (clean 0, dirty 3)
    _expectEqual(
      (await runCli(const <String>['tree-guard', '--path', 'lib'])).exitCode,
      0,
      'tree-guard clean exits 0',
    );
    File('${dir.path}/lib/a.dart').writeAsStringSync('int a() => 99;\n');
    _expectEqual(
      (await runCli(const <String>['tree-guard', '--path', 'lib'])).exitCode,
      3,
      'tree-guard dirty exits 3',
    );
    await _git(dir, const <String>['checkout', '--', 'lib/a.dart']);

    // 6. Local full sweep refused before mutating when GITHUB_ACTIONS unset
    final beforeLibA = File('${dir.path}/lib/a.dart').readAsStringSync();
    final refusedRes = await runCli(const <String>[
      '--run',
      'mutation-scope.xml',
    ]);
    _expectEqual(
      refusedRes.exitCode,
      2,
      'local full sweep refused with exit 2',
    );
    final refusedErr = refusedRes.stderr as String;
    _expect(
      refusedErr.contains('--changed-since') &&
          refusedErr.contains('--allow-local-full'),
      'refusal names both --changed-since and --allow-local-full',
    );
    _expectEqual(
      File('${dir.path}/lib/a.dart').readAsStringSync(),
      beforeLibA,
      'local refusal leaves repo untouched',
    );

    // 7. Invalid shard spec and malformed manifest exit 2
    _expectEqual(
      (await runCli(const <String>['--shard', '9/2'])).exitCode,
      2,
      'invalid --shard 9/2 exits 2',
    );
    File('${dir.path}/bad.xml').writeAsStringSync('<mutations><broken>');
    _expectEqual(
      (await runCli(const <String>['--config', 'bad.xml'])).exitCode,
      2,
      'malformed manifest exits 2',
    );
  });
}
