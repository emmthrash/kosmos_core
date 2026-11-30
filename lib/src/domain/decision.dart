/// The user's response to a recommendation (KOSMOS_VISION s.8: accept, reject,
/// defer). Facts only: METIS reads them, nothing here changes items.
library;

enum DecisionKind { accepted, rejected, deferred }

class Decision {
  final String id;
  final String itemId;
  final DateTime at;
  final DecisionKind kind;
  final DateTime? until; // rejected/deferred: hidden from suggestions until then
  final String? note;

  const Decision({
    required this.id,
    required this.itemId,
    required this.at,
    required this.kind,
    this.until,
    this.note,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'itemId': itemId,
        'at': at.toUtc().toIso8601String(),
        'kind': kind.name,
        'until': until?.toUtc().toIso8601String(),
        'note': note,
      };

  factory Decision.fromJson(Map<String, dynamic> j) => Decision(
        id: j['id'] as String,
        itemId: j['itemId'] as String,
        at: DateTime.parse(j['at'] as String),
        kind: DecisionKind.values.byName(j['kind'] as String),
        until: j['until'] == null ? null : DateTime.parse(j['until'] as String),
        note: j['note'] as String?,
      );
}
