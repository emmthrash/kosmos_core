import 'package:kosmos_core/kosmos_core.dart';
import 'package:test/test.dart';

void main() {
  group('QuantifiedProgress', () {
    test('37/100 summary and fraction', () {
      final p = QuantifiedProgress(current: 37, target: 100, unit: 'problems');
      expect(p.summary, '37 / 100 problems');
      expect(p.fraction, closeTo(0.37, 1e-9));
    });
    test('no 100% ceiling', () {
      final p = QuantifiedProgress(current: 120, target: 100);
      expect(p.fraction, closeTo(1.2, 1e-9));
      expect(p.overachieved, isTrue);
    });
    test('record and retarget keep current', () {
      final p = QuantifiedProgress(current: 10, target: 100).record(5).withTarget(50);
      expect(p.current, 15);
      expect(p.target, 50);
    });
    test('rejects bad values', () {
      expect(() => QuantifiedProgress(current: -1, target: 10), throwsArgumentError);
      expect(() => QuantifiedProgress(current: 0, target: 0), throwsArgumentError);
    });
  });

  group('ChecklistProgress', () {
    ChecklistProgress make() => ChecklistProgress(const [
          ChecklistItem(id: 'a', text: 'Work area prepared'),
          ChecklistItem(id: 'b', text: 'Materials checked'),
        ]);
    test('empty has null fraction', () {
      expect(ChecklistProgress([]).fraction, isNull);
    });
    test('setDone, reopen, summary', () {
      var c = make().setDone('a', true);
      expect(c.summary, '1 / 2 steps');
      expect(c.fraction, 0.5);
      c = c.setDone('b', true);
      expect(c.allDone, isTrue);
      c = c.setDone('a', false); // reopening
      expect(c.allDone, isFalse);
    });
    test('duplicate ids and unknown ids rejected', () {
      expect(() => ChecklistProgress(const [
            ChecklistItem(id: 'a', text: 'x'),
            ChecklistItem(id: 'a', text: 'y'),
          ]), throwsArgumentError);
      expect(() => make().setDone('zzz', true), throwsArgumentError);
    });
    test('list is unmodifiable', () {
      expect(() => make().items.add(const ChecklistItem(id: 'c', text: 'z')),
          throwsUnsupportedError);
    });
  });

  group('Progress and Item json', () {
    test('round trips', () {
      for (final p in <Progress>[
        const NoProgress(),
        ChecklistProgress(const [ChecklistItem(id: 'a', text: 't', done: true)]),
        QuantifiedProgress(current: 3, target: 9, unit: 'u'),
      ]) {
        expect(Progress.fromJson(p.toJson()).toJson(), p.toJson());
      }
    });
    test('finishing checklist does not complete the item', () {
      final item = Item(
        id: 'm1',
        kind: ItemKind.mission,
        title: 'Electrical qualification',
        progress: ChecklistProgress(const [ChecklistItem(id: 'a', text: 'x', done: true)]),
        createdAt: DateTime.utc(2026, 11, 29),
      );
      expect((item.progress as ChecklistProgress).allDone, isTrue);
      expect(item.state.intention, Intention.pursuing);
    });
    test('Item json round trip and invariants', () {
      final item = Item(
        id: 't1',
        kind: ItemKind.task,
        title: 'Test continuity',
        dependsOn: {'t0'},
        createdAt: DateTime.utc(2026, 11, 29),
        deadline: DateTime.utc(2026, 12, 5),
      );
      expect(Item.fromJson(item.toJson()).toJson(), item.toJson());
      expect(() => Item(id: 'x', kind: ItemKind.task, title: '  ',
          createdAt: DateTime.utc(2026)), throwsArgumentError);
      expect(() => Item(id: 'x', kind: ItemKind.task, title: 'a',
          dependsOn: {'x'}, createdAt: DateTime.utc(2026)), throwsArgumentError);
    });
  });
}
