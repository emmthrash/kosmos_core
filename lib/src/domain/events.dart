/// Append-only history. Each event stores full before/after item snapshots
/// so undo is exact and history stays meaningful (KOSMOS_VISION s.7).
library;

enum EventType {
  created,
  edited,
  intentionChanged,
  conditionChanged,
  progressChanged,
  dependencyChanged,
  deleted,
  undo,
}

class DomainEvent {
  final int seq; // 1-based, gapless
  final DateTime at;
  final EventType type;
  final String itemId;
  final Map<String, dynamic>? before; // null when item did not exist
  final Map<String, dynamic>? after; // null when item no longer exists
  final int? undoes; // seq of the event this one reverses

  const DomainEvent({
    required this.seq,
    required this.at,
    required this.type,
    required this.itemId,
    this.before,
    this.after,
    this.undoes,
  });

  Map<String, dynamic> toJson() => {
        'seq': seq,
        'at': at.toUtc().toIso8601String(),
        'type': type.name,
        'itemId': itemId,
        'before': before,
        'after': after,
        'undoes': undoes,
      };

  factory DomainEvent.fromJson(Map<String, dynamic> j) => DomainEvent(
        seq: j['seq'] as int,
        at: DateTime.parse(j['at'] as String),
        type: EventType.values.byName(j['type'] as String),
        itemId: j['itemId'] as String,
        before: (j['before'] as Map?)?.cast<String, dynamic>(),
        after: (j['after'] as Map?)?.cast<String, dynamic>(),
        undoes: j['undoes'] as int?,
      );
}
