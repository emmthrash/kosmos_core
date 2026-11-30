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

        test('exhaustively validates every intention-condition combination', () {
      for (final intention in Intention.values) {
        for (final condition in Condition.values) {
          final expectedValid =
              !(condition == Condition.active &&
                  intention != Intention.pursuing) &&
              !(intention == Intention.completed &&
                  condition != Condition.ready);

          expect(
            ItemState.validate(intention, condition),
            expectedValid ? isNull : isNotNull,
            reason: '$intention/$condition validity mismatch',
          );
        }
      }
    });
    test('direct constructor can create invalid state but detects it', () {
      const invalid = ItemState(
        Intention.parked,
        Condition.active,
      );

      expect(invalid.isValid, isFalse);
      expect(
        ItemState.validate(invalid.intention, invalid.condition),
        isNotNull,
      );
    });     
    
    test('exhaustively validates all intention transitions', () {
      const allowedMoves = {
        Intention.pursuing: {
          Intention.parked,
          Intention.dropped,
          Intention.completed,
        },
        Intention.parked: {
          Intention.pursuing,
          Intention.dropped,
        },
        Intention.dropped: {
          Intention.pursuing,
          Intention.parked,
        },
        Intention.completed: {
          Intention.pursuing,
        },
      };

      for (final fromIntention in Intention.values) {
        for (final fromCondition in Condition.values) {
          final source = ItemState(fromIntention, fromCondition);

          if (!source.isValid) continue;

          for (final toIntention in Intention.values) {
            final allowed = allowedMoves[fromIntention]!.contains(toIntention);

            if (!allowed) {
              expect(
                () => source.withIntention(toIntention),
                throwsA(isA<InvalidStateException>()),
                reason: '$fromIntention/$fromCondition -> $toIntention',
              );
              continue;
            }

            final result = source.withIntention(toIntention);

            expect(
              result.intention,
              toIntention,
              reason: '$fromIntention/$fromCondition -> $toIntention',
            );

            expect(
              result.isValid,
              isTrue,
              reason: 'Transition produced invalid state: $result',
            );

            final expectedCondition =
                toIntention == Intention.completed ||
                        (toIntention != Intention.pursuing &&
                            fromCondition == Condition.active)
                    ? Condition.ready
                    : fromCondition;

            expect(
              result.condition,
              expectedCondition,
              reason: 'Unexpected condition normalization: '
                  '$fromIntention/$fromCondition -> $toIntention',
            );
          }
        }
      }
    });
    test('exhaustively validates all condition transitions', () {
      for (final intention in Intention.values) {
        for (final fromCondition in Condition.values) {
          final source = ItemState(intention, fromCondition);

          if (!source.isValid) continue;

          for (final toCondition in Condition.values) {
            final expectedValid =
                ItemState.validate(intention, toCondition) == null;

            if (!expectedValid) {
              expect(
                () => source.withCondition(toCondition),
                throwsA(isA<InvalidStateException>()),
                reason: '$intention/$fromCondition -> $toCondition',
              );
              continue;
            }

            final result = source.withCondition(toCondition);

            expect(result.intention, intention);
            expect(result.condition, toCondition);
            expect(result.isValid, isTrue);
          }
        }
      }
    });
    test('setting the same valid condition is allowed', () {
      for (final intention in Intention.values) {
        for (final condition in Condition.values) {
          final source = ItemState(intention, condition);

          if (!source.isValid) continue;

          expect(
            source.withCondition(condition),
            source,
            reason: '$intention/$condition',
          );
        }
      }
    });

    test('rejects unknown intention names', () {
      expect(
        () => ItemState.fromJson({
          'intention': 'unknown',
          'condition': 'ready',
        }),
        throwsA(anything),
      );
    });

    test('rejects unknown condition names', () {
      expect(
        () => ItemState.fromJson({
          'intention': 'pursuing',
          'condition': 'unknown',
        }),
        throwsA(anything),
      );
    });

    test('rejects missing intention', () {
      expect(
        () => ItemState.fromJson({
          'condition': 'ready',
        }),
        throwsA(anything),
      );
    });

    test('rejects missing condition', () {
      expect(
        () => ItemState.fromJson({
          'intention': 'pursuing',
        }),
        throwsA(anything),
      );
    });

    test('rejects incorrect field types', () {
      expect(
        () => ItemState.fromJson({
          'intention': 123,
          'condition': 'ready',
        }),
        throwsA(anything),
      );

      expect(
        () => ItemState.fromJson({
          'intention': 'pursuing',
          'condition': false,
        }),
        throwsA(anything),
      );
    });

    test('rejects null enum values', () {
      expect(
        () => ItemState.fromJson({
          'intention': null,
          'condition': 'ready',
        }),
        throwsA(anything),
      );

      expect(
        () => ItemState.fromJson({
          'intention': 'pursuing',
          'condition': null,
        }),
        throwsA(anything),
      );
    });
    test('all valid states survive JSON round trip', () {
      for (final intention in Intention.values) {
        for (final condition in Condition.values) {
          final state = ItemState(intention, condition);

          if (!state.isValid) continue;

          final restored = ItemState.fromJson(state.toJson());

          expect(
            restored,
            state,
            reason: 'Round trip failed for $intention/$condition',
          );
          expect(restored.isValid, isTrue);
        }
      }
    });
    test('ignores unknown JSON fields', () {
      final state = ItemState.fromJson({
        'intention': 'pursuing',
        'condition': 'ready',
        'futureField': 'some future value',
      });

      expect(state, ItemState.initial);
    });

    test('enum names are case-sensitive', () {
      expect(
        () => ItemState.fromJson({
          'intention': 'Pursuing',
          'condition': 'ready',
        }),
        throwsA(anything),
      );

      expect(
        () => ItemState.fromJson({
          'intention': 'pursuing',
          'condition': 'Ready',
        }),
        throwsA(anything),
      );
    });
    test('equality compares intention and condition', () {
      const a = ItemState(Intention.pursuing, Condition.ready);
      const b = ItemState(Intention.pursuing, Condition.ready);
      const c = ItemState(Intention.pursuing, Condition.active);
      const d = ItemState(Intention.parked, Condition.ready);

      expect(a, b);
      expect(a, isNot(c));
      expect(a, isNot(d));
    });

    test('equal states have equal hash codes', () {
      const a = ItemState(Intention.parked, Condition.blocked);
      const b = ItemState(Intention.parked, Condition.blocked);

      expect(a.hashCode, b.hashCode);
    });

    test('equal states behave correctly in sets', () {
      const a = ItemState(Intention.pursuing, Condition.ready);
      const b = ItemState(Intention.pursuing, Condition.ready);
      const c = ItemState(Intention.parked, Condition.ready);

      final states = <ItemState>{};
states.add(a);
states.add(b);
states.add(c);

      expect(states.length, 2);
      expect(states.contains(a), isTrue);
      expect(states.contains(c), isTrue);
    });
    test('toString uses stable intention/condition format', () {
      expect(
        const ItemState(Intention.pursuing, Condition.active).toString(),
        'pursuing/active',
      );

      expect(
        const ItemState(Intention.parked, Condition.blocked).toString(),
        'parked/blocked',
      );
    });

    test('transitions do not mutate original state', () {
      const original = ItemState(Intention.pursuing, Condition.active);

      final changed = original.withIntention(Intention.parked);

      expect(original, const ItemState(Intention.pursuing, Condition.active));
      expect(changed, const ItemState(Intention.parked, Condition.ready));
      expect(original, isNot(changed));
    });


  });
  
}
