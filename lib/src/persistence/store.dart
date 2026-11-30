/// File-backed store (dart:io). Atomic writes, rolling backups, quarantine of
/// corrupt files, recovery. Synchronous for simplicity and testability; a
/// Flutter app may call it from an isolate.
library;

import 'dart:io';

import '../engine/engine.dart';
import 'format.dart';

enum LoadSource { main, backup, fresh }

class LoadResult {
  final KosmosEngine engine;
  final LoadSource source;
  final List<String> warnings;
  const LoadResult(this.engine, this.source, this.warnings);
}

/// Main file is corrupt and no valid backup exists. The damaged file is kept
/// in corrupt/; nothing is silently replaced with an empty database.
class StoreUnrecoverableException implements Exception {
  final String message;
  StoreUnrecoverableException(this.message);
  @override
  String toString() => 'StoreUnrecoverableException: $message';
}

class IntegrityEntry {
  final String name;
  final bool ok;
  final String? error;
  const IntegrityEntry(this.name, this.ok, [this.error]);
  @override
  String toString() => ok ? '$name: ok' : '$name: $error';
}

class KosmosStore {
  final Directory dir;
  final int maxBackups;
  final Duration minBackupGap;
  final Map<int, Migration> migrations;
  final DateTime Function() _now;

  KosmosStore(
    this.dir, {
    DateTime Function()? now,
    this.maxBackups = 10,
    this.minBackupGap = const Duration(minutes: 10),
    this.migrations = const {},
  }) : _now = now ?? (() => DateTime.now().toUtc());

  static final RegExp _backupName =
      RegExp(r'^kosmos-(\d{8}T\d{6}Z)-\d{3}\.json$');

  String _join(String name) => '${dir.path}${Platform.pathSeparator}$name';

  File get mainFile => File(_join('kosmos.json'));
  File get _tmpFile => File('${mainFile.path}.tmp');
  Directory get backupDir => Directory(_join('backups'));
  Directory get corruptDir => Directory(_join('corrupt'));

  // ------------------------------------------------------------------ save

  /// Atomic: write temp file, flush, rename over main. A crash leaves either
  /// the old file or the new one, never a half-written main.
  void save(KosmosEngine engine) {
    dir.createSync(recursive: true);
    final text = encodeStore(engine);
    _backupCurrent();
    final tmp = _tmpFile;
    final raf = tmp.openSync(mode: FileMode.write);
    try {
      raf.writeStringSync(text);
      raf.flushSync();
    } finally {
      raf.closeSync();
    }
    tmp.renameSync(mainFile.path);
  }

  void _backupCurrent() {
    if (!mainFile.existsSync()) return;
    final cur = mainFile.readAsStringSync();
    try {
      decodeStore(cur, migrations: migrations);
    } on StoreCorruptException {
      _quarantine(mainFile); // never back up a damaged file
      return;
    }
    // StoreVersionException propagates: never overwrite newer-format data.
    backupDir.createSync(recursive: true);
    final names = _backupNames();
    if (names.isNotEmpty) {
      final last = _backupTime(names.last);
      if (last != null && _now().difference(last) < minBackupGap) return;
    }
    final stamp = _stamp(_now());
    var n = 0;
    late String name;
    do {
      name = 'kosmos-$stamp-${n.toString().padLeft(3, '0')}.json';
      n++;
    } while (File('${backupDir.path}${Platform.pathSeparator}$name').existsSync());
    File('${backupDir.path}${Platform.pathSeparator}$name')
        .writeAsStringSync(cur);
    final all = _backupNames();
    for (var i = 0; i < all.length - maxBackups; i++) {
      File('${backupDir.path}${Platform.pathSeparator}${all[i]}').deleteSync();
    }
  }

  // ------------------------------------------------------------------ load

  LoadResult load() {
    final warnings = <String>[];

    if (!mainFile.existsSync() && _tmpFile.existsSync()) {
      try {
        _readFile(_tmpFile);
        _tmpFile.renameSync(mainFile.path);
        warnings.add('recovered from an interrupted save');
      } on StoreCorruptException {
        _tmpFile.deleteSync();
      }
    }

    if (mainFile.existsSync()) {
      try {
        final e = _readFile(mainFile);
        if (_tmpFile.existsSync()) _tmpFile.deleteSync(); // stale partial save
        return LoadResult(e, LoadSource.main, warnings);
      } on StoreCorruptException catch (ex) {
        warnings.add('main file corrupt (${ex.message}); kept in corrupt/');
        _quarantine(mainFile);
      }
      final r = _restoreFromBackups(warnings);
      if (r != null) return r;
      throw StoreUnrecoverableException(
          'main file corrupt and no valid backup; original kept in ${corruptDir.path}');
    }

    final r = _restoreFromBackups(warnings);
    if (r != null) {
      warnings.insert(0, 'main file was missing');
      return r;
    }
    return LoadResult(KosmosEngine(now: _now), LoadSource.fresh, warnings);
  }

  LoadResult? _restoreFromBackups(List<String> warnings) {
    for (final name in _backupNames().reversed) {
      final f = File('${backupDir.path}${Platform.pathSeparator}$name');
      try {
        final e = _readFile(f);
        warnings.add('restored from backup $name');
        save(e);
        return LoadResult(e, LoadSource.backup, warnings);
      } on StoreCorruptException catch (ex) {
        warnings.add('backup $name unusable (${ex.message})');
      }
    }
    return null;
  }

  // ------------------------------------------------------ integrity, export

  List<IntegrityEntry> verify() {
    final out = <IntegrityEntry>[];
    void check(String name, File f) {
      try {
        _readFile(f);
        out.add(IntegrityEntry(name, true));
      } on StoreCorruptException catch (e) {
        out.add(IntegrityEntry(name, false, e.message));
      } on StoreVersionException catch (e) {
        out.add(IntegrityEntry(name, false, e.message));
      }
    }

    if (mainFile.existsSync()) check('kosmos.json', mainFile);
    for (final n in _backupNames()) {
      check('backups/$n', File('${backupDir.path}${Platform.pathSeparator}$n'));
    }
    return out;
  }

  void exportTo(KosmosEngine engine, String path) =>
      File(path).writeAsStringSync(encodeStore(engine));

  KosmosEngine importFrom(String path) => _readFile(File(path));

  // --------------------------------------------------------------- helpers

  KosmosEngine _readFile(File f) {
    final String text;
    try {
      text = f.readAsStringSync();
    } on FormatException catch (e) {
      throw StoreCorruptException('unreadable text: ${e.message}');
    }
    return decodeEngine(text, now: _now, migrations: migrations);
  }

  List<String> _backupNames() {
    if (!backupDir.existsSync()) return [];
    final names = <String>[];
    for (final f in backupDir.listSync()) {
      if (f is! File) continue;
      final base = f.path.split(Platform.pathSeparator).last;
      if (_backupName.hasMatch(base)) names.add(base);
    }
    names.sort();
    return names;
  }

  DateTime? _backupTime(String name) {
    final m = _backupName.firstMatch(name);
    return m == null ? null : DateTime.tryParse(m.group(1)!);
  }

  void _quarantine(File f) {
    corruptDir.createSync(recursive: true);
    final stamp = _stamp(_now());
    var n = 0;
    late String target;
    do {
      target =
          '${corruptDir.path}${Platform.pathSeparator}kosmos-$stamp-${n.toString().padLeft(3, '0')}-corrupt.json';
      n++;
    } while (File(target).existsSync());
    f.renameSync(target);
  }

  static String _stamp(DateTime t) {
    final u = t.toUtc();
    String p(int v, [int w = 2]) => v.toString().padLeft(w, '0');
    return '${p(u.year, 4)}${p(u.month)}${p(u.day)}T${p(u.hour)}${p(u.minute)}${p(u.second)}Z';
  }
}
