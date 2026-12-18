import 'dart:convert';

import 'package:kosmos_core/kosmos_core.dart';
import 'package:test/test.dart';

/// 2026-11-29 is a Sunday.
class Clock {
  DateTime t = DateTime.utc(2026, 11, 29, 9);
  DateTime call() => t;
  void adv(int days) => t = t.add(Duration(days: days));
}

KairosContext ctx(Clock c, {int? avail, Set<String>? tags, Energy? energy}) =>
    KairosContext(
        now: c.t, availableMinutes: avail, available: tags, energy: energy);

Matcher get throwsEngine => throwsA(isA<EngineException>());

void main() {
  const metis = Metis();

  group('planning fields', () {
    test('validation', () {
      final e = KosmosEngine(now: Clock().call);
      expect(() => e.create(ItemKind.task, 'a', importance: 0), throwsEngine);
      expect(() => e.create(ItemKind.task, 'a', importance: 6), throwsEngine);
      expect(() => e.create(ItemKind.task, 'a', effortMinutes: 0), throwsEngine);
      expect(() => e.create(ItemKind.task, 'a', requires: {' '}), throwsEngine);
      expect(e.history, isEmpty);
    });

    test('edit, clear and JSON round trip', () {
      final e = KosmosEngine(now: Clock().call);
      final t = e.create(ItemKind.task, 'a',
          importance: 4, effortMinutes: 30, requires: {'laptop', 'internet'});
      e.edit(t.id, importance: 2, requires: {'workshop'});
      expect(e.get(t.id).importance, 2);
      expect(e.get(t.id).requires, {'workshop'});
      e.edit(t.id, clearImportance: true, clearEffort: true);
      expect(e.get(t.id).importance, isNull);
      expect(e.get(t.id).effortMinutes, isNull);
      final text = jsonEncode(e.toJson());
      final back = KosmosEngine.fromJson(jsonDecode(text) as Map<String, dynamic>);
      expect(jsonEncode(back.toJson()), text);
    });
  });

  group('candidates and exclusions', () {
    test('blocked mission is never an executable suggestion', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final m = e.create(ItemKind.mission, 'Electrical qualification', importance: 5);
      e.setCondition(m.id, Condition.blocked);
      final s = metis.recommend(e, ctx(c));
      expect(s.ranked, isEmpty);
      expect(s.excluded.single.itemId, m.id);
      expect(s.excluded.single.reasons.single, 'condition is blocked');
    });

    test('a mission with open children is not itself suggested; children are', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final m = e.create(ItemKind.mission, 'Qualification', importance: 4);
      final t = e.create(ItemKind.task, 'Test continuity', parentId: m.id);
      final s = metis.recommend(e, ctx(c));
      expect(s.ranked.single.itemId, t.id);
      expect(s.ranked.single.factors[FactorKind.importance]!.reason,
          'importance 4/5 (from "Qualification")');
      expect(s.excluded, isEmpty);
    });

    test('directions, parked, completed and dropped never appear', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      e.create(ItemKind.direction, 'Become an engineer');
      e.park(e.create(ItemKind.task, 'p').id);
      e.complete(e.create(ItemKind.task, 'c').id);
      e.drop(e.create(ItemKind.task, 'd').id);
      final s = metis.recommend(e, ctx(c));
      expect(s.ranked, isEmpty);
      expect(s.excluded, isEmpty);
    });

    test('unmet dependency is explained, not silently hidden', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final a = e.create(ItemKind.task, 'A');
      final b = e.create(ItemKind.task, 'B', dependsOn: {a.id});
      final s = metis.recommend(e, ctx(c));
      expect(s.ranked.single.itemId, a.id);
      expect(s.excluded.single.itemId, b.id);
      expect(s.excluded.single.reasons.single, contains('waiting on "A"'));
    });
  });

  group('ordering uses separate factors, not one dominant signal', () {
    test('a trivial task does not outrank a significant one', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      e.create(ItemKind.task, 'Tidy desk', importance: 1, effortMinutes: 5);
      final big = e.create(ItemKind.task, 'Write thesis chapter',
          importance: 5, effortMinutes: 120);
      final s = metis.recommend(e, ctx(c));
      expect(s.ranked.first.itemId, big.id);
    });

    test('an overdue minor task can lose to an important task that unlocks others', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final minor = e.create(ItemKind.task, 'Minor chore',
          importance: 2, deadline: DateTime.utc(2026, 11, 20));
      final key = e.create(ItemKind.task, 'Key step', importance: 5);
      for (final n in ['D1', 'D2', 'D3']) {
        e.create(ItemKind.task, n, dependsOn: {key.id});
      }
      final s = metis.recommend(e, ctx(c));
      expect(s.ranked.map((r) => r.itemId).toList(), [key.id, minor.id]);
      expect(s.ranked[1].why, ['overdue by 9 day(s)']);
      expect(s.ranked[0].why.first, 'importance 5/5');
      expect(s.ranked[0].why[1], startsWith('unlocks 3 item(s)'));
    });

    test('a nearer deadline ranks first when all else is equal', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      e.create(ItemKind.task, 'Whenever');
      final soon = e.create(ItemKind.task, 'Soon', deadline: DateTime.utc(2026, 11, 30));
      final s = metis.recommend(e, ctx(c));
      expect(s.ranked.first.itemId, soon.id);
      expect(s.ranked.first.factors[FactorKind.urgency]!.reason,
          'due in 1 day(s) (2026-11-30)');
    });

    test('risk follows transitive dependents deadlines', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final b = e.create(ItemKind.task, 'B');
      final cc = e.create(ItemKind.task, 'C',
          dependsOn: {b.id}, deadline: DateTime.utc(2026, 12, 1));
      e.create(ItemKind.task, 'D', dependsOn: {cc.id});
      final s = metis.recommend(e, ctx(c));
      final f = s.ranked.first.factors[FactorKind.risk]!;
      expect(s.ranked.first.itemId, b.id);
      expect(f.level, Level.medium);
      expect(f.reason, 'delays "C" due in 2 day(s)');
    });

    test('neglect grows with days of inactivity', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final old = e.create(ItemKind.task, 'Old');
      c.adv(20);
      e.create(ItemKind.task, 'Fresh');
      final s = metis.recommend(e, ctx(c));
      expect(s.ranked.first.itemId, old.id);
      expect(s.ranked.first.factors[FactorKind.neglect]!.reason,
          'no activity for 20 days');
      expect(s.ranked.last.factors[FactorKind.neglect]!.level, Level.none);
    });

    test('future-dated restored activity does not create momentum', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);

      final task = e.create(ItemKind.task, 'Old task');
      e.start(task.id);
      e.startSession(task.id);
      e.stopSession();
      e.pause(task.id);

      final routine = e.create(
        ItemKind.routine,
        'Old routine',
        recurrence: EveryNDays(1),
      );
      e.recordOccurrence(routine.id);

      c.adv(20);

      final snapshot =
          jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>;

      final sessions = snapshot['sessions'] as List;
      (sessions.single as Map)['endedAt'] =
          c.t.add(const Duration(days: 1)).toIso8601String();

      final occurrences = snapshot['occurrences'] as List;
      (occurrences.single as Map)['at'] =
          c.t.add(const Duration(days: 1)).toIso8601String();

      final restored = KosmosEngine.fromJson(snapshot, now: c.call);
      final suggestions = metis.recommend(restored, ctx(c));

      final taskFactors = suggestions.ranked
          .singleWhere((r) => r.itemId == task.id)
          .factors;
      final routineFactors = suggestions.ranked
          .singleWhere((r) => r.itemId == routine.id)
          .factors;

      expect(taskFactors[FactorKind.momentum]!.level, Level.none);
      expect(taskFactors[FactorKind.neglect]!.level, Level.high);

      expect(routineFactors[FactorKind.momentum]!.level, Level.none);
      expect(routineFactors[FactorKind.neglect]!.level, Level.high);
    });

    test('an active item carries momentum', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      e.create(ItemKind.task, 'Idle');
      final a = e.create(ItemKind.task, 'Active');
      e.start(a.id);
      final s = metis.recommend(e, ctx(c));
      expect(s.ranked.first.itemId, a.id);
      expect(s.ranked.first.factors[FactorKind.momentum]!.level, Level.high);
    });
  });

  group('KAIROS context', () {
    test('required context excludes only when availability is known', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final t = e.create(ItemKind.task, 'Wire socket', requires: {'workshop'});

      var s = metis.recommend(e, ctx(c, tags: {'laptop'}));
      expect(s.ranked, isEmpty);
      expect(s.excluded.single.reasons.single, 'needs workshop (not available now)');

      s = metis.recommend(e, ctx(c, tags: {'workshop'}));
      expect(s.ranked.single.itemId, t.id);
      expect(s.ranked.single.factors[FactorKind.contextFit]!.reason, 'you have workshop');

      s = metis.recommend(e, ctx(c)); // availability unknown: do not exclude
      expect(s.ranked.single.itemId, t.id);
    });

    test('available time favours work that fits it', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      e.create(ItemKind.task, 'Long', effortMinutes: 120);
      final short = e.create(ItemKind.task, 'Short', effortMinutes: 10);
      final s = metis.recommend(e, ctx(c, avail: 15));
      expect(s.ranked.first.itemId, short.id);
      expect(s.ranked.last.factors[FactorKind.contextFit]!.reason,
          'needs about 120 min; only 15 available');
      expect(s.ranked.length, 2); // too long is a poor fit, not an exclusion
    });

    test('low energy lowers the fit of demanding work; energy is user-supplied', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      e.create(ItemKind.task, 'Deep work', effortMinutes: 90);
      var f = metis.recommend(e, ctx(c, avail: 120)).ranked.single
          .factors[FactorKind.contextFit]!;
      expect(f.level, Level.critical);
      f = metis.recommend(e, ctx(c, avail: 120, energy: Energy.low)).ranked.single
          .factors[FactorKind.contextFit]!;
      expect(f.level, Level.high);
      expect(f.reason, contains('demanding while energy is low'));
    });
  });

  group('user decisions', () {
    test('reject hides until the date; accept does not hide', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final t = e.create(ItemKind.task, 'T');
      e.decide(t.id, DecisionKind.rejected, note: 'not today');
      var s = metis.recommend(e, ctx(c));
      expect(s.ranked, isEmpty);
      expect(s.excluded.single.reasons.single, 'you rejected this until 2026-11-30');
      c.adv(2);
      s = metis.recommend(e, ctx(c));
      expect(s.ranked.single.itemId, t.id);
      e.decide(t.id, DecisionKind.accepted);
      expect(metis.recommend(e, ctx(c)).ranked.single.itemId, t.id);
      expect(e.latestDecision(t.id)!.kind, DecisionKind.accepted);
    });

    test('defer with explicit date; invalid decisions refused', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final t = e.create(ItemKind.task, 'T');
      e.decide(t.id, DecisionKind.deferred, until: DateTime.utc(2026, 12, 3));
      final s = metis.recommend(e, ctx(c));
      expect(s.excluded.single.reasons.single, 'you deferred this until 2026-12-03');
      expect(() => e.decide(t.id, DecisionKind.deferred, until: c.t), throwsEngine);
      expect(() => e.decide('nope', DecisionKind.accepted), throwsEngine);
    });

    test('latest decision wins when timestamps are identical', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final t = e.create(ItemKind.task, 'T');

      for (var i = 0; i < 9; i++) {
        e.decide(t.id, DecisionKind.deferred);
      }
      final accepted = e.decide(t.id, DecisionKind.accepted);

      expect(e.latestDecision(t.id)!.id, accepted.id);
      expect(e.latestDecision(t.id)!.kind, DecisionKind.accepted);
      expect(e.decisions.last.id, accepted.id);
      expect(metis.recommend(e, ctx(c)).ranked.single.itemId, t.id);

      final snapshot = jsonEncode(e.toJson());
      final restored = KosmosEngine.fromJson(
        jsonDecode(snapshot) as Map<String, dynamic>,
        now: c.call,
      );

      expect(restored.latestDecision(t.id)!.id, accepted.id);
      expect(restored.latestDecision(t.id)!.kind, DecisionKind.accepted);
      expect(restored.decisions.last.id, accepted.id);
      expect(
        metis.recommend(restored, ctx(c)).ranked.single.itemId,
        t.id,
      );
    });

    test('decisions survive a snapshot round trip', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final t = e.create(ItemKind.task, 'T');
      e.decide(t.id, DecisionKind.deferred);
      final text = jsonEncode(e.toJson());
      final back = KosmosEngine.fromJson(jsonDecode(text) as Map<String, dynamic>,
          now: c.call);
      expect(jsonEncode(back.toJson()), text);
      expect(back.decisions.length, 1);
    });
  });

  group('routines in suggestions', () {
    test('not-due routines are explained; due ones show urgency', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final r = e.create(ItemKind.routine, 'Practise', recurrence: EveryNDays(3));
      e.recordOccurrence(r.id);
      var s = metis.recommend(e, ctx(c));
      expect(s.excluded.single.reasons.single, 'not due until 2026-12-02');
      c.adv(3);
      s = metis.recommend(e, ctx(c));
      expect(s.ranked.single.factors[FactorKind.urgency]!.reason, 'routine is due');
    });

    test('future-dated restored occurrence does not advance due date', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      final routine = e.create(
        ItemKind.routine,
        'Practise',
        recurrence: EveryNDays(3),
      );
      e.recordOccurrence(routine.id);

      c.adv(20);

      final snapshot =
          jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>;
      final occurrences = snapshot['occurrences'] as List;
      (occurrences.single as Map)['at'] =
          c.t.add(const Duration(days: 1)).toIso8601String();

      final restored = KosmosEngine.fromJson(snapshot, now: c.call);
      final status = restored.routineStatus(routine.id, asOf: c.t);

      expect(status.lastHandledAt, isNull);
      expect(status.due, isTrue);
      expect(status.dueOn, DateTime.utc(2026, 11, 29));
    });
  });

  group('contract', () {
    test('deterministic, ranked 1..n, limited, and read-only', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      for (var i = 1; i <= 7; i++) {
        e.create(ItemKind.task, 'T$i', importance: (i % 5) + 1);
      }
      final before = e.history.length;
      final a = metis.recommend(e, ctx(c), limit: 3);
      final b = metis.recommend(e, ctx(c), limit: 3);
      expect(a.ranked.map((r) => r.rank).toList(), [1, 2, 3]);
      expect(a.totalCandidates, 7);
      expect(a.ranked.map((r) => r.details()).toList(),
          b.ranked.map((r) => r.details()).toList());
      expect(e.history.length, before);
    });

    test('every candidate exposes every factor with a reason', () {
      final c = Clock();
      final e = KosmosEngine(now: c.call);
      e.create(ItemKind.task, 'T');
      final r = metis.recommend(e, ctx(c)).ranked.single;
      expect(r.factors.keys.toSet(), FactorKind.values.toSet());
      expect(r.factors.values.every((f) => f.reason.isNotEmpty), isTrue);
      expect(r.why, ['ready and available; no strong pressure either way']);
    });
  });
}
