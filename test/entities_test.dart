import 'package:kosmos_core/kosmos_core.dart';
import 'package:test/test.dart';

void main() {
  final created = DateTime.utc(2026, 11, 30);

  Item makeItem({
    String id = 'item-1',
    ItemKind kind = ItemKind.task,
    String title = 'Test item',
    String? parentId,
    Set<String> dependsOn = const {},
    Set<String> requires = const {},
    int? importance,
    int? effortMinutes,
    DateTime? updatedAt,
    Recurrence? recurrence,
    ItemState state = ItemState.initial,
  }) {
    return Item(
      id: id,
      kind: kind,
      title: title,
      parentId: parentId,
      dependsOn: dependsOn,
      requires: requires,
      importance: importance,
      effortMinutes: effortMinutes,
      createdAt: created,
      updatedAt: updatedAt,
      recurrence: recurrence,
      state: state,
    );
  }

  group('Item entity integrity', () {
    // 1
    test('rejects empty IDs but permits whitespace-only IDs', () {
      expect(() => makeItem(id: ''), throwsArgumentError);
      expect(() => makeItem(id: '   '), returnsNormally);
    });

    // 2
    test('rejects self-parenting', () {
      expect(
        () => makeItem(id: 'a', parentId: 'a'),
        throwsArgumentError,
      );
    });

    // 3
    test('rejects self-dependency', () {
      expect(
        () => makeItem(id: 'a', dependsOn: {'a'}),
        throwsArgumentError,
      );
    });

    // 4
    test('importance accepts valid boundaries and null', () {
      expect(makeItem(importance: 1).importance, 1);
      expect(makeItem(importance: 5).importance, 5);
      expect(makeItem().importance, isNull);
    });

    // 5
    test('importance rejects values outside 1..5', () {
      expect(() => makeItem(importance: 0), throwsArgumentError);
      expect(() => makeItem(importance: 6), throwsArgumentError);
      expect(() => makeItem(importance: -1), throwsArgumentError);
    });

    // 6
    test('effort accepts valid boundaries and null', () {
      expect(makeItem(effortMinutes: 1).effortMinutes, 1);
      expect(makeItem(effortMinutes: 100000).effortMinutes, 100000);
      expect(makeItem().effortMinutes, isNull);
    });

    // 7
    test('effort rejects values outside valid range', () {
      expect(() => makeItem(effortMinutes: 0), throwsArgumentError);
      expect(() => makeItem(effortMinutes: -1), throwsArgumentError);
      expect(() => makeItem(effortMinutes: 100001), throwsArgumentError);
    });

    // 8
    test('recurrence is required only for routines', () {
      expect(
        () => makeItem(kind: ItemKind.routine),
        throwsArgumentError,
      );

      expect(
        () => makeItem(
          kind: ItemKind.task,
          recurrence: EveryNDays(1),
        ),
        throwsArgumentError,
      );
    });

    // 9
    test('requires tags reject empty and whitespace-only strings', () {
      expect(() => makeItem(requires: {''}), throwsArgumentError);
      expect(() => makeItem(requires: {'   '}), throwsArgumentError);

      expect(
        makeItem(requires: {'laptop', 'workshop'}).requires,
        {'laptop', 'workshop'},
      );
    });

    // 10
    test('collections are immutable and timestamps default correctly', () {
      final dependencies = {'a'};
      final requirements = {'laptop'};

      final item = makeItem(
        dependsOn: dependencies,
        requires: requirements,
      );

      dependencies.add('b');
      requirements.add('workshop');

      expect(item.dependsOn, {'a'});
      expect(item.requires, {'laptop'});

      expect(
        () => item.dependsOn.add('c'),
        throwsUnsupportedError,
      );

      expect(
        () => item.requires.add('c'),
        throwsUnsupportedError,
      );

      expect(item.updatedAt, item.createdAt);

      final customUpdated = DateTime.utc(2026, 12, 1);

      expect(
        makeItem(updatedAt: customUpdated).updatedAt,
        customUpdated,
      );
    });

    // 11
    test('rejects empty titles', () {
      expect(() => makeItem(title: ''), throwsArgumentError);
    });

    // 12
    test('rejects whitespace-only titles', () {
      expect(() => makeItem(title: '   '), throwsArgumentError);
      expect(() => makeItem(title: '\n\t'), throwsArgumentError);
    });

    // 13
    test('accepts valid routine recurrence types', () {
      final daily = makeItem(
        kind: ItemKind.routine,
        recurrence: EveryNDays(1),
      );

      final weekly = makeItem(
        kind: ItemKind.routine,
        recurrence: Weekly({1, 3, 5}),
      );

      expect(daily.recurrence, isA<EveryNDays>());
      expect(weekly.recurrence, isA<Weekly>());
    });

    // 14
    test('EveryNDays rejects invalid intervals', () {
      expect(() => EveryNDays(0), throwsArgumentError);
      expect(() => EveryNDays(-1), throwsArgumentError);
      expect(() => EveryNDays(3651), throwsArgumentError);
    });

    // 15
    test('recurrence rejects invalid grace days', () {
      expect(() => EveryNDays(1, graceDays: -1), throwsArgumentError);
      expect(() => EveryNDays(1, graceDays: 366), throwsArgumentError);
    });

    // 16
    test('Weekly rejects empty weekdays', () {
      expect(() => Weekly({}), throwsArgumentError);
    });

    // 17
    test('Weekly rejects weekdays outside 1..7', () {
      expect(() => Weekly({0}), throwsArgumentError);
      expect(() => Weekly({8}), throwsArgumentError);
      expect(() => Weekly({1, 8}), throwsArgumentError);
    });

    // 18
    test('rejects invalid states during Item construction', () {
      expect(
        () => makeItem(
          state: ItemState(Intention.completed, Condition.active),
        ),
        throwsA(isA<InvalidStateException>()),
      );
    });
  });
}
