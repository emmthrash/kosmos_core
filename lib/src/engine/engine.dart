/// Deterministic KOSMOS core engine. No I/O, no randomness, injected clock.
/// Every mutation goes through [_mutate]/[_apply] so it is validated,
/// recorded as an event, and undoable.
library;

import 'dart:convert';

import '../domain/decision.dart';
import '../domain/entities.dart';
import '../domain/events.dart';
import '../domain/progress.dart';
import '../domain/routine.dart';
import '../domain/session.dart';
import '../domain/state.dart';

class EngineException implements Exception {
  final String message;
  EngineException(this.message);
  @override
  String toString() => 'EngineException: $message';
}

class Eligibility {
  final bool eligible;
  final List<String> reasons; // why NOT eligible; empty when eligible
  const Eligibility(this.eligible, this.reasons);
}

class Issue {
  final String itemId;
  final String message;
  const Issue(this.itemId, this.message);
  @override
  String toString() => '$itemId: $message';
}

class KosmosEngine {
  static const int schemaVersion = 1;
  static const Set<ItemKind> _containerKinds = {
    ItemKind.direction,
    ItemKind.mission,
    ItemKind.project,
    ItemKind.task,
  };

  final DateTime Function() _now;
  final Map<String, Item> _items = {};
  final List<DomainEvent> _events = [];
  final Map<String, Session> _sessions = {};
  final Map<String, Occurrence> _occurrences = {};
  final Map<String, Decision> _decisions = {};
  int _nextId = 1;

  KosmosEngine({DateTime Function()? now})
      : _now = now ?? (() => DateTime.now().toUtc());

  // ---------------------------------------------------------------- queries

  List<Item> get items {
    final l = _items.values.toList();
    l.sort((a, b) {
      final c = a.createdAt.compareTo(b.createdAt);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return List.unmodifiable(l);
  }

  List<DomainEvent> get history => List.unmodifiable(_events);

  Item? find(String id) => _items[id];

  Item get(String id) {
    final it = _items[id];
    if (it == null) throw EngineException('no item $id');
    return it;
  }

  List<Item> childrenOf(String id) =>
      items.where((i) => i.parentId == id).toList();

  /// Can this be pursued right now? Derived, never stored: a dependency that
  /// is not complete explains *why not* without rewriting the item's state.
  Eligibility eligibility(String id, {DateTime? asOf}) {
    final it = get(id);
    final reasons = <String>[];
    if (!kindHasState(it.kind)) {
      reasons.add('${it.kind.name} is not actionable');
    } else {
      if (it.state.intention != Intention.pursuing) {
        reasons.add('intention is ${it.state.intention.name}');
      }
      switch (it.state.condition) {
        case Condition.blocked:
          reasons.add('condition is blocked');
        case Condition.waiting:
          reasons.add('condition is waiting');
        case Condition.unavailable:
          reasons.add('condition is unavailable');
        case Condition.ready:
        case Condition.active:
          break;
      }
      final deps = it.dependsOn.toList()..sort();
      for (final d in deps) {
        final dep = _items[d];
        if (dep == null) {
          reasons.add('missing dependency $d');
        } else if (dep.state.intention == Intention.dropped) {
          reasons.add('dependency "${dep.title}" ($d) was dropped');
        } else if (dep.state.intention != Intention.completed) {
          reasons.add('waiting on "${dep.title}" ($d)');
        }
      }
      if (it.kind == ItemKind.routine) {
        final st = routineStatus(id, asOf: asOf);
        if (!st.due) reasons.add('not due until ${_ymd(st.dueOn)}');
      }
    }
    return Eligibility(reasons.isEmpty, reasons);
  }

  /// Mission/project-level progress in [0,1] (children clamp at 1 so one
  /// over-achieved child cannot mask neglected ones). Dropped children are
  /// excluded; completed children count as 1. With no children, returns the
  /// item's own fraction (unclamped, may be null). Never changes intention.
  double? rollup(String id) => _rollup(id, <String>{});

  double? _rollup(String id, Set<String> seen) {
    final it = get(id);
    if (!seen.add(id)) return null; // cycle guard
    final kids = childrenOf(id)
        .where((c) =>
            kindHasState(c.kind) && c.state.intention != Intention.dropped)
        .toList();
    if (kids.isEmpty) return it.progress.fraction;
    var sum = 0.0;
    for (final k in kids) {
      if (k.state.intention == Intention.completed) {
        sum += 1.0;
      } else {
        final f = _rollup(k.id, seen) ?? 0.0;
        sum += f.clamp(0.0, 1.0).toDouble();
      }
    }
    return sum / kids.length;
  }

  // --------------------------------------------------------------- commands

  Item create(
    ItemKind kind,
    String title, {
    String? why,
    String? body,
    String? parentId,
    String? areaId,
    Set<String> dependsOn = const {},
    DateTime? deadline,
    Progress progress = const NoProgress(),
    Recurrence? recurrence,
    int? importance,
    int? effortMinutes,
    Set<String> requires = const {},
  }) {
    _checkParent(parentId);
    _checkArea(areaId);
    for (final d in dependsOn) {
      _requireDependable(d);
    }
    final now = _now();
    final id = '${kind.name}-$_nextId';
    final item = _guard(() => Item(
          id: id,
          kind: kind,
          title: title,
          why: why,
          body: body,
          parentId: parentId,
          areaId: areaId,
          dependsOn: dependsOn,
          progress: progress,
          createdAt: now,
          deadline: deadline,
          recurrence: recurrence,
          importance: importance,
          effortMinutes: effortMinutes,
          requires: requires,
        ));
    _nextId++;
    _apply(EventType.created, id, null, item, now);
    return item;
  }

  Item edit(
    String id, {
    String? title,
    String? why,
    bool clearWhy = false,
    String? body,
    bool clearBody = false,
    String? parentId,
    bool clearParent = false,
    String? areaId,
    bool clearArea = false,
    DateTime? deadline,
    bool clearDeadline = false,
    int? importance,
    bool clearImportance = false,
    int? effortMinutes,
    bool clearEffort = false,
    Set<String>? requires,
  }) =>
      _mutate(EventType.edited, id, (cur, now) {
        if (parentId != null && !clearParent) _checkParent(parentId, selfId: id);
        if (areaId != null && !clearArea) _checkArea(areaId);
        return _guard(() => cur.copyWith(
              title: title,
              why: why,
              clearWhy: clearWhy,
              body: body,
              clearBody: clearBody,
              parentId: parentId,
              clearParent: clearParent,
              areaId: areaId,
              clearArea: clearArea,
              deadline: deadline,
              clearDeadline: clearDeadline,
              importance: importance,
              clearImportance: clearImportance,
              effortMinutes: effortMinutes,
              clearEffort: clearEffort,
              requires: requires,
              updatedAt: now,
            ));
      });

  Item setIntention(String id, Intention to) =>
      _mutate(EventType.intentionChanged, id, (cur, now) {
        _requireStateful(cur);
        return cur.copyWith(
            state: _guard(() => cur.state.withIntention(to)), updatedAt: now);
      });

  Item complete(String id) => setIntention(id, Intention.completed);
  Item park(String id) => setIntention(id, Intention.parked);
  Item drop(String id) => setIntention(id, Intention.dropped);

  /// Reopen a completed item, or resume a parked/dropped one.
  Item resume(String id) => setIntention(id, Intention.pursuing);

  Item setCondition(String id, Condition to) =>
      _mutate(EventType.conditionChanged, id, (cur, now) {
        _requireStateful(cur);
        return cur.copyWith(
            state: _guard(() => cur.state.withCondition(to)), updatedAt: now);
      });

  Item start(String id) {
    final e = eligibility(id);
    if (!e.eligible) {
      throw EngineException('cannot start $id: ${e.reasons.join('; ')}');
    }
    return _mutate(EventType.conditionChanged, id, (cur, now) {
      if (cur.state.condition == Condition.active) {
        throw EngineException('$id is already active');
      }
      return cur.copyWith(
          state: cur.state.withCondition(Condition.active), updatedAt: now);
    });
  }

  Item pause(String id) =>
      _mutate(EventType.conditionChanged, id, (cur, now) {
        if (cur.state.condition != Condition.active) {
          throw EngineException('$id is not active');
        }
        return cur.copyWith(
            state: cur.state.withCondition(Condition.ready), updatedAt: now);
      });

  Item addDependency(String id, String onId) =>
      _mutate(EventType.dependencyChanged, id, (cur, now) {
        _requireStateful(cur);
        if (id == onId) throw EngineException('item cannot depend on itself');
        _requireDependable(onId);
        if (cur.dependsOn.contains(onId)) {
          throw EngineException('$id already depends on $onId');
        }
        if (_reaches(onId, id)) {
          throw EngineException('dependency $id -> $onId would create a cycle');
        }
        return cur.copyWith(dependsOn: {...cur.dependsOn, onId}, updatedAt: now);
      });

  Item removeDependency(String id, String onId) =>
      _mutate(EventType.dependencyChanged, id, (cur, now) {
        if (!cur.dependsOn.contains(onId)) {
          throw EngineException('$id does not depend on $onId');
        }
        return cur.copyWith(
            dependsOn: cur.dependsOn.where((d) => d != onId).toSet(),
            updatedAt: now);
      });

  /// Refused while other items reference this one as parent or dependency.
  void delete(String id) {
    final cur = get(id);
    if (_occurrences.values.any((o) => o.routineId == id)) {
      throw EngineException('cannot delete $id: it has occurrences; drop it instead');
    }
    if (sessionsFor(id).isNotEmpty) {
      throw EngineException('cannot delete $id: it has sessions; drop it instead');
    }
    final refs = <String>[
      for (final i in items)
        if (i.parentId == id || i.dependsOn.contains(id) || i.areaId == id) i.id
    ];
    if (refs.isNotEmpty) {
      throw EngineException('cannot delete $id: referenced by ${refs.join(', ')}');
    }
    _apply(EventType.deleted, id, cur, null, _now());
  }

  // --------------------------------------------------------------- progress

  Item setProgress(String id, Progress p) =>
      _mutate(EventType.progressChanged, id, (cur, now) {
        _requireStateful(cur);
        return cur.copyWith(progress: p, updatedAt: now);
      });

  Item addChecklistItem(String id, String text) =>
      _mutate(EventType.progressChanged, id, (cur, now) {
        _requireStateful(cur);
        final cl = _checklistOf(cur);
        final used = cl.items.map((i) => i.id).toSet();
        var n = cl.items.length + 1;
        while (used.contains('s$n')) {
          n++;
        }
        final next = _guard(() => cl.add(ChecklistItem(id: 's$n', text: text)));
        return cur.copyWith(progress: next, updatedAt: now);
      });

  Item setChecklistDone(String id, String stepId, bool done) =>
      _mutate(EventType.progressChanged, id, (cur, now) {
        final cl = _checklistOf(cur);
        return cur.copyWith(
            progress: _guard(() => cl.setDone(stepId, done)), updatedAt: now);
      });

  Item startQuantified(String id, double target, {String unit = ''}) =>
      setProgress(id, _guard(() =>
          QuantifiedProgress(current: 0, target: target, unit: unit)));

  /// Negative delta corrects an over-count. History keeps every change.
  Item recordQuantity(String id, double delta) =>
      _mutate(EventType.progressChanged, id, (cur, now) {
        final q = _quantifiedOf(cur);
        return cur.copyWith(
            progress: _guard(() => q.record(delta)), updatedAt: now);
      });

  Item setTarget(String id, double target) =>
      _mutate(EventType.progressChanged, id, (cur, now) {
        final q = _quantifiedOf(cur);
        return cur.copyWith(
            progress: _guard(() => q.withTarget(target)), updatedAt: now);
      });

  // ------------------------------------------------------------------- undo

  /// Reverses the most recent event that has not been undone. Undo events
  /// are themselves recorded (history is never rewritten) and are not
  /// undoable. Refuses if the current item no longer matches the event.
  DomainEvent undo() {
    final undone = {
      for (final e in _events)
        if (e.undoes != null) e.undoes!
    };
    final target = _events.lastWhere(
      (e) => e.type != EventType.undo && !undone.contains(e.seq),
      orElse: () => throw EngineException('nothing to undo'),
    );
    final current = _items[target.itemId]?.toJson();
    if (!_same(current, target.after)) {
      throw EngineException(
          'cannot undo event ${target.seq}: item ${target.itemId} changed since');
    }
    final Item? restored =
        target.before == null ? null : Item.fromJson(target.before!);
    final open = openSession;
    if (open != null &&
        open.itemId == target.itemId &&
        (restored == null || restored.state.condition != Condition.active)) {
      throw EngineException(
          'stop session ${open.id} before undoing this change');
    }
    final at = _now();
    return _apply(EventType.undo, target.itemId, current == null ? null : Item.fromJson(current),
        restored, at,
        undoes: target.seq);
  }

  // --------------------------------------------------------------- sessions

  List<Session> get sessions {
    final l = _sessions.values.toList();
    l.sort((a, b) {
      final c = a.startedAt.compareTo(b.startedAt);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return List.unmodifiable(l);
  }

  Session? get openSession {
    for (final s in sessions) {
      if (s.isOpen) return s;
    }
    return null;
  }

  List<Session> sessionsFor(String itemId) =>
      sessions.where((s) => s.itemId == itemId).toList();

  /// Total session time on an item; an open session counts up to [asOf].
  Duration timeSpent(String itemId, {DateTime? asOf}) {
    final at = asOf ?? _now();
    var total = Duration.zero;
    for (final s in sessionsFor(itemId)) {
      total += (s.endedAt ?? at).difference(s.startedAt);
    }
    return total;
  }

  /// The item must already be active (call [start] first). One open session
  /// at a time. Stopping a session does not change the item's condition.
  Session startSession(String itemId, {String? note}) {
    final it = get(itemId);
    _requireStateful(it);
    if (it.state.condition != Condition.active) {
      throw EngineException('start $itemId before opening a session on it');
    }
    final open = openSession;
    if (open != null) throw EngineException('session ${open.id} is already open');
    final now = _now();
    final id = 'session-$_nextId';
    final text = note?.trim() ?? '';
    final s = Session(
      id: id,
      itemId: itemId,
      startedAt: now,
      notes: [if (text.isNotEmpty) SessionNote(at: now, text: text)],
    );
    _nextId++;
    _sessions[id] = s;
    return s;
  }

  Session stopSession({String? note}) {
    final open = _requireOpenSession();
    final now = _now();
    final text = note?.trim() ?? '';
    final closed = _guard(() => open.copyWith(
          endedAt: now,
          notes: [...open.notes, if (text.isNotEmpty) SessionNote(at: now, text: text)],
        ));
    _sessions[open.id] = closed;
    return closed;
  }

  Session recordInterruption({String? note}) {
    final open = _requireOpenSession();
    final now = _now();
    final text = note?.trim() ?? '';
    final next = open.copyWith(
      interruptions: open.interruptions + 1,
      notes: [...open.notes, if (text.isNotEmpty) SessionNote(at: now, text: text)],
    );
    _sessions[open.id] = next;
    return next;
  }

  Session addSessionNote(String text) {
    final open = _requireOpenSession();
    final t = text.trim();
    if (t.isEmpty) throw EngineException('note must not be empty');
    final next =
        open.copyWith(notes: [...open.notes, SessionNote(at: _now(), text: t)]);
    _sessions[open.id] = next;
    return next;
  }

  /// Remove the open session (e.g. started by mistake).
  void discardOpenSession() {
    final open = _requireOpenSession();
    _sessions.remove(open.id);
  }

  Session _requireOpenSession() {
    final open = openSession;
    if (open == null) throw EngineException('no open session');
    return open;
  }

  // ---------------------------------------------------------------- routines

  List<Occurrence> occurrencesFor(String routineId) {
    final l = _occurrences.values.where((o) => o.routineId == routineId).toList();
    l.sort((a, b) {
      final c = a.at.compareTo(b.at);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return List.unmodifiable(l);
  }

  Item setRecurrence(String id, Recurrence r) =>
      _mutate(EventType.edited, id, (cur, now) {
        if (cur.kind != ItemKind.routine) {
          throw EngineException('only routines recur');
        }
        return cur.copyWith(recurrence: r, updatedAt: now);
      });

  /// Record that the routine was done. The routine itself stays pursuing.
  Occurrence recordOccurrence(String routineId, {String? note, DateTime? at}) =>
      _addOccurrence(routineId, skipped: false, note: note, at: at);

  /// Deliberately skip this round (counts as handled, not as done).
  Occurrence skipOccurrence(String routineId, {String? note, DateTime? at}) =>
      _addOccurrence(routineId, skipped: true, note: note, at: at);

  /// Remove the latest occurrence (e.g. checked off by mistake).
  Occurrence removeLastOccurrence(String routineId) {
    final occ = occurrencesFor(routineId);
    if (occ.isEmpty) throw EngineException('$routineId has no occurrences');
    _occurrences.remove(occ.last.id);
    return occ.last;
  }

  /// Derived status. [asOf] defaults to the engine clock.
  RoutineStatus routineStatus(String id, {DateTime? asOf}) {
    final it = get(id);
    final r = it.recurrence;
    if (it.kind != ItemKind.routine || r == null) {
      throw EngineException('$id is not a routine');
    }
    final now = (asOf ?? _now()).toUtc();
    final today = _day(now);
    final handled = occurrencesFor(id)
        .where((o) => !o.at.toUtc().isAfter(now))
        .toList();
    final last = handled.isEmpty ? null : handled.last.at;
    final DateTime dueOn = switch (r) {
      EveryNDays(days: final n) =>
        last == null ? _day(it.createdAt) : _day(last).add(Duration(days: n)),
      Weekly(weekdays: final w) => _nextScheduled(
          last == null
              ? _day(it.createdAt).subtract(const Duration(days: 1))
              : _day(last),
          w),
    };
    final due = !today.isBefore(dueOn);
    final lateBy = due ? today.difference(dueOn).inDays - r.graceDays : 0;
    return RoutineStatus(
      lastHandledAt: last,
      dueOn: dueOn,
      due: due,
      daysUntilDue: due ? 0 : dueOn.difference(today).inDays,
      daysOverdue: lateBy < 0 ? 0 : lateBy,
    );
  }

  Occurrence _addOccurrence(String id,
      {required bool skipped, String? note, DateTime? at}) {
    final it = get(id);
    if (it.kind != ItemKind.routine) {
      throw EngineException('$id is not a routine');
    }
    if (it.state.intention != Intention.pursuing) {
      throw EngineException('$id is ${it.state.intention.name}; resume it first');
    }
    final now = _now().toUtc();
    final when = (at ?? now).toUtc();
    if (when.isAfter(now)) {
      throw EngineException('cannot record an occurrence in the future');
    }
    if (when.isBefore(it.createdAt.toUtc())) {
      throw EngineException('occurrence is before the routine was created');
    }
    final text = note?.trim();
    final o = Occurrence(
      id: 'occ-$_nextId',
      routineId: id,
      at: when,
      skipped: skipped,
      note: (text == null || text.isEmpty) ? null : text,
    );
    _nextId++;
    _occurrences[o.id] = o;
    return o;
  }

  static DateTime _day(DateTime t) {
    final u = t.toUtc();
    return DateTime.utc(u.year, u.month, u.day);
  }

  static DateTime _nextScheduled(DateTime handledDay, Set<int> weekdays) {
    var d = handledDay.add(const Duration(days: 1));
    for (var i = 0; i < 7; i++) {
      if (weekdays.contains(d.weekday)) return d;
      d = d.add(const Duration(days: 1));
    }
    throw StateError('weekdays are validated non-empty');
  }

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // --------------------------------------------------------------- decisions

  List<Decision> get decisions {
    final insertionOrder = {
      for (var i = 0; i < _decisions.length; i++)
        _decisions.keys.elementAt(i): i,
    };

    final l = _decisions.values.toList();
    l.sort((a, b) {
      final byTime = a.at.compareTo(b.at);
      if (byTime != 0) return byTime;
      return insertionOrder[a.id]!.compareTo(insertionOrder[b.id]!);
    });
    return List.unmodifiable(l);
  }

  Decision? latestDecision(String itemId) {
    Decision? last;
    for (final d in decisions) {
      if (d.itemId == itemId) last = d;
    }
    return last;
  }

  /// Record the user's response to a suggestion. Rejected/deferred hide the
  /// item from suggestions until [until] (default: 24 hours). Not undoable:
  /// it is a fact about what the user decided.
  Decision decide(String itemId, DecisionKind kind,
      {DateTime? until, String? note}) {
    get(itemId);
    final now = _now().toUtc();
    DateTime? u = until?.toUtc();
    if (kind == DecisionKind.accepted) {
      u = null;
    } else {
      u ??= now.add(const Duration(hours: 24));
      if (!u.isAfter(now)) throw EngineException('until must be in the future');
    }
    final text = note?.trim();
    final d = Decision(
      id: 'decision-$_nextId',
      itemId: itemId,
      at: now,
      kind: kind,
      until: u,
      note: (text == null || text.isEmpty) ? null : text,
    );
    _nextId++;
    _decisions[d.id] = d;
    return d;
  }

  // ------------------------------------------------------------- validation

  List<Issue> validate() {
    final issues = <Issue>[];
    for (final it in items) {
      final pid = it.parentId;
      if (pid != null && !_items.containsKey(pid)) {
        issues.add(Issue(it.id, 'missing parent $pid'));
      }
      final aid = it.areaId;
      if (aid != null) {
        final a = _items[aid];
        if (a == null) {
          issues.add(Issue(it.id, 'missing area $aid'));
        } else if (a.kind != ItemKind.area) {
          issues.add(Issue(it.id, '$aid is not an area'));
        }
      }
      for (final d in it.dependsOn) {
        if (!_items.containsKey(d)) issues.add(Issue(it.id, 'missing dependency $d'));
      }
    }
    final opens = sessions.where((s) => s.isOpen).toList();
    if (opens.length > 1) {
      issues.add(Issue(opens[1].id, 'more than one open session'));
    }
    for (final s in sessions) {
      final it = _items[s.itemId];
      if (it == null) {
        issues.add(Issue(s.id, 'missing item ${s.itemId}'));
      } else if (s.isOpen && it.state.condition != Condition.active) {
        issues.add(Issue(s.id, 'open session on non-active item ${s.itemId}'));
      }
    }
    for (final o in _occurrences.values) {
      final r = _items[o.routineId];
      if (r == null || r.kind != ItemKind.routine) {
        issues.add(Issue(o.id, 'occurrence of missing routine ${o.routineId}'));
      }
    }
    issues.addAll(_parentCycles());
    issues.addAll(_dependencyCycles());
    return issues;
  }

  List<Issue> _parentCycles() {
    final issues = <Issue>[];
    for (final it in items) {
      final seen = <String>{it.id};
      var cur = it;
      while (cur.parentId != null) {
        final next = _items[cur.parentId!];
        if (next == null) break;
        if (!seen.add(next.id)) {
          issues.add(Issue(it.id, 'parent cycle through ${next.id}'));
          break;
        }
        cur = next;
      }
    }
    return issues;
  }

  List<Issue> _dependencyCycles() {
    final issues = <Issue>[];
    final mark = <String, int>{}; // 1 visiting, 2 done
    void visit(String id) {
      mark[id] = 1;
      final deps = _items[id]?.dependsOn ?? const <String>{};
      for (final d in deps) {
        if (!_items.containsKey(d)) continue;
        final m = mark[d];
        if (m == 1) {
          issues.add(Issue(id, 'dependency cycle via $d'));
        } else if (m == null) {
          visit(d);
        }
      }
      mark[id] = 2;
    }

    for (final it in items) {
      if (mark[it.id] == null) visit(it.id);
    }
    return issues;
  }

  // ------------------------------------------------------------ persistence

  Map<String, dynamic> toJson() => {
        'schema': schemaVersion,
        'nextId': _nextId,
        'items': items.map((i) => i.toJson()).toList(),
        'events': _events.map((e) => e.toJson()).toList(),
        'sessions': sessions.map((s) => s.toJson()).toList(),
        'occurrences': (_occurrences.values.toList()
              ..sort((a, b) => a.id.compareTo(b.id)))
            .map((o) => o.toJson())
            .toList(),
        'decisions': decisions.map((d) => d.toJson()).toList(),
      };

  factory KosmosEngine.fromJson(Map<String, dynamic> j,
      {DateTime Function()? now}) {
    if (j['schema'] != schemaVersion) {
      throw EngineException('unsupported schema ${j['schema']}');
    }
    final e = KosmosEngine(now: now);
    e._nextId = j['nextId'] as int;
    for (final m in (j['items'] as List)) {
      final it = Item.fromJson((m as Map).cast<String, dynamic>());
      e._items[it.id] = it;
    }
    for (final m in ((j['decisions'] as List?) ?? const [])) {
      final d = Decision.fromJson((m as Map).cast<String, dynamic>());
      e._decisions[d.id] = d;
    }
    for (final m in ((j['occurrences'] as List?) ?? const [])) {
      final o = Occurrence.fromJson((m as Map).cast<String, dynamic>());
      e._occurrences[o.id] = o;
    }
    for (final m in ((j['sessions'] as List?) ?? const [])) {
      final s = Session.fromJson((m as Map).cast<String, dynamic>());
      e._sessions[s.id] = s;
    }
    for (final m in (j['events'] as List)) {
      final ev = DomainEvent.fromJson((m as Map).cast<String, dynamic>());
      if (ev.seq != e._events.length + 1) {
        throw EngineException('corrupt snapshot: event seq gap at ${ev.seq}');
      }
      e._events.add(ev);
    }
    final issues = e.validate();
    if (issues.isNotEmpty) {
      throw EngineException('corrupt snapshot: ${issues.first}');
    }
    return e;
  }

  // ---------------------------------------------------------------- helpers

  Item _mutate(EventType type, String id, Item Function(Item cur, DateTime now) f) {
    final cur = get(id);
    final now = _now();
    final next = f(cur, now);
    final open = openSession;
    if (open != null &&
        open.itemId == id &&
        next.state.condition != Condition.active) {
      throw EngineException('stop session ${open.id} before leaving active on $id');
    }
    _apply(type, id, cur, next, now);
    return next;
  }

  DomainEvent _apply(EventType type, String id, Item? before, Item? after,
      DateTime at, {int? undoes}) {
    if (after == null) {
      _items.remove(id);
    } else {
      _items[id] = after;
    }
    final ev = DomainEvent(
      seq: _events.length + 1,
      at: at,
      type: type,
      itemId: id,
      before: before?.toJson(),
      after: after?.toJson(),
      undoes: undoes,
    );
    _events.add(ev);
    return ev;
  }

  T _guard<T>(T Function() f) {
    try {
      return f();
    } on InvalidStateException catch (e) {
      throw EngineException(e.message);
    } on ArgumentError catch (e) {
      throw EngineException('${e.message}');
    }
  }

  void _requireStateful(Item it) {
    if (!kindHasState(it.kind)) {
      throw EngineException('${it.kind.name} ${it.id} has no state or progress');
    }
  }

  void _requireDependable(String id) {
    final d = _items[id];
    if (d == null) throw EngineException('dependency $id does not exist');
    if (!kindHasState(d.kind)) {
      throw EngineException('cannot depend on ${d.kind.name} $id');
    }
  }

  void _checkParent(String? parentId, {String? selfId}) {
    if (parentId == null) return;
    final p = _items[parentId];
    if (p == null) throw EngineException('parent $parentId does not exist');
    if (!_containerKinds.contains(p.kind)) {
      throw EngineException('${p.kind.name} cannot contain items');
    }
    if (selfId != null) {
      final seen = <String>{};
      Item? cur = p;
      while (cur != null && seen.add(cur.id)) {
        if (cur.id == selfId) throw EngineException('parent cycle');
        final next = cur.parentId;
        cur = next == null ? null : _items[next];
      }
    }
  }

  void _checkArea(String? areaId) {
    if (areaId == null) return;
    final a = _items[areaId];
    if (a == null) throw EngineException('area $areaId does not exist');
    if (a.kind != ItemKind.area) throw EngineException('$areaId is not an area');
  }

  /// Is [target] reachable from [from] by following dependsOn?
  bool _reaches(String from, String target) {
    final stack = [from];
    final seen = <String>{};
    while (stack.isNotEmpty) {
      final id = stack.removeLast();
      if (id == target) return true;
      if (!seen.add(id)) continue;
      final deps = _items[id]?.dependsOn;
      if (deps != null) stack.addAll(deps);
    }
    return false;
  }

  ChecklistProgress _checklistOf(Item it) => switch (it.progress) {
        NoProgress() => ChecklistProgress(const []),
        ChecklistProgress c => c,
        QuantifiedProgress() =>
          throw EngineException('${it.id} uses quantified progress, not a checklist'),
      };

  QuantifiedProgress _quantifiedOf(Item it) => switch (it.progress) {
        QuantifiedProgress q => q,
        _ => throw EngineException('${it.id} has no quantified progress'),
      };

  static bool _same(Map<String, dynamic>? a, Map<String, dynamic>? b) =>
      jsonEncode(a) == jsonEncode(b);
}
