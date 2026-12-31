part of '../gate_command.dart';

/// The `certify` subcommand's argument surface.
///
/// It lives beside the handler that reads it, in the same part module, so the
/// CLI parser stays under its module ceiling and an option cannot drift from
/// the code that consumes it.
ArgParser _certifyParser() => ArgParser()
  ..addOption(
    'head',
    help:
        'The exact commit to certify. Defaults to the checkout HEAD, '
        'which is what a scheduled run on the default branch resolves.',
  )
  ..addMultiOption(
    'evidence',
    help:
        'A structured evidence file (or a directory of *.json files): '
        'one record per certification run with head, scope, conclusion, '
        'complete, shards, expectedShards, killRate and completedAt. '
        'Repeatable.',
  )
  ..addOption(
    'statuses',
    help:
        'A GitHub commit-statuses document for the exact HEAD. Only the '
        '`$certificationContext` context is read; its description carries '
        'the full/changed scope, shard count, kill rate and swept head.',
  )
  ..addOption(
    'max-age-hours',
    defaultsTo: '24',
    help:
        'How long a successful full-scope grade stays fresh. A grade at '
        'or beyond this age is not evidence and the sweep runs.',
  )
  ..addOption(
    'min-kill-rate',
    defaultsTo: '100',
    help: 'The kill rate a grade must reach to count as evidence.',
  )
  ..addOption(
    'now',
    help:
        'Evaluate the evidence as of this ISO-8601 instant instead of '
        'the clock, so a contract test is reproducible.',
  )
  ..addOption(
    'github-output',
    help:
        'Append `run=<bool>` and `reason=<text>` to this file (the '
        'workflow passes its GITHUB_OUTPUT path).',
  )
  ..addFlag(
    'json',
    negatable: false,
    help: 'Print the decision as one JSON document.',
  )
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

extension _GateCommandCertify on GateCommand {
  /// `zmutation_gate certify`: may the daily full sweep be skipped?
  ///
  ///     zmutation_gate certify --head <sha> --statuses <statuses.json>
  ///         [--evidence <file-or-dir> ...] [--max-age-hours 24]
  ///         [--min-kill-rate 100] [--now <iso8601>] [--github-output <file>]
  ///         [--json]
  ///
  /// Reads the commit-status document of the exact HEAD (or structured
  /// evidence files) and prints `run=true|false` with the reason. A decision
  /// of `run=true` is the safe default: no evidence, unreadable evidence,
  /// a canceled run, a changed slice, a partial shard set, a stale marker and
  /// an expired grade all fall into it.
  Future<int> _certify(ArgResults command, String root) async {
    final headOption = command.option('head');
    final String? head;
    if (headOption == null || headOption.trim().isEmpty) {
      head = await _headSha(root);
      if (head == null) return _usage('cannot read HEAD; pass --head <sha>');
    } else {
      head = headOption.trim();
    }
    final maxAgeHours = int.tryParse(command.option('max-age-hours') ?? '24');
    if (maxAgeHours == null || maxAgeHours < 1) {
      return _usage('--max-age-hours needs a positive whole number');
    }
    final minKillRate = int.tryParse(command.option('min-kill-rate') ?? '100');
    if (minKillRate == null || minKillRate < 0 || minKillRate > 100) {
      return _usage('--min-kill-rate needs a number between 0 and 100');
    }
    final nowOption = command.option('now');
    final DateTime now;
    if (nowOption == null || nowOption.trim().isEmpty) {
      now = DateTime.now().toUtc();
    } else {
      final parsed = DateTime.tryParse(nowOption.trim());
      if (parsed == null) return _usage('--now needs an ISO-8601 timestamp');
      now = parsed.toUtc();
    }

    final evidence = <CertificationEvidence>[];
    try {
      for (final path in command.multiOption('evidence')) {
        evidence.addAll(_readEvidence(_rooted(root, path)));
      }
      final statuses = command.option('statuses');
      if (statuses != null && statuses.trim().isNotEmpty) {
        evidence.addAll(_readStatuses(_rooted(root, statuses)));
      }
    } on FormatException catch (error) {
      return _usage(error.message);
    } on FileSystemException catch (error) {
      final where = error.path == null ? '' : ' (${error.path})';
      return _usage('${error.message}$where');
    }

    final decision = decideCertification(
      head: head,
      now: now,
      evidence: evidence,
      maxAge: Duration(hours: maxAgeHours),
      minKillRate: minKillRate,
    );
    if (command.flag('json')) {
      _logJson(decision.toWire());
    } else {
      log('run=${decision.run}');
      log('reason=${decision.reason}');
    }
    final output = command.option('github-output');
    if (output != null && output.trim().isNotEmpty) {
      File(_rooted(root, output.trim())).writeAsStringSync(
        'run=${decision.run}\n'
        'reason=${_outputValue(decision.reason)}\n',
        mode: FileMode.append,
      );
    }
    return 0;
  }
}

/// Every structured evidence record under [path]: a JSON file, or a directory
/// of `*.json` files read in sorted order.
List<CertificationEvidence> _readEvidence(String path) {
  final file = File(path);
  final inputs = <File>[
    if (file.existsSync())
      file
    else if (Directory(path).existsSync())
      for (final entity in Directory(path).listSync())
        if (entity is File && entity.path.endsWith('.json')) entity,
  ]..sort((File a, File b) => a.path.compareTo(b.path));
  if (inputs.isEmpty) {
    throw FormatException('no evidence at $path');
  }
  return <CertificationEvidence>[
    for (final input in inputs) ..._evidenceRows(input),
  ];
}

List<CertificationEvidence> _evidenceRows(File file) {
  final Object? decoded;
  try {
    decoded = jsonDecode(file.readAsStringSync());
  } on FormatException catch (error) {
    throw FormatException('${file.path}: ${error.message}');
  }
  final rows = switch (decoded) {
    List<Object?> list => list,
    Map<String, Object?> map when map['records'] is List<Object?> =>
      map['records']! as List<Object?>,
    Map<String, Object?> map => <Object?>[map],
    _ => throw FormatException(
      '${file.path} is not a certification evidence document',
    ),
  };
  return <CertificationEvidence>[
    for (final row in rows)
      if (row is Map<String, Object?>)
        _parseEvidenceRow(file.path, row)
      else
        throw FormatException('${file.path} carries a non-object evidence row'),
  ];
}

CertificationEvidence _parseEvidenceRow(String path, Map<String, Object?> row) {
  try {
    return CertificationEvidence.fromWire(
      row,
      mode: ZorphyWireMode.strict,
    ).getOrThrow();
  } on StateError catch (error) {
    throw FormatException('$path: ${error.message}');
  }
}

/// The certification statuses of [path], a GitHub commit-statuses document.
///
/// Statuses with another context are ignored: the decision is about the full
/// mutation certification, and a repository's other statuses (a lint, a
/// deploy) say nothing about it.
List<CertificationEvidence> _readStatuses(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw FormatException('no statuses document at $path');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(file.readAsStringSync());
  } on FormatException catch (error) {
    throw FormatException('$path: ${error.message}');
  }
  if (decoded is! List<Object?>) {
    throw FormatException('$path is not a commit-statuses document');
  }
  return <CertificationEvidence>[
    for (final row in decoded)
      if (row is Map<String, Object?> && row['context'] == certificationContext)
        certificationEvidenceFromStatus(row),
  ];
}

/// One `GITHUB_OUTPUT` value on one line.
///
/// The file is `key=value` lines, so a reason carrying a newline would end its
/// line early and the rest would be read as a key of its own -- a run reason
/// that could inject `run=false` and skip the sweep. Every CR/LF run collapses
/// to one space; the text itself is kept.
String _outputValue(String value) =>
    value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
