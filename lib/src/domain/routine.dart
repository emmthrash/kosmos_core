/// Routines: flexible recurrence, never a rigid calendar and never streak
/// pressure (KOSMOS_VISION s.12). A routine does not "complete"; each time
/// it is done or deliberately skipped is recorded as an [Occurrence].
/// All dates are whole UTC calendar days.
library;

sealed class Recurrence {
  /// Days after the due day before the routine counts as overdue.
  final int graceDays;

  Recurrence(this.graceDays) {
    if (graceDays < 0 || graceDays > 365) {
      throw ArgumentError('graceDays must be 0..365');
    }
  }

  Map<String, dynamic> toJson();

  factory Recurrence.fromJson(Map<String, dynamic> j) {
    switch (j['type']) {
      case 'everyNDays':
        return EveryNDays(j['days'] as int,
            graceDays: (j['graceDays'] as int?) ?? 0);
      case 'weekly':
        return Weekly((j['weekdays'] as List).cast<int>().toSet(),
            graceDays: (j['graceDays'] as int?) ?? 0);
      default:
        throw FormatException('unknown recurrence type: ${j['type']}');
    }
  }
}

/// Due [days] after the last time it was done or skipped, so it adapts to
/// real life instead of drifting out of a fixed schedule.
class EveryNDays extends Recurrence {
  final int days;
  EveryNDays(this.days, {int graceDays = 0}) : super(graceDays) {
    if (days < 1 || days > 3650) throw ArgumentError('days must be 1..3650');
  }
  @override
  Map<String, dynamic> toJson() =>
      {'type': 'everyNDays', 'days': days, 'graceDays': graceDays};
}

/// Due on the listed weekdays (Monday=1 .. Sunday=7). A missed day stays due
/// until the routine is next done or skipped.
class Weekly extends Recurrence {
  final Set<int> weekdays;
  Weekly(Set<int> weekdays, {int graceDays = 0})
      : weekdays = Set.unmodifiable(weekdays),
        super(graceDays) {
    if (weekdays.isEmpty || weekdays.any((d) => d < 1 || d > 7)) {
      throw ArgumentError('weekdays must be a non-empty subset of 1..7');
    }
  }
  @override
  Map<String, dynamic> toJson() => {
        'type': 'weekly',
        'weekdays': (weekdays.toList()..sort()),
        'graceDays': graceDays,
      };
}

/// One handling of a routine: done, or deliberately skipped.
class Occurrence {
  final String id;
  final String routineId;
  final DateTime at;
  final bool skipped;
  final String? note;
  const Occurrence({
    required this.id,
    required this.routineId,
    required this.at,
    this.skipped = false,
    this.note,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'routineId': routineId,
        'at': at.toUtc().toIso8601String(),
        'skipped': skipped,
        'note': note,
      };

  factory Occurrence.fromJson(Map<String, dynamic> j) => Occurrence(
        id: j['id'] as String,
        routineId: j['routineId'] as String,
        at: DateTime.parse(j['at'] as String),
        skipped: (j['skipped'] as bool?) ?? false,
        note: j['note'] as String?,
      );
}

/// Derived view; never stored.
class RoutineStatus {
  final DateTime? lastHandledAt; // last done OR skipped
  final DateTime dueOn; // UTC calendar day
  final bool due;
  final int daysUntilDue; // 0 when due
  final int daysOverdue; // beyond grace; 0 when not overdue
  const RoutineStatus({
    required this.lastHandledAt,
    required this.dueOn,
    required this.due,
    required this.daysUntilDue,
    required this.daysOverdue,
  });
}
