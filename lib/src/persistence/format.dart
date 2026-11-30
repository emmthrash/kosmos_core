/// Pure (no I/O) storage format: versioned envelope + CRC32 integrity check
/// + schema migrations. Human-readable JSON so data is never locked in.
library;

import 'dart:convert';

import '../engine/engine.dart';

const String storeFormat = 'kosmos-store';
const int storeVersion = 1; // envelope layout version

/// The file is damaged or fails validation. Safe to quarantine and recover.
class StoreCorruptException implements Exception {
  final String message;
  StoreCorruptException(this.message);
  @override
  String toString() => 'StoreCorruptException: $message';
}

/// The file was written by a NEWER KOSMOS. Never overwrite or "recover" it.
class StoreVersionException implements Exception {
  final String message;
  StoreVersionException(this.message);
  @override
  String toString() => 'StoreVersionException: $message';
}

typedef Migration = Map<String, dynamic> Function(Map<String, dynamic> data);

final List<int> _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
  }
  return c;
});

/// Standard CRC-32 (IEEE) of the UTF-8 bytes of [s].
int crc32(String s) {
  var c = 0xFFFFFFFF;
  for (final b in utf8.encode(s)) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

String crc32Hex(String s) => crc32(s).toRadixString(16).padLeft(8, '0');

/// Wrap an engine snapshot map in the checksummed envelope.
String encodeEnvelope(Map<String, dynamic> data) {
  final env = {
    'format': storeFormat,
    'version': storeVersion,
    'crc32': crc32Hex(jsonEncode(data)),
    'data': data,
  };
  return '${const JsonEncoder.withIndent('  ').convert(env)}\n';
}

String encodeStore(KosmosEngine engine) => encodeEnvelope(engine.toJson());

/// Parse, verify and migrate. Returns the engine snapshot map at the current
/// schema. Throws [StoreCorruptException] or [StoreVersionException].
Map<String, dynamic> decodeStore(
  String text, {
  Map<int, Migration> migrations = const {},
}) {
  Object? raw;
  try {
    raw = jsonDecode(text);
  } on FormatException catch (e) {
    throw StoreCorruptException('not valid JSON: ${e.message}');
  }
  if (raw is! Map<String, dynamic>) {
    throw StoreCorruptException('top level is not an object');
  }
  if (raw['format'] != storeFormat) {
    throw StoreCorruptException('not a KOSMOS store file');
  }
  final version = raw['version'];
  if (version is! int) throw StoreCorruptException('missing file version');
  if (version > storeVersion) {
    throw StoreVersionException(
        'file version $version is newer than supported $storeVersion');
  }
  final data = raw['data'];
  if (data is! Map<String, dynamic>) {
    throw StoreCorruptException('missing data section');
  }
  if (raw['crc32'] != crc32Hex(jsonEncode(data))) {
    throw StoreCorruptException('checksum mismatch');
  }
  return migrateData(data, migrations);
}

Map<String, dynamic> migrateData(
    Map<String, dynamic> data, Map<int, Migration> migrations) {
  final first = data['schema'];
  if (first is! int) throw StoreCorruptException('missing schema');
  if (first > KosmosEngine.schemaVersion) {
    throw StoreVersionException(
        'data schema $first is newer than supported ${KosmosEngine.schemaVersion}');
  }
  var schema = first;
  var cur = data;
  while (schema < KosmosEngine.schemaVersion) {
    final step = migrations[schema];
    if (step == null) {
      throw StoreCorruptException('no migration from schema $schema');
    }
    cur = step(cur);
    final next = cur['schema'];
    if (next is! int || next <= schema) {
      throw StoreCorruptException('migration from schema $schema did not advance');
    }
    schema = next;
  }
  return cur;
}

/// Text -> engine, mapping every parse/validation failure to
/// [StoreCorruptException].
KosmosEngine decodeEngine(
  String text, {
  DateTime Function()? now,
  Map<int, Migration> migrations = const {},
}) {
  final data = decodeStore(text, migrations: migrations);
  try {
    return KosmosEngine.fromJson(data, now: now);
  } catch (e) {
    throw StoreCorruptException('invalid snapshot: $e');
  }
}
