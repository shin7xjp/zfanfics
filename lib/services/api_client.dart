import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/api_config.dart';
import '../models/models.dart';
import 'local_store.dart';

/// Thrown internally when a request fails at the network level
/// (no connectivity, DNS failure, timeout, TLS error).
class _OfflineFailure implements Exception {
  const _OfflineFailure();

  @override
  String toString() => 'No internet connection.';
}

/// Offline-first API client.
///
/// Reads are served from [LocalStore] first/fallback so previously
/// synchronized content is always available without internet. Writes are
/// applied locally and queued in [LocalStore.queueKey] when the network is
/// unreachable, then flushed by [syncNow] (on reconnect, app start, and a
/// periodic timer in the UI layer).
class ApiClient extends ChangeNotifier {
  static const String baseUrl = apiBaseUrl;
  static const String _cookieKey = 'zfanfics_session_cookie';

  final LocalStore _store = LocalStore();

  String? _cookie;
  bool _online = true;
  bool _syncing = false;
  int _pendingOps = 0;
  List<Novel>? _novelsCache;
  DateTime? _novelsCacheAt;
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  /// Whether the device currently appears to have connectivity.
  bool get isOnline => _online;

  /// Number of queued mutations waiting to be synced.
  int get pendingOps => _pendingOps;

  DateTime? lastSyncAt;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _cookie = prefs.getString(_cookieKey);
    _pendingOps = (await _store.readQueue()).length;

    try {
      final conn = Connectivity();
      final results = await conn.checkConnectivity();
      _online = results.any((r) => r != ConnectivityResult.none);
      _connSub = conn.onConnectivityChanged.listen((results) {
        final online = results.any((r) => r != ConnectivityResult.none);
        final wasOffline = !_online;
        _setOnline(online);
        if (online && wasOffline) unawaited(syncNow());
      });
    } catch (_) {}

    unawaited(syncNow());
  }

  @override
  void dispose() {
    _connSub?.cancel();
    super.dispose();
  }

  void _setOnline(bool value) {
    if (_online == value) return;
    _online = value;
    notifyListeners();
  }

  void _markOnline() => _setOnline(true);

  void _markOffline() => _setOnline(false);

  bool _isNetworkError(Object e) =>
      e is SocketException ||
      e is TimeoutException ||
      e is http.ClientException ||
      e is HandshakeException ||
      e is IOException;

  /// Sends a request, marking connectivity state. Network-level failures are
  /// rethrown as [_OfflineFailure]; HTTP responses (any status) are returned.
  Future<http.Response> _send(Future<http.Response> Function() request) async {
    try {
      final res = await request().timeout(const Duration(seconds: 15));
      _markOnline();
      return res;
    } catch (e) {
      if (_isNetworkError(e)) {
        _markOffline();
        throw const _OfflineFailure();
      }
      rethrow;
    }
  }

  Future<http.Response> _get(String path) =>
      _send(() => http.get(Uri.parse('$baseUrl$path'), headers: _headers));

  Future<http.Response> _post(String path, [Map<String, dynamic>? body]) =>
      _send(() => http.post(
            Uri.parse('$baseUrl$path'),
            headers: _headers,
            body: body == null ? null : jsonEncode(body),
          ));

  Future<http.Response> _put(String path, Map<String, dynamic> body) =>
      _send(() => http.put(
            Uri.parse('$baseUrl$path'),
            headers: _headers,
            body: jsonEncode(body),
          ));

  Future<http.Response> _patch(String path, Map<String, dynamic> body) =>
      _send(() => http.patch(
            Uri.parse('$baseUrl$path'),
            headers: _headers,
            body: jsonEncode(body),
          ));

  Future<http.Response> _delete(String path) =>
      _send(() => http.delete(Uri.parse('$baseUrl$path'), headers: _headers));

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_cookie case final c?) 'Cookie': c,
      };

  // ── Sync queue ──

  Future<void> _refreshPending() async {
    final n = (await _store.readQueue()).length;
    if (n != _pendingOps) {
      _pendingOps = n;
      notifyListeners();
    } else {
      _pendingOps = n;
    }
  }

  /// Queues a mutation for later sync. Items with the same dedupe [key]
  /// (method + path + optional discriminator) replace earlier entries so
  /// repeated edits don't accumulate duplicates.
  Future<void> _enqueue({
    required String method,
    required String path,
    Map<String, dynamic>? body,
    String? tombstone,
    List<String>? localIds,
    Map<String, dynamic>? meta,
  }) async {
    final queue = await _store.readQueue();
    final key = '$method $path${localIds != null && localIds.isNotEmpty ? ' ${localIds.join(',')}' : ''}';
    queue.removeWhere((i) => i['key'] == key);
    queue.add({
      'key': key,
      'method': method,
      'path': path,
      'body': body,
      'ts': DateTime.now().millisecondsSinceEpoch,
      'retries': 0,
      if (tombstone != null) 'tombstone': tombstone,
      if (localIds != null) 'local_ids': localIds,
      if (meta != null) 'meta': meta,
    });
    await _store.writeQueue(queue);
    await _refreshPending();
  }

  /// Flushes the pending mutation queue, then refreshes locally cached
  /// novels/chapters from the server. Safe to call repeatedly — concurrent
  /// invocations are coalesced.
  Future<int> syncNow() async {
    if (_syncing) return 0;
    _syncing = true;
    int synced = 0;
    try {
      synced = await _flushQueue();
      if (!_online) return synced;
      await _refreshCaches();
      lastSyncAt = DateTime.now();
    } finally {
      _syncing = false;
      notifyListeners();
    }
    return synced;
  }

  /// Backwards-compatible alias used by older call sites.
  Future<int> syncPendingQueue() => syncNow();

  Future<int> _flushQueue() async {
    final queue = await _store.readQueue();
    if (queue.isEmpty) return 0;

    int synced = 0;
    final remaining = <Map<String, dynamic>>[];

    for (int i = 0; i < queue.length; i++) {
      final item = Map<String, dynamic>.from(queue[i]);
      await _rewriteItemIds(item);

      final method = item['method'] as String? ?? '';
      final path = item['path'] as String? ?? '';
      final body = item['body'] is Map ? Map<String, dynamic>.from(item['body'] as Map) : null;

      try {
        final res = await _sendQueueRequest(method, path, body);
        final status = res.statusCode;
        final permanent = status >= 400 && status < 500;
        if ((status >= 200 && status < 300) || permanent) {
          if (status >= 200 && status < 300) synced++;
          await _afterItemSynced(item, res);
          continue;
        }
        // 5xx and other unexpected statuses: retry later.
        item['retries'] = ((item['retries'] as num?)?.toInt() ?? 0) + 1;
        remaining.add(item);
        remaining.addAll(queue.sublist(i + 1).map((e) => Map<String, dynamic>.from(e)));
        break;
      } on _OfflineFailure {
        item['retries'] = ((item['retries'] as num?)?.toInt() ?? 0) + 1;
        remaining.add(item);
        remaining.addAll(queue.sublist(i + 1).map((e) => Map<String, dynamic>.from(e)));
        break;
      } catch (_) {
        item['retries'] = ((item['retries'] as num?)?.toInt() ?? 0) + 1;
        remaining.add(item);
        remaining.addAll(queue.sublist(i + 1).map((e) => Map<String, dynamic>.from(e)));
        break;
      }
    }

    await _store.writeQueue(remaining);
    await _refreshPending();
    return synced;
  }

  Future<http.Response> _sendQueueRequest(
    String method,
    String path,
    Map<String, dynamic>? body,
  ) {
    final uri = Uri.parse('$baseUrl$path');
    switch (method) {
      case 'PUT':
        return _send(() => http.put(uri, headers: _headers, body: jsonEncode(body)));
      case 'POST':
        return _send(() => http.post(uri, headers: _headers, body: jsonEncode(body)));
      case 'DELETE':
        return _send(() => http.delete(uri, headers: _headers));
      case 'PATCH':
        return _send(() => http.patch(uri, headers: _headers, body: jsonEncode(body)));
      default:
        throw StateError('Unsupported queued method: $method');
    }
  }

  /// Rewrites temporary local ids inside a queued item to their server ids
  /// (populated as earlier create operations in the queue succeed).
  Future<void> _rewriteItemIds(Map<String, dynamic> item) async {
    final idMap = await _store.readIdMap();
    if (idMap.isEmpty) return;
    String rewrite(String s) {
      var out = s;
      idMap.forEach((local, server) {
        if (local != server) out = out.replaceAll(local, server);
      });
      return out;
    }

    final path = item['path'];
    if (path is String) item['path'] = rewrite(path);
    final body = item['body'];
    if (body is Map) {
      item['body'] = _rewriteJson(body, rewrite);
    }
    final meta = item['meta'];
    if (meta is Map) {
      item['meta'] = _rewriteJson(meta, rewrite);
    }
    final localIds = item['local_ids'];
    if (localIds is List) {
      item['local_ids'] = localIds.map((e) => rewrite('$e')).toList();
    }
  }

  dynamic _rewriteJson(dynamic value, String Function(String) rewrite) {
    if (value is String) return rewrite(value);
    if (value is Map) {
      return value.map((k, v) => MapEntry(k, _rewriteJson(v, rewrite)));
    }
    if (value is List) {
      return value.map((e) => _rewriteJson(e, rewrite)).toList();
    }
    return value;
  }

  /// Runs after a queued item reaches the server (success or permanent
  /// client error): resolves id remaps, removes tombstones, and cleans up
  /// temporary local artifacts.
  Future<void> _afterItemSynced(Map<String, dynamic> item, http.Response res) async {
    final method = item['method'] as String? ?? '';
    final path = item['path'] as String? ?? '';
    final tombstone = item['tombstone'] as String?;
    final localIds = (item['local_ids'] as List?)?.whereType<String>().toList() ?? const [];
    final meta = item['meta'] is Map ? Map<String, dynamic>.from(item['meta'] as Map) : <String, dynamic>{};
    final ok = res.statusCode >= 200 && res.statusCode < 300;

    if (tombstone != null) await _store.removeTombstone(tombstone);

    if (!ok) {
      // Permanently rejected: drop temporary local artifacts so they don't
      // linger as phantom entries.
      for (final lid in localIds) {
        await _removeLocalCreateArtifacts(lid, path, meta);
      }
      return;
    }

    if (method == 'POST' && localIds.isNotEmpty) {
      final serverId = _extractServerId(res);
      final novelId = meta['novel_id'] as String?;
      for (final lid in localIds) {
        if (serverId != null) {
          await _store.setIdMapEntry(lid, serverId);
          await _remapEntity(lid, serverId, path, novelId);
        } else {
          await _removeSyncedCreateArtifacts(lid, path, novelId);
        }
      }
    }

    // A successful DELETE means the entity is gone server-side: purge caches.
    if (method == 'DELETE') {
      await _purgeEntityCaches(path);
    }
  }

  String? _extractServerId(http.Response res) {
    try {
      final data = jsonDecode(res.body);
      if (data is! Map<String, dynamic>) return null;
      if (data['id'] is String) return data['id'] as String;
      for (final v in data.values) {
        if (v is Map<String, dynamic> && v['id'] is String) {
          return v['id'] as String;
        }
      }
    } catch (_) {}
    return null;
  }

  /// After a create syncs, rename all local keys/data that referenced the
  /// temporary id so existing screens and queued operations stay consistent.
  Future<void> _remapEntity(
    String localId,
    String serverId,
    String path,
    String? novelId,
  ) async {
    if (path == '/api/novels') {
      await _remapNovelId(localId, serverId);
    } else if (path.startsWith('/api/chapters/')) {
      await _remapChapterId(localId, serverId, novelId ?? '');
    } else {
      // characters / worldbuilding / notes: temp entry is removed and the
      // server copy arrives on the next fetch.
      await _removeSyncedCreateArtifacts(localId, path, novelId);
    }
  }

  Future<void> _remapNovelId(String oldId, String newId) async {
    await _store.moveKey(LocalStore.novelKey(oldId), LocalStore.novelKey(newId));
    await _store.moveKey(LocalStore.chapterIndexKey(oldId), LocalStore.chapterIndexKey(newId));
    for (final name in ['characters', 'worldbuilding', 'notes']) {
      await _store.moveKey(
        LocalStore.collectionKey(name, oldId),
        LocalStore.collectionKey(name, newId),
      );
    }
    await _store.moveKey(LocalStore.readingKey(oldId), LocalStore.readingKey(newId));

    // Update the novels list entry.
    final novels = await _store.readNovels();
    var changed = false;
    for (final n in novels) {
      if (n['id'] == oldId) {
        n['id'] = newId;
        changed = true;
      }
    }
    if (changed) await _store.writeNovels(novels);

    // Update the stored detail payload and chapter index novel_id fields.
    final detail = await _store.readNovelDetail(newId);
    if (detail != null) {
      final novel = detail['novel'];
      if (novel is Map && novel['id'] == oldId) novel['id'] = newId;
      final chapters = detail['chapters'];
      if (chapters is List) {
        for (final c in chapters) {
          if (c is Map && c['novel_id'] == oldId) c['novel_id'] = newId;
        }
      }
      await _store.writeNovelDetail(newId, detail);
    }
    final index = await _store.readChapterIndex(newId);
    var idxChanged = false;
    for (final entry in index.values) {
      if (entry['novel_id'] == oldId) {
        entry['novel_id'] = newId;
        idxChanged = true;
      }
    }
    if (idxChanged) await _store.writeChapterIndex(newId, index);
    _novelsCache = null;
    _novelsCacheAt = null;
  }

  Future<void> _remapChapterId(String oldId, String newId, String novelId) async {
    if (novelId.isEmpty) return;
    await _store.moveKey(LocalStore.chapterKey(oldId), LocalStore.chapterKey(newId));
    await _store.moveKey('zf_draft_$oldId', 'zf_draft_$newId');

    final index = await _store.readChapterIndex(novelId);
    final entry = index.remove(oldId);
    if (entry != null) {
      entry['id'] = newId;
      index[newId] = entry;
      await _store.writeChapterIndex(novelId, index);
    }

    final detail = await _store.readNovelDetail(novelId);
    if (detail != null) {
      final chapters = detail['chapters'];
      if (chapters is List) {
        var changed = false;
        for (final c in chapters) {
          if (c is Map && c['id'] == oldId) {
            c['id'] = newId;
            changed = true;
          }
        }
        if (changed) await _store.writeNovelDetail(novelId, detail);
      }
    }
  }

  /// Removes a locally-created entity that has been confirmed on the server
  /// (the authoritative copy will arrive on the next fetch).
  Future<void> _removeSyncedCreateArtifacts(String localId, String path, String? novelId) async {
    if (path == '/api/novels') {
      // Novel creates are remapped instead; nothing to remove.
      return;
    }
    if (path.startsWith('/api/chapters/') && novelId != null) {
      // Chapter creates are remapped; nothing to remove.
      return;
    }
    final collection = _collectionNameForPath(path);
    if (collection != null && novelId != null) {
      final items = await _store.readCollection(collection, novelId);
      items.removeWhere((i) => i['id'] == localId);
      await _store.writeCollection(collection, novelId, items);
    }
  }

  /// Removes local artifacts for a create that the server permanently rejected.
  Future<void> _removeLocalCreateArtifacts(String localId, String path, Map<String, dynamic> meta) async {
    final novelId = meta['novel_id'] as String?;
    if (path == '/api/novels') {
      final novels = await _store.readNovels();
      novels.removeWhere((n) => n['id'] == localId);
      await _store.writeNovels(novels);
      await _store.remove(LocalStore.novelKey(localId));
      await _store.remove(LocalStore.chapterIndexKey(localId));
      return;
    }
    if (path.startsWith('/api/chapters/') && novelId != null) {
      final index = await _store.readChapterIndex(novelId);
      index.remove(localId);
      await _store.writeChapterIndex(novelId, index);
      await _store.remove(LocalStore.chapterKey(localId));
      await _store.remove('zf_draft_$localId');
      return;
    }
    final collection = _collectionNameForPath(path);
    if (collection != null && novelId != null) {
      final items = await _store.readCollection(collection, novelId);
      items.removeWhere((i) => i['id'] == localId);
      await _store.writeCollection(collection, novelId, items);
    }
  }

  String? _collectionNameForPath(String path) {
    if (path.startsWith('/api/characters/')) return 'characters';
    if (path.startsWith('/api/worldbuilding/')) return 'worldbuilding';
    if (path.startsWith('/api/notes/')) return 'notes';
    return null;
  }

  /// Removes all locally cached data for an entity confirmed deleted.
  Future<void> _purgeEntityCaches(String path) async {
    final segments = path.split('/').where((s) => s.isNotEmpty).toList();
    // /api/novels/{id} or /api/chapters/{novelId}/{chapterId} or
    // /api/{collection}/{novelId}/{id}
    if (segments.length >= 3 && segments[1] == 'novels') {
      final id = segments[2];
      await _store.remove(LocalStore.novelKey(id));
      await _store.remove(LocalStore.chapterIndexKey(id));
      for (final name in ['characters', 'worldbuilding', 'notes']) {
        await _store.remove(LocalStore.collectionKey(name, id));
      }
      await _store.remove(LocalStore.readingKey(id));
      final index = await _store.readChapterIndex(id);
      for (final chapterId in index.keys) {
        await _store.remove(LocalStore.chapterKey(chapterId));
      }
      final novels = await _store.readNovels();
      novels.removeWhere((n) => n['id'] == id);
      await _store.writeNovels(novels);
      _novelsCache = null;
      _novelsCacheAt = null;
    } else if (segments.length >= 4 && segments[1] == 'chapters') {
      final chapterId = segments[3];
      await _store.remove(LocalStore.chapterKey(chapterId));
      await _store.remove('zf_draft_$chapterId');
      final novelId = segments[2];
      final index = await _store.readChapterIndex(novelId);
      if (index.remove(chapterId) != null) {
        await _store.writeChapterIndex(novelId, index);
      }
      final detail = await _store.readNovelDetail(novelId);
      if (detail != null) {
        final chapters = detail['chapters'];
        if (chapters is List) {
          chapters.removeWhere((c) => c is Map && c['id'] == chapterId);
          await _store.writeNovelDetail(novelId, detail);
        }
      }
    } else if (segments.length >= 4) {
      final collection = _collectionNameForPath(path);
      final novelId = segments[2];
      final id = segments[3];
      if (collection != null) {
        final items = await _store.readCollection(collection, novelId);
        items.removeWhere((i) => i['id'] == id);
        await _store.writeCollection(collection, novelId, items);
      }
    }
  }

  /// Refreshes server-backed caches after a sync pass.
  Future<void> _refreshCaches() async {
    try {
      await getNovels(forceRefresh: true);
    } catch (_) {}
    final novels = await _store.readNovels();
    for (final n in novels) {
      final id = n['id'] as String?;
      if (id == null || LocalStore.isLocalId(id)) continue;
      try {
        await getNovel(id);
      } catch (_) {}
    }
  }

  // ── Auth ──
  Future<User?> getMe() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final res = await _get('/api/auth/me');
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (data['user'] == null) return null;
      await prefs.setString(LocalStore.userKey, jsonEncode(data['user']));
      return User.fromJson(data['user'] as Map<String, dynamic>);
    } catch (_) {
      // Offline fallback: return cached user if session cookie exists
      if (_cookie != null) {
        final cached = prefs.getString(LocalStore.userKey);
        if (cached != null) {
          return User.fromJson(jsonDecode(cached) as Map<String, dynamic>);
        }
      }
      return null;
    }
  }

  Future<User> login(String identifier, String password) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/auth/login'),
      headers: _headers,
      body: jsonEncode({'identifier': identifier, 'password': password}),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw Exception(data['error'] ?? 'Failed to sign in.');
    }
    await _saveCookie(res);
    _markOnline();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(LocalStore.userKey, jsonEncode(data['user']));
    unawaited(syncNow());
    return User.fromJson(data['user'] as Map<String, dynamic>);
  }

  Future<User> register(String username, String email, String password) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/auth/register'),
      headers: _headers,
      body: jsonEncode({'username': username, 'email': email, 'password': password}),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 201) {
      throw Exception(data['error'] ?? 'Failed to register.');
    }
    await _saveCookie(res);
    _markOnline();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(LocalStore.userKey, jsonEncode(data['user']));
    unawaited(syncNow());
    return User.fromJson(data['user'] as Map<String, dynamic>);
  }

  Future<void> logout() async {
    try {
      await http.post(Uri.parse('$baseUrl/api/auth/logout'), headers: _headers);
    } catch (_) {}
    await clearCookie();
  }

  Future<void> _saveCookie(http.Response res) async {
    final setCookie = res.headers['set-cookie'];
    if (setCookie != null && setCookie.contains('zfanfics_session=')) {
      final raw = setCookie.split(';').first.trim();
      _cookie = raw;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cookieKey, raw);
    }
  }

  Future<void> clearCookie() async {
    _cookie = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cookieKey);
  }

  // ── Merge helpers ──

  static Novel? _tryNovel(Map<String, dynamic> m) {
    try {
      return Novel.fromJson(m);
    } catch (_) {
      return null;
    }
  }

  static Chapter? _tryChapter(Map<String, dynamic> m) {
    try {
      return Chapter.fromJson(m);
    } catch (_) {
      return null;
    }
  }

  /// Whether the sync queue contains a pending write for [path] (exact match
  /// on method+path, e.g. `PUT /api/novels/abc`).
  Future<bool> _hasPendingWrite(List<Map<String, dynamic>> queue, String method, String path) async {
    for (final item in queue) {
      if (item['method'] == method && item['path'] == path) return true;
    }
    return false;
  }

  Future<List<Novel>> _mergeNovels(List<Novel> server, List<Map<String, dynamic>> localRaw) async {
    final tombstones = await _store.readTombstones();
    final queue = await _store.readQueue();
    final result = <String, Novel>{};
    for (final n in server) {
      if (tombstones.contains('novel:${n.id}')) continue;
      result[n.id] = n;
    }
    for (final m in localRaw) {
      final n = _tryNovel(m);
      if (n == null) continue;
      if (tombstones.contains('novel:${n.id}')) continue;
      // Local entries win only while they represent unsynced work; synced
      // entities absent from the server response are treated as deleted.
      final keepLocal = LocalStore.isLocalId(n.id) ||
          await _hasPendingWrite(queue, 'PUT', '/api/novels/${n.id}');
      if (keepLocal) {
        result[n.id] = n;
      }
    }
    return result.values.toList();
  }

  // ── Novels ──

  /// Locally cached novels without touching the network.
  Future<List<Novel>> getCachedNovels() async {
    final raw = await _store.readNovels();
    return raw.map(_tryNovel).whereType<Novel>().toList();
  }

  Future<List<Novel>> getNovels({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _novelsCache != null &&
        _novelsCacheAt != null &&
        DateTime.now().difference(_novelsCacheAt!).inSeconds < 30) {
      return _novelsCache!;
    }

    final localRaw = await _store.readNovels();
    final local = localRaw.map(_tryNovel).whereType<Novel>().toList();

    if (!_online) {
      _novelsCache = local;
      _novelsCacheAt = DateTime.now();
      return local;
    }

    try {
      final res = await _get('/api/novels');
      if (res.statusCode != 200) throw Exception('Failed to load novels');
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final server = (data['novels'] as List)
          .map((e) => Novel.fromJson(e as Map<String, dynamic>))
          .toList();
      final merged = await _mergeNovels(server, localRaw);
      await _store.writeNovels(merged.map((n) => n.toJson()).toList());
      _novelsCache = merged;
      _novelsCacheAt = DateTime.now();
      return merged;
    } catch (_) {
      // Network failure or server error: serve whatever is stored locally.
      // Never wipe valid local content because a request failed.
      _novelsCache = local;
      _novelsCacheAt = DateTime.now();
      return local;
    }
  }

  /// Locally stored novel detail without touching the network.
  Future<(Novel, List<Chapter>)?> peekNovel(String id) async {
    final resolved = await _store.resolveId(id);
    final detail = await _store.readNovelDetail(resolved);
    if (detail != null) {
      final novelJson = detail['novel'];
      final chaptersJson = detail['chapters'];
      if (novelJson is Map<String, dynamic> && chaptersJson is List) {
        final novel = _tryNovel(novelJson);
        if (novel == null) return null;
        return (
          novel,
          chaptersJson
              .whereType<Map<String, dynamic>>()
              .map(_tryChapter)
              .whereType<Chapter>()
              .toList(),
        );
      }
    }
    // Reconstruct from the novels list + chapter index.
    final novels = await _store.readNovels();
    Map<String, dynamic>? novelJson;
    for (final n in novels) {
      if (n['id'] == resolved) {
        novelJson = n;
        break;
      }
    }
    if (novelJson == null) return null;
    final novel = _tryNovel(novelJson);
    if (novel == null) return null;
    final index = await _store.readChapterIndex(resolved);
    final chapters = index.values
        .map(_tryChapter)
        .whereType<Chapter>()
        .toList()
      ..sort((a, b) => a.position.compareTo(b.position));
    return (novel, chapters);
  }

  Future<(Novel, List<Chapter>)> getNovel(String id) async {
    final resolved = await _store.resolveId(id);

    if (_online) {
      try {
        final res = await _get('/api/novels/$resolved');
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final novel = Novel.fromJson(data['novel'] as Map<String, dynamic>);
          final serverChapters = (data['chapters'] as List)
              .map((e) => Chapter.fromJson(e as Map<String, dynamic>))
              .toList();
          final merged = await _mergeNovelDetail(novel, serverChapters, resolved);
          await _storeChapters(resolved, merged.$2);
          await _store.writeNovelDetail(resolved, {
            'novel': merged.$1.toJson(),
            'chapters': merged.$2.map((c) => c.toJson()).toList(),
          });
          return merged;
        }
        // Non-200 (incl. 404): fall through to local data. A locally stored
        // novel is never reported missing just because the API failed.
      } catch (_) {
        // Network failure: fall through to local data.
      }
    }

    final local = await peekNovel(resolved);
    if (local != null) return local;
    throw Exception('Novel not found');
  }

  Future<(Novel, List<Chapter>)> _mergeNovelDetail(
    Novel novel,
    List<Chapter> serverChapters,
    String novelId,
  ) async {
    final tombstones = await _store.readTombstones();
    final queue = await _store.readQueue();
    final index = await _store.readChapterIndex(novelId);

    final result = <String, Chapter>{};
    for (final c in serverChapters) {
      if (tombstones.contains('chapter:${c.id}')) continue;
      result[c.id] = c;
    }
    for (final entry in index.entries) {
      final c = _tryChapter(entry.value);
      if (c == null) continue;
      if (tombstones.contains('chapter:${c.id}')) continue;
      final existing = result[c.id];
      final pending = await _hasPendingWrite(
        queue,
        'PUT',
        '/api/chapters/$novelId/${c.id}',
      );
      if (existing == null) {
        // Keep local-only chapters (offline creates) and drop server-absent
        // non-local chapters only when they were never pending — the server
        // list is authoritative for synced entities.
        if (LocalStore.isLocalId(c.id) || pending) {
          result[c.id] = c;
        }
      } else if (pending || LocalStore.isLocalId(c.id)) {
        result[c.id] = c;
      }
    }
    final chapters = result.values.toList()..sort((a, b) => a.position.compareTo(b.position));
    return (novel, chapters);
  }

  /// Persists chapter metadata into the per-novel index and individual
  /// content caches (when the payload carries content).
  Future<void> _storeChapters(String novelId, List<Chapter> chapters) async {
    final index = await _store.readChapterIndex(novelId);
    for (final c in chapters) {
      final existing = index[c.id];
      // Preserve locally cached content; index entries only need metadata.
      final meta = c.toJson()..['content'] = existing?['content'] ?? '';
      index[c.id] = meta;
      if (c.content.isNotEmpty) {
        await _store.writeChapter(c.toJson());
      }
    }
    // Drop index entries the server no longer reports (unless pending/local).
    final tombstones = await _store.readTombstones();
    final serverIds = chapters.map((c) => c.id).toSet();
    index.removeWhere((id, entry) {
      if (serverIds.contains(id)) return false;
      if (tombstones.contains('chapter:$id')) return true;
      if (LocalStore.isLocalId(id)) return false;
      return true; // deleted on server
    });
    await _store.writeChapterIndex(novelId, index);
  }

  Future<String> createNovel({
    required String title,
    required String description,
    required String genre,
    required String status,
  }) async {
    final body = {
      'title': title,
      'description': description,
      'genre': genre,
      'status': status,
    };
    if (_online) {
      try {
        final res = await _post('/api/novels', body);
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        if (res.statusCode == 201) {
          _novelsCache = null;
          _novelsCacheAt = null;
          return data['id'] as String;
        }
        throw Exception(data['error'] ?? 'Failed to create novel');
      } on _OfflineFailure {
        // Fall through to offline creation below.
      }
    }

    // Offline: create a local novel that syncs once connectivity returns.
    final localId = LocalStore.newLocalId('novel');
    final now = DateTime.now().toIso8601String();
    final novelJson = Novel(
      id: localId,
      userId: '',
      title: title,
      description: description,
      genre: genre,
      status: status,
      createdAt: now,
      updatedAt: now,
    ).toJson();

    final novels = await _store.readNovels();
    novels.add(novelJson);
    await _store.writeNovels(novels);
    await _store.writeNovelDetail(localId, {'novel': novelJson, 'chapters': []});
    await _store.writeChapterIndex(localId, {});
    await _enqueue(
      method: 'POST',
      path: '/api/novels',
      body: body,
      localIds: [localId],
    );
    _novelsCache = null;
    _novelsCacheAt = null;
    return localId;
  }

  Future<void> updateNovel(String id, {
    required String title,
    required String description,
    required String genre,
    required String status,
  }) async {
    final resolved = await _store.resolveId(id);
    final body = {
      'title': title,
      'description': description,
      'genre': genre,
      'status': status,
    };

    Future<void> applyLocal() async {
      final novels = await _store.readNovels();
      for (final n in novels) {
        if (n['id'] == resolved) {
          n['title'] = title;
          n['description'] = description;
          n['genre'] = genre;
          n['status'] = status;
          n['updated_at'] = DateTime.now().toIso8601String();
        }
      }
      await _store.writeNovels(novels);
      final detail = await _store.readNovelDetail(resolved);
      final novelJson = detail?['novel'];
      if (novelJson is Map<String, dynamic>) {
        novelJson['title'] = title;
        novelJson['description'] = description;
        novelJson['genre'] = genre;
        novelJson['status'] = status;
        novelJson['updated_at'] = DateTime.now().toIso8601String();
        await _store.writeNovelDetail(resolved, detail!);
      }
      _novelsCache = null;
      _novelsCacheAt = null;
    }

    if (_online) {
      try {
        final res = await _put('/api/novels/$resolved', body);
        if (res.statusCode == 200) {
          await applyLocal();
          return;
        }
        throw Exception('Failed to update novel');
      } on _OfflineFailure {
        // Fall through to queue below.
      }
    }
    await applyLocal();
    await _enqueue(method: 'PUT', path: '/api/novels/$resolved', body: body);
  }

  Future<void> pingWritingTime(String novelId, String sessionId, int deltaSeconds) async {
    if (deltaSeconds <= 0) return;
    try {
      await _post('/api/novels/$novelId/writing-time/ping', {
        'sessionId': sessionId,
        'deltaSeconds': deltaSeconds,
      });
    } catch (_) {
      // Writing-time pings are best-effort; never block the editor.
    }
  }

  Future<void> deleteNovel(String id) async {
    final resolved = await _store.resolveId(id);
    if (_online) {
      try {
        final res = await _delete('/api/novels/$resolved');
        if (res.statusCode == 200) {
          await _purgeEntityCaches('/api/novels/$resolved');
          return;
        }
        throw Exception('Failed to delete novel');
      } on _OfflineFailure {
        // Fall through to queue below.
      }
    }
    await _store.addTombstone('novel:$resolved');
    final novels = await _store.readNovels();
    novels.removeWhere((n) => n['id'] == resolved);
    await _store.writeNovels(novels);
    _novelsCache = null;
    _novelsCacheAt = null;
    await _enqueue(
      method: 'DELETE',
      path: '/api/novels/$resolved',
      tombstone: 'novel:$resolved',
    );
  }

  Future<String> uploadNovelCover(String novelId, String filePath) async {
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('$baseUrl/api/novels/$novelId/cover'),
    );
    if (_cookie != null) req.headers['Cookie'] = _cookie!;
    req.files.add(await http.MultipartFile.fromPath('cover', filePath));
    final streamed = await req.send();
    final res = await http.Response.fromStream(streamed);
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) throw Exception(data['error'] ?? 'Failed to upload cover');
    return data['url'] as String;
  }

  Future<void> deleteNovelCover(String novelId) async {
    final res = await _delete('/api/novels/$novelId/cover');
    if (res.statusCode != 200) throw Exception('Failed to delete cover');
  }

  // ── Account & Profile ──
  Future<User> updateProfile({String? username, String? email}) async {
    final res = await _patch('/api/auth/me', {
      if (username != null) 'username': username,
      if (email != null) 'email': email,
    });
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) throw Exception(data['error'] ?? 'Failed to update profile');
    final user = User.fromJson(data['user'] as Map<String, dynamic>);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(LocalStore.userKey, jsonEncode(data['user']));
    return user;
  }

  // ── Admin ──
  Future<Map<String, dynamic>> getAdminUsers() async {
    final res = await _get('/api/admin/users');
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) throw Exception(data['error'] ?? 'Forbidden');
    return data;
  }

  Future<void> deleteAdminUser(String userId) async {
    final res = await _delete('/api/admin/users/$userId');
    if (res.statusCode != 200) throw Exception('Failed to delete user');
  }

  Future<Map<String, dynamic>> getAdminNovelChapters(String novelId) async {
    final res = await _get('/api/admin/novels/$novelId/chapters');
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) throw Exception(data['error'] ?? 'Failed to load chapters');
    return data;
  }

  Future<String> uploadAvatar(String filePath) async {
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('$baseUrl/api/auth/avatar'),
    );
    if (_cookie != null) req.headers['Cookie'] = _cookie!;
    req.files.add(await http.MultipartFile.fromPath('avatar', filePath));
    final streamed = await req.send();
    final res = await http.Response.fromStream(streamed);
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) throw Exception(data['error'] ?? 'Failed to upload avatar');
    return data['avatar_url'] as String;
  }

  Future<void> deleteAvatar() async {
    final res = await _delete('/api/auth/avatar');
    if (res.statusCode != 200) throw Exception('Failed to remove avatar');
  }

  Future<void> deleteAccount() async {
    final res = await _delete('/api/auth/me');
    if (res.statusCode != 200) throw Exception('Failed to delete account');
    await logout();
  }

  // ── Chapter Shares & Review Feedback ──
  Future<Map<String, dynamic>> getNovelShares(String novelId) async {
    final res = await _get('/api/shares/novel/$novelId');
    if (res.statusCode != 200) throw Exception('Failed to load shares');
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> createChapterShare(
    String novelId,
    String chapterId, {
    int? expiresInHours,
  }) async {
    final res = await _post('/api/shares', {
      'novelId': novelId,
      'chapterId': chapterId,
      'expiresInHours': expiresInHours,
    });
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 201) throw Exception(data['error'] ?? 'Failed to create share link');
    return data;
  }

  Future<void> deleteChapterShare(String shareId) async {
    final res = await _delete('/api/shares/$shareId');
    if (res.statusCode != 200) throw Exception('Failed to revoke share link');
  }

  Future<void> resolveSuggestion(String suggestionId, String action) async {
    final res = await _post('/api/shares/suggestions/$suggestionId/resolve', {'action': action});
    if (res.statusCode != 200) throw Exception('Failed to resolve suggestion');
  }

  // ── Chapters ──

  Future<Chapter> getChapter(String novelId, String chapterId) async {
    final rNovel = await _store.resolveId(novelId);
    final rChapter = await _store.resolveId(chapterId);

    if (_online) {
      try {
        final res = await _get('/api/chapters/$rNovel/$rChapter');
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final chapterJson = data['chapter'] as Map<String, dynamic>;
          await _store.writeChapter(chapterJson);
          await _upsertChapterIndex(rNovel, chapterJson);
          return Chapter.fromJson(chapterJson);
        }
      } catch (_) {
        // Fall through to local data.
      }
    }

    final cached = await _store.readChapter(rChapter);
    final chapterJson = cached?['chapter'];
    if (chapterJson is Map<String, dynamic>) {
      final ch = _tryChapter(chapterJson);
      if (ch != null) return ch;
    }
    // Fall back to index metadata so the chapter is still addressable.
    final index = await _store.readChapterIndex(rNovel);
    final entry = index[rChapter];
    if (entry != null) {
      final ch = _tryChapter(entry);
      if (ch != null) return ch;
    }
    throw Exception('Chapter not found');
  }

  Future<void> _upsertChapterIndex(String novelId, Map<String, dynamic> chapterJson) async {
    final id = chapterJson['id'] as String?;
    if (id == null) return;
    final index = await _store.readChapterIndex(novelId);
    final meta = Map<String, dynamic>.from(chapterJson)..['content'] = '';
    index[id] = meta;
    await _store.writeChapterIndex(novelId, index);
  }

  /// Creates a chapter. Returns the chapter id — a `local_…` id when the
  /// device is offline, remapped to the server id after sync.
  Future<String> createChapter(String novelId, String title) async {
    final rNovel = await _store.resolveId(novelId);
    final body = {'title': title};
    if (_online) {
      try {
        final res = await _post('/api/chapters/$rNovel', body);
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        if (res.statusCode == 201) {
          final id = data['id'] as String;
          await _registerLocalChapter(rNovel, id, title);
          return id;
        }
        throw Exception(data['error'] ?? 'Failed to create chapter');
      } on _OfflineFailure {
        // Fall through to offline creation below.
      }
    }

    final localId = LocalStore.newLocalId('chapter');
    await _registerLocalChapter(rNovel, localId, title);
    await _enqueue(
      method: 'POST',
      path: '/api/chapters/$rNovel',
      body: body,
      localIds: [localId],
      meta: {'novel_id': rNovel},
    );
    return localId;
  }

  Future<void> _registerLocalChapter(String novelId, String chapterId, String title) async {
    final now = DateTime.now().toIso8601String();
    final index = await _store.readChapterIndex(novelId);
    final position = index.length + 1;
    index[chapterId] = {
      'id': chapterId,
      'novel_id': novelId,
      'title': title,
      'content': '',
      'position': position,
      'word_count': 0,
      'created_at': now,
      'updated_at': now,
    };
    await _store.writeChapterIndex(novelId, index);

    // Keep an empty content cache so the editor can open immediately.
    await _store.writeChapter({
      'id': chapterId,
      'novel_id': novelId,
      'title': title,
      'content': '',
      'position': position,
      'word_count': 0,
      'created_at': now,
      'updated_at': now,
    });

    // Mirror into the novel detail cache if present.
    final detail = await _store.readNovelDetail(novelId);
    if (detail != null) {
      final chapters = detail['chapters'];
      if (chapters is List && !chapters.any((c) => c is Map && c['id'] == chapterId)) {
        chapters.add({
          'id': chapterId,
          'novel_id': novelId,
          'title': title,
          'content': '',
          'position': position,
          'word_count': 0,
          'created_at': now,
          'updated_at': now,
        });
        await _store.writeNovelDetail(novelId, detail);
      }
    }
  }

  /// Updates a chapter. Returns `true` when the server confirmed the write,
  /// `false` when it was queued for later sync.
  Future<bool> updateChapter(String novelId, String chapterId, {String? title, String? content}) async {
    final rNovel = await _store.resolveId(novelId);
    final rChapter = await _store.resolveId(chapterId);
    final body = {
      if (title != null) 'title': title,
      if (content != null) 'content': content,
    };

    Future<void> applyLocal() async {
      // Update the content cache.
      final existing = await _store.readChapter(rChapter);
      final chapterJson = existing?['chapter'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(existing!['chapter'] as Map<String, dynamic>)
          : <String, dynamic>{
              'id': rChapter,
              'novel_id': rNovel,
              'created_at': DateTime.now().toIso8601String(),
            };
      if (title != null) chapterJson['title'] = title;
      if (content != null) chapterJson['content'] = content;
      chapterJson['updated_at'] = DateTime.now().toIso8601String();
      await _store.writeChapter(chapterJson);

      // Update index metadata (word count from plain text), preserving
      // fields like position that the content cache may not carry.
      final plain = (content ?? chapterJson['content'] as String? ?? '')
          .replaceAll(RegExp(r'<[^>]*>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final index = await _store.readChapterIndex(rNovel);
      final prev = index[rChapter];
      index[rChapter] = {
        'id': rChapter,
        'novel_id': rNovel,
        'title': chapterJson['title'] ?? prev?['title'] ?? '',
        'content': '',
        'position': prev?['position'] ?? chapterJson['position'] ?? 1,
        'word_count': plain.isEmpty ? 0 : plain.split(' ').length,
        'created_at': prev?['created_at'] ?? chapterJson['created_at'] ?? DateTime.now().toIso8601String(),
        'updated_at': chapterJson['updated_at'],
      };
      await _store.writeChapterIndex(rNovel, index);

      // Mirror into the novel detail cache.
      final detail = await _store.readNovelDetail(rNovel);
      if (detail != null) {
        final chapters = detail['chapters'];
        if (chapters is List) {
          var found = false;
          for (final c in chapters) {
            if (c is Map && c['id'] == rChapter) {
              if (title != null) c['title'] = title;
              if (content != null) c['content'] = content;
              c['updated_at'] = chapterJson['updated_at'];
              found = true;
            }
          }
          if (!found) {
            chapters.add({...chapterJson, 'content': content ?? ''});
          }
          await _store.writeNovelDetail(rNovel, detail);
        }
      }
    }

    if (_online) {
      try {
        final res = await _put('/api/chapters/$rNovel/$rChapter', body);
        if (res.statusCode == 200) {
          await applyLocal();
          return true;
        }
        throw Exception('Failed to save chapter');
      } on _OfflineFailure {
        // Fall through to queue below.
      }
    }
    await applyLocal();
    await _enqueue(
      method: 'PUT',
      path: '/api/chapters/$rNovel/$rChapter',
      body: body,
      meta: {'novel_id': rNovel},
    );
    return false;
  }

  Future<void> deleteChapter(String novelId, String chapterId) async {
    final rNovel = await _store.resolveId(novelId);
    final rChapter = await _store.resolveId(chapterId);
    if (_online) {
      try {
        final res = await _delete('/api/chapters/$rNovel/$rChapter');
        if (res.statusCode == 200) {
          await _purgeEntityCaches('/api/chapters/$rNovel/$rChapter');
          return;
        }
        throw Exception('Failed to delete chapter');
      } on _OfflineFailure {
        // Fall through to queue below.
      }
    }
    await _store.addTombstone('chapter:$rChapter');
    final index = await _store.readChapterIndex(rNovel);
    index.remove(rChapter);
    await _store.writeChapterIndex(rNovel, index);
    await _store.remove(LocalStore.chapterKey(rChapter));
    await _store.remove('zf_draft_$rChapter');
    final detail = await _store.readNovelDetail(rNovel);
    if (detail != null) {
      final chapters = detail['chapters'];
      if (chapters is List) {
        chapters.removeWhere((c) => c is Map && c['id'] == rChapter);
        await _store.writeNovelDetail(rNovel, detail);
      }
    }
    await _enqueue(
      method: 'DELETE',
      path: '/api/chapters/$rNovel/$rChapter',
      tombstone: 'chapter:$rChapter',
      meta: {'novel_id': rNovel},
    );
  }

  // ── Generic cached collections (characters / worldbuilding / notes) ──

  Future<List<Map<String, dynamic>>> _mergeCollection(
    String collection,
    String novelId,
    List<Map<String, dynamic>> serverItems,
    List<Map<String, dynamic>> localItems,
  ) async {
    final tombstones = await _store.readTombstones();
    final queue = await _store.readQueue();
    final tombPrefix = collection == 'worldbuilding' ? 'world' : collection == 'notes' ? 'note' : 'character';
    final result = <String, Map<String, dynamic>>{};
    for (final item in serverItems) {
      final id = item['id'] as String? ?? '';
      if (tombstones.contains('$tombPrefix:$id')) continue;
      result[id] = item;
    }
    for (final item in localItems) {
      final id = item['id'] as String? ?? '';
      if (tombstones.contains('$tombPrefix:$id')) continue;
      final existing = result[id];
      final pending = await _hasPendingWrite(
        queue,
        'PUT',
        '/api/$collection/$novelId/$id',
      );
      if (existing == null) {
        if (LocalStore.isLocalId(id) || pending) result[id] = item;
      } else if (pending || LocalStore.isLocalId(id)) {
        result[id] = item;
      }
    }
    return result.values.toList();
  }

  Future<List<T>> _getCollection<T>(
    String collection,
    String novelId,
    String listKey,
    T Function(Map<String, dynamic>) fromJson,
  ) async {
    final rNovel = await _store.resolveId(novelId);
    final localRaw = await _store.readCollection(collection, rNovel);

    List<T> parse(List<Map<String, dynamic>> items) {
      final out = <T>[];
      for (final item in items) {
        try {
          out.add(fromJson(item));
        } catch (_) {}
      }
      return out;
    }

    if (!_online) return parse(localRaw);

    try {
      final res = await _get('/api/$collection/$rNovel');
      if (res.statusCode != 200) throw Exception('Failed to load $collection');
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final rawItems = data[listKey];
      final serverItems = rawItems is List
          ? rawItems.whereType<Map<String, dynamic>>().toList()
          : <Map<String, dynamic>>[];
      final merged = await _mergeCollection(collection, rNovel, serverItems, localRaw);
      await _store.writeCollection(collection, rNovel, merged);
      return parse(merged);
    } catch (_) {
      return parse(localRaw);
    }
  }

  Future<List<Character>> getCharacters(String novelId) =>
      _getCollection('characters', novelId, 'characters', Character.fromJson);

  Future<List<WorldbuildingEntry>> getWorldbuilding(String novelId) =>
      _getCollection('worldbuilding', novelId, 'entries', WorldbuildingEntry.fromJson);

  // ── Reading progress ──
  Future<Map<String, dynamic>?> getReadingProgress(String novelId) =>
      _store.readReadingProgress(novelId);

  Future<void> saveReadingProgress(String novelId, Map<String, dynamic> progress) =>
      _store.writeReadingProgress(novelId, progress);

  Future<List<Note>> getNotes(String novelId) =>
      _getCollection('notes', novelId, 'notes', Note.fromJson);

  // ── Collection writes ──

  Future<void> _saveCollectionItem({
    required String collection,
    required String novelId,
    String? id,
    required Map<String, dynamic> body,
    required String tombstonePrefix,
  }) async {
    final rNovel = await _store.resolveId(novelId);
    final rid = id == null ? null : await _store.resolveId(id);

    Future<void> applyLocal(Map<String, dynamic> itemJson) async {
      final items = await _store.readCollection(collection, rNovel);
      final idx = items.indexWhere((i) => i['id'] == itemJson['id']);
      if (idx >= 0) {
        items[idx] = {...items[idx], ...itemJson};
      } else {
        items.add(itemJson);
      }
      await _store.writeCollection(collection, rNovel, items);
    }

    if (rid == null) {
      // Create
      if (_online) {
        try {
          final res = await _post('/api/$collection/$rNovel', body);
          if (res.statusCode == 200 || res.statusCode == 201) return;
          throw Exception('Failed to save $collection');
        } on _OfflineFailure {
          // Fall through.
        }
      }
      final localId = LocalStore.newLocalId(collection == 'worldbuilding' ? 'world' : collection == 'notes' ? 'note' : 'char');
      final now = DateTime.now().toIso8601String();
      final itemJson = {
        'id': localId,
        'novel_id': rNovel,
        ...body,
        if (collection == 'notes') 'updated_at': now,
      };
      await applyLocal(itemJson);
      await _enqueue(
        method: 'POST',
        path: '/api/$collection/$rNovel',
        body: body,
        localIds: [localId],
        meta: {'novel_id': rNovel},
      );
      return;
    }

    // Update
    final itemJson = {'id': rid, 'novel_id': rNovel, ...body};
    if (_online) {
      try {
        final res = await _put('/api/$collection/$rNovel/$rid', body);
        if (res.statusCode == 200) {
          await applyLocal(itemJson);
          return;
        }
        throw Exception('Failed to save $collection');
      } on _OfflineFailure {
        // Fall through.
      }
    }
    await applyLocal(itemJson);
    await _enqueue(
      method: 'PUT',
      path: '/api/$collection/$rNovel/$rid',
      body: body,
      meta: {'novel_id': rNovel},
    );
  }

  Future<void> _deleteCollectionItem({
    required String collection,
    required String novelId,
    required String id,
    required String tombstonePrefix,
  }) async {
    final rNovel = await _store.resolveId(novelId);
    final rid = await _store.resolveId(id);
    if (_online) {
      try {
        final res = await _delete('/api/$collection/$rNovel/$rid');
        if (res.statusCode == 200) {
          final items = await _store.readCollection(collection, rNovel);
          items.removeWhere((i) => i['id'] == rid);
          await _store.writeCollection(collection, rNovel, items);
          return;
        }
        throw Exception('Failed to delete $collection');
      } on _OfflineFailure {
        // Fall through.
      }
    }
    await _store.addTombstone('$tombstonePrefix:$rid');
    final items = await _store.readCollection(collection, rNovel);
    items.removeWhere((i) => i['id'] == rid);
    await _store.writeCollection(collection, rNovel, items);
    await _enqueue(
      method: 'DELETE',
      path: '/api/$collection/$rNovel/$rid',
      tombstone: '$tombstonePrefix:$rid',
      meta: {'novel_id': rNovel},
    );
  }

  // ── Characters ──
  Future<void> saveCharacter(String novelId, {
    String? id,
    required String name,
    required String description,
    required String personality,
    required String background,
    required String additionalData,
  }) =>
      _saveCollectionItem(
        collection: 'characters',
        novelId: novelId,
        id: id,
        tombstonePrefix: 'character',
        body: {
          'name': name,
          'description': description,
          'personality': personality,
          'background': background,
          'additional_data': additionalData,
        },
      );

  Future<void> deleteCharacter(String novelId, String id) =>
      _deleteCollectionItem(
        collection: 'characters',
        novelId: novelId,
        id: id,
        tombstonePrefix: 'character',
      );

  // ── Worldbuilding ──
  Future<void> saveWorldbuilding(String novelId, {
    String? id,
    required String title,
    required String category,
    required String content,
  }) =>
      _saveCollectionItem(
        collection: 'worldbuilding',
        novelId: novelId,
        id: id,
        tombstonePrefix: 'world',
        body: {'title': title, 'category': category, 'content': content},
      );

  Future<void> deleteWorldbuilding(String novelId, String id) =>
      _deleteCollectionItem(
        collection: 'worldbuilding',
        novelId: novelId,
        id: id,
        tombstonePrefix: 'world',
      );

  // ── Notes ──
  Future<void> saveNote(String novelId, {String? id, required String title, required String content}) =>
      _saveCollectionItem(
        collection: 'notes',
        novelId: novelId,
        id: id,
        tombstonePrefix: 'note',
        body: {'title': title, 'content': content},
      );

  Future<void> deleteNote(String novelId, String id) =>
      _deleteCollectionItem(
        collection: 'notes',
        novelId: novelId,
        id: id,
        tombstonePrefix: 'note',
      );
}
