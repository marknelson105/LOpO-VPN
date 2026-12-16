import 'dart:collection';

import 'package:flutter/foundation.dart';

/// Diagnostic log severity levels for Smart Connect.
enum SmartLogLevel {
  info('INFO'),
  ok('OK'),
  warn('WARN'),
  err('ERR');

  final String tag;
  const SmartLogLevel(this.tag);
}

/// Single timestamped diagnostic log record stored in RAM.
class SmartLogEntry {
  final DateTime timestamp;
  final SmartLogLevel level;
  final String message;

  const SmartLogEntry({
    required this.timestamp,
    required this.level,
    required this.message,
  });

  /// Local wall-clock time formatted as `HH:mm:ss`.
  String get formattedTime =>
      '${_twoDigits(timestamp.hour)}:${_twoDigits(timestamp.minute)}:${_twoDigits(timestamp.second)}';

  /// Single-line export representation: `[HH:mm:ss] [LEVEL] message`.
  String get formattedLine => '[$formattedTime] [${level.tag}] $message';

  static String _twoDigits(int value) => value.toString().padLeft(2, '0');
}

/// Lightweight, RAM-only ring-buffer logger (max [maxEntries] lines) with
/// automatic redaction of potentially sensitive tokens, UUIDs, and worker hosts.
class SmartLogger extends ChangeNotifier {
  static const maxEntries = 200;

  static final _uuidRegex = RegExp(
    r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b',
  );
  static final _bearerRegex = RegExp(
    r'\bBearer\s+[A-Za-z0-9._~+/=-]+\b',
    caseSensitive: false,
  );
  static final _secretKeyValueRegex = RegExp(
    r'\b(token|api[_-]?key|secret|password|authorization)\s*([:=])\s*[^\s,;]+',
    caseSensitive: false,
  );
  static final _cloudflareWorkerHostRegex = RegExp(
    r'\b(?:[a-zA-Z0-9-]+\.)+(workers|pages)\.dev\b',
    caseSensitive: false,
  );
  static final _longTokenRegex = RegExp(r'\b[A-Za-z0-9_-]{32,}\b');
  static final _hasLetterRegex = RegExp(r'[A-Za-z]');
  static final _hasDigitRegex = RegExp(r'[0-9]');
  static final _whitespaceRegex = RegExp(r'\s+');

  final ListQueue<SmartLogEntry> _entries = ListQueue<SmartLogEntry>(
    maxEntries,
  );
  bool _disposed = false;

  /// Immutable snapshot of all currently buffered log entries (oldest first).
  List<SmartLogEntry> get entries => List<SmartLogEntry>.unmodifiable(_entries);

  bool get isEmpty => _entries.isEmpty;
  int get length => _entries.length;

  /// Redacts UUIDs, Bearer/API tokens, secret key-value fields, and full
  /// `*.workers.dev` / `*.pages.dev` hostnames before recording or exporting.
  static String sanitize(String text) {
    var clean = text.replaceAll(_whitespaceRegex, ' ').trim();
    if (clean.isEmpty) return '';

    clean = clean.replaceAll(_uuidRegex, '[UUID]');
    clean = clean.replaceAll(_bearerRegex, 'Bearer [REDACTED]');
    clean = clean.replaceAllMapped(
      _secretKeyValueRegex,
      (m) => '${m.group(1)}${m.group(2)}[REDACTED]',
    );
    clean = clean.replaceAllMapped(
      _cloudflareWorkerHostRegex,
      (m) => '[redacted].${m.group(1)!.toLowerCase()}.dev',
    );
    clean = clean.replaceAllMapped(_longTokenRegex, (m) {
      final token = m.group(0)!;
      if (_hasLetterRegex.hasMatch(token) && _hasDigitRegex.hasMatch(token)) {
        return '[TOKEN]';
      }
      return token;
    });

    return clean;
  }

  /// Appends a sanitized record to the in-memory ring buffer.
  void log(SmartLogLevel level, String message) {
    if (_disposed) return;
    final clean = sanitize(message);
    if (clean.isEmpty) return;

    while (_entries.length >= maxEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(
      SmartLogEntry(
        timestamp: DateTime.now(),
        level: level,
        message: clean,
      ),
    );
    notifyListeners();
  }

  void info(String message) => log(SmartLogLevel.info, message);
  void ok(String message) => log(SmartLogLevel.ok, message);
  void warn(String message) => log(SmartLogLevel.warn, message);
  void err(String message) => log(SmartLogLevel.err, message);

  /// Clears all entries from RAM.
  void clear() {
    if (_disposed || _entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
  }

  /// Exports all buffered entries as a single readable plain-text report.
  String exportText() {
    if (_entries.isEmpty) {
      return 'BPB Smart Connect Log (empty)';
    }
    final buffer = StringBuffer('BPB Smart Connect Log (${_entries.length})\n');
    for (final entry in _entries) {
      buffer.writeln(entry.formattedLine);
    }
    return buffer.toString().trimRight();
  }

  @override
  void dispose() {
    _disposed = true;
    _entries.clear();
    super.dispose();
  }
}
