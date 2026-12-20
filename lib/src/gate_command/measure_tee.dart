part of '../gate_command.dart';

/// A [Stdout] that forwards writes to the real one and copies them into the
/// shard log `--progress` reads.
///
/// The sweep streams through this, so the whole interface has to answer: the
/// write members reach both sinks, the terminal members are the real
/// stdout's, and only the console copy is line-buffered -- parallel shards
/// share the one real stdout, and an unbuffered tee lets two of them splice a
/// line mid-word. The log is per shard and is written through immediately
/// (`--progress` tails it), and [flush] empties the console buffer.
///
/// [nonBlocking] is the real stdout's sink, deliberately not teed: it is the
/// unbuffered escape hatch for binary writes, which have no lines to buffer,
/// and copying them into the line-buffered log would interleave bytes with the
/// pending text. The log therefore carries what the buffered write members
/// produce.
final class _TeeStdout implements Stdout {
  _TeeStdout(this._out, this._log);

  final Stdout _out;
  final IOSink _log;

  /// Console text written since the last line terminator.
  final StringBuffer _pending = StringBuffer();

  void _text(Object? object) {
    _log.write(object);
    _pending.write(object);
    _flushLines();
  }

  /// Writes every complete line in [_pending] to the console in one piece and
  /// keeps the unterminated tail.
  void _flushLines() {
    final text = _pending.toString();
    var start = 0;
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit != 0x0A && unit != 0x0D) continue;
      var end = i + 1;
      if (unit == 0x0D && end < text.length && text.codeUnitAt(end) == 0x0A) {
        end += 1;
      }
      _out.write(text.substring(start, end));
      start = end;
      i = end - 1;
    }
    if (start == 0) return;
    final rest = text.substring(start);
    _pending
      ..clear()
      ..write(rest);
  }

  void _flushPending() {
    if (_pending.isEmpty) return;
    _out.write(_pending.toString());
    _pending.clear();
  }

  @override
  void write(Object? object) => _text(object);

  @override
  void writeln([Object? object = '']) => _text('$object${_out.lineTerminator}');

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _text(objects.map((Object? object) => '$object').join(separator));

  @override
  void writeCharCode(int charCode) => _text(String.fromCharCode(charCode));

  @override
  void add(List<int> data) {
    _flushPending();
    _out.add(data);
    _log.add(data);
  }

  /// An error on the sink is not shard output: the log carries bytes only, so
  /// forwarding it there would poison the log's [done].
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _out.addError(error, stackTrace);

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      add(chunk);
    }
  }

  @override
  Future<void> flush() {
    _flushPending();
    return Future.wait(<Future<void>>[_out.flush(), _log.flush()]);
  }

  @override
  Future<void> close() {
    _flushPending();
    return Future.wait(<Future<void>>[_out.flush(), _log.close()]);
  }

  @override
  Future<void> get done => _log.done;

  @override
  Encoding get encoding => _out.encoding;

  @override
  set encoding(Encoding encoding) => _out.encoding = encoding;

  @override
  bool get hasTerminal => _out.hasTerminal;

  @override
  bool get supportsAnsiEscapes => _out.supportsAnsiEscapes;

  @override
  int get terminalColumns => _out.terminalColumns;

  @override
  int get terminalLines => _out.terminalLines;

  @override
  IOSink get nonBlocking => _out.nonBlocking;

  @override
  String get lineTerminator => _out.lineTerminator;

  @override
  set lineTerminator(String lineTerminator) =>
      _out.lineTerminator = lineTerminator;
}
