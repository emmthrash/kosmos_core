// ignore_for_file: avoid_print
import 'dart:io';

import 'package:kosmos_core/kosmos_cli.dart';
import 'package:kosmos_core/kosmos_core.dart';
import 'package:kosmos_core/kosmos_core_io.dart';

/// Scripted walk-through of the vision's scenarios, on a temp folder.
///   dart run bin/demo.dart
/// A Duration in the script advances the (fake) clock.
void main() {
  var now = DateTime.utc(2026, 11, 29, 9); // a Sunday
  DateTime clock() => now;
  final engine = KosmosEngine(now: clock);
  final cli = KosmosCli(engine, now: clock);

  final script = <Object>[
    '# 1. Flexible hierarchy: direction > mission > project > tasks',
    'add direction "Become a qualified electrical engineer"',
    'add mission "Electrical qualification" --parent direction-1 --importance 5 --why "Needed for the career I want"',
    'add project "Domestic installation practice" --parent mission-2',
    'add task "Buy test equipment" --parent project-3 --effort 45 --requires internet',
    'add task "Wire a practice socket" --parent project-3 --effort 90 --importance 4 --requires workshop --depends task-4',
    'add task "Revise regulations chapter" --parent mission-2 --effort 30 --deadline 2026-12-02',
    'add routine "Practise mental maths" --every 2 --importance 2',
    'add task "Reply to email" --effort 5 --importance 1',
    'check task-6 "Read the chapter"',
    'check task-6 "Do the practice questions"',
    'list',
    '# 2. METIS: explained suggestions with KAIROS context (60 min, internet, laptop)',
    'suggest --minutes 60 --tags internet,laptop',
    '# 3. Work session with an interruption',
    'session start task-6 "reading regulations"',
    const Duration(minutes: 20),
    'session interrupt "phone call"',
    const Duration(minutes: 25),
    'tick task-6 s1',
    'session stop "chapter read"',
    'show task-6',
    '# 4. Finishing a dependency unlocks the next task; workshop now available',
    'complete task-4',
    'suggest --minutes 120 --tags workshop,internet --energy high',
    '# 5. The user stays in control: reject a suggestion, it is hidden, not deleted',
    'reject task-8 "not today"',
    'suggest --minutes 30',
    '# 6. Routines adapt: no streaks, just due dates',
    'done routine-7',
    'routines',
    const Duration(days: 3),
    'routines',
    '# 7. History and undo',
    'history 5',
    'undo',
    'validate',
  ];

  for (final step in script) {
    if (step is Duration) {
      now = now.add(step);
      print('   (time passes: ${step.inMinutes} min)\n');
    } else if (step is String && step.startsWith('#')) {
      print('\n$step');
    } else {
      print('> $step');
      try {
        print(cli.run(tokenize(step as String)));
      } on CliException catch (e) {
        print('error: ${e.message}');
      }
      print('');
    }
  }

  // 8. Durability: save, damage the file, recover from backup.
  print('\n# 8. Durability: save, corrupt the main file, recover');
  final dir = Directory.systemTemp.createTempSync('kosmos_demo');
  try {
    final store = KosmosStore(dir, now: clock, minBackupGap: Duration.zero);
    store.save(engine);
    engine.create(ItemKind.task, 'One more task');
    store.save(engine); // previous state becomes a backup
    store.mainFile.writeAsStringSync('{ this file got damaged');
    print('main file damaged on purpose; loading...');
    final r = store.load();
    print('loaded from: ${r.source.name}');
    for (final w in r.warnings) {
      print('  warning: $w');
    }
    print('damaged file kept in: ${store.corruptDir.path}');
    print('integrity: ${store.verify().map((e) => e.toString()).join('; ')}');
  } finally {
    dir.deleteSync(recursive: true);
  }
}
