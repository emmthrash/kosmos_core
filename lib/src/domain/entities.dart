/// Flexible information model: not everything is a task (KOSMOS_VISION s.4).
library;

import 'progress.dart';
import 'routine.dart';
import 'state.dart';

enum ItemKind { direction, mission, project, task, routine, area, note, idea }

/// Kinds that carry intention/condition state and progress.
/// Notes, areas and ideas are passive: they never become "blocked".
bool kindHasState(ItemKind k) => switch (k) {
      ItemKind.note || ItemKind.area || ItemKind.idea => false,
      _ => true,
    };

class Item {
  final String id;
  final ItemKind kind;
  final String title;
  final String? why; // "Why does this matter?"
  final String? body; // notes / knowledge text
  final String? parentId; // hierarchy is optional, never forced
  final String? areaId;
  final Set<String> dependsOn;
  final ItemState state;
  final Progress progress;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deadline;
  final Recurrence? recurrence; // routines only
  final int? importance; // 1 (minor) .. 5 (critical); null = not rated
  final int? effortMinutes; // rough estimate; null = not estimated
  final Set<String> requires; // context needed, e.g. {'laptop','workshop'}

  Item({
    required this.id,
    required this.kind,
    required this.title,
    this.why,
    this.body,
    this.parentId,
    this.areaId,
    Set<String> dependsOn = const {},
    this.state = ItemState.initial,
    this.progress = const NoProgress(),
    required this.createdAt,
    DateTime? updatedAt,
    this.deadline,
    this.recurrence,
    this.importance,
    this.effortMinutes,
    Set<String> requires = const {},
  })  : dependsOn = Set.unmodifiable(dependsOn),
        requires = Set.unmodifiable(requires),
        updatedAt = updatedAt ?? createdAt {
    if (id.isEmpty) throw ArgumentError('id must not be empty');
    if (title.trim().isEmpty) throw ArgumentError('title must not be empty');
    if (parentId == id) throw ArgumentError('item cannot be its own parent');
    if (dependsOn.contains(id)) {
      throw ArgumentError('item cannot depend on itself');
    }
    if (!state.isValid) throw InvalidStateException('invalid state $state');
    if (kind == ItemKind.routine && recurrence == null) {
      throw ArgumentError('a routine needs a recurrence');
    }
    if (kind != ItemKind.routine && recurrence != null) {
      throw ArgumentError('only routines can recur');
    }
        final itemImportance = importance;
    if (itemImportance != null &&
        (itemImportance < 1 || itemImportance > 5)) {
      throw ArgumentError('importance must be 1..5');
    }

    final itemEffortMinutes = effortMinutes;
    if (itemEffortMinutes != null &&
        (itemEffortMinutes < 1 || itemEffortMinutes > 100000)) {
      throw ArgumentError('effortMinutes must be 1..100000');
    }
    if (requires.any((r) => r.trim().isEmpty)) {
      throw ArgumentError('requires tags must not be empty');
    }
  }

  Item copyWith({
    String? title,
    String? why,
    bool clearWhy = false,
    String? body,
    bool clearBody = false,
    String? parentId,
    bool clearParent = false,
    String? areaId,
    bool clearArea = false,
    Set<String>? dependsOn,
    ItemState? state,
    Progress? progress,
    DateTime? updatedAt,
    DateTime? deadline,
    bool clearDeadline = false,
    Recurrence? recurrence,
    int? importance,
    bool clearImportance = false,
    int? effortMinutes,
    bool clearEffort = false,
    Set<String>? requires,
  }) =>
      Item(
        id: id,
        kind: kind,
        title: title ?? this.title,
        why: clearWhy ? null : (why ?? this.why),
        body: clearBody ? null : (body ?? this.body),
        parentId: clearParent ? null : (parentId ?? this.parentId),
        areaId: clearArea ? null : (areaId ?? this.areaId),
        dependsOn: dependsOn ?? this.dependsOn,
        state: state ?? this.state,
        progress: progress ?? this.progress,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deadline: clearDeadline ? null : (deadline ?? this.deadline),
        recurrence: recurrence ?? this.recurrence,
        importance: clearImportance ? null : (importance ?? this.importance),
        effortMinutes: clearEffort ? null : (effortMinutes ?? this.effortMinutes),
        requires: requires ?? this.requires,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'title': title,
        'why': why,
        'body': body,
        'parentId': parentId,
        'areaId': areaId,
        'dependsOn': (dependsOn.toList()..sort()),
        'state': state.toJson(),
        'progress': progress.toJson(),
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'deadline': deadline?.toUtc().toIso8601String(),
        'recurrence': recurrence?.toJson(),
        'importance': importance,
        'effortMinutes': effortMinutes,
        'requires': (requires.toList()..sort()),
      };

  factory Item.fromJson(Map<String, dynamic> j) => Item(
        id: j['id'] as String,
        kind: ItemKind.values.byName(j['kind'] as String),
        title: j['title'] as String,
        why: j['why'] as String?,
        body: j['body'] as String?,
        parentId: j['parentId'] as String?,
        areaId: j['areaId'] as String?,
        dependsOn: ((j['dependsOn'] as List?) ?? const []).cast<String>().toSet(),
        state: ItemState.fromJson(j['state'] as Map<String, dynamic>),
        progress: Progress.fromJson(j['progress'] as Map<String, dynamic>),
        createdAt: DateTime.parse(j['createdAt'] as String),
        updatedAt: DateTime.parse(j['updatedAt'] as String),
        deadline: j['deadline'] == null
            ? null
            : DateTime.parse(j['deadline'] as String),
        recurrence: j['recurrence'] == null
            ? null
            : Recurrence.fromJson((j['recurrence'] as Map).cast<String, dynamic>()),
        importance: j['importance'] as int?,
        effortMinutes: j['effortMinutes'] as int?,
        requires: ((j['requires'] as List?) ?? const []).cast<String>().toSet(),
      );
}
