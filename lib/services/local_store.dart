import 'dart:convert';
import 'dart:math';
import 'package:shared_preferences/shared_preferences.dart';

/// Local persistence layer for offline-first support.
///
/// All reads/writes go through [SharedPreferences]. Data is stored in the
/// same JSON shapes the API returns so cached payloads can be replayed
/// directly. Keys are namespaced per entity so partial data survives
/// interrupted syncs and app restarts.
class LocalStore {
  SharedPreferences? _prefs;

  static int _idCounter = 0;

  Future<SharedPreferences> get _p async =>
      _prefs ??= await SharedPreferences.getInstance();

  /// Generates a client-side temporary id for entities created while offline.
  /// These are replaced with server ids during sync ([ApiClient] remaps them).
  static String newLocalId(String prefix) {
    _idCounter = (_idCounter + 1) % 1000;
    return 'local_${prefix}_${DateTime.now().microsecondsSinceEpoch}_${_idCounter}_${Random().nextInt(999)}';
  }

  static bool isLocalId(String id) => id.startsWith('local_');

  // ── Key helpers ──
  static const String novelsKey = 'zf_cache_novels';
  static const String userKey = 'zf_cache_user';
  static const String tombstonesKey = 'zf_tombstones';
  static const String idMapKey = 'zf_id_map';
  static const String queueKey = 'zf_sync_queue';

  static String novelKey(String id) => 'zf_cache_novel_$id';
  static String chapterKey(String id) => 'zf_cache_chapter_$id';
  static String chapterIndexKey(String novelId) => 'zf_chapter_index_$novelId';
  static String collectionKey(String name, String novelId) => 'zf_local_${name}_$novelId';
  static String readingKey(String novelId) => 'zf_reading_$novelId';

  // ── Generic JSON helpers ──
  Future<Map<String, dynamic>?> readJson(String key) async {
    final raw = (await _p).getString(key);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  Future<List<Map<String, dynamic>>> readJsonList(String key) async {
    final raw = (await _p).getString(key);
    if (raw == null) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    } catch (_) {}
    return [];
  }

  Future<void> writeJson(String key, Map<String, dynamic> value) async {
    await (await _p).setString(key, jsonEncode(value));
  }

  Future<void> writeJsonList(String key, List<Map<String, dynamic>> value) async {
    await (await _p).setString(key, jsonEncode(value));
  }

  Future<void> remove(String key) async {
    await (await _p).remove(key);
  }

  /// Copies [fromKey] to [toKey] and removes the old key (used for id remaps).
  Future<void> moveKey(String fromKey, String toKey) async {
    final prefs = await _p;
    final raw = prefs.getString(fromKey);
    if (raw == null) return;
    await prefs.setString(toKey, raw);
    await prefs.remove(fromKey);
  }

  // ── Novels list ──
  /// Returns the locally stored novel list (each entry a Novel JSON map).
  /// Tolerates both the legacy `{novels: [...]}` envelope and a bare list.
  Future<List<Map<String, dynamic>>> readNovels() async {
    final raw = (await _p).getString(novelsKey);
    if (raw == null) return [];
    try {
      final decoded = jsonDecode(raw);
      final List<dynamic> list;
      if (decoded is List) {
        list = decoded;
      } else if (decoded is Map<String, dynamic> && decoded['novels'] is List) {
        list = decoded['novels'] as List;
      } else {
        return [];
      }
      return list.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> writeNovels(List<Map<String, dynamic>> novels) async {
    await writeJson(novelsKey, {'novels': novels});
  }

  // ── Novel detail (novel + chapters payload) ──
  Future<Map<String, dynamic>?> readNovelDetail(String novelId) =>
      readJson(novelKey(novelId));

  Future<void> writeNovelDetail(String novelId, Map<String, dynamic> body) =>
      writeJson(novelKey(novelId), body);

  // ── Chapter index (metadata for every known chapter of a novel) ──
  Future<Map<String, Map<String, dynamic>>> readChapterIndex(String novelId) async {
    final raw = (await _p).getString(chapterIndexKey(novelId));
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded.map((k, v) => MapEntry(k, v is Map<String, dynamic> ? v : <String, dynamic>{}));
      }
    } catch (_) {}
    return {};
  }

  Future<void> writeChapterIndex(
    String novelId,
    Map<String, Map<String, dynamic>> index,
  ) async {
    await writeJson(chapterIndexKey(novelId), index.map((k, v) => MapEntry(k, v)));
  }

  // ── Chapter content cache ──
  Future<Map<String, dynamic>?> readChapter(String chapterId) =>
      readJson(chapterKey(chapterId));

  Future<void> writeChapter(Map<String, dynamic> chapterJson) async {
    final id = chapterJson['id'] as String?;
    if (id == null) return;
    await writeJson(chapterKey(id), {'chapter': chapterJson});
  }

  // ── Collections (characters / worldbuilding / notes) ──
  Future<List<Map<String, dynamic>>> readCollection(String name, String novelId) =>
      readJsonList(collectionKey(name, novelId));

  Future<void> writeCollection(
    String name,
    String novelId,
    List<Map<String, dynamic>> items,
  ) =>
      writeJsonList(collectionKey(name, novelId), items);

  // ── Tombstones (entities deleted locally, pending server delete) ──
  Future<Set<String>> readTombstones() async {
    final raw = (await _p).getStringList(tombstonesKey);
    return raw?.toSet() ?? {};
  }

  Future<void> _writeTombstones(Set<String> tombstones) async {
    await (await _p).setStringList(tombstonesKey, tombstones.toList());
  }

  Future<void> addTombstone(String key) async {
    final t = await readTombstones();
    t.add(key);
    await _writeTombstones(t);
  }

  Future<void> removeTombstone(String key) async {
    final t = await readTombstones();
    if (t.remove(key)) await _writeTombstones(t);
  }

  Future<bool> isTombstoned(String key) async => (await readTombstones()).contains(key);

  // ── Local→server id map (populated as queued creates sync) ──
  Future<Map<String, String>> readIdMap() async {
    final raw = (await _p).getString(idMapKey);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded.map((k, v) => MapEntry(k, v.toString()));
      }
    } catch (_) {}
    return {};
  }

  Future<void> setIdMapEntry(String localId, String serverId) async {
    final map = await readIdMap();
    map[localId] = serverId;
    await writeJson(idMapKey, map);
  }

  /// Resolves a possibly-temporary id to its server id (identity if unknown).
  Future<String> resolveId(String id) async {
    final map = await readIdMap();
    return map[id] ?? id;
  }

  // ── Sync queue ──
  Future<List<Map<String, dynamic>>> readQueue() =>
      readJsonList(queueKey);

  Future<void> writeQueue(List<Map<String, dynamic>> items) =>
      writeJsonList(queueKey, items);

  // ── Reading progress ──
  Future<Map<String, dynamic>?> readReadingProgress(String novelId) =>
      readJson(readingKey(novelId));

  Future<void> writeReadingProgress(String novelId, Map<String, dynamic> progress) =>
      writeJson(readingKey(novelId), progress);
}
