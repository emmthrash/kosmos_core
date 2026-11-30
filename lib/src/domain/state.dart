/// Intention (what the user decided) and Condition (what is currently real)
/// are independent dimensions. See KOSMOS_VISION section 5.
library;

enum Intention { pursuing, parked, dropped, completed }

enum Condition { ready, active, waiting, blocked, unavailable }

class InvalidStateException implements Exception {
  final String message;
  InvalidStateException(this.message);
  @override
  String toString() => 'InvalidStateException: $message';
}

/// Immutable (intention, condition) pair.
///
/// Engineering rules layered on the vision's table (flagged for review):
///  R1. `active` (being worked on now) requires intention `pursuing`.
///  R2. `completed` requires condition `ready` (vision: "Finished objective").
/// Every other combination is allowed, e.g. parked+blocked, dropped+ready.
class ItemState {
  final Intention intention;
  final Condition condition;

  const ItemState(this.intention, this.condition);

  static const ItemState initial = ItemState(Intention.pursuing, Condition.ready);

  /// Returns null if valid, otherwise the reason it is invalid.
  static String? validate(Intention i, Condition c) {
    if (c == Condition.active && i != Intention.pursuing) {
      return 'active requires intention pursuing (got ${i.name})';
    }
    if (i == Intention.completed && c != Condition.ready) {
      return 'completed requires condition ready (got ${c.name})';
    }
    return null;
  }

  bool get isValid => validate(intention, condition) == null;

  /// Change intention. Condition is normalised so the result is always valid:
  /// leaving `pursuing` drops `active` to `ready`; `completed` forces `ready`.
  /// Illegal intention moves throw.
  ItemState withIntention(Intention to) {
    if (to == intention) {
      throw InvalidStateException('already ${to.name}');
    }
    if (!_allowedIntentionMoves[intention]!.contains(to)) {
      throw InvalidStateException(
          'cannot move intention ${intention.name} -> ${to.name}');
    }
    var c = condition;
    if (to == Intention.completed) {
      c = Condition.ready;
    } else if (to != Intention.pursuing && c == Condition.active) {
      c = Condition.ready;
    }
    return ItemState(to, c);
  }

  /// Change condition, keeping intention. Throws if the pair is invalid.
  ItemState withCondition(Condition to) {
    final reason = validate(intention, to);
    if (reason != null) throw InvalidStateException(reason);
    return ItemState(intention, to);
  }

  static const Map<Intention, Set<Intention>> _allowedIntentionMoves = {
    Intention.pursuing: {Intention.parked, Intention.dropped, Intention.completed},
    Intention.parked: {Intention.pursuing, Intention.dropped},
    Intention.dropped: {Intention.pursuing, Intention.parked},
    Intention.completed: {Intention.pursuing}, // reopen
  };

  Map<String, dynamic> toJson() =>
      {'intention': intention.name, 'condition': condition.name};

  factory ItemState.fromJson(Map<String, dynamic> j) {
    final i = Intention.values.byName(j['intention'] as String);
    final c = Condition.values.byName(j['condition'] as String);
    final reason = validate(i, c);
    if (reason != null) throw InvalidStateException(reason);
    return ItemState(i, c);
  }

    @override
  bool operator ==(Object other) =>
      other is ItemState &&
      other.intention == intention &&
      other.condition == condition;
  @override
  int get hashCode => Object.hash(intention, condition);
  @override
  String toString() => '${intention.name}/${condition.name}';
}
