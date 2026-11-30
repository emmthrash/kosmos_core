import 'dart:io';

import 'package:kosmos_core/kosmos_cli.dart';
import 'package:kosmos_core/kosmos_core.dart';
import 'package:kosmos_core/kosmos_core_io.dart';

/// Usage: dart run bin/kosmos.dart [--dir DATA_DIR] <command...>
///        dart run bin/kosmos.dart [--dir DATA_DIR] repl
/// Data directory: --dir, else $KOSMOS_DIR, else ./kosmos_data
void main(List<String> argv) => exit(_run(argv));

int _run(List<String> argv) {
  final args = [...argv];
  var dir = Platform.environment['KOSMOS_DIR'] ?? 'kosmos_data';
  final di = args.indexOf('--dir');
  if (di >= 0) {
    if (di + 1 >= args.length) {
      stderr.writeln('--dir needs a value');
      return 64;
    }
    dir = args[di + 1];
    args.removeRange(di, di + 2);
  }

  if (args.isEmpty || args.first == 'help' || args.first == '--help') {
    stdout.writeln(helpText);
    return 0;
  }

  final store = KosmosStore(Directory(dir));
  final LoadResult loaded;
  try {
    loaded = store.load();
  } on StoreUnrecoverableException catch (e) {
    stderr.writeln('ERROR: ${e.message}');
    return 2;
  } on StoreVersionException catch (e) {
    stderr.writeln('ERROR: ${e.message}. Your data was not touched; update KOSMOS.');
    return 3;
  }
  for (final w in loaded.warnings) {
    stderr.writeln('warning: $w');
  }
  final cli = KosmosCli(loaded.engine);

  String runOne(List<String> a) {
    switch (a.first) {
      case 'verify':
        final r = store.verify();
        return r.isEmpty ? '(no store files yet)' : r.join('\n');
      case 'export':
        if (a.length != 2) throw CliException('usage: export <path>');
        store.exportTo(loaded.engine, a[1]);
        return 'exported to ${a[1]}';
      default:
        return cli.run(a);
    }
  }

  void saveIfDirty() {
    if (cli.dirty) {
      store.save(loaded.engine);
      cli.markSaved();
    }
  }

  if (args.first == 'repl') {
    stdout.writeln('KOSMOS repl (data: $dir). Type help, or exit to quit.');
    while (true) {
      stdout.write('kosmos> ');
      final line = stdin.readLineSync();
      if (line == null) break;
      final t = line.trim();
      if (t.isEmpty) continue;
      if (t == 'exit' || t == 'quit') break;
      try {
        stdout.writeln(runOne(tokenize(t)));
        saveIfDirty();
      } on CliException catch (e) {
        stdout.writeln('error: ${e.message}');
      }
    }
    return 0;
  }

  try {
    stdout.writeln(runOne(args));
    saveIfDirty();
    return 0;
  } on CliException catch (e) {
    stderr.writeln('error: ${e.message}');
    return 1;
  }
}
