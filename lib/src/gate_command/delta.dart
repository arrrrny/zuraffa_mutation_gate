part of '../gate_command.dart';

/// The manifests a delta judges when the caller names none.
///
/// The fleet's three shapes: zorphy's two packages, zuraffa_core's root
/// manifest, zuraffa_codegen's catalog / di-bootstrap manifests. Only the ones
/// present are compared.
const List<String> _deltaDefaultManifests = <String>[
  'mutation-scope.xml',
  'zorphy/mutation-scope.xml',
  'zorphy_migrator/mutation-scope.xml',
  'mutation-scope-catalog.xml',
  'mutation-scope-di-bootstrap.xml',
];

/// Does this diff change WHAT the mutation sweep judges?
///
/// The Dart twin of `scripts/mutation_scope_delta.sh`, so a consumer repo can
/// drop its forked copy:
///
///     zmutation_gate delta <base-ref> [manifest ...] [--gated-prefix <path>]...
///
/// Prints `required=true` when `base...HEAD` changes what is judged, and
/// `required=false` when it cannot. Exit 2 when the base ref is unresolvable:
/// a gate that cannot read its own diff must not answer "no".
extension _GateCommandDelta on GateCommand {
  Future<int> _delta(ArgResults command, String root) async {
    final rest = command.rest;
    if (rest.isEmpty) {
      return _usage('delta needs a <base-ref> (and optionally manifests)');
    }
    final base = rest.first;
    final manifestArgs = rest.skip(1).toList();
    final prefixes = command.multiOption('gated-prefix');

    if (!await _commitExists(base, root)) {
      stderr.writeln("mutation_scope_delta: cannot resolve base ref '$base'");
      return 2;
    }

    final changed = await _changedNames('$base...HEAD', root);
    if (changed == null) {
      stderr.writeln('mutation_scope_delta: git diff $base...HEAD failed');
      return 2;
    }

    final manifests = manifestArgs.isNotEmpty
        ? manifestArgs
        : <String>[
            for (final candidate in _deltaDefaultManifests)
              if (File(_rooted(root, candidate)).existsSync() ||
                  changed.contains(candidate))
                candidate,
          ];

    // A manifest is NOT a source: it is judged by what it lists, below.
    // Each --gated-prefix is escaped and given a trailing `/`, so `a.b/` does
    // not match `axb/` and `pkg` does not match `pkg_other/lib/` (issue #114).
    final prefixed = _gatedPrefixAlternation(prefixes);
    final libAlternation = prefixed == null ? r'(^|/)lib/' : '${prefixed}lib/';
    // The weights table is the partition the shards are held to, not a source:
    // an edit that moves one file's mass re-plans every slice without touching
    // a mutant (issue #856). `mutation-exclusions.txt` and the pub manifest are
    // the same kind of input — they change what is swept or how it resolves —
    // so they join it, scoped by --gated-prefix like the sources when a prefix
    // is supplied and anywhere otherwise (issue #114).
    final massBody =
        r'(mutation-weights\.txt|mutation-exclusions\.txt|pubspec\.(yaml|lock))$';
    final massAlternation = prefixed == null ? massBody : '$prefixed$massBody';
    final gated = RegExp(
      '$libAlternation|$massAlternation'
      r'|mutation-sweep-backlog\.txt$|mutation-exclusion-probes\.txt$'
      r'|scripts/mutation_(gate|test_command|tree_guard|scope_delta|test_from_root)\.sh$',
    );
    for (final path in changed) {
      if (gated.hasMatch(path)) {
        log('required=true');
        stderr.writeln(
          'mutation_scope_delta: a gated source, registry or gate script '
          'changed',
        );
        return 0;
      }
    }

    for (final manifest in manifests) {
      if (!changed.contains(manifest)) continue;
      final before = await _manifestAt(base, manifest, root);
      // A manifest named on the command line may have been DELETED by the diff
      // being judged: the base side already reads as absent there, and the
      // after side must answer the same way instead of throwing.
      final afterFile = File(_rooted(root, manifest));
      final after = afterFile.existsSync()
          ? afterFile.readAsStringSync()
          : null;
      final difference = _compareManifests(before, after);
      if (difference != null) {
        log('required=true');
        stderr.writeln('mutation_scope_delta: $manifest $difference');
        return 0;
      }
      stderr.writeln(
        'mutation_scope_delta: $manifest changed, but it judges the same '
        'files by the same command',
      );
    }

    log('required=false');
    return 0;
  }
}

/// Whether [ref] resolves to a commit in the checkout at [root].
///
/// Bounded like every other git call the gate makes: a wedged git (an index
/// lock, a network filesystem) must not hang the delta forever. A timeout is
/// answered "no", so the caller fails closed on exit 2.
Future<bool> _commitExists(String ref, String root) async {
  try {
    final result = await Process.run('git', <String>[
      'rev-parse',
      '--verify',
      '-q',
      '$ref^{commit}',
    ], workingDirectory: root).timeout(_gitTimeout);
    return result.exitCode == 0;
  } on TimeoutException {
    return false;
  }
}

/// The repository-relative paths [range] changed, or null when git refuses.
Future<List<String>?> _changedNames(String range, String root) async {
  final ProcessResult result;
  try {
    result = await Process.run('git', <String>[
      'diff',
      '--name-only',
      range,
    ], workingDirectory: root).timeout(_gitTimeout);
  } on TimeoutException {
    return null;
  }
  if (result.exitCode != 0) return null;
  return <String>[
    for (final line in (result.stdout as String).split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
}

/// The manifest content at [ref], or null when it did not exist there (or
/// git could not answer in time — an absent base side is judged as
/// added-or-removed, which answers required=true and fails closed).
Future<String?> _manifestAt(String ref, String manifest, String root) async {
  try {
    final result = await Process.run('git', <String>[
      'show',
      '$ref:$manifest',
    ], workingDirectory: root).timeout(_gitTimeout);
    return result.exitCode == 0 ? result.stdout as String : null;
  } on TimeoutException {
    return null;
  }
}

/// The `--gated-prefix` alternation: each prefix escaped and given a trailing
/// `/`, or null when none was supplied.
///
/// `RegExp.escape` keeps a metacharacter in a prefix (the `.` in `a.b/`) from
/// matching any character, and the trailing `/` keeps `--gated-prefix pkg` from
/// matching `pkg_other/lib/` (issue #114).
String? _gatedPrefixAlternation(List<String> prefixes) {
  if (prefixes.isEmpty) return null;
  final escaped = [for (final raw in prefixes) _escapePrefix(raw)];
  return '^(${escaped.join('|')})';
}

/// [raw] as a regex alternation arm: trailing `/` normalized, then escaped.
String _escapePrefix(String raw) {
  final normalized = raw.endsWith('/') ? raw : '$raw/';
  return RegExp.escape(normalized);
}

/// The canonical structural form of one manifest.
///
/// `digest` is the authority for equality; `files` and `commands` are the same
/// information split out so the caller can say WHICH side moved (file set vs
/// test command vs the rest) in its message.
class _ManifestShape {
  _ManifestShape(this.digest, this.files, this.commands);
  final String digest;
  final List<String> files;
  final List<String> commands;
}

/// Parses [xml] into a [ManifestShape], throwing [XmlException] when it is not
/// well-formed XML.
_ManifestShape _manifestShape(String xml) {
  final doc = XmlDocument.parse(xml);
  final files = <String>[];
  final commands = <String>[];
  final parts = <String>[];
  void add(XmlElement element) => parts.add(_canonElement(element));

  // Scoped files live under <files> only: <exclude><file> is an exclusion,
  // not a target, and counting it swept the wrong set (issue #114).
  for (final container in doc.findAllElements('files')) {
    for (final f in container.findElements('file')) {
      files.add(_canonElement(f));
      add(f);
    }
  }
  for (final container in doc.findAllElements('directories')) {
    for (final d in container.findElements('directory')) {
      add(d);
    }
  }
  for (final e in doc.findAllElements('include')) {
    add(e);
  }
  // Exclusion proofs live under <exclude> only; their children (regex/file/
  // directory/lines/token) are exclusions, not scoped files.
  for (final ex in doc.findAllElements('exclude')) {
    for (final child in ex.children.whereType<XmlElement>()) {
      add(child);
    }
  }
  for (final e in doc.findAllElements('package')) {
    add(e);
  }
  for (final e in doc.findAllElements('engine')) {
    add(e);
  }
  // The commands block: the container's own attributes are part of it (the old
  // _commandsBlock matched the literal `<commands>` and missed them), together
  // with each <command>'s attributes and trimmed text.
  for (final container in doc.findAllElements('commands')) {
    commands.add(_canonElement(container));
    add(container);
  }
  parts.sort();
  return _ManifestShape(parts.join('\n'), files, commands);
}

/// [xml] as a [ManifestShape], or null when it is non-empty but not
/// well-formed XML (the caller fails closed).
_ManifestShape? _manifestShapeOrNull(String xml) {
  try {
    return _manifestShape(xml);
  } on XmlException {
    return null;
  }
}

/// Compares two manifest contents. Returns null when they judge the same
/// scope, else a reason for the message. A non-empty side that is not
/// well-formed XML fails closed with a reason (the caller answers
/// required=true), so a gate that cannot read its own manifest never answers
/// "no" (issue #114).
String? _compareManifests(String? before, String? after) {
  if (before == null && after == null) return null;
  if (before == null || after == null) return 'was added or removed';
  if (before.isEmpty && after.isEmpty) return null;
  if (before.isEmpty || after.isEmpty) return 'is not valid XML (fail closed)';
  final b = _manifestShapeOrNull(before);
  final a = _manifestShapeOrNull(after);
  if (b == null || a == null) return 'is not valid XML (fail closed)';
  if (b.digest == a.digest) return null;
  if (!_sameList([...b.files]..sort(), [...a.files]..sort())) {
    return 'judges a different file set';
  }
  if (!_sameList(b.commands, a.commands)) {
    return 'runs a different test command';
  }
  return 'judges a different scope or command';
}

/// Whether two lists are the same sequence.
bool _sameList(List<String> before, List<String> after) {
  if (before.length != after.length) return false;
  for (var i = 0; i < before.length; i += 1) {
    if (before[i] != after[i]) return false;
  }
  return true;
}

/// Canonical serialization of [element]: tag, sorted attributes, direct text,
/// and sorted canonical children except `<commands>`, which keeps document
/// order. Comments (not elements) and whitespace-only text are ignored, so a
/// formatting-only edit compares equal.
String _canonElement(XmlElement element) {
  final attrs = <String>[
    for (final attribute in element.attributes)
      '${attribute.name.local}=${attribute.value}',
  ]..sort();
  final children = <String>[
    for (final child in element.children.whereType<XmlElement>())
      _canonElement(child),
  ];
  // `<commands>` is an ordered list — the sweep and the audit command run in
  // document order, so a swap changes what the gate runs and must never
  // canonize into the same digest (the shell twin judges order too).
  if (element.name.local != 'commands') children.sort();
  final text = _directText(element);
  final head =
      element.name.local + (attrs.isEmpty ? '' : '[${attrs.join(' ')}]');
  if (children.isEmpty) return text.isEmpty ? head : '$head:$text';
  return '$head{${children.join('|')}}${text.isEmpty ? '' : ':$text'}';
}

/// The direct text of [element]: the text before its first element child,
/// trimmed. Text after a child belongs to that child's tail, not this element.
String _directText(XmlElement element) {
  final buffer = StringBuffer();
  for (final node in element.children) {
    if (node is XmlElement) break;
    if (node is XmlText) buffer.write(node.value);
  }
  return buffer.toString().trim();
}
