/// Text command interface over the engine, used by bin/kosmos.dart and the
/// tests. Pure: no I/O. [run] returns output; check [dirty] to know whether
/// the command changed anything that should be saved.
library;

import '../domain/decision.dart';
import '../domain/entities.dart';
import '../domain/progress.dart';
import '../domain/routine.dart';
import '../domain/state.dart';
import '../engine/engine.dart';
import '../metis/metis.dart';

class CliException implements Exception {
  final String message;
  CliException(this.message);
  @override
  String toString() => message;
}

/// Split a line into tokens; double quotes group words.
List<String> tokenize(String line) {
  final out = <String>[];
  final cur = StringBuffer();
  var inQuote = false;
  var quoted = false;
  for (final ch in line.runes.map(String.fromCharCode)) {
    if (ch == '"') {
      inQuote = !inQuote;
      quoted = true;
    } else if (!inQuote && (ch == ' ' || ch == '\t')) {
      if (quoted || cur.isNotEmpty) {
        out.add(cur.toString());
        cur.clear();
        quoted = false;
      }
    } else {
      cur.write(ch);
    }
  }
  if (inQuote) throw CliException('unterminated quote');
  if (quoted || cur.isNotEmpty) out.add(cur.toString());
  return out;
}

class _Args {
  final List<String> pos = [];
  final Map<String, String> opts = {};
  final Set<String> flags = {};
}

const String helpText = '''
KOSMOS commands (quote multi-word text with "double quotes")

  add <kind> <title> [--parent ID] [--area ID] [--why TEXT] [--importance 1-5]
      [--effort MIN] [--deadline YYYY-MM-DD] [--requires a,b] [--depends ID,ID]
      [--every N | --weekly 1,4] [--grace N]
      kinds: direction mission project task routine area note idea
  edit <id> [--title T] [--why T] [--importance N] [--effort N] [--deadline D]
      [--requires a,b] [--parent ID | --no-parent]
  list [--all]            show <id>            validate
  start|pause|complete|park|drop|resume <id>
  block|unblock|wait <id>
  depend <id> <on-id>     undepend <id> <on-id>      delete <id>
  check <id> <text>       tick|untick <id> <step>    (checklist)
  target <id> <n> [unit]  log <id> <n>   retarget <id> <n>   (quantified)
  session start <id> [note] | stop [note] [--keep-active] | note <text>
      | interrupt [note] | discard
  done <id> [note]        skip <id> [note]           routines
  suggest [--minutes N] [--tags a,b] [--energy low|medium|high] [--limit N] [--details]
  accept|reject|defer <id> [--until YYYY-MM-DD] [note]
  undo                    history [n]
  (store commands, CLI only: verify, export <path>, repl)
''';

class KosmosCli {
  final KosmosEngine engine;
  final DateTime Function() _now;
  final Metis metis;
  bool _dirty = false;

  KosmosCli(this.engine, {DateTime Function()? now, this.metis = const Metis()})
      : _now = now ?? (() => DateTime.now().toUtc());

  /// True once any command has changed data that should be saved.
  bool get dirty => _dirty;

  /// Call after saving.
  void markSaved() => _dirty = false;

  String run(List<String> args) {
    if (args.isEmpty) return helpText;
    try {
      return _dispatch(args.first.toLowerCase(), args.sublist(1));
    } on EngineException catch (e) {
      throw CliException(e.message);
    } on ArgumentError catch (e) {
      throw CliException('${e.message}');
    }
  }

  String _dispatch(String cmd, List<String> rest) {
    switch (cmd) {
      case 'help':
        return helpText;
      case 'add':
        return _add(rest);
      case 'edit':
        return _edit(rest);
      case 'list':
        return _list(_parse(rest, bools: {'all'}).flags.contains('all'));
      case 'show':
        return _show(_one(rest, 'show <id>'));
      case 'validate':
        final issues = engine.validate();
        return issues.isEmpty ? 'ok: no integrity issues' : issues.join('\n');
      case 'start':
        return _mut(() => engine.start(_one(rest, 'start <id>')));
      case 'pause':
        return _mut(() => engine.pause(_one(rest, 'pause <id>')));
      case 'complete':
        return _mut(() => engine.complete(_one(rest, 'complete <id>')));
      case 'park':
        return _mut(() => engine.park(_one(rest, 'park <id>')));
      case 'drop':
        return _mut(() => engine.drop(_one(rest, 'drop <id>')));
      case 'resume':
        return _mut(() => engine.resume(_one(rest, 'resume <id>')));
      case 'block':
        return _mut(() =>
            engine.setCondition(_one(rest, 'block <id>'), Condition.blocked));
      case 'wait':
        return _mut(() =>
            engine.setCondition(_one(rest, 'wait <id>'), Condition.waiting));
      case 'unblock':
        return _mut(() =>
            engine.setCondition(_one(rest, 'unblock <id>'), Condition.ready));
      case 'depend':
        final dep = _two(rest, 'depend <id> <on-id>');
        return _mut(() => engine.addDependency(dep[0], dep[1]));
      case 'undepend':
        final undep = _two(rest, 'undepend <id> <on-id>');
        return _mut(() => engine.removeDependency(undep[0], undep[1]));
      case 'delete':
        final id = _one(rest, 'delete <id>');
        engine.delete(id);
        _dirty = true;
        return 'deleted $id';
      case 'check':
        return _check(rest);
      case 'tick':
      case 'untick':
        final tk = _two(rest, '$cmd <id> <step>');
        return _mut(() => engine.setChecklistDone(tk[0], tk[1], cmd == 'tick'));
      case 'target':
        return _target(rest);
      case 'log':
        final lg = _two(rest, 'log <id> <n>');
        return _mut(() => engine.recordQuantity(lg[0], _num(lg[1])));
      case 'retarget':
        final rt = _two(rest, 'retarget <id> <n>');
        return _mut(() => engine.setTarget(rt[0], _num(rt[1])));
      case 'session':
        return _session(rest);
      case 'done':
      case 'skip':
        return _occurrence(cmd == 'skip', rest);
      case 'routines':
        return _routines();
      case 'suggest':
        return _suggest(rest);
      case 'accept':
      case 'reject':
      case 'defer':
        return _decide(cmd, rest);
      case 'undo':
        final e = engine.undo();
        _dirty = true;
        final target = e.undoes;
        return 'undid event $target on ${e.itemId}';
      case 'history':
        return _history(rest);
      default:
        throw CliException('unknown command "$cmd" (try: help)');
    }
  }

  // ---------------------------------------------------------------- commands

  String _add(List<String> rest) {
    final a = _parse(rest);
    if (a.pos.length < 2) throw CliException('usage: add <kind> <title> [options]');
    final kind = _kind(a.pos.first);
    final title = a.pos.sublist(1).join(' ');
    final grace = _intOpt(a, 'grace') ?? 0;
    Recurrence? rec;
    if (a.opts.containsKey('every')) {
      rec = EveryNDays(_int(a.opts['every']!, 'every'), graceDays: grace);
    } else if (a.opts.containsKey('weekly')) {
      rec = Weekly(_set(a.opts['weekly']).map((d) => _int(d, 'weekly')).toSet(),
          graceDays: grace);
    }
    final it = engine.create(
      kind,
      title,
      why: a.opts['why'],
      parentId: a.opts['parent'],
      areaId: a.opts['area'],
      dependsOn: _set(a.opts['depends']),
      deadline: _date(a.opts['deadline']),
      importance: _intOpt(a, 'importance'),
      effortMinutes: _intOpt(a, 'effort'),
      requires: _set(a.opts['requires']),
      recurrence: rec,
    );
    _dirty = true;
    return 'created ${it.id}  ${it.title}';
  }

  String _edit(List<String> rest) {
    final a = _parse(rest, bools: {'no-parent'});
    if (a.pos.length != 1) throw CliException('usage: edit <id> [options]');
    final it = engine.edit(
      a.pos.first,
      title: a.opts['title'],
      why: a.opts['why'],
      importance: _intOpt(a, 'importance'),
      effortMinutes: _intOpt(a, 'effort'),
      deadline: _date(a.opts['deadline']),
      requires: a.opts.containsKey('requires') ? _set(a.opts['requires']) : null,
      parentId: a.opts['parent'],
      clearParent: a.flags.contains('no-parent'),
    );
    _dirty = true;
    return 'ok: ${_line(it)}';
  }

  String _check(List<String> rest) {
    if (rest.length < 2) throw CliException('usage: check <id> <text>');
    final id = rest.first;
    final it = engine.addChecklistItem(id, rest.sublist(1).join(' '));
    _dirty = true;
    final cl = it.progress as ChecklistProgress;
    return 'added step ${cl.items.last.id} to $id (${cl.summary})';
  }

  String _target(List<String> rest) {
    if (rest.length < 2) throw CliException('usage: target <id> <n> [unit]');
    final it = engine.startQuantified(rest[0], _num(rest[1]),
        unit: rest.length > 2 ? rest.sublist(2).join(' ') : '');
    _dirty = true;
    return 'ok: ${_line(it)}';
  }

  String _session(List<String> rest) {
    if (rest.isEmpty) throw CliException('usage: session start|stop|note|interrupt|discard');
    final sub = rest.first;
    final args = rest.sublist(1);
    switch (sub) {
      case 'start':
        if (args.isEmpty) throw CliException('usage: session start <id> [note]');
        final id = args.first;
        if (engine.get(id).state.condition != Condition.active) engine.start(id);
        final s = engine.startSession(id,
            note: args.length > 1 ? args.sublist(1).join(' ') : null);
        _dirty = true;
        return 'session ${s.id} started on $id';
      case 'stop':
        final a = _parse(args, bools: {'keep-active'});
        final open = engine.openSession;
        final s = engine.stopSession(
            note: a.pos.isEmpty ? null : a.pos.join(' '));
        if (!a.flags.contains('keep-active') &&
            open != null &&
            engine.get(open.itemId).state.condition == Condition.active) {
          engine.pause(open.itemId);
        }
        _dirty = true;
        return 'session ${s.id} stopped: ${_minutes(s.duration!)}, '
            '${s.interruptions} interruption(s); total on ${s.itemId}: '
            '${_minutes(engine.timeSpent(s.itemId, asOf: _now()))}';
      case 'note':
        if (args.isEmpty) throw CliException('usage: session note <text>');
        engine.addSessionNote(args.join(' '));
        _dirty = true;
        return 'note added';
      case 'interrupt':
        final s = engine.recordInterruption(
            note: args.isEmpty ? null : args.join(' '));
        _dirty = true;
        return 'interruptions: ${s.interruptions}';
      case 'discard':
        engine.discardOpenSession();
        _dirty = true;
        return 'open session discarded';
      default:
        throw CliException('unknown session command "$sub"');
    }
  }

  String _occurrence(bool skip, List<String> rest) {
    if (rest.isEmpty) throw CliException('usage: ${skip ? 'skip' : 'done'} <routine-id> [note]');
    final note = rest.length > 1 ? rest.sublist(1).join(' ') : null;
    final id = rest.first;
    if (skip) {
      engine.skipOccurrence(id, note: note);
    } else {
      engine.recordOccurrence(id, note: note);
    }
    _dirty = true;
    final st = engine.routineStatus(id, asOf: _now());
    return '${skip ? 'skipped' : 'recorded'} $id; next due ${_ymd(st.dueOn)}';
  }

  String _routines() {
    final b = StringBuffer();
    for (final it in engine.items.where((i) => i.kind == ItemKind.routine)) {
      final st = engine.routineStatus(it.id, asOf: _now());
      final when = st.due
          ? (st.daysOverdue > 0 ? 'overdue by ${st.daysOverdue} day(s)' : 'due now')
          : 'due ${_ymd(st.dueOn)} (in ${st.daysUntilDue} day(s))';
      b.writeln('${it.id}  ${it.title}: $when');
    }
    return b.isEmpty ? '(no routines)' : b.toString().trimRight();
  }

  String _suggest(List<String> rest) {
    final a = _parse(rest, bools: {'details'});
    final energy = a.opts['energy'];
    final ctx = KairosContext(
      now: _now(),
      availableMinutes: _intOpt(a, 'minutes'),
      available: a.opts.containsKey('tags') ? _set(a.opts['tags']) : null,
      energy: energy == null
          ? null
          : Energy.values.where((e) => e.name == energy).isEmpty
              ? throw CliException('energy must be low, medium or high')
              : Energy.values.byName(energy),
    );
    final s = metis.recommend(engine, ctx, limit: _intOpt(a, 'limit') ?? 5);
    final b = StringBuffer();
    if (s.ranked.isEmpty) {
      b.writeln('Nothing is available to suggest right now.');
    } else {
      b.writeln('Suggested now (${s.ranked.length} of ${s.totalCandidates}):');
      for (final r in s.ranked) {
        b.writeln(a.flags.contains('details') ? r.details() : r.explain());
      }
    }
    if (s.excluded.isNotEmpty) {
      b.writeln('Not available now:');
      for (final x in s.excluded) {
        b.writeln('  ${x.itemId}  ${x.title}: ${x.reasons.join('; ')}');
      }
    }
    return b.toString().trimRight();
  }

  String _decide(String cmd, List<String> rest) {
    final a = _parse(rest);
    if (a.pos.isEmpty) throw CliException('usage: $cmd <id> [--until YYYY-MM-DD] [note]');
    final kind = switch (cmd) {
      'accept' => DecisionKind.accepted,
      'reject' => DecisionKind.rejected,
      _ => DecisionKind.deferred,
    };
    final d = engine.decide(a.pos.first, kind,
        until: _date(a.opts['until']),
        note: a.pos.length > 1 ? a.pos.sublist(1).join(' ') : null);
    _dirty = true;
    return d.until == null
        ? 'noted: accepted ${d.itemId}'
        : 'noted: ${kind.name} ${d.itemId}, hidden until ${_ymd(d.until!)}';
  }

  String _history(List<String> rest) {
    final n = rest.isEmpty ? 10 : _int(rest.first, 'n');
    final ev = engine.history;
    final from = ev.length > n ? ev.length - n : 0;
    final b = StringBuffer();
    for (final e in ev.sublist(from)) {
      final u = e.undoes == null ? '' : ' (undoes ${e.undoes})';
      b.writeln('${e.seq}  ${e.at.toIso8601String()}  ${e.type.name}  ${e.itemId}$u');
    }
    return b.isEmpty ? '(no history)' : b.toString().trimRight();
  }

  // ----------------------------------------------------------------- display

  String _list(bool all) {
    final items = engine.items;
    final ids = items.map((i) => i.id).toSet();
    final b = StringBuffer();
    bool show(Item i) =>
        all ||
        !kindHasState(i.kind) ||
        (i.state.intention != Intention.completed &&
            i.state.intention != Intention.dropped);
    void walk(Item it, int depth) {
      if (!show(it)) return;
      b.writeln('${'  ' * depth}${_line(it)}');
      for (final c in engine.childrenOf(it.id)) {
        walk(c, depth + 1);
      }
    }

    for (final it in items) {
      final p = it.parentId;
      if (p == null || !ids.contains(p)) walk(it, 0);
    }
    return b.isEmpty ? '(nothing yet; try: add task "My first task")' : b.toString().trimRight();
  }

  String _line(Item it) {
    final tag = kindHasState(it.kind) ? '${it.kind.name} ${it.state}' : it.kind.name;
    final prog = it.progress is NoProgress ? '' : '  ${it.progress.summary}';
    String roll = '';
    if (engine.childrenOf(it.id).isNotEmpty) {
      final r = engine.rollup(it.id);
      if (r != null) roll = '  (${(r * 100).round()}% of sub-items)';
    }
    return '${it.id}  [$tag]  ${it.title}$prog$roll';
  }

  String _show(String id) {
    final it = engine.get(id);
    final b = StringBuffer('${it.id}: ${it.title}\n');
    b.writeln('  kind: ${it.kind.name}');
    if (kindHasState(it.kind)) b.writeln('  state: ${it.state}');
    if (it.why != null) b.writeln('  why: ${it.why}');
    if (it.parentId != null) b.writeln('  parent: ${it.parentId}');
    if (it.areaId != null) b.writeln('  area: ${it.areaId}');
    if (it.dependsOn.isNotEmpty) {
      b.writeln('  depends on: ${(it.dependsOn.toList()..sort()).join(', ')}');
    }
    if (it.importance != null) b.writeln('  importance: ${it.importance}/5');
    if (it.effortMinutes != null) b.writeln('  effort: about ${it.effortMinutes} min');
    if (it.requires.isNotEmpty) {
      b.writeln('  requires: ${(it.requires.toList()..sort()).join(', ')}');
    }
    if (it.deadline != null) b.writeln('  deadline: ${_ymd(it.deadline!)}');
    final p = it.progress;
    if (p is ChecklistProgress) {
      b.writeln('  checklist: ${p.summary}');
      for (final s in p.items) {
        b.writeln('    [${s.done ? 'x' : ' '}] ${s.id} ${s.text}');
      }
    } else if (p is QuantifiedProgress) {
      b.writeln('  progress: ${p.summary}${p.overachieved ? ' (over target)' : ''}');
    }
    if (kindHasState(it.kind)) {
      final el = engine.eligibility(id, asOf: _now());
      b.writeln(el.eligible
          ? '  can be pursued now'
          : '  not available now: ${el.reasons.join('; ')}');
    }
    if (it.kind == ItemKind.routine) {
      final st = engine.routineStatus(id, asOf: _now());
      b.writeln('  routine: ${st.due ? 'due now' : 'next due ${_ymd(st.dueOn)}'}'
          ', done/skipped ${engine.occurrencesFor(id).length} time(s)');
    }
    final sessions = engine.sessionsFor(id);
    if (sessions.isNotEmpty) {
      b.writeln('  sessions: ${sessions.length}, total '
          '${_minutes(engine.timeSpent(id, asOf: _now()))}');
    }
    return b.toString().trimRight();
  }

  // ----------------------------------------------------------------- helpers

  String _mut(Item Function() f) {
    final it = f();
    _dirty = true;
    return 'ok: ${_line(it)}';
  }

  _Args _parse(List<String> tokens, {Set<String> bools = const {}}) {
    final a = _Args();
    var i = 0;
    while (i < tokens.length) {
      final t = tokens[i];
      if (t.startsWith('--') && t.length > 2) {
        final name = t.substring(2);
        if (bools.contains(name)) {
          a.flags.add(name);
        } else {
          if (i + 1 >= tokens.length) throw CliException('--$name needs a value');
          a.opts[name] = tokens[++i];
        }
      } else {
        a.pos.add(t);
      }
      i++;
    }
    return a;
  }

  String _one(List<String> rest, String usage) {
    if (rest.length != 1) throw CliException('usage: $usage');
    return rest.first;
  }

  List<String> _two(List<String> rest, String usage) {
    if (rest.length != 2) throw CliException('usage: $usage');
    return rest;
  }

  ItemKind _kind(String s) {
    for (final k in ItemKind.values) {
      if (k.name == s.toLowerCase()) return k;
    }
    throw CliException(
        'unknown kind "$s" (${ItemKind.values.map((k) => k.name).join(', ')})');
  }

  int _int(String s, String name) {
    final v = int.tryParse(s);
    if (v == null) throw CliException('$name must be a whole number, got "$s"');
    return v;
  }

  int? _intOpt(_Args a, String name) =>
      a.opts.containsKey(name) ? _int(a.opts[name]!, name) : null;

  double _num(String s) {
    final v = double.tryParse(s);
    if (v == null) throw CliException('expected a number, got "$s"');
    return v;
  }

  Set<String> _set(String? s) => s == null || s.trim().isEmpty
      ? <String>{}
      : s.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).toSet();

  DateTime? _date(String? s) {
    if (s == null) return null;
    final d = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)
        ? DateTime.tryParse('${s}T00:00:00Z')
        : null;
    if (d == null) throw CliException('dates look like 2026-12-01, got "$s"');
    return d;
  }

  String _minutes(Duration d) => '${d.inMinutes} min';

  String _ymd(DateTime d) {
    final u = d.toUtc();
    return '${u.year.toString().padLeft(4, '0')}-${u.month.toString().padLeft(2, '0')}-${u.day.toString().padLeft(2, '0')}';
  }
}
