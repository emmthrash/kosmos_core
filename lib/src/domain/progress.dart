/// Flexible progress formats. Progress never changes intention by itself:
/// finishing a checklist is activity completion, not objective achievement
/// (KOSMOS_VISION section 4).
library;

sealed class Progress {
  const Progress();

  /// null when progress has no meaningful fraction. NOT clamped to 1.0.
  double? get fraction;
  String get summary;
  Map<String, dynamic> toJson();

  factory Progress.fromJson(Map<String, dynamic> j) {
    switch (j['type']) {
      case 'none':
        return const NoProgress();
      case 'checklist':
        return ChecklistProgress(
          (j['items'] as List)
              .map((e) => ChecklistItem.fromJson(e as Map<String, dynamic>))
              .toList(),
        );
      case 'quantified':
        return QuantifiedProgress(
          current: (j['current'] as num).toDouble(),
          target: (j['target'] as num).toDouble(),
          unit: j['unit'] as String? ?? '',
        );
      default:
        throw FormatException('unknown progress type: ${j['type']}');
    }
  }
}

class NoProgress extends Progress {
  const NoProgress();
  @override
  double? get fraction => null;
  @override
  String get summary => 'no progress tracking';
  @override
  Map<String, dynamic> toJson() => {'type': 'none'};
}

class ChecklistItem {
  final String id;
  final String text;
  final bool done;
  final String? note;
  const ChecklistItem({
    required this.id,
    required this.text,
    this.done = false,
    this.note,
  });

  ChecklistItem copyWith({String? text, bool? done, String? note}) =>
      ChecklistItem(
        id: id,
        text: text ?? this.text,
        done: done ?? this.done,
        note: note ?? this.note,
      );

  Map<String, dynamic> toJson() =>
      {'id': id, 'text': text, 'done': done, 'note': note};
  factory ChecklistItem.fromJson(Map<String, dynamic> j) => ChecklistItem(
        id: j['id'] as String,
        text: j['text'] as String,
        done: j['done'] as bool? ?? false,
        note: j['note'] as String?,
      );
}

class ChecklistProgress extends Progress {
  final List<ChecklistItem> items;
  ChecklistProgress(List<ChecklistItem> items)
      : items = List.unmodifiable(items) {
    final ids = <String>{};
    for (final i in items) {
      if (!ids.add(i.id)) {
        throw ArgumentError('duplicate checklist item id: ${i.id}');
      }
    }
  }

  int get doneCount => items.where((i) => i.done).length;
  bool get allDone => items.isNotEmpty && doneCount == items.length;

  @override
  double? get fraction => items.isEmpty ? null : doneCount / items.length;
  @override
  String get summary => '$doneCount / ${items.length} steps';

  ChecklistProgress add(ChecklistItem item) =>
      ChecklistProgress([...items, item]);

  ChecklistProgress setDone(String id, bool done) {
    if (!items.any((i) => i.id == id)) {
      throw ArgumentError('no checklist item $id');
    }
    return ChecklistProgress(
        [for (final i in items) i.id == id ? i.copyWith(done: done) : i]);
  }

  ChecklistProgress remove(String id) {
    if (!items.any((i) => i.id == id)) {
      throw ArgumentError('no checklist item $id');
    }
    return ChecklistProgress(items.where((i) => i.id != id).toList());
  }

  @override
  Map<String, dynamic> toJson() =>
      {'type': 'checklist', 'items': items.map((i) => i.toJson()).toList()};
}

/// e.g. 37 / 100 problems. Target is adjustable; current may exceed target.
class QuantifiedProgress extends Progress {
  final double current;
  final double target;
  final String unit;

  QuantifiedProgress({
    required this.current,
    required this.target,
    this.unit = '',
  }) {
    if (current < 0) throw ArgumentError('current must be >= 0');
    if (target <= 0) throw ArgumentError('target must be > 0');
  }

  bool get overachieved => current > target;

  @override
  double? get fraction => current / target; // intentionally unclamped

  @override
  String get summary {
    String n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
    final u = unit.isEmpty ? '' : ' $unit';
    return '${n(current)} / ${n(target)}$u';
  }

  QuantifiedProgress record(double delta) =>
      QuantifiedProgress(current: current + delta, target: target, unit: unit);

  QuantifiedProgress withTarget(double newTarget) =>
      QuantifiedProgress(current: current, target: newTarget, unit: unit);

  @override
  Map<String, dynamic> toJson() => {
        'type': 'quantified',
        'current': current,
        'target': target,
        'unit': unit,
      };
}
