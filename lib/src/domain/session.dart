/// Execution sessions: facts about sustained work (KOSMOS_VISION s.6 mode D).
/// Flexible, not a Pomodoro timer. Sessions are history: they are not part of
/// undo, and an item with sessions cannot be deleted (drop it instead).
library;

class SessionNote {
  final DateTime at;
  final String text;
  const SessionNote({required this.at, required this.text});

  Map<String, dynamic> toJson() =>
      {'at': at.toUtc().toIso8601String(), 'text': text};
  factory SessionNote.fromJson(Map<String, dynamic> j) => SessionNote(
        at: DateTime.parse(j['at'] as String),
        text: j['text'] as String,
      );
}

class Session {
  final String id;
  final String itemId;
  final DateTime startedAt;
  final DateTime? endedAt; // null while open
  final List<SessionNote> notes;
  final int interruptions;

  Session({
    required this.id,
    required this.itemId,
    required this.startedAt,
    this.endedAt,
    List<SessionNote> notes = const [],
    this.interruptions = 0,
  }) : notes = List.unmodifiable(notes) {
    if (endedAt != null && endedAt!.isBefore(startedAt)) {
      throw ArgumentError('session cannot end before it starts');
    }
    if (interruptions < 0) throw ArgumentError('interruptions must be >= 0');
  }

  bool get isOpen => endedAt == null;
  Duration? get duration => endedAt?.difference(startedAt);

  Session copyWith({
    DateTime? endedAt,
    List<SessionNote>? notes,
    int? interruptions,
  }) =>
      Session(
        id: id,
        itemId: itemId,
        startedAt: startedAt,
        endedAt: endedAt ?? this.endedAt,
        notes: notes ?? this.notes,
        interruptions: interruptions ?? this.interruptions,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'itemId': itemId,
        'startedAt': startedAt.toUtc().toIso8601String(),
        'endedAt': endedAt?.toUtc().toIso8601String(),
        'notes': notes.map((n) => n.toJson()).toList(),
        'interruptions': interruptions,
      };

  factory Session.fromJson(Map<String, dynamic> j) => Session(
        id: j['id'] as String,
        itemId: j['itemId'] as String,
        startedAt: DateTime.parse(j['startedAt'] as String),
        endedAt:
            j['endedAt'] == null ? null : DateTime.parse(j['endedAt'] as String),
        notes: ((j['notes'] as List?) ?? const [])
            .map((n) => SessionNote.fromJson((n as Map).cast<String, dynamic>()))
            .toList(),
        interruptions: (j['interruptions'] as int?) ?? 0,
      );
}
