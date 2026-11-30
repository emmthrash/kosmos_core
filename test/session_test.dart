import 'dart:convert';

import 'package:kosmos_core/kosmos_core.dart';
import 'package:test/test.dart';

class Clock {
  DateTime t = DateTime.utc(2026, 11, 29, 9);
  DateTime call() => t;
  void adv(Duration d) => t = t.add(d);
}

Matcher get throwsEngine => throwsA(isA<EngineException>());

void main() {
  test('session lifecycle: duration, interruptions, notes', () {
    final c = Clock();
    final e = KosmosEngine(now: c.call);
    final t = e.create(ItemKind.task, 'Work on KOSMOS');
    expect(() => e.startSession(t.id), throwsEngine); // item not active yet
    e.start(t.id);
    final s = e.startSession(t.id, note: 'focus on engine');
    expect(e.openSession?.id, s.id);
    expect(() => e.startSession(t.id), throwsEngine); // one at a time
    c.adv(const Duration(minutes: 20));
    e.recordInterruption(note: 'phone call');
    c.adv(const Duration(minutes: 25));
    final done = e.stopSession(note: 'engine done');
    expect(done.duration, const Duration(minutes: 45));
    expect(done.interruptions, 1);
    expect(done.notes.map((n) => n.text),
        ['focus on engine', 'phone call', 'engine done']);
    expect(e.openSession, isNull);
    expect(e.timeSpent(t.id), const Duration(minutes: 45));
    expect(e.get(t.id).state.condition, Condition.active); // unchanged
    expect(() => e.stopSession(), throwsEngine);
  });

  test('timeSpent counts an open session up to asOf', () {
    final c = Clock();
    final e = KosmosEngine(now: c.call);
    final t = e.create(ItemKind.task, 'A');
    e.start(t.id);
    e.startSession(t.id);
    expect(e.timeSpent(t.id, asOf: c.t.add(const Duration(minutes: 10))),
        const Duration(minutes: 10));
  });

  test('notes validated; discard removes open session', () {
    final e = KosmosEngine(now: Clock().call);
    final t = e.create(ItemKind.task, 'A');
    e.start(t.id);
    e.startSession(t.id);
    expect(() => e.addSessionNote('   '), throwsEngine);
    e.addSessionNote('hello');
    e.discardOpenSession();
    expect(e.sessions, isEmpty);
  });

  test('cannot leave active while a session is open', () {
    final e = KosmosEngine(now: Clock().call);
    final t = e.create(ItemKind.task, 'A');
    e.start(t.id);
    e.startSession(t.id);
    expect(() => e.pause(t.id), throwsEngine);
    expect(() => e.complete(t.id), throwsEngine);
    expect(() => e.setCondition(t.id, Condition.blocked), throwsEngine);
    e.stopSession();
    e.pause(t.id); // fine now
  });

  test('undo is refused while it would break an open session', () {
    final e = KosmosEngine(now: Clock().call);
    final t = e.create(ItemKind.task, 'A');
    e.start(t.id);
    e.startSession(t.id);
    expect(() => e.undo(), throwsEngine);
    e.stopSession();
    e.undo(); // reverts start
    expect(e.get(t.id).state.condition, Condition.ready);
  });

  test('items with sessions cannot be deleted', () {
    final e = KosmosEngine(now: Clock().call);
    final t = e.create(ItemKind.task, 'A');
    e.start(t.id);
    e.startSession(t.id);
    e.stopSession();
    e.pause(t.id);
    expect(() => e.delete(t.id), throwsEngine);
  });

  test('snapshot keeps sessions, including an open one', () {
    final c = Clock();
    final e = KosmosEngine(now: c.call);
    final t = e.create(ItemKind.task, 'A');
    e.start(t.id);
    e.startSession(t.id, note: 'n');
    final text = jsonEncode(e.toJson());
    final r = KosmosEngine.fromJson(jsonDecode(text) as Map<String, dynamic>,
        now: c.call);
    expect(jsonEncode(r.toJson()), text);
    expect(r.openSession, isNotNull);
    r.stopSession();
    r.create(ItemKind.task, 'B');
    expect(r.find('task-3'), isNotNull); // id counter continued past session-2
  });

  test('snapshot with open session on a non-active item is rejected', () {
    final e = KosmosEngine(now: Clock().call);
    final t = e.create(ItemKind.task, 'A');
    e.start(t.id);
    e.startSession(t.id);
    final j = jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>;
    for (final i in j['items'] as List) {
      ((i as Map)['state'] as Map)['condition'] = 'ready';
    }
    expect(() => KosmosEngine.fromJson(j), throwsEngine);
  });
}
