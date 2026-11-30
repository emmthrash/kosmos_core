import 'package:kosmos_core/kosmos_core.dart';
import 'package:test/test.dart';

void main() {
  final created = DateTime.utc(2026, 11, 30);

  Item makeItem({
    String id = 'item-1',
    ItemKind kind = ItemKind.task,
    String title = 'Test item',
    String? why,
    String? body,
    String? parentId,
    String? areaId,
    Set<String> dependsOn = const {},
    Set<String> requires = const {},
    int? importance,
    int? effortMinutes,
    DateTime? updatedAt,
    DateTime? deadline,
    Recurrence? recurrence,
    ItemState state = ItemState.initial,
    Progress progress = const NoProgress(),
  }) {
    return Item(
      id: id,
      kind: kind,
      title: title,
      why: why,
      body: body,
      parentId: parentId,
      areaId: areaId,
      dependsOn: dependsOn,
      requires: requires,
      importance: importance,
      effortMinutes: effortMinutes,
      createdAt: created,
      updatedAt: updatedAt,
      deadline: deadline,
      recurrence: recurrence,
      state: state,
      progress: progress,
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

  group('Item copyWith behavior', () {
    // 19
    test('updates supplied scalar fields', () {
      final deadline = DateTime.utc(2026, 12, 15);
      final updated = DateTime.utc(2026, 12, 1);

      final original = makeItem(
        why: 'Original reason',
        body: 'Original body',
        parentId: 'parent-a',
        areaId: 'area-a',
        importance: 2,
        effortMinutes: 30,
      );

      final copy = original.copyWith(
        title: 'Updated title',
        why: 'Updated reason',
        body: 'Updated body',
        parentId: 'parent-b',
        areaId: 'area-b',
        importance: 5,
        effortMinutes: 90,
        deadline: deadline,
        updatedAt: updated,
      );

      expect(copy.title, 'Updated title');
      expect(copy.why, 'Updated reason');
      expect(copy.body, 'Updated body');
      expect(copy.parentId, 'parent-b');
      expect(copy.areaId, 'area-b');
      expect(copy.importance, 5);
      expect(copy.effortMinutes, 90);
      expect(copy.deadline, deadline);
      expect(copy.updatedAt, updated);
    });

    // 20
    test('clear flags remove nullable text and hierarchy fields', () {
      final original = makeItem(
        why: 'Reason',
        body: 'Body',
        parentId: 'parent',
        areaId: 'area',
      );

      final copy = original.copyWith(
        clearWhy: true,
        clearBody: true,
        clearParent: true,
        clearArea: true,
      );

      expect(copy.why, isNull);
      expect(copy.body, isNull);
      expect(copy.parentId, isNull);
      expect(copy.areaId, isNull);
    });

    // 21
    test('clear flags remove deadline and optional numeric fields', () {
      final original = makeItem(
        deadline: DateTime.utc(2026, 12, 15),
        importance: 4,
        effortMinutes: 60,
      );

      final copy = original.copyWith(
        clearDeadline: true,
        clearImportance: true,
        clearEffort: true,
      );

      expect(copy.deadline, isNull);
      expect(copy.importance, isNull);
      expect(copy.effortMinutes, isNull);
    });

    // 22
    test('replaces collections with immutable copies', () {
      final original = makeItem(
        dependsOn: {'a'},
        requires: {'laptop'},
      );

      final dependencies = {'b', 'c'};
      final requirements = {'workshop'};

      final copy = original.copyWith(
        dependsOn: dependencies,
        requires: requirements,
      );

      dependencies.add('d');
      requirements.add('internet');

      expect(copy.dependsOn, {'b', 'c'});
      expect(copy.requires, {'workshop'});

      expect(
        () => copy.dependsOn.add('e'),
        throwsUnsupportedError,
      );

      expect(
        () => copy.requires.add('e'),
        throwsUnsupportedError,
      );
    });

    // 23
    test('preserves unchanged fields including routine recurrence', () {
      final routine = makeItem(
        id: 'routine-1',
        kind: ItemKind.routine,
        title: 'Exercise',
        why: 'Stay healthy',
        body: 'Training notes',
        parentId: 'parent',
        areaId: 'health',
        dependsOn: {'prep'},
        requires: {'gym'},
        state: ItemState(Intention.pursuing, Condition.active),
        recurrence: Weekly({1, 3, 5}),
        importance: 4,
        effortMinutes: 45,
        deadline: DateTime.utc(2026, 12, 20),
      );

      final copy = routine.copyWith(title: 'Updated exercise');

      expect(copy.id, routine.id);
      expect(copy.kind, routine.kind);
      expect(copy.title, 'Updated exercise');
      expect(copy.createdAt, routine.createdAt);
      expect(copy.why, routine.why);
      expect(copy.body, routine.body);
      expect(copy.parentId, routine.parentId);
      expect(copy.areaId, routine.areaId);
      expect(copy.dependsOn, routine.dependsOn);
      expect(copy.requires, routine.requires);
      expect(copy.state, routine.state);
      expect(copy.progress, routine.progress);
      expect(copy.recurrence, routine.recurrence);
      expect(copy.importance, routine.importance);
      expect(copy.effortMinutes, routine.effortMinutes);
      expect(copy.deadline, routine.deadline);
      expect(copy.updatedAt, routine.updatedAt);
    });

    // 24
    test('copyWith does not mutate the original item', () {
      final original = makeItem(
        title: 'Original',
        why: 'Original reason',
        importance: 2,
        dependsOn: {'a'},
      );

      final copy = original.copyWith(
        title: 'Changed',
        why: 'Changed reason',
        importance: 5,
        dependsOn: {'b'},
      );

      expect(original.title, 'Original');
      expect(original.why, 'Original reason');
      expect(original.importance, 2);
      expect(original.dependsOn, {'a'});

      expect(copy.title, 'Changed');
      expect(copy.why, 'Changed reason');
      expect(copy.importance, 5);
      expect(copy.dependsOn, {'b'});
    });

    // 25
    test('clear flags take precedence over supplied replacement values', () {
      final original = makeItem(
        why: 'Original why',
        body: 'Original body',
        parentId: 'original-parent',
        areaId: 'original-area',
        deadline: DateTime.utc(2026, 12, 10),
        importance: 3,
        effortMinutes: 45,
      );

      final copy = original.copyWith(
        why: 'Replacement why',
        clearWhy: true,
        body: 'Replacement body',
        clearBody: true,
        parentId: 'replacement-parent',
        clearParent: true,
        areaId: 'replacement-area',
        clearArea: true,
        deadline: DateTime.utc(2026, 12, 20),
        clearDeadline: true,
        importance: 5,
        clearImportance: true,
        effortMinutes: 90,
        clearEffort: true,
      );

      expect(copy.why, isNull);
      expect(copy.body, isNull);
      expect(copy.parentId, isNull);
      expect(copy.areaId, isNull);
      expect(copy.deadline, isNull);
      expect(copy.importance, isNull);
      expect(copy.effortMinutes, isNull);
    });

    // 26
    test('updatedAt remains unchanged unless explicitly supplied', () {
      final originalUpdated = DateTime.utc(2026, 11, 30, 10);
      final nextUpdated = DateTime.utc(2026, 11, 30, 11);

      final original = makeItem(updatedAt: originalUpdated);

      expect(original.copyWith(title: 'Changed').updatedAt, originalUpdated);

      expect(
        original.copyWith(updatedAt: nextUpdated).updatedAt,
        nextUpdated,
      );
    });
  });
}
