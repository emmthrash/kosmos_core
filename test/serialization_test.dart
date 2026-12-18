import 'dart:convert';
import 'package:kosmos_core/kosmos_core.dart';
import 'package:test/test.dart';

Item makeItem({
  String id = 'item-1',
  ItemKind kind = ItemKind.task,
  String title = 'Test item',
  String? why,
  String? body,
  String? parentId,
  String? areaId,
  Set<String> dependsOn = const {},
  ItemState state = ItemState.initial,
  Progress progress = const NoProgress(),
  DateTime? createdAt,
  DateTime? updatedAt,
  DateTime? deadline,
  Recurrence? recurrence,
  int? importance,
  int? effortMinutes,
  Set<String> requires = const {},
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
    state: state,
    progress: progress,
    createdAt: createdAt ?? DateTime.utc(2026, 11, 30, 10),
    updatedAt: updatedAt,
    deadline: deadline,
    recurrence: recurrence,
    importance: importance,
    effortMinutes: effortMinutes,
    requires: requires,
  );
}

Item roundTrip(Item original) {
  return Item.fromJson(original.toJson());
}

void main() {
  group('Item serialization integrity', () {
    test('minimal item survives a JSON round trip', () {
      final original = makeItem();

      final restored = roundTrip(original);

      expect(restored.toJson(), equals(original.toJson()));
    });

    test('all optional fields survive a round trip', () {
      final original = makeItem(
        id: 'full-item',
        kind: ItemKind.project,
        title: 'Build KOSMOS',
        why: 'Create a personal operating system',
        body: 'Project notes and context',
        parentId: 'mission-1',
        areaId: 'technology',
        dependsOn: {'task-b', 'task-a'},
        state: const ItemState(
          Intention.pursuing,
          Condition.active,
        ),
        progress: QuantifiedProgress(
          current: 37,
          target: 100,
          unit: 'tests',
        ),
        createdAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
        updatedAt: DateTime.utc(2026, 2, 3, 4, 5, 6),
        deadline: DateTime.utc(2027, 3, 4, 5, 6, 7),
        importance: 5,
        effortMinutes: 120,
        requires: {'laptop', 'internet'},
      );

      final restored = roundTrip(original);

      expect(restored.toJson(), equals(original.toJson()));
      expect(restored.id, original.id);
      expect(restored.kind, original.kind);
      expect(restored.title, original.title);
      expect(restored.why, original.why);
      expect(restored.body, original.body);
      expect(restored.parentId, original.parentId);
      expect(restored.areaId, original.areaId);
      expect(restored.dependsOn, original.dependsOn);
      expect(restored.state, original.state);
      expect(restored.progress.toJson(), original.progress.toJson());
      expect(restored.createdAt, original.createdAt);
      expect(restored.updatedAt, original.updatedAt);
      expect(restored.deadline, original.deadline);
      expect(restored.importance, original.importance);
      expect(restored.effortMinutes, original.effortMinutes);
      expect(restored.requires, original.requires);
    });

    test('every ItemKind survives serialization', () {
      for (final kind in ItemKind.values) {
        final original = makeItem(
          id: 'kind-${kind.name}',
          kind: kind,
          recurrence: kind == ItemKind.routine ? EveryNDays(2) : null,
        );

        final restored = roundTrip(original);

        expect(
          restored.kind,
          kind,
          reason: '${kind.name} should survive serialization',
        );
        expect(restored.toJson(), equals(original.toJson()));
      }
    });

    test('null optional fields remain null', () {
      final original = makeItem();

      final restored = roundTrip(original);

      expect(restored.why, isNull);
      expect(restored.body, isNull);
      expect(restored.parentId, isNull);
      expect(restored.areaId, isNull);
      expect(restored.deadline, isNull);
      expect(restored.recurrence, isNull);
      expect(restored.importance, isNull);
      expect(restored.effortMinutes, isNull);
    });

    test('empty collections survive serialization', () {
      final original = makeItem();

      final restored = roundTrip(original);

      expect(restored.dependsOn, isEmpty);
      expect(restored.requires, isEmpty);
    });

    test('collections survive serialization without losing elements', () {
      final original = makeItem(
        dependsOn: {'dependency-c', 'dependency-a', 'dependency-b'},
        requires: {'workshop', 'laptop', 'internet'},
      );

      final restored = roundTrip(original);

      expect(restored.dependsOn, original.dependsOn);
      expect(restored.requires, original.requires);
    });

    test('serialized collections have deterministic ordering', () {
      final first = makeItem(
        dependsOn: {'z', 'a', 'm'},
        requires: {'workshop', 'internet', 'laptop'},
      );

      final second = makeItem(
        dependsOn: {'m', 'z', 'a'},
        requires: {'laptop', 'workshop', 'internet'},
      );

      expect(first.toJson(), equals(second.toJson()));
      expect(first.toJson()['dependsOn'], ['a', 'm', 'z']);
      expect(first.toJson()['requires'], ['internet', 'laptop', 'workshop']);
    });

    test('createdAt is serialized in UTC', () {
      final original = makeItem(
        createdAt: DateTime.utc(2026, 11, 30, 10, 30),
      );

      final json = original.toJson();

      expect(json['createdAt'], '2026-11-30T10:30:00.000Z');
    });

    test('updatedAt defaults to createdAt and survives round trip', () {
      final original = makeItem(
        createdAt: DateTime.utc(2026, 5, 10, 8),
      );

      expect(original.updatedAt, original.createdAt);

      final restored = roundTrip(original);

      expect(restored.updatedAt, original.createdAt);
    });

    test('deadline is serialized in UTC', () {
      final original = makeItem(
        deadline: DateTime.utc(2027, 1, 15, 12, 30),
      );

      final json = original.toJson();

      expect(json['deadline'], '2027-01-15T12:30:00.000Z');
    });

    test('routine recurrence survives round trip', () {
      final original = makeItem(
        kind: ItemKind.routine,
        recurrence: EveryNDays(3, graceDays: 2),
      );

      final restored = roundTrip(original);

      expect(restored.recurrence, isA<EveryNDays>());
      expect(restored.recurrence!.toJson(), original.recurrence!.toJson());
      expect(restored.toJson(), equals(original.toJson()));
    });

    test('weekly recurrence survives round trip', () {
      final original = makeItem(
        kind: ItemKind.routine,
        recurrence: Weekly({5, 1, 3}, graceDays: 4),
      );

      final restored = roundTrip(original);

      expect(restored.recurrence, isA<Weekly>());
      expect(restored.recurrence!.toJson(), original.recurrence!.toJson());
      expect(restored.toJson(), equals(original.toJson()));
    });

    test('state survives round trip', () {
      final states = [
        ItemState.initial,
        const ItemState(Intention.pursuing, Condition.active),
        const ItemState(Intention.pursuing, Condition.waiting),
        const ItemState(Intention.pursuing, Condition.blocked),
        const ItemState(Intention.pursuing, Condition.unavailable),
        const ItemState(Intention.parked, Condition.ready),
        const ItemState(Intention.parked, Condition.blocked),
        const ItemState(Intention.dropped, Condition.ready),
        const ItemState(Intention.completed, Condition.ready),
      ];

      for (final state in states) {
        final original = makeItem(state: state);
        final restored = roundTrip(original);

        expect(
          restored.state,
          state,
          reason: 'State $state should survive serialization',
        );
      }
    });

    test('NoProgress survives round trip', () {
      final original = makeItem(progress: const NoProgress());

      final restored = roundTrip(original);

      expect(restored.progress, isA<NoProgress>());
      expect(restored.progress.toJson(), original.progress.toJson());
    });

    test('ChecklistProgress survives round trip', () {
      final original = makeItem(
        progress: ChecklistProgress([
          const ChecklistItem(
            id: 'step-1',
            text: 'Install Dart',
            done: true,
            note: 'Completed',
          ),
          const ChecklistItem(
            id: 'step-2',
            text: 'Run tests',
          ),
          const ChecklistItem(
            id: 'step-3',
            text: 'Commit changes',
            done: false,
            note: 'Awaiting verification',
          ),
        ]),
      );

      final restored = roundTrip(original);

      expect(restored.progress, isA<ChecklistProgress>());
      expect(restored.progress.toJson(), original.progress.toJson());
      expect(
        (restored.progress as ChecklistProgress).doneCount,
        1,
      );
    });

    test('QuantifiedProgress survives round trip', () {
      final original = makeItem(
        progress: QuantifiedProgress(
          current: 125.5,
          target: 100,
          unit: 'km',
        ),
      );

      final restored = roundTrip(original);

      expect(restored.progress, isA<QuantifiedProgress>());
      expect(restored.progress.toJson(), original.progress.toJson());
      expect(
        (restored.progress as QuantifiedProgress).overachieved,
        isTrue,
      );
    });

    test('serialization does not mutate the original item', () {
      final original = makeItem(
        dependsOn: {'b', 'a'},
        requires: {'z', 'x'},
      );

      final before = original.toJson();

      original.toJson();
      roundTrip(original);

      expect(original.toJson(), equals(before));
    });

    test('serialized JSON can be encoded and decoded by dart:convert', () {
      final original = makeItem(
        why: 'Important',
        progress: QuantifiedProgress(
          current: 3,
          target: 10,
          unit: 'units',
        ),
      );

      final encoded = jsonEncode(original.toJson());
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      final restored = Item.fromJson(decoded);

      expect(restored.toJson(), equals(original.toJson()));
    });
    test('missing required JSON fields are rejected', () {
      final valid = makeItem().toJson();

      for (final field in [
        'id',
        'kind',
        'title',
        'state',
        'progress',
        'createdAt',
        'updatedAt',
      ]) {
        final malformed = Map<String, dynamic>.from(valid)..remove(field);

        expect(
          () => Item.fromJson(malformed),
          throwsA(anything),
          reason: 'Missing "$field" should be rejected',
        );
      }
    });

    test('unknown item kind is rejected', () {
      final json = makeItem().toJson();
      json['kind'] = 'unknownKind';

      expect(
        () => Item.fromJson(json),
        throwsA(anything),
      );
    });

    test('unknown intention is rejected', () {
      final json = makeItem().toJson();
      json['state'] = {
        'intention': 'unknownIntention',
        'condition': 'ready',
      };

      expect(
        () => Item.fromJson(json),
        throwsA(anything),
      );
    });

    test('unknown condition is rejected', () {
      final json = makeItem().toJson();
      json['state'] = {
        'intention': 'pursuing',
        'condition': 'unknownCondition',
      };

      expect(
        () => Item.fromJson(json),
        throwsA(anything),
      );
    });

    test('invalid state combinations are rejected', () {
      final json = makeItem().toJson();
      json['state'] = {
        'intention': 'parked',
        'condition': 'active',
      };

      expect(
        () => Item.fromJson(json),
        throwsA(isA<InvalidStateException>()),
      );
    });

    test('unknown progress type is rejected', () {
      final json = makeItem().toJson();
      json['progress'] = {'type': 'unknownProgress'};

      expect(
        () => Item.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });

    test('unknown recurrence type is rejected', () {
      final json = makeItem(
        kind: ItemKind.routine,
        recurrence: EveryNDays(1),
      ).toJson();

      json['recurrence'] = {'type': 'unknownRecurrence'};

      expect(
        () => Item.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });

    test('invalid createdAt date is rejected', () {
      final json = makeItem().toJson();
      json['createdAt'] = 'not-a-date';

      expect(
        () => Item.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });

    test('invalid updatedAt date is rejected', () {
      final json = makeItem().toJson();
      json['updatedAt'] = 'not-a-date';

      expect(
        () => Item.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });

    test('invalid deadline date is rejected', () {
      final json = makeItem().toJson();
      json['deadline'] = 'not-a-date';

      expect(
        () => Item.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });

    test('missing dependsOn defaults to empty collection', () {
      final json = makeItem().toJson()..remove('dependsOn');

      final restored = Item.fromJson(json);

      expect(restored.dependsOn, isEmpty);
    });

    test('missing requires defaults to empty collection', () {
      final json = makeItem().toJson()..remove('requires');

      final restored = Item.fromJson(json);

      expect(restored.requires, isEmpty);
    });

    test('missing nullable fields default to null', () {
      final json = makeItem().toJson();

      for (final field in [
        'why',
        'body',
        'parentId',
        'areaId',
        'deadline',
        'recurrence',
        'importance',
        'effortMinutes',
      ]) {
        json.remove(field);
      }

      final restored = Item.fromJson(json);

      expect(restored.why, isNull);
      expect(restored.body, isNull);
      expect(restored.parentId, isNull);
      expect(restored.areaId, isNull);
      expect(restored.deadline, isNull);
      expect(restored.recurrence, isNull);
      expect(restored.importance, isNull);
      expect(restored.effortMinutes, isNull);
    });

    test('routine without recurrence is rejected', () {
      final json = makeItem(
        kind: ItemKind.routine,
        recurrence: EveryNDays(1),
      ).toJson();

      json['recurrence'] = null;

      expect(
        () => Item.fromJson(json),
        throwsA(anything),
      );
    });

    test('non-routine with recurrence is rejected', () {
      final json = makeItem().toJson();

      json['recurrence'] = EveryNDays(1).toJson();

      expect(
        () => Item.fromJson(json),
        throwsA(anything),
      );
    });

    test('invalid recurrence interval is rejected', () {
      final json = makeItem(
        kind: ItemKind.routine,
        recurrence: EveryNDays(1),
      ).toJson();

      json['recurrence'] = {
        'type': 'everyNDays',
        'days': 0,
        'graceDays': 0,
      };

      expect(
        () => Item.fromJson(json),
        throwsA(anything),
      );
    });

    test('invalid recurrence grace days are rejected', () {
      final json = makeItem(
        kind: ItemKind.routine,
        recurrence: EveryNDays(1),
      ).toJson();

      json['recurrence'] = {
        'type': 'everyNDays',
        'days': 1,
        'graceDays': 366,
      };

      expect(
        () => Item.fromJson(json),
        throwsA(anything),
      );
    });

    test('duplicate checklist IDs are rejected during deserialization', () {
      final json = makeItem().toJson();

      json['progress'] = {
        'type': 'checklist',
        'items': [
          {'id': 'duplicate', 'text': 'First', 'done': false},
          {'id': 'duplicate', 'text': 'Second', 'done': true},
        ],
      };

      expect(
        () => Item.fromJson(json),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('malformed JSON field types are rejected', () {
      final json = makeItem().toJson();
      json['id'] = 123;

      expect(
        () => Item.fromJson(json),
        throwsA(anything),
      );
    });

    test('null required fields are rejected', () {
      final json = makeItem().toJson();
      json['title'] = null;

      expect(
        () => Item.fromJson(json),
        throwsA(anything),
      );
    });

    group('Progress and occurrence serialization edge cases', () {
      test('empty checklist survives JSON round trip', () {
        final original = ChecklistProgress([]);

        final restored = Progress.fromJson(original.toJson());

        expect(restored, isA<ChecklistProgress>());
        expect((restored as ChecklistProgress).items, isEmpty);
        expect(restored.toJson(), original.toJson());
      });

      test('ChecklistItem defaults missing done to false', () {
        final restored = ChecklistItem.fromJson({
          'id': 'step-1',
          'text': 'Prepare workspace',
        });

        expect(restored.done, isFalse);
        expect(restored.note, isNull);
      });

      test('ChecklistItem preserves optional note and completion', () {
        const original = ChecklistItem(
          id: 'step-1',
          text: 'Run tests',
          done: true,
          note: 'All tests passed',
        );

        final restored = ChecklistItem.fromJson(original.toJson());

        expect(restored.toJson(), original.toJson());
      });

      test('checklist ordering survives JSON round trip', () {
        final original = ChecklistProgress(const [
          ChecklistItem(id: 'c', text: 'Third'),
          ChecklistItem(id: 'a', text: 'First'),
          ChecklistItem(id: 'b', text: 'Second'),
        ]);

        final restored =
            Progress.fromJson(jsonDecode(jsonEncode(original.toJson())));

        expect(
          (restored as ChecklistProgress).items.map((item) => item.id).toList(),
          ['c', 'a', 'b'],
        );
      });

      test('decimal quantified progress survives JSON round trip', () {
        final original = QuantifiedProgress(
          current: 12.75,
          target: 50.5,
          unit: 'hours',
        );

        final restored =
            Progress.fromJson(original.toJson()) as QuantifiedProgress;

        expect(restored.current, 12.75);
        expect(restored.target, 50.5);
        expect(restored.unit, 'hours');
      });

      test('zero quantified progress survives JSON round trip', () {
        final original = QuantifiedProgress(
          current: 0,
          target: 10,
          unit: 'tasks',
        );

        final restored =
            Progress.fromJson(original.toJson()) as QuantifiedProgress;

        expect(restored.current, 0);
        expect(restored.fraction, 0);
      });

      test('completed occurrence survives JSON round trip', () {
        final original = Occurrence(
          id: 'occ-1',
          routineId: 'routine-1',
          at: DateTime.utc(2026, 12, 1, 9),
          note: 'Completed normally',
        );

        final restored = Occurrence.fromJson(original.toJson());

        expect(restored.toJson(), original.toJson());
        expect(restored.skipped, isFalse);
        expect(restored.note, 'Completed normally');
      });

      test('skipped occurrence survives JSON round trip', () {
        final original = Occurrence(
          id: 'occ-2',
          routineId: 'routine-1',
          at: DateTime.utc(2026, 12, 2, 9),
          skipped: true,
          note: 'Exams',
        );

        final restored = Occurrence.fromJson(original.toJson());

        expect(restored.toJson(), original.toJson());
        expect(restored.skipped, isTrue);
        expect(restored.note, 'Exams');
      });

      test('occurrence defaults missing optional fields', () {
        final restored = Occurrence.fromJson({
          'id': 'occ-3',
          'routineId': 'routine-1',
          'at': '2026-12-03T09:00:00.000Z',
        });

        expect(restored.skipped, isFalse);
        expect(restored.note, isNull);
      });

      test('occurrence timestamps serialize in UTC', () {
        final local = DateTime(2026, 12, 4, 12);

        final original = Occurrence(
          id: 'occ-4',
          routineId: 'routine-1',
          at: local,
        );

        expect(
          original.toJson()['at'],
          local.toUtc().toIso8601String(),
        );
      });
    });
  });
}
