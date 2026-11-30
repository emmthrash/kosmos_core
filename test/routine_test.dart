import 'dart:convert';

import 'package:kosmos_core/kosmos_core.dart';
import 'package:test/test.dart';

/// 2026-11-29 is a Sunday.
class Clock {
  DateTime t = DateTime.utc(2026, 11, 29, 9);
  DateTime call() => t;
  void adv(int days) => t = t.add(Duration(days: days));
}

Matcher get throwsEngine => throwsA(isA<EngineException>());
Matcher get throwsArg => throwsArgumentError;

void main() {
  group('recurrence values', () {
    test('validation', () {
      expect(() => EveryNDays(0), throwsArg);
      expect(() => EveryNDays(3, graceDays: -1), throwsArg);
      expect(() => Weekly({}), throwsArg);
      expect(() => Weekly({0}), throwsArg);
      expect(() => Weekly({8}), throwsArg);
    });
    test('json round trip', () {
      for (final r in <Recurrence>[
        EveryNDays(3, graceDays: 1),
        Weekly({4, 1}, graceDays: 2),
      ]) {
        expect(Recurrence.fromJson(r.toJson()).toJson(), r.toJson());
      }
      expect(Weekly({4, 1}).toJson()['weekdays'], [1, 4]);
    });
    test('routines need a recurrence; others cannot have one', () {
      final e = KosmosEngine(now: Clock().call);
      expect(() => e.create(ItemKind.routine, 'R'), throwsEngine);
      expect(() => e.create(ItemKind.task, 'T', recurrence: EveryNDays(2)),
          throwsEngine);
      expect(e.history, isEmpty);
    });
  });

  group('every N days (flexible)', () {
    test('due immediately, then N days after the last handling', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final r = e.create(ItemKind.routine, 'Practise circuits',
          recurrence: EveryNDays(3, graceDays: 1));
      expect(e.routineStatus(r.id).due, isTrue);
      expect(e.eligibility(r.id).eligible, isTrue);

      e.recordOccurrence(r.id);
      var st = e.routineStatus(r.id);
      expect(st.due, isFalse);
      expect(st.daysUntilDue, 3);
      final el = e.eligibility(r.id);
      expect(el.eligible, isFalse);
      expect(el.reasons.single, 'not due until 2026-12-02');

      c.adv(3); // Dec 2
      st = e.routineStatus(r.id);
      expect(st.due, isTrue);
      expect(st.daysOverdue, 0);

      c.adv(3); // Dec 5: 3 days past due, 1 day grace
      expect(e.routineStatus(r.id).daysOverdue, 2);
    });

    test('doing it late shifts the schedule (adapts, no fixed calendar)', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final r = e.create(ItemKind.routine, 'R', recurrence: EveryNDays(3));
      e.recordOccurrence(r.id);
      c.adv(10);
      e.recordOccurrence(r.id);
      expect(e.routineStatus(r.id).dueOn, DateTime.utc(2026, 12, 12));
    });

    test('recording never completes the routine', () {
      final e = KosmosEngine(now: Clock().call);
      final r = e.create(ItemKind.routine, 'R', recurrence: EveryNDays(1));
      e.recordOccurrence(r.id);
      expect(e.get(r.id).state.intention, Intention.pursuing);
    });
  });

  group('weekly', () {
    test('first due day is the next listed weekday after creation', () {
      final c = Clock(); // Sunday
      final e = KosmosEngine(now: c.call);
      final r = e.create(ItemKind.routine, 'Gym', recurrence: Weekly({1, 4}));
      var st = e.routineStatus(r.id);
      expect(st.dueOn, DateTime.utc(2026, 11, 30)); // Monday
      expect(st.due, isFalse);
      expect(st.daysUntilDue, 1);
      c.adv(1);
      expect(e.routineStatus(r.id).due, isTrue);
      e.recordOccurrence(r.id);
      st = e.routineStatus(r.id);
      expect(st.dueOn, DateTime.utc(2026, 12, 3)); // Thursday
      expect(st.due, isFalse);
    });

    test('a missed day stays due and shows how overdue it is', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final r = e.create(ItemKind.routine, 'Gym', recurrence: Weekly({1, 4}));
      c.adv(1); // Mon Nov 30
      e.recordOccurrence(r.id);
      c.adv(5); // Sat Dec 5; Thursday Dec 3 was missed
      var st = e.routineStatus(r.id);
      expect(st.due, isTrue);
      expect(st.daysOverdue, 2);
      e.recordOccurrence(r.id);
      st = e.routineStatus(r.id);
      expect(st.dueOn, DateTime.utc(2026, 12, 7)); // next Monday
      expect(st.due, isFalse);
    });

    test('created on a listed weekday: due that same day', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final r = e.create(ItemKind.routine, 'Sunday review', recurrence: Weekly({7}));
      expect(e.routineStatus(r.id).due, isTrue);
    });
  });

  group('occurrences', () {
    test('skip counts as handled but not as done', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final r = e.create(ItemKind.routine, 'R', recurrence: EveryNDays(2));
      final o = e.skipOccurrence(r.id, note: 'exams');
      expect(o.skipped, isTrue);
      expect(e.routineStatus(r.id).due, isFalse);
      expect(e.occurrencesFor(r.id).single.note, 'exams');
    });

    test('future, pre-creation, non-routine and parked are refused', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final r = e.create(ItemKind.routine, 'R', recurrence: EveryNDays(2));
      final t = e.create(ItemKind.task, 'T');
      expect(() => e.recordOccurrence(r.id, at: c.t.add(const Duration(days: 1))),
          throwsEngine);
      expect(() => e.recordOccurrence(r.id, at: c.t.subtract(const Duration(days: 1))),
          throwsEngine);
      expect(() => e.recordOccurrence(t.id), throwsEngine);
      e.park(r.id);
      expect(() => e.recordOccurrence(r.id), throwsEngine);
      e.resume(r.id);
      e.recordOccurrence(r.id);
    });

    test('backfill within bounds is allowed', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final r = e.create(ItemKind.routine, 'R', recurrence: EveryNDays(5));
      c.adv(3);
      e.recordOccurrence(r.id, at: c.t.subtract(const Duration(days: 2)));
      expect(e.routineStatus(r.id).dueOn, DateTime.utc(2026, 12, 5));
    });

    test('removeLastOccurrence restores the previous status', () {
      final e = KosmosEngine(now: Clock().call);
      final r = e.create(ItemKind.routine, 'R', recurrence: EveryNDays(5));
      e.recordOccurrence(r.id);
      expect(e.routineStatus(r.id).due, isFalse);
      e.removeLastOccurrence(r.id);
      expect(e.routineStatus(r.id).due, isTrue);
      expect(() => e.removeLastOccurrence(r.id), throwsEngine);
    });

    test('routines with occurrences cannot be deleted', () {
      final e = KosmosEngine(now: Clock().call);
      final r = e.create(ItemKind.routine, 'R', recurrence: EveryNDays(5));
      e.recordOccurrence(r.id);
      expect(() => e.delete(r.id), throwsEngine);
    });

    test('setRecurrence is undoable and routine-only', () {
      final e = KosmosEngine(now: Clock().call);
      final r = e.create(ItemKind.routine, 'R', recurrence: EveryNDays(5));
      final t = e.create(ItemKind.task, 'T');
      expect(() => e.setRecurrence(t.id, EveryNDays(1)), throwsEngine);
      e.setRecurrence(r.id, Weekly({2}));
      expect(e.get(r.id).recurrence, isA<Weekly>());
      e.undo();
      expect(e.get(r.id).recurrence, isA<EveryNDays>());
    });
  });

  group('snapshot', () {
    test('routines and occurrences round trip', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final r = e.create(ItemKind.routine, 'R', recurrence: Weekly({1, 4}));
      e.recordOccurrence(r.id, note: 'ok');
      e.skipOccurrence(r.id);
      final text = jsonEncode(e.toJson());
      final back = KosmosEngine.fromJson(
          jsonDecode(text) as Map<String, dynamic>, now: c.call);
      expect(jsonEncode(back.toJson()), text);
      expect(back.occurrencesFor(r.id).length, 2);
    });

    test('orphan occurrence is rejected', () {
      final e = KosmosEngine(now: Clock().call);
      final r = e.create(ItemKind.routine, 'R', recurrence: EveryNDays(2));
      e.recordOccurrence(r.id);
      final j = jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>;
      ((j['occurrences'] as List).first as Map)['routineId'] = 'routine-99';
      expect(() => KosmosEngine.fromJson(j), throwsEngine);
    });
  });
}
