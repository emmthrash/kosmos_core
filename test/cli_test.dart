import 'package:kosmos_core/kosmos_cli.dart';
import 'package:kosmos_core/kosmos_core.dart';
import 'package:test/test.dart';

/// 2026-11-29 is a Sunday.
class Clock {
  DateTime t = DateTime.utc(2026, 11, 29, 9);
  DateTime call() => t;
  void adv(Duration d) => t = t.add(d);
}

class Rig {
  final Clock c = Clock();
  late final KosmosEngine engine = KosmosEngine(now: c.call);
  late final KosmosCli cli = KosmosCli(engine, now: c.call);
  String run(String line) => cli.run(tokenize(line));
}

Matcher get throwsCli => throwsA(isA<CliException>());

void main() {
  group('tokenize', () {
    test('quotes group words', () {
      expect(tokenize('add task "Buy milk and eggs" --effort 5'),
          ['add', 'task', 'Buy milk and eggs', '--effort', '5']);
      expect(tokenize('  a   b  '), ['a', 'b']);
    });
    test('unterminated quote is an error', () {
      expect(() => tokenize('add "oops'), throwsCli);
    });
  });

  group('structure and display', () {
    test('add, list (tree + rollup) and show', () {
      final r = Rig();
      expect(r.run('add mission "M" --importance 5 --why because'),
          'created mission-1  M');
      expect(
          r.run('add task "T" --parent mission-1 --effort 30 --requires laptop,internet'),
          'created task-2  T');
      final list = r.run('list');
      expect(list, contains('mission-1  [mission pursuing/ready]  M  (0% of sub-items)'));
      expect(list, contains('\n  task-2  [task pursuing/ready]  T'));
      final show = r.run('show task-2');
      expect(show, contains('requires: internet, laptop'));
      expect(show, contains('effort: about 30 min'));
      expect(show, contains('can be pursued now'));
      expect(r.run('show mission-1'), contains('why: because'));
    });

    test('completed items are hidden unless --all', () {
      final r = Rig();
      r.run('add task A');
      r.run('complete task-1');
      expect(r.run('list'), contains('nothing yet'));
      expect(r.run('list --all'), contains('task-1  [task completed/ready]  A'));
    });

    test('help', () {
      final r = Rig();
      expect(r.cli.run([]), contains('KOSMOS commands'));
      expect(r.run('help'), contains('suggest'));
    });
  });

  group('errors are friendly', () {
    test('bad input never escapes as a raw exception', () {
      final r = Rig();
      expect(() => r.run('frobnicate'), throwsCli);
      expect(() => r.run('add banana x'), throwsCli);
      expect(() => r.run('add task'), throwsCli);
      expect(() => r.run('start nope'), throwsCli);
      expect(() => r.run('add task X --deadline tomorrow'), throwsCli);
      expect(() => r.run('add task X --importance abc'), throwsCli);
      expect(() => r.run('add task X --importance 9'), throwsCli);
      expect(() => r.run('add task X --effort'), throwsCli);
      expect(() => r.run('add routine R'), throwsCli);
      expect(r.engine.items, isEmpty);
    });
  });

  group('state and dirty flag', () {
    test('read-only commands do not dirty; mutations do; markSaved resets', () {
      final r = Rig();
      r.run('list');
      r.run('validate');
      expect(r.cli.dirty, isFalse);
      r.run('add task T');
      expect(r.cli.dirty, isTrue);
      r.cli.markSaved();
      expect(r.cli.dirty, isFalse);
      expect(() => r.run('start nope'), throwsCli);
      expect(r.cli.dirty, isFalse);
    });

    test('start, pause, park, resume, complete', () {
      final r = Rig();
      r.run('add task T');
      expect(r.run('start task-1'), 'ok: task-1  [task pursuing/active]  T');
      expect(r.run('pause task-1'), contains('pursuing/ready'));
      expect(r.run('park task-1'), contains('parked/ready'));
      expect(r.run('resume task-1'), contains('pursuing/ready'));
      expect(r.run('complete task-1'), contains('completed/ready'));
      expect(() => r.run('block task-1'), throwsCli); // completed items cannot be blocked
    });

    test('dependencies gate start with a reason', () {
      final r = Rig();
      r.run('add task A');
      r.run('add task B --depends task-1');
      expect(() => r.run('start task-2'), throwsCli);
      r.run('complete task-1');
      expect(r.run('start task-2'), contains('pursuing/active'));
      expect(() => r.run('depend task-1 task-2'), throwsCli); // cycle
    });
  });

  group('progress', () {
    test('checklist and quantified', () {
      final r = Rig();
      r.run('add task A');
      r.run('add task B');
      expect(r.run('check task-1 "first step"'),
          'added step s1 to task-1 (0 / 1 steps)');
      r.run('tick task-1 s1');
      expect(r.run('show task-1'), contains('[x] s1 first step'));
      r.run('untick task-1 s1');
      expect(r.run('show task-1'), contains('[ ] s1 first step'));
      r.run('target task-2 100 problems');
      expect(r.run('log task-2 37'), contains('37 / 100 problems'));
      expect(r.run('log task-2 90'), contains('127 / 100 problems'));
      expect(() => r.run('log task-1 5'), throwsCli); // wrong progress type
    });
  });

  group('sessions', () {
    test('start (auto-starts item), interrupt, stop (pauses item)', () {
      final r = Rig();
      r.run('add task A');
      expect(r.run('session start task-1 go'), 'session session-2 started on task-1');
      expect(r.engine.get('task-1').state.condition, Condition.active);
      r.c.adv(const Duration(minutes: 10));
      expect(r.run('session interrupt "phone"'), 'interruptions: 1');
      r.c.adv(const Duration(minutes: 20));
      expect(r.run('session stop done'),
          'session session-2 stopped: 30 min, 1 interruption(s); total on task-1: 30 min');
      expect(r.engine.get('task-1').state.condition, Condition.ready);
      expect(r.run('show task-1'), contains('sessions: 1, total 30 min'));
    });

    test('--keep-active leaves the item active; one session at a time', () {
      final r = Rig();
      r.run('add task A');
      r.run('session start task-1');
      expect(() => r.run('session start task-1'), throwsCli);
      r.run('session stop --keep-active');
      expect(r.engine.get('task-1').state.condition, Condition.active);
      expect(() => r.run('session stop'), throwsCli);
    });
  });

  group('routines', () {
    test('done, skip, listing, validation', () {
      final r = Rig();
      r.run('add routine R --every 3');
      r.run('add routine W --weekly 1,4');
      expect(r.run('done routine-1 ok'), 'recorded routine-1; next due 2026-12-02');
      final rs = r.run('routines');
      expect(rs, contains('routine-1  R: due 2026-12-02 (in 3 day(s))'));
      expect(rs, contains('routine-2  W: due 2026-11-30 (in 1 day(s))'));
      expect(r.run('skip routine-2'), contains('skipped routine-2'));
      expect(() => r.run('done task-9'), throwsCli);
    });
  });

  group('suggest and decisions', () {
    test('suggestions explain themselves and list what is unavailable', () {
      final r = Rig();
      r.run('add task A --importance 5');
      r.run('add task B --importance 5');
      r.run('block task-2');
      final out = r.run('suggest');
      expect(out, contains('Suggested now (1 of 1):'));
      expect(out, contains('#1 A (task-1)'));
      expect(out, contains('  - importance 5/5'));
      expect(out, contains('Not available now:'));
      expect(out, contains('task-2  B: condition is blocked'));
      expect(r.run('suggest --details'), contains('[urgency] none'));
      expect(() => r.run('suggest --energy hot'), throwsCli);
    });

    test('context options change the outcome', () {
      final r = Rig();
      r.run('add task A --requires workshop');
      expect(r.run('suggest --tags laptop'), contains('needs workshop (not available now)'));
      expect(r.run('suggest --tags workshop'), contains('#1 A (task-1)'));
      expect(r.run('suggest'), contains('#1 A (task-1)'));
    });

    test('reject hides, defer takes a date, accept does not hide', () {
      final r = Rig();
      r.run('add task A');
      expect(r.run('reject task-1 "not today"'),
          'noted: rejected task-1, hidden until 2026-11-30');
      expect(r.run('suggest'), contains('you rejected this until 2026-11-30'));
      expect(r.run('defer task-1 --until 2026-12-05'),
          'noted: deferred task-1, hidden until 2026-12-05');
      expect(r.run('suggest'), contains('you deferred this until 2026-12-05'));
      expect(r.run('accept task-1'), 'noted: accepted task-1');
      expect(r.run('suggest'), contains('#1 A (task-1)'));
    });
  });

  group('edit, undo, history, delete', () {
    test('edit', () {
      final r = Rig();
      r.run('add task A');
      expect(r.run('edit task-1 --title New --importance 3'),
          'ok: task-1  [task pursuing/ready]  New');
      expect(r.run('show task-1'), contains('importance: 3/5'));
    });

    test('undo and history', () {
      final r = Rig();
      r.run('add task A');
      expect(r.run('undo'), 'undid event 1 on task-1');
      expect(r.run('list'), contains('nothing yet'));
      expect(r.run('history'), contains('undo  task-1 (undoes 1)'));
      expect(() => r.run('undo'), throwsCli);
    });

    test('delete', () {
      final r = Rig();
      r.run('add task A');
      expect(r.run('delete task-1'), 'deleted task-1');
      expect(r.engine.items, isEmpty);
    });
  });
}
