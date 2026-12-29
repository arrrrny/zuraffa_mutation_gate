part of '../gate_command.dart';

/// A per-package artifact directory that two distinct roots can never share.
///
/// `root.replaceAll('/', '_')` mapped `a/b_c` and `a_b/c` onto the same
/// `a_b_c`, so one package's `scope.xml` and report overwrote the other's.
/// Percent-encoding is self-delimiting (`/` becomes `%2F` and `%` itself
/// `%25`), so no two roots encode alike (`a_/b` → `a_%2Fb` vs `a/_b` →
/// `a%2F_b`), and the `pkg-` prefix keeps every non-root slug distinct from
/// the root package's readable `root` directory.
String _packageArtifactDir(String root) {
  if (root == '.') {
    return 'root';
  }
  return 'pkg-${Uri.encodeComponent(root)}';
}

/// The per-package `<command timeout="...">` of a federated source manifest,
/// keyed by working-directory (the package root; missing attribute = root).
/// `_packageManifest` synthesizes one command per package and would otherwise
/// substitute the 900 default, dropping the manifest's own bound (#123); an
/// unparseable manifest yields no timeouts and the per-package manifests
/// fall back to the 900 default, and the run continues.
Map<String, int> _manifestCommandTimeouts(String source) {
  final timeouts = <String, int>{};
  try {
    final document = XmlDocument.parse(source);
    for (final command in document.findAllElements('command')) {
      final raw = command.getAttribute('timeout');
      if (raw == null) continue;
      final timeout = int.tryParse(raw);
      if (timeout == null) continue;
      final directory = WorkspacePackage.normalize(
        command.getAttribute('working-directory') ?? '.',
      );
      timeouts[directory] = timeout;
    }
  } on XmlException {
    // Unparseable manifest: no timeouts; the per-package manifests carry the
    // 900 default exactly as before and the run continues.
  }
  return timeouts;
}

/// The one-package manifest a routed sweep runs: this package's files, this
/// package's command, and the scope's exclusion proofs.
///
/// The proofs must ride along: a federated sweep that drops them turns every
/// proved-equivalent mutant into a false survivor. [commandTimeout] overrides
/// the bound, exactly as `--command-timeout` does for a non-federated sweep;
/// [manifestTimeout] is the source manifest's own per-package `<command
/// timeout>`, preserved when [commandTimeout] is absent; the 900 default
/// applies only when neither specifies one.
String _packageManifest(
  WorkspacePackage package,
  List<String> files, {
  List<ScopeExclusion> exclusions = const <ScopeExclusion>[],
  int? commandTimeout,
  int? manifestTimeout,
}) {
  final buffer = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<mutations version="1.2">')
    ..writeln('  <files>');
  for (final file in files) {
    buffer.writeln(
      '    <file>${MutationScope.escapeText(_under(package.root, file))}'
      '</file>',
    );
  }
  buffer.writeln('  </files>');
  if (exclusions.isNotEmpty) {
    buffer.writeln('  <exclude>');
    for (final exclusion in exclusions) {
      final dotAll = exclusion.dotAll ? ' dotAll="true"' : '';
      buffer.writeln(
        '    <regex pattern="${_escapeAttribute(exclusion.pattern)}"'
        '$dotAll/>',
      );
    }
    buffer.writeln('  </exclude>');
  }
  buffer
    ..writeln('  <commands>')
    ..writeln(
      '    <command group="test" expected-return="0" working-directory="." '
      'timeout="${commandTimeout ?? manifestTimeout ?? 900}">'
      '${MutationScope.escapeText(package.testCommand)}'
      '</command>',
    )
    ..writeln('  </commands>')
    ..writeln('</mutations>');
  return buffer.toString();
}

/// [value] escaped for an XML attribute delimited by double quotes.
///
/// CR/LF/TAB must be character references: attribute-value normalization
/// rewrites a literal one to a space when the manifest is re-parsed.
String _escapeAttribute(String value) =>
    MutationScope.escapeText(value)
        .replaceAll('"', '&quot;')
        .replaceAll('\r', '&#13;')
        .replaceAll('\n', '&#10;')
        .replaceAll('\t', '&#9;');

/// [file] relative to [root]: the spelling a package's own sweep resolves.
String _under(String root, String file) =>
    root == '.' || !file.startsWith('$root/')
    ? file
    : file.substring(root.length + 1);
