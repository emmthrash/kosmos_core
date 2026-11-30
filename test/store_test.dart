import 'dart:convert';
import 'dart:io';

import 'package:kosmos_core/kosmos_core.dart';
import 'package:kosmos_core/kosmos_core_io.dart';
import 'package:test/test.dart';

DateTime fixed() => DateTime.utc(2026, 11, 29, 12);

KosmosEngine engineWith(int tasks) {
  final e = KosmosEngine(now: fixed);
  for (var i = 1; i <= tasks; i++) {
    e.create(ItemKind.task, 'Task $i');
  }
  return e;
}

void main() {
  late Directory tmp;
  late KosmosStore store;

  KosmosStore mkStore({int max = 10, Duration gap = Duration.zero}) =>
      KosmosStore(tmp, now: fixed, maxBackups: max, minBackupGap: gap);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kosmos_store_test');
    store = mkStore();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  int backups() => store.backupDir.existsSync()
      ? store.backupDir.listSync().whereType<File>().length
      : 0;
  int corruptFiles() => store.corruptDir.existsSync()
      ? store.corruptDir.listSync().whereType<File>().length
      : 0;

  test('fresh directory loads an empty engine', () {
    final r = store.load();
    expect(r.source, LoadSource.fresh);
    expect(r.engine.items, isEmpty);
  });

  test('save then load round trips; no temp file left behind', () {
    final e = engineWith(2);
    store.save(e);
    expect(File('${store.mainFile.path}.tmp').existsSync(), isFalse);
    final r = store.load();
    expect(r.source, LoadSource.main);
    expect(r.warnings, isEmpty);
    expect(jsonEncode(r.engine.toJson()), jsonEncode(e.toJson()));
  });

  test('backups are rotated and pruned to maxBackups', () {
    final s = mkStore(max: 3);
    final e = engineWith(1);
    for (var i = 0; i < 6; i++) {
      e.create(ItemKind.task, 'extra $i');
      s.save(e);
    }
    expect(backups(), 3);
  });

  test('backup gap limits how often backups are taken', () {
    final s = mkStore(gap: const Duration(minutes: 10)); // fixed clock
    final e = engineWith(1);
    for (var i = 0; i < 5; i++) {
      e.create(ItemKind.task, 'extra $i');
      s.save(e);
    }
    expect(backups(), 1);
  });

  test('corrupt main is quarantined and the newest backup restored', () {
    final e = engineWith(1);
    store.save(e);
    e.create(ItemKind.task, 'second');
    store.save(e); // backup now holds the 1-item state
    final text = store.mainFile.readAsStringSync();
    store.mainFile.writeAsStringSync(text.substring(0, text.length ~/ 2));

    final r = store.load();
    expect(r.source, LoadSource.backup);
    expect(r.engine.items.length, 1);
    expect(r.warnings, isNotEmpty);
    expect(corruptFiles(), 1);
    // the restored state was written back as the new main file
    expect(store.load().source, LoadSource.main);
  });

  test('tampered (valid JSON, bad checksum) main is treated as corrupt', () {
    final e = engineWith(1);
    store.save(e);
    store.save(e);
    store.mainFile.writeAsStringSync(
        store.mainFile.readAsStringSync().replaceFirst('Task 1', 'Task X'));
    expect(store.load().source, LoadSource.backup);
  });

  test('corrupt main with no backup: refuses, keeps the damaged file', () {
    store.save(engineWith(1));
    store.mainFile.writeAsStringSync('garbage');
    expect(() => store.load(), throwsA(isA<StoreUnrecoverableException>()));
    expect(corruptFiles(), 1);
  });

  test('missing main with a backup restores it', () {
    final e = engineWith(1);
    store.save(e);
    store.save(e);
    store.mainFile.deleteSync();
    final r = store.load();
    expect(r.source, LoadSource.backup);
    expect(r.warnings.first, contains('missing'));
  });

  test('valid temp file from an interrupted first save is recovered', () {
    final e = engineWith(2);
    File('${store.mainFile.path}.tmp').writeAsStringSync(encodeStore(e));
    final r = store.load();
    expect(r.source, LoadSource.main);
    expect(r.engine.items.length, 2);
    expect(r.warnings.single, contains('interrupted'));
  });

  test('stale partial temp file is ignored when main is valid', () {
    store.save(engineWith(1));
    File('${store.mainFile.path}.tmp').writeAsStringSync('{"partial"');
    final r = store.load();
    expect(r.engine.items.length, 1);
    expect(File('${store.mainFile.path}.tmp').existsSync(), isFalse);
  });

  test('a newer-format file is never overwritten or recovered over', () {
    store.save(engineWith(1));
    final env = jsonDecode(store.mainFile.readAsStringSync()) as Map<String, dynamic>;
    env['version'] = 99;
    final newer = jsonEncode(env);
    store.mainFile.writeAsStringSync(newer);
    expect(() => store.load(), throwsA(isA<StoreVersionException>()));
    expect(() => store.save(engineWith(5)), throwsA(isA<StoreVersionException>()));
    expect(store.mainFile.readAsStringSync(), newer);
    expect(corruptFiles(), 0);
  });

  test('saving over a corrupt main quarantines it instead of backing it up', () {
    final e = engineWith(1);
    store.save(e);
    store.mainFile.writeAsStringSync('garbage');
    store.save(e);
    expect(corruptFiles(), 1);
    expect(backups(), 0);
    expect(store.load().source, LoadSource.main);
  });

  test('verify reports each file', () {
    final e = engineWith(1);
    store.save(e);
    store.save(e);
    var report = store.verify();
    expect(report.length, 2);
    expect(report.every((x) => x.ok), isTrue);
    final b = store.backupDir.listSync().whereType<File>().first;
    b.writeAsStringSync('junk');
    report = store.verify();
    expect(report.where((x) => !x.ok).length, 1);
  });

  test('export and import round trip', () {
    final e = engineWith(3);
    final path = '${tmp.path}${Platform.pathSeparator}export.json';
    store.exportTo(e, path);
    final r = store.importFrom(path);
    expect(jsonEncode(r.toJson()), jsonEncode(e.toJson()));
    File(path).writeAsStringSync('nope');
    expect(() => store.importFrom(path), throwsA(isA<StoreCorruptException>()));
  });
}
