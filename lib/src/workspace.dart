import 'dart:io';

/// One package in a federated Dart/Flutter workspace.
///
/// A monorepo roots every federated package at its own `pubspec.yaml`, and a
/// mutant in `packages/foo/lib/` must run `packages/foo`'s tests, not the root
/// package's: the root suite does not import the sub-package, so grading it at
/// the root reports every sub-package mutant as survived.
final class WorkspacePackage {
  /// Repo-relative package directory, `.` for the root package.
  final String root;

  /// The test command this package's own suites need.
  final String testCommand;

  const WorkspacePackage({required this.root, required this.testCommand});

  /// Whether [path] lives inside this package's tree.
  ///
  /// The root package contains everything; a federated package contains its
  /// own directory only. Membership is a path-prefix question, never a glob:
  /// the owner is decided by the longest enclosing root, so a directory named
  /// `packages/foo_extra` is not inside `packages/foo`.
  bool contains(String path) {
    final normalized = normalize(path);
    if (root == '.') {
      return true;
    }
    return normalized == root || normalized.startsWith('$root/');
  }

  /// The command a package's `pubspec.yaml` needs.
  ///
  /// A Flutter package runs `flutter test --concurrency=2` (the concurrency cap
  /// is the fleet rule: an uncapped Flutter fan starves the shared host); a
  /// plain Dart package runs `dart test -j 2`.
  static String commandFor(String pubspec) => dependsOnFlutter(pubspec)
      ? 'flutter test --concurrency=2'
      : 'dart test -j 2';

  /// Whether [pubspec] declares any Flutter SDK dependency.
  ///
  /// `flutter_test` counts: a package that only dev-depends on it still needs
  /// the Flutter toolchain to run its tests.
  static bool dependsOnFlutter(String pubspec) =>
      RegExp(
        r'^\s*(?:flutter|flutter_test|flutter_driver|flutter_localizations|'
        r'flutter_web_plugins)\s*:',
        multiLine: true,
      ).hasMatch(pubspec) ||
      RegExp(r'^\s*sdk:\s*flutter\s*$', multiLine: true).hasMatch(pubspec);

  /// Normalizes a path: forward slashes, no leading `./`, no trailing slash.
  static String normalize(String path) => path
      .replaceAll(r'\', '/')
      .replaceFirst(RegExp(r'^\./'), '')
      .replaceFirst(RegExp(r'/+$'), '');
}

/// The packages a workspace roots, discovered from the tree or declared.
final class Workspace {
  final List<WorkspacePackage> packages;

  const Workspace(this.packages);

  /// Discovers the root package and every federated sub-package under [root].
  ///
  /// Two sources, unioned: the root `pubspec.yaml`'s `workspace:` entries (the
  /// Dart workspace declaration) and every `packages/*` directory carrying a
  /// `pubspec.yaml`. A package listed twice is one package, and the list is
  /// sorted so the routing is deterministic.
  static Workspace discover({String root = '.'}) {
    final entries = <String>{};
    final rootPubspec = File('$root/pubspec.yaml');
    if (rootPubspec.existsSync()) {
      entries.add('.');
      entries.addAll(workspaceEntries(rootPubspec.readAsStringSync()));
    }
    final packagesDir = Directory('$root/packages');
    if (packagesDir.existsSync()) {
      // Every directory under packages/ is a candidate; the pubspec check
      // below is what decides, so a directory without one is dropped there.
      for (final entity in packagesDir.listSync().whereType<Directory>()) {
        entries.add(
          'packages/${entity.path.split(Platform.pathSeparator).last}',
        );
      }
    }
    final packages = <WorkspacePackage>[];
    for (final entry in entries) {
      final pubspec = File(
        entry == '.' ? '$root/pubspec.yaml' : '$root/$entry/pubspec.yaml',
      );
      // A declared entry without a pubspec roots nothing to test. Skipping it
      // keeps discovery total: `readAsStringSync()` here would throw a
      // PathNotFoundException the CLI does not catch (exit 255, read as a gate
      // failure) for a stale `workspace:` line.
      if (!pubspec.existsSync()) {
        continue;
      }
      packages.add(
        WorkspacePackage(
          root: entry,
          testCommand: WorkspacePackage.commandFor(pubspec.readAsStringSync()),
        ),
      );
    }
    packages.sort(
      (WorkspacePackage a, WorkspacePackage b) => a.root.compareTo(b.root),
    );
    return Workspace(packages);
  }

  /// The `- <dir>` entries of a `workspace:` block in [pubspec], normalized.
  ///
  /// Read by hand rather than through a YAML dependency: this package has two
  /// dependencies by design, and the block a Dart workspace uses is a flat list
  /// of paths. Inline `workspace: [a, b]` is not a form `dart pub` writes.
  static List<String> workspaceEntries(String pubspec) {
    final entries = <String>[];
    var inBlock = false;
    var indent = 0;
    for (final line in pubspec.split('\n')) {
      final trimmed = line.trim();
      if (!inBlock) {
        if (trimmed == 'workspace:') {
          inBlock = true;
          indent = line.length - line.trimLeft().length;
        }
        continue;
      }
      if (trimmed.isEmpty || trimmed.startsWith('#')) {
        continue;
      }
      final current = line.length - line.trimLeft().length;
      if (current < indent || !trimmed.startsWith('- ')) {
        inBlock = false;
        continue;
      }
      final entry = WorkspacePackage.normalize(
        trimmed
            .substring(2)
            // A YAML list item may carry a trailing comment: `- packages/foo #
            // foo`. Keeping it makes the entry a path that cannot exist.
            .replaceFirst(RegExp(r'\s+#.*$'), '')
            .trim()
            .replaceAll('"', '')
            .replaceAll("'", ''),
      );
      if (entry.isNotEmpty) {
        entries.add(entry);
      }
    }
    return entries;
  }

  /// The nearest enclosing package for [path], or null when none contains it.
  ///
  /// "Nearest" is the longest root: a federated package wins over the root
  /// package that also spans it.
  WorkspacePackage? ownerOf(String path) {
    WorkspacePackage? owner;
    for (final package in packages) {
      if (!package.contains(path)) {
        continue;
      }
      if (owner == null || package.root.length > owner.root.length) {
        owner = package;
      }
    }
    return owner;
  }

  /// Groups [files] by their owning package, preserving every file.
  ///
  /// A file no package owns is grouped under the root package when one exists,
  /// so routing never drops a changed file.
  Map<WorkspacePackage, List<String>> group(Iterable<String> files) {
    final root = packages
        .where((WorkspacePackage p) => p.root == '.')
        .firstOrNull;
    final groups = <WorkspacePackage, List<String>>{};
    for (final file in files) {
      final owner = ownerOf(file) ?? root;
      if (owner == null) {
        continue;
      }
      groups.putIfAbsent(owner, () => <String>[]).add(file);
    }
    return groups;
  }
}
