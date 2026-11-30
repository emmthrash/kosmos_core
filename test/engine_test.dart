import 'dart:convert';

import 'package:kosmos_core/kosmos_core.dart';
import 'package:test/test.dart';

KosmosEngine mk() {
  var t = DateTime.utc(2026, 11, 29);
  return KosmosEngine(now: () {
    t = t.add(const Duration(minutes: 1));
    return t;
  });
}

Matcher get throwsEngine => throwsA(isA<EngineException>());

void main() {
  group('creation and structure', () {
    test('deterministic ids and empty validation', () {
      final e = mk();
      final m = e.create(ItemKind.mission, 'Electrical qualification');
      final p = e.create(ItemKind.project, 'Domestic installation', parentId: m.id);
      final t = e.create(ItemKind.task, 'Test continuity', parentId: p.id);
      expect([m.id, p.id, t.id], ['mission-1', 'project-2', 'task-3']);
      expect(e.validate(), isEmpty);
      expect(e.history.map((h) => h.seq), [1, 2, 3]);
    });

    test('hierarchy is optional: standalone task, project without mission', () {
      final e = mk();
      e.create(ItemKind.task, 'Buy electrical tape');
      final p = e.create(ItemKind.project, 'KOSMOS');
      e.create(ItemKind.task, 'Write tests', parentId: p.id);
      expect(e.validate(), isEmpty);
    });

    test('notes/ideas/areas cannot contain items; areaId must be an area', () {
      final e = mk();
      final note = e.create(ItemKind.note, 'Wiring colours');
      final area = e.create(ItemKind.area, 'University');
      expect(() => e.create(ItemKind.task, 'x', parentId: note.id), throwsEngine);
      expect(() => e.create(ItemKind.task, 'x', parentId: area.id), throwsEngine);
      expect(e.create(ItemKind.task, 'x', areaId: area.id).areaId, area.id);
      expect(() => e.create(ItemKind.task, 'y', areaId: note.id), throwsEngine);
    });

    test('empty title and missing refs rejected, no event recorded', () {
      final e = mk();
      expect(() => e.create(ItemKind.task, '  '), throwsEngine);
      expect(() => e.create(ItemKind.task, 'a', parentId: 'nope'), throwsEngine);
      expect(e.history, isEmpty);
    });

    test('reparent cycle refused', () {
      final e = mk();
      final a = e.create(ItemKind.project, 'A');
      final b = e.create(ItemKind.project, 'B', parentId: a.id);
      expect(() => e.edit(a.id, parentId: b.id), throwsEngine);
    });

    test('edit and clear fields', () {
      final e = mk();
      final t = e.create(ItemKind.task, 'A', why: 'because');
      e.edit(t.id, title: 'B', clearWhy: true);
      expect(e.get(t.id).title, 'B');
      expect(e.get(t.id).why, isNull);
    });
  });

  group('states and eligibility', () {
    test('start / pause cycle', () {
      final e = mk();
      final t = e.create(ItemKind.task, 'A');
      e.start(t.id);
      expect(e.get(t.id).state, const ItemState(Intention.pursuing, Condition.active));
      expect(() => e.start(t.id), throwsEngine);
      e.pause(t.id);
      expect(e.get(t.id).state.condition, Condition.ready);
      expect(() => e.pause(t.id), throwsEngine);
    });

    test('blocked high-priority item is not eligible', () {
      final e = mk();
      final t = e.create(ItemKind.mission, 'M');
      e.setCondition(t.id, Condition.blocked);
      final el = e.eligibility(t.id);
      expect(el.eligible, isFalse);
      expect(el.reasons.single, contains('blocked'));
      expect(() => e.start(t.id), throwsEngine);
    });

    test('dependency gates start; completing dependency unlocks', () {
      final e = mk();
      final a = e.create(ItemKind.task, 'A');
      final b = e.create(ItemKind.task, 'B', dependsOn: {a.id});
      expect(e.eligibility(b.id).reasons.single, contains('waiting on'));
      expect(() => e.start(b.id), throwsEngine);
      e.complete(a.id);
      expect(e.eligibility(b.id).eligible, isTrue);
      e.start(b.id);
    });

    test('dropped dependency never unlocks', () {
      final e = mk();
      final a = e.create(ItemKind.task, 'A');
      final b = e.create(ItemKind.task, 'B', dependsOn: {a.id});
      e.drop(a.id);
      expect(e.eligibility(b.id).reasons.single, contains('dropped'));
    });

    test('parked is not eligible; resume restores', () {
      final e = mk();
      final t = e.create(ItemKind.task, 'A');
      e.start(t.id);
      e.park(t.id);
      expect(e.get(t.id).state, const ItemState(Intention.parked, Condition.ready));
      expect(e.eligibility(t.id).eligible, isFalse);
      e.resume(t.id);
      expect(e.eligibility(t.id).eligible, isTrue);
    });

    test('complete and reopen', () {
      final e = mk();
      final t = e.create(ItemKind.task, 'A');
      e.complete(t.id);
      expect(e.get(t.id).state.intention, Intention.completed);
      e.resume(t.id);
      expect(e.get(t.id).state.intention, Intention.pursuing);
    });

    test('illegal moves surface as EngineException', () {
      final e = mk();
      final t = e.create(ItemKind.task, 'A');
      e.complete(t.id);
      expect(() => e.drop(t.id), throwsEngine);
      expect(() => e.setCondition(t.id, Condition.blocked), throwsEngine);
    });

    test('notes have no state', () {
      final e = mk();
      final n = e.create(ItemKind.note, 'N');
      expect(() => e.complete(n.id), throwsEngine);
      expect(e.eligibility(n.id).eligible, isFalse);
    });

    test('dependency cycles refused; self dependency refused', () {
      final e = mk();
      final a = e.create(ItemKind.task, 'A');
      final b = e.create(ItemKind.task, 'B', dependsOn: {a.id});
      final c = e.create(ItemKind.task, 'C', dependsOn: {b.id});
      expect(() => e.addDependency(a.id, c.id), throwsEngine);
      expect(() => e.addDependency(a.id, a.id), throwsEngine);
      e.removeDependency(c.id, b.id);
      e.addDependency(a.id, c.id); // now legal
      expect(e.validate(), isEmpty);
    });

    test('delete refused while referenced', () {
      final e = mk();
      final a = e.create(ItemKind.task, 'A');
      final b = e.create(ItemKind.task, 'B', dependsOn: {a.id});
      expect(() => e.delete(a.id), throwsEngine);
      e.delete(b.id);
      e.delete(a.id);
      expect(e.items, isEmpty);
    });
  });

  group('progress via engine', () {
    test('checklist flow; finishing steps does not complete the mission', () {
      final e = mk();
      final m = e.create(ItemKind.mission, 'Practice');
      e.addChecklistItem(m.id, 'Work area prepared');
      e.addChecklistItem(m.id, 'Tests performed');
      e.setChecklistDone(m.id, 's1', true);
      e.setChecklistDone(m.id, 's2', true);
      final cl = e.get(m.id).progress as ChecklistProgress;
      expect(cl.allDone, isTrue);
      expect(e.get(m.id).state.intention, Intention.pursuing);
      e.setChecklistDone(m.id, 's1', false); // reopen step
      expect((e.get(m.id).progress as ChecklistProgress).allDone, isFalse);
      expect(() => e.setChecklistDone(m.id, 'zzz', true), throwsEngine);
    });

    test('quantified flow with overachievement and retarget', () {
      final e = mk();
      final t = e.create(ItemKind.task, 'Maths problems');
      e.startQuantified(t.id, 100, unit: 'problems');
      e.recordQuantity(t.id, 37);
      expect(e.get(t.id).progress.summary, '37 / 100 problems');
      e.recordQuantity(t.id, 90);
      expect(e.get(t.id).progress.fraction, closeTo(1.27, 1e-9));
      e.recordQuantity(t.id, -17); // correction
      e.setTarget(t.id, 200);
      expect(e.get(t.id).progress.summary, '110 / 200 problems');
      expect(() => e.recordQuantity(t.id, -1000), throwsEngine);
    });

    test('wrong progress type rejected', () {
      final e = mk();
      final t = e.create(ItemKind.task, 'A');
      e.startQuantified(t.id, 10);
      expect(() => e.addChecklistItem(t.id, 'x'), throwsEngine);
      final u = e.create(ItemKind.task, 'B');
      expect(() => e.recordQuantity(u.id, 1), throwsEngine);
    });

    test('rollup: completed=1, dropped excluded, never auto-completes', () {
      final e = mk();
      final m = e.create(ItemKind.mission, 'M');
      final t1 = e.create(ItemKind.task, 'T1', parentId: m.id);
      final t2 = e.create(ItemKind.task, 'T2', parentId: m.id);
      expect(e.rollup(m.id), 0.0);
      e.complete(t1.id);
      expect(e.rollup(m.id), 0.5);
      e.drop(t2.id);
      expect(e.rollup(m.id), 1.0);
      expect(e.get(m.id).state.intention, Intention.pursuing);
    });

    test('rollup clamps an over-achieved child', () {
      final e = mk();
      final m = e.create(ItemKind.mission, 'M');
      final t1 = e.create(ItemKind.task, 'T1', parentId: m.id);
      e.create(ItemKind.task, 'T2', parentId: m.id);
      e.startQuantified(t1.id, 10);
      e.recordQuantity(t1.id, 30);
      expect(e.rollup(m.id), 0.5);
    });
  });

  group('history and undo', () {
    test('undo create removes item and records an undo event', () {
      final e = mk();
      e.create(ItemKind.task, 'A');
      e.undo();
      expect(e.find('task-1'), isNull);
      expect(e.history.length, 2);
      expect(e.history.last.type, EventType.undo);
      expect(e.history.last.undoes, 1);
    });

    test('undo is LIFO and restores exact previous item', () {
      final e = mk();
      final t = e.create(ItemKind.task, 'A');
      final before = jsonEncode(e.get(t.id).toJson());
      e.edit(t.id, title: 'B');
      e.complete(t.id);
      e.undo();
      expect(e.get(t.id).state.intention, Intention.pursuing);
      expect(e.get(t.id).title, 'B');
      e.undo();
      expect(jsonEncode(e.get(t.id).toJson()), before);
    });

    test('undo skips already-undone events', () {
      final e = mk();
      final a = e.create(ItemKind.task, 'A');
      final b = e.create(ItemKind.task, 'B');
      e.edit(b.id, title: 'B2');
      e.undo(); // reverts B2
      e.undo(); // reverts creation of B, not B2 again
      expect(e.find(b.id), isNull);
      expect(e.find(a.id), isNotNull);
    });

    test('undo delete restores item', () {
      final e = mk();
      final t = e.create(ItemKind.task, 'A');
      e.delete(t.id);
      e.undo();
      expect(e.find(t.id)?.title, 'A');
    });

    test('nothing to undo', () {
      expect(() => mk().undo(), throwsEngine);
      final e = mk();
      e.create(ItemKind.task, 'A');
      e.undo();
      expect(() => e.undo(), throwsEngine);
    });

    test('history records state changes with before/after', () {
      final e = mk();
      final t = e.create(ItemKind.task, 'A');
      e.start(t.id);
      final ev = e.history.last;
      expect(ev.type, EventType.conditionChanged);
      expect((ev.before!['state'] as Map)['condition'], 'ready');
      expect((ev.after!['state'] as Map)['condition'], 'active');
    });
  });

  group('snapshot', () {
    test('round trip through JSON text preserves everything', () {
      final e = mk();
      final m = e.create(ItemKind.mission, 'M', why: 'matters');
      final t = e.create(ItemKind.task, 'T', parentId: m.id);
      e.addChecklistItem(t.id, 'step');
      e.start(t.id);
      e.undo();
      final text = jsonEncode(e.toJson());
      final r = KosmosEngine.fromJson(jsonDecode(text) as Map<String, dynamic>);
      expect(jsonEncode(r.toJson()), text);
      expect(r.validate(), isEmpty);
      r.create(ItemKind.task, 'next'); // ids continue
      expect(r.find('task-3'), isNotNull);
    });

    test('corrupt snapshots are rejected, not half-loaded', () {
      final e = mk();
      final a = e.create(ItemKind.task, 'A');
      e.create(ItemKind.task, 'B', dependsOn: {a.id});
      final j = jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>;

      final dangling = jsonDecode(jsonEncode(j)) as Map<String, dynamic>;
      (dangling['items'] as List).removeWhere((i) => (i as Map)['id'] == 'task-1');
      expect(() => KosmosEngine.fromJson(dangling), throwsEngine);

      final gap = jsonDecode(jsonEncode(j)) as Map<String, dynamic>;
      (gap['events'] as List).removeAt(0);
      expect(() => KosmosEngine.fromJson(gap), throwsEngine);

      final schema = jsonDecode(jsonEncode(j)) as Map<String, dynamic>;
      schema['schema'] = 99;
      expect(() => KosmosEngine.fromJson(schema), throwsEngine);
    });

    test('dependency cycle in a snapshot is detected', () {
      final e = mk();
      final a = e.create(ItemKind.task, 'A');
      final b = e.create(ItemKind.task, 'B', dependsOn: {a.id});
      final j = jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>;
      for (final i in j['items'] as List) {
        if ((i as Map)['id'] == a.id) i['dependsOn'] = [b.id];
      }
      expect(() => KosmosEngine.fromJson(j), throwsEngine);
    });
  });
}
