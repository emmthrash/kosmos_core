/// METIS v1: explainable recommendations (KOSMOS_VISION s.8) and the KAIROS
/// context contract (s.9). Read-only: it never changes the engine.
///
/// There is deliberately NO public "priority score". Each candidate exposes
/// separate factors with reasons. A private weighted sum is used only to
/// order candidates; weights are configurable and deterministic.
library;

import '../domain/decision.dart';
import '../domain/entities.dart';
import '../domain/progress.dart';
import '../domain/state.dart';
import '../engine/engine.dart';

/// Strength of a factor. For [FactorKind.effort] this is how demanding the
/// work is (informational); for [FactorKind.contextFit] it is how good the fit
/// is; for every other factor it is the strength of the reason to act now.
enum Level { none, low, medium, high, critical }

enum FactorKind {
  urgency,
  importance,
  readiness,
  impact,
  neglect,
  effort,
  risk,
  momentum,
  contextFit,
}

enum Energy { low, medium, high }

class Factor {
  final FactorKind kind;
  final Level level;
  final String reason;
  const Factor(this.kind, this.level, this.reason);
  @override
  String toString() => '${kind.name}: ${level.name} - $reason';
}

/// What the user says about their situation right now. All optional except
/// time. Energy is user-controlled, never inferred.
class KairosContext {
  final DateTime now;
  final int? availableMinutes;

  /// Context available right now (e.g. {'laptop','workshop'}). null = unknown,
  /// in which case required context is not used to exclude anything.
  final Set<String>? available;
  final Energy? energy;

  const KairosContext({
    required this.now,
    this.availableMinutes,
    this.available,
    this.energy,
  });
}

/// How much each factor shapes ordering. effort is 0 by default so that a
/// trivial task never outranks a significant one just for being small.
class Weights {
  final int urgency, importance, readiness, impact, neglect, effort, risk,
      momentum, contextFit;
  const Weights({
    this.urgency = 3,
    this.importance = 3,
    this.readiness = 2,
    this.impact = 2,
    this.neglect = 1,
    this.effort = 0,
    this.risk = 2,
    this.momentum = 1,
    this.contextFit = 2,
  });

  int of(FactorKind k) => switch (k) {
        FactorKind.urgency => urgency,
        FactorKind.importance => importance,
        FactorKind.readiness => readiness,
        FactorKind.impact => impact,
        FactorKind.neglect => neglect,
        FactorKind.effort => effort,
        FactorKind.risk => risk,
        FactorKind.momentum => momentum,
        FactorKind.contextFit => contextFit,
      };
}

class Recommendation {
  final String itemId;
  final String title;
  final int rank; // 1 = suggested first
  final Map<FactorKind, Factor> factors;
  final List<String> why; // the reasons that mattered, strongest first

  const Recommendation({
    required this.itemId,
    required this.title,
    required this.rank,
    required this.factors,
    required this.why,
  });

  String explain() {
    final b = StringBuffer('#$rank $title ($itemId)\n');
    for (final w in why) {
      b.writeln('  - $w');
    }
    return b.toString().trimRight();
  }

  String details() {
    final b = StringBuffer(explain());
    b.writeln();
    for (final f in factors.values) {
      b.writeln('    [${f.kind.name}] ${f.level.name}: ${f.reason}');
    }
    return b.toString().trimRight();
  }
}

class Excluded {
  final String itemId;
  final String title;
  final List<String> reasons;
  const Excluded(this.itemId, this.title, this.reasons);
}

class Suggestions {
  final List<Recommendation> ranked; // at most `limit`
  final int totalCandidates; // before `limit`
  final List<Excluded> excluded; // pursuing items that cannot be done now, and why
  const Suggestions(this.ranked, this.totalCandidates, this.excluded);
}

class Metis {
  final Weights weights;
  const Metis({this.weights = const Weights()});

  Suggestions recommend(KosmosEngine engine, KairosContext context,
      {int limit = 5}) {
    final now = context.now.toUtc();
    final today = _day(now);
    final candidates = <_Candidate>[];
    final excluded = <Excluded>[];

    for (final it in engine.items) {
      if (it.kind == ItemKind.direction || !kindHasState(it.kind)) continue;
      if (it.state.intention != Intention.pursuing) continue;
      final open = engine
          .childrenOf(it.id)
          .where((c) => kindHasState(c.kind) && c.state.intention == Intention.pursuing);
      if (open.isNotEmpty) continue; // its sub-items are the actionable ones

      final reasons = <String>[...engine.eligibility(it.id, asOf: now).reasons];

      final avail = context.available;
      if (avail != null) {
        final missing = (it.requires.where((r) => !avail.contains(r)).toList()..sort());
        if (missing.isNotEmpty) {
          reasons.add('needs ${missing.join(', ')} (not available now)');
        }
      }
      final dec = engine.latestDecision(it.id);
      final hideUntil = dec?.until;
      if (dec != null &&
          dec.kind != DecisionKind.accepted &&
          hideUntil != null &&
          hideUntil.isAfter(now)) {
        reasons.add('you ${dec.kind == DecisionKind.deferred ? 'deferred' : 'rejected'} this until ${_ymd(hideUntil)}');
      }
      if (reasons.isNotEmpty) {
        excluded.add(Excluded(it.id, it.title, reasons));
        continue;
      }

      final f = <FactorKind, Factor>{
        FactorKind.urgency: _urgency(engine, it, now, today),
        FactorKind.importance: _importance(engine, it),
        FactorKind.readiness: _readiness(it),
        FactorKind.impact: _impact(engine, it),
        FactorKind.neglect: _neglect(engine, it, now, today),
        FactorKind.effort: _effort(it),
        FactorKind.risk: _risk(engine, it, today),
        FactorKind.momentum: _momentum(engine, it, now, today),
        FactorKind.contextFit: _contextFit(it, context),
      };
      candidates.add(_Candidate(it, f, _key(f)));
    }

    candidates.sort((a, b) {
      final k = b.key.compareTo(a.key);
      if (k != 0) return k;
      final i = b.factors[FactorKind.importance]!.level.index
          .compareTo(a.factors[FactorKind.importance]!.level.index);
      return i != 0 ? i : a.item.id.compareTo(b.item.id);
    });

    final ranked = <Recommendation>[];
    for (var i = 0; i < candidates.length && i < limit; i++) {
      final c = candidates[i];
      ranked.add(Recommendation(
        itemId: c.item.id,
        title: c.item.title,
        rank: i + 1,
        factors: Map.unmodifiable(c.factors),
        why: _why(c.factors),
      ));
    }
    return Suggestions(ranked, candidates.length, excluded);
  }

  // ---------------------------------------------------------------- ordering

  int _key(Map<FactorKind, Factor> f) {
    var sum = 0;
    for (final e in f.entries) {
      sum += weights.of(e.key) * e.value.level.index;
    }
    return sum;
  }

  List<String> _why(Map<FactorKind, Factor> f) {
    final entries = f.values.where((x) {
      if (x.kind == FactorKind.effort || x.kind == FactorKind.readiness) {
        return false;
      }
      final min = x.kind == FactorKind.contextFit ? Level.high : Level.medium;
      return x.level.index >= min.index;
    }).toList();
    entries.sort((a, b) {
      final c = (weights.of(b.kind) * b.level.index)
          .compareTo(weights.of(a.kind) * a.level.index);
      return c != 0 ? c : a.kind.index.compareTo(b.kind.index);
    });
    final out = entries.map((x) => x.reason).toList();
    if (out.isEmpty) out.add('ready and available; no strong pressure either way');
    return out;
  }

  // ----------------------------------------------------------------- factors

  Factor _urgency(KosmosEngine e, Item it, DateTime now, DateTime today) {
    var level = Level.none;
    var reason = 'no deadline';
    final dl = it.deadline;
    if (dl != null) {
      final d = _day(dl).difference(today).inDays;
      level = _levelForDays(d);
      reason = d < 0
          ? 'overdue by ${-d} day(s)'
          : d == 0
              ? 'due today'
              : 'due in $d day(s) (${_ymd(dl)})';
    }
    if (it.kind == ItemKind.routine) {
      final st = e.routineStatus(it.id, asOf: now);
      if (st.due) {
        final rl = st.daysOverdue > 0 ? Level.high : Level.medium;
        if (rl.index > level.index) {
          level = rl;
          reason = st.daysOverdue > 0
              ? 'routine overdue by ${st.daysOverdue} day(s)'
              : 'routine is due';
        }
      }
    }
    return Factor(FactorKind.urgency, level, reason);
  }

  Factor _importance(KosmosEngine e, Item it) {
    Item? cur = it;
    final seen = <String>{};
    while (cur != null && seen.add(cur.id)) {
      final v = cur.importance;
      if (v != null) {
        final from = cur.id == it.id ? '' : ' (from "${cur.title}")';
        return Factor(FactorKind.importance, _importanceLevel(v),
            'importance $v/5$from');
      }
      final pid = cur.parentId;
      cur = pid == null ? null : e.find(pid);
    }
    return const Factor(FactorKind.importance, Level.low, 'importance not rated');
  }

  Level _importanceLevel(int v) => switch (v) {
        1 => Level.none,
        2 => Level.low,
        3 => Level.medium,
        4 => Level.high,
        _ => Level.critical,
      };

  Factor _readiness(Item it) {
    if (it.state.condition == Condition.active) {
      return const Factor(FactorKind.readiness, Level.high, 'already in progress');
    }
    if (it.kind == ItemKind.task || it.kind == ItemKind.routine) {
      return const Factor(
          FactorKind.readiness, Level.high, 'concrete action, ready now');
    }
    final p = it.progress;
    final concrete = p is ChecklistProgress
        ? p.items.any((i) => !i.done)
        : p is QuantifiedProgress;
    if (concrete) {
      return const Factor(
          FactorKind.readiness, Level.medium, 'has defined steps or a target');
    }
    return Factor(FactorKind.readiness, Level.low,
        '${it.kind.name} has no concrete first step defined');
  }

  Factor _impact(KosmosEngine e, Item it) {
    final waiting = e.items
        .where((x) =>
            x.dependsOn.contains(it.id) && x.state.intention == Intention.pursuing)
        .toList();
    if (waiting.isEmpty) {
      return const Factor(FactorKind.impact, Level.none, 'nothing is waiting on this');
    }
    final level = waiting.length >= 3
        ? Level.high
        : waiting.length == 2
            ? Level.medium
            : Level.low;
    final names = waiting.take(2).map((x) => '"${x.title}"').join(', ');
    final more = waiting.length > 2 ? ' +${waiting.length - 2} more' : '';
    return Factor(FactorKind.impact, level,
        'unlocks ${waiting.length} item(s): $names$more');
  }

  Factor _neglect(
      KosmosEngine e, Item it, DateTime now, DateTime today) {
    var t = it.updatedAt.toUtc();
    if (t.isAfter(now)) t = now;
    final w = _lastWork(e, it, now);
    if (w != null && w.isAfter(t)) t = w;
    final days = today.difference(_day(t)).inDays;
    final level = days >= 30
        ? Level.critical
        : days >= 14
            ? Level.high
            : days >= 7
                ? Level.medium
                : days >= 3
                    ? Level.low
                    : Level.none;
    return Factor(
        FactorKind.neglect,
        level,
        level == Level.none
            ? 'touched recently'
            : 'no activity for $days days');
  }

  Factor _effort(Item it) {
    final m = it.effortMinutes;
    if (m == null) {
      return const Factor(FactorKind.effort, Level.none, 'effort not estimated');
    }
    final level = m <= 15
        ? Level.low
        : m <= 60
            ? Level.medium
            : m <= 180
                ? Level.high
                : Level.critical;
    return Factor(FactorKind.effort, level, 'about $m min');
  }

  /// Earliest deadline among items this one (transitively) holds up.
  Factor _risk(KosmosEngine e, Item it, DateTime today) {
    final seen = <String>{};
    final stack = <String>[it.id];
    Item? worst;
    DateTime? soonest;
    final all = e.items;
    while (stack.isNotEmpty) {
      final id = stack.removeLast();
      for (final x in all) {
        if (x.dependsOn.contains(id) &&
            x.state.intention == Intention.pursuing &&
            seen.add(x.id)) {
          stack.add(x.id);
          final dl = x.deadline;
          if (dl != null && (soonest == null || dl.isBefore(soonest))) {
            soonest = dl;
            worst = x;
          }
        }
      }
    }
    if (worst == null || soonest == null) {
      return const Factor(FactorKind.risk, Level.none,
          'delaying this does not threaten a deadline');
    }
    final d = _day(soonest).difference(today).inDays;
    return Factor(
        FactorKind.risk,
        _levelForDays(d),
        d < 0
            ? 'holds up "${worst.title}", already overdue'
            : 'delays "${worst.title}" due in $d day(s)');
  }

  Factor _momentum(
      KosmosEngine e, Item it, DateTime now, DateTime today) {
    if (it.state.condition == Condition.active) {
      return const Factor(FactorKind.momentum, Level.high, 'currently active');
    }
    final w = _lastWork(e, it, now);
    if (w != null) {
      final d = today.difference(_day(w)).inDays;
      if (d <= 2) {
        return Factor(FactorKind.momentum, Level.medium,
            d == 0 ? 'worked on today' : 'worked on $d day(s) ago');
      }
    }
    return const Factor(FactorKind.momentum, Level.none, 'no recent work');
  }

  Factor _contextFit(Item it, KairosContext c) {
    var level = Level.medium; // neutral when nothing is known
    final notes = <String>[];
    final effort = it.effortMinutes;
    final avail = c.availableMinutes;
    if (effort != null && avail != null && avail > 0) {
      if (effort <= avail) {
        final ratio = effort / avail;
        level = ratio >= 0.4 ? Level.critical : Level.high;
        notes.add('fits the $avail min available');
      } else if (effort / avail <= 1.5) {
        level = Level.low;
        notes.add('slightly longer than the $avail min available');
      } else {
        level = Level.none;
        notes.add('needs about $effort min; only $avail available');
      }
    }
    if (effort != null && c.energy == Energy.low && effort > 60) {
      level = _shift(level, -1);
      notes.add('demanding while energy is low');
    } else if (effort != null && c.energy == Energy.high && effort >= 90) {
      level = _shift(level, 1);
      notes.add('good moment for demanding work');
    }
    final avl = c.available;
    if (it.requires.isNotEmpty && avl != null) {
      level = _shift(level, 1);
      notes.add('you have ${(it.requires.toList()..sort()).join(', ')}');
    }
    return Factor(FactorKind.contextFit, level,
        notes.isEmpty ? 'no constraints known' : notes.join('; '));
  }

  // ----------------------------------------------------------------- helpers

  DateTime? _lastWork(KosmosEngine e, Item it, DateTime now) {
    DateTime? t;
    for (final s in e.sessionsFor(it.id)) {
      final x = (s.endedAt ?? s.startedAt).toUtc();
      if (!x.isAfter(now) && (t == null || x.isAfter(t))) t = x;
    }
    for (final o in e.occurrencesFor(it.id)) {
      final at = o.at.toUtc();
      if (!o.skipped && !at.isAfter(now) &&
          (t == null || at.isAfter(t))) {
        t = at;
      }
    }
    return t;
  }

  Level _levelForDays(int d) => d < 0
      ? Level.critical
      : d <= 1
          ? Level.high
          : d <= 3
              ? Level.medium
              : d <= 7
                  ? Level.low
                  : Level.none;

  Level _shift(Level l, int by) =>
      Level.values[(l.index + by).clamp(0, Level.values.length - 1).toInt()];

  static DateTime _day(DateTime t) {
    final u = t.toUtc();
    return DateTime.utc(u.year, u.month, u.day);
  }

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class _Candidate {
  final Item item;
  final Map<FactorKind, Factor> factors;
  final int key;
  _Candidate(this.item, this.factors, this.key);
}
