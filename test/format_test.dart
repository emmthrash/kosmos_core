import 'dart:convert';

import 'package:kosmos_core/kosmos_core.dart';
import 'package:test/test.dart';

KosmosEngine sample() {
  var t = DateTime.utc(2026, 11, 29);
  final e = KosmosEngine(now: () {
    t = t.add(const Duration(minutes: 1));
    return t;
  });
  e.create(ItemKind.mission, 'M', why: 'Ünïcode ✓');
  e.create(ItemKind.task, 'T');
  return e;
}

Matcher get corrupt => throwsA(isA<StoreCorruptException>());

void main() {
  test('crc32 matches the standard check value', () {
    expect(crc32Hex('123456789'), 'cbf43926');
    expect(crc32Hex(''), '00000000');
  });

  test('encode/decode round trip, including non-ASCII', () {
    final e = sample();
    final text = encodeStore(e);
    expect(text, contains('"format": "kosmos-store"'));
    final r = decodeEngine(text);
    expect(jsonEncode(r.toJson()), jsonEncode(e.toJson()));
    expect(r.items.first.why, 'Ünïcode ✓');
  });

  test('garbage, truncation and foreign files are corrupt', () {
    final text = encodeStore(sample());
    expect(() => decodeStore('not json'), corrupt);
    expect(() => decodeStore(text.substring(0, text.length ~/ 2)), corrupt);
    expect(() => decodeStore('[]'), corrupt);
    expect(() => decodeStore('{"format":"other"}'), corrupt);
    expect(() => decodeStore(''), corrupt);
  });

  test('tampered content fails the checksum', () {
    final text = encodeStore(sample()).replaceFirst('"T"', '"X"');
    expect(() => decodeStore(text), corrupt);
  });

  test('newer file version is refused, not treated as corrupt', () {
    final env = jsonDecode(encodeStore(sample())) as Map<String, dynamic>;
    env['version'] = 99;
    expect(() => decodeStore(jsonEncode(env)),
        throwsA(isA<StoreVersionException>()));
  });

  test('newer data schema is refused', () {
    final data = sample().toJson();
    data['schema'] = 99;
    expect(() => decodeStore(encodeEnvelope(data)),
        throwsA(isA<StoreVersionException>()));
  });

  test('schema migration runs from an older schema', () {
    final data = sample().toJson();
    data['schema'] = 0;
    data['things'] = data.remove('items'); // v0 called items "things"
    final text = encodeEnvelope(data);
    // no migration registered -> corrupt (cannot interpret)
    expect(() => decodeStore(text), corrupt);
    final migrated = decodeStore(text, migrations: {
      0: (d) {
        final n = Map<String, dynamic>.from(d);
        n['items'] = n.remove('things');
        n['schema'] = 1;
        return n;
      },
    });
    expect(migrated['schema'], 1);
    expect(KosmosEngine.fromJson(migrated).items.length, 2);
  });

  test('a migration that does not advance the schema is rejected', () {
    final data = sample().toJson();
    data['schema'] = 0;
    expect(
        () => decodeStore(encodeEnvelope(data), migrations: {0: (d) => d}),
        corrupt);
  });

  test('valid envelope with an invalid snapshot is corrupt', () {
    final data = sample().toJson();
    (data['items'] as List).removeLast(); // events now reference nothing live
    final j = jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
    (j['items'] as List).add({'id': 'bad'}); // malformed item
    expect(() => decodeEngine(encodeEnvelope(j)), corrupt);
  });
}
