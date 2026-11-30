import 'package:kosmos_core/kosmos_core.dart';
import 'package:test/test.dart';

void main() {
  group('ItemState', () {
    test('initial is pursuing/ready', () {
      expect(ItemState.initial, const ItemState(Intention.pursuing, Condition.ready));
    });

    test('all vision-table combos are valid', () {
      const combos = [
        [Intention.pursuing, Condition.ready],
        [Intention.pursuing, Condition.active],
        [Intention.pursuing, Condition.blocked],
        [Intention.pursuing, Condition.waiting],
        [Intention.parked, Condition.ready],
        [Intention.parked, Condition.blocked],
        [Intention.dropped, Condition.ready],
        [Intention.completed, Condition.ready],
      ];
      for (final c in combos) {
        expect(ItemState.validate(c[0] as Intention, c[1] as Condition), isNull,
            reason: '${c[0]}/${c[1]}');
      }
    });

    test('active requires pursuing', () {
      expect(() => const ItemState(Intention.parked, Condition.ready)
          .withCondition(Condition.active), throwsA(isA<InvalidStateException>()));
    });

    test('completed requires ready', () {
      expect(ItemState.validate(Intention.completed, Condition.blocked), isNotNull);
    });

    test('parking an active item drops condition to ready', () {
      final s = const ItemState(Intention.pursuing, Condition.active)
          .withIntention(Intention.parked);
      expect(s, const ItemState(Intention.parked, Condition.ready));
    });

    test('parking keeps blocked (independent dimensions)', () {
      final s = const ItemState(Intention.pursuing, Condition.blocked)
          .withIntention(Intention.parked);
      expect(s, const ItemState(Intention.parked, Condition.blocked));
    });

    test('completing forces ready; reopening allowed', () {
      final done = const ItemState(Intention.pursuing, Condition.waiting)
          .withIntention(Intention.completed);
      expect(done, const ItemState(Intention.completed, Condition.ready));
      expect(done.withIntention(Intention.pursuing).intention, Intention.pursuing);
    });

    test('illegal intention moves throw', () {
      expect(() => const ItemState(Intention.completed, Condition.ready)
          .withIntention(Intention.dropped), throwsA(isA<InvalidStateException>()));
      expect(() => ItemState.initial.withIntention(Intention.pursuing),
          throwsA(isA<InvalidStateException>()));
    });

    test('dropped can be revived', () {
      final s = const ItemState(Intention.dropped, Condition.ready)
          .withIntention(Intention.pursuing);
      expect(s.intention, Intention.pursuing);
    });

    test('json round trip and rejects invalid', () {
      const s = ItemState(Intention.parked, Condition.blocked);
      expect(ItemState.fromJson(s.toJson()), s);
      expect(() => ItemState.fromJson({'intention': 'parked', 'condition': 'active'}),
          throwsA(isA<InvalidStateException>()));
    });
  });
}
