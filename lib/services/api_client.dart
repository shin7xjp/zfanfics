import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/api_config.dart';
import '../models/models.dart';

class ApiClient {
  static const String baseUrl = apiBaseUrl;
  static const String _cookieKey = 'zfanfics_session_cookie';
  static const String _queueKey = 'zf_sync_queue';

  String? _cookie;
  List<Novel>? _novelsCache;
  DateTime? _novelsCacheAt;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _cookie = prefs.getString(_cookieKey);
    // Attempt to flush any queued offline changes on startup
    unawaited(syncPendingQueue());
  }

  Future<void> _enqueue(String method, String path, Map<String, dynamic>? body) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_queueKey);
    final List<dynamic> queue = raw != null ? (jsonDecode(raw) as List<dynamic>) : [];
    queue.add({
      'method': method,
      'path': path,
      'body': body,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    await prefs.setString(_queueKey, jsonEncode(queue));
  }

  Future<int> syncPendingQueue() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_queueKey);
    if (raw == null) return 0;
    final List<dynamic> queue = jsonDecode(raw) as List<dynamic>;
    if (queue.isEmpty) return 0;

    int synced = 0;
    final remaining = <dynamic>[];
    for (int i = 0; i < queue.length; i++) {
      final item = queue[i] as Map<String, dynamic>;
      final method = item['method'] as String;
      final path = item['path'] as String;
      final body = item['body'];
      try {
        final uri = Uri.parse('$baseUrl$path');
        late http.Response res;
        if (method == 'PUT') {
          res = await http.put(uri, headers: _headers, body: jsonEncode(body)).timeout(const Duration(seconds: 10));
        } else if (method == 'POST') {
          res = await http.post(uri, headers: _headers, body: jsonEncode(body)).timeout(const Duration(seconds: 10));
        } else if (method == 'DELETE') {
          res = await http.delete(uri, headers: _headers).timeout(const Duration(seconds: 10));
        } else {
          continue;
        }
        if (res.statusCode >= 200 && res.statusCode < 300) {
          synced++;
        } else if (res.statusCode >= 400 && res.statusCode < 500) {
          // Drop permanent client errors so they don't block the queue
          continue;
        } else {
          remaining.addAll(queue.sublist(i));
          break;
        }
      } on SocketException {
        remaining.addAll(queue.sublist(i));
        break;
      } on TimeoutException {
        remaining.addAll(queue.sublist(i));
        break;
      } catch (_) {
        remaining.addAll(queue.sublist(i));
        break;
      }
    }

    if (remaining.isEmpty) {
      await prefs.remove(_queueKey);
    } else {
      await prefs.setString(_queueKey, jsonEncode(remaining));
    }
    return synced;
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

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_cookie case final c?) 'Cookie': c,
      };

  // ── Auth ──
  Future<User?> getMe() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final res = await http
          .get(Uri.parse('$baseUrl/api/auth/me'), headers: _headers)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (data['user'] == null) return null;
      await prefs.setString('zf_cache_user', jsonEncode(data['user']));
      unawaited(syncPendingQueue());
      return User.fromJson(data['user'] as Map<String, dynamic>);
    } catch (_) {
      // Offline fallback: return cached user if session cookie exists
      if (_cookie != null) {
        final cached = prefs.getString('zf_cache_user');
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
    return User.fromJson(data['user'] as Map<String, dynamic>);
  }

  Future<void> logout() async {
    await http.post(Uri.parse('$baseUrl/api/auth/logout'), headers: _headers);
    await clearCookie();
  }

  // ── Novels ──
  Future<List<Novel>> getNovels({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _novelsCache != null &&
        _novelsCacheAt != null &&
        DateTime.now().difference(_novelsCacheAt!).inSeconds < 30) {
      return _novelsCache!;
    }
    final prefs = await SharedPreferences.getInstance();
    try {
      final res = await http
          .get(Uri.parse('$baseUrl/api/novels'), headers: _headers)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) throw Exception('Failed to load novels');
      await prefs.setString('zf_cache_novels', res.body);
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final list = (data['novels'] as List)
          .map((e) => Novel.fromJson(e as Map<String, dynamic>))
          .toList();
      _novelsCache = list;
      _novelsCacheAt = DateTime.now();
      return list;
    } catch (_) {
      final cached = prefs.getString('zf_cache_novels');
      if (cached != null) {
        final data = jsonDecode(cached) as Map<String, dynamic>;
        return (data['novels'] as List)
            .map((e) => Novel.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      rethrow;
    }
  }

  Future<(Novel, List<Chapter>)> getNovel(String id) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final res = await http
          .get(Uri.parse('$baseUrl/api/novels/$id'), headers: _headers)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) throw Exception('Novel not found');
      await prefs.setString('zf_cache_novel_$id', res.body);
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final novel = Novel.fromJson(data['novel'] as Map<String, dynamic>);
      final chapters = (data['chapters'] as List)
          .map((e) => Chapter.fromJson(e as Map<String, dynamic>))
          .toList();
      return (novel, chapters);
    } catch (e) {
      final cached = prefs.getString('zf_cache_novel_$id');
      if (cached != null) {
        final data = jsonDecode(cached) as Map<String, dynamic>;
        final novel = Novel.fromJson(data['novel'] as Map<String, dynamic>);
        final chapters = (data['chapters'] as List)
            .map((e) => Chapter.fromJson(e as Map<String, dynamic>))
            .toList();
        return (novel, chapters);
      }
      rethrow;
    }
  }

  Future<String> createNovel({
    required String title,
    required String description,
    required String genre,
    required String status,
  }) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/novels'),
      headers: _headers,
      body: jsonEncode({
        'title': title,
        'description': description,
        'genre': genre,
        'status': status,
      }),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 201) throw Exception(data['error'] ?? 'Failed to create novel');
    return data['id'] as String;
  }

  Future<void> updateNovel(String id, {
    required String title,
    required String description,
    required String genre,
    required String status,
  }) async {
    final res = await http.put(
      Uri.parse('$baseUrl/api/novels/$id'),
      headers: _headers,
      body: jsonEncode({
        'title': title,
        'description': description,
        'genre': genre,
        'status': status,
      }),
    );
    if (res.statusCode != 200) throw Exception('Failed to update novel');
  }

  Future<void> pingWritingTime(String novelId, String sessionId, int deltaSeconds) async {
    if (deltaSeconds <= 0) return;
    await http.post(
      Uri.parse('$baseUrl/api/novels/$novelId/writing-time/ping'),
      headers: _headers,
      body: jsonEncode({
        'sessionId': sessionId,
        'deltaSeconds': deltaSeconds,
      }),
    );
  }

  Future<void> deleteNovel(String id) async {
    final res = await http.delete(Uri.parse('$baseUrl/api/novels/$id'), headers: _headers);
    if (res.statusCode != 200) throw Exception('Failed to delete novel');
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
    final res = await http.delete(
      Uri.parse('$baseUrl/api/novels/$novelId/cover'),
      headers: _headers,
    );
    if (res.statusCode != 200) throw Exception('Failed to delete cover');
  }

  // ── Account & Profile ──
  Future<User> updateProfile({String? username, String? email}) async {
    final res = await http.patch(
      Uri.parse('$baseUrl/api/auth/me'),
      headers: _headers,
      body: jsonEncode({
        if (username != null) 'username': username,
        if (email != null) 'email': email,
      }),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) throw Exception(data['error'] ?? 'Failed to update profile');
    return User.fromJson(data['user'] as Map<String, dynamic>);
  }

  // ── Admin ──
  Future<Map<String, dynamic>> getAdminUsers() async {
    final res = await http.get(Uri.parse('$baseUrl/api/admin/users'), headers: _headers);
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) throw Exception(data['error'] ?? 'Forbidden');
    return data;
  }

  Future<void> deleteAdminUser(String userId) async {
    final res = await http.delete(Uri.parse('$baseUrl/api/admin/users/$userId'), headers: _headers);
    if (res.statusCode != 200) throw Exception('Failed to delete user');
  }

  Future<Map<String, dynamic>> getAdminNovelChapters(String novelId) async {
    final res = await http.get(
      Uri.parse('$baseUrl/api/admin/novels/$novelId/chapters'),
      headers: _headers,
    );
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
    final res = await http.delete(
      Uri.parse('$baseUrl/api/auth/avatar'),
      headers: _headers,
    );
    if (res.statusCode != 200) throw Exception('Failed to remove avatar');
  }

  Future<void> deleteAccount() async {
    final res = await http.delete(
      Uri.parse('$baseUrl/api/auth/me'),
      headers: _headers,
    );
    if (res.statusCode != 200) throw Exception('Failed to delete account');
    await logout();
  }

  // ── Chapter Shares & Review Feedback ──
  Future<Map<String, dynamic>> getNovelShares(String novelId) async {
    final res = await http.get(
      Uri.parse('$baseUrl/api/shares/novel/$novelId'),
      headers: _headers,
    );
    if (res.statusCode != 200) throw Exception('Failed to load shares');
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> createChapterShare(
    String novelId,
    String chapterId, {
    int? expiresInHours,
  }) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/shares'),
      headers: _headers,
      body: jsonEncode({
        'novelId': novelId,
        'chapterId': chapterId,
        'expiresInHours': expiresInHours,
      }),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 201) throw Exception(data['error'] ?? 'Failed to create share link');
    return data;
  }

  Future<void> deleteChapterShare(String shareId) async {
    final res = await http.delete(
      Uri.parse('$baseUrl/api/shares/$shareId'),
      headers: _headers,
    );
    if (res.statusCode != 200) throw Exception('Failed to revoke share link');
  }

  Future<void> resolveSuggestion(String suggestionId, String action) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/shares/suggestions/$suggestionId/resolve'),
      headers: _headers,
      body: jsonEncode({'action': action}),
    );
    if (res.statusCode != 200) throw Exception('Failed to resolve suggestion');
  }

  // ── Chapters ──
  Future<Chapter> getChapter(String novelId, String chapterId) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final res = await http
          .get(
            Uri.parse('$baseUrl/api/chapters/$novelId/$chapterId'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) throw Exception('Chapter not found');
      await prefs.setString('zf_cache_chapter_$chapterId', res.body);
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return Chapter.fromJson(data['chapter'] as Map<String, dynamic>);
    } catch (_) {
      final cached = prefs.getString('zf_cache_chapter_$chapterId');
      if (cached != null) {
        final data = jsonDecode(cached) as Map<String, dynamic>;
        return Chapter.fromJson(data['chapter'] as Map<String, dynamic>);
      }
      rethrow;
    }
  }

  Future<String> createChapter(String novelId, String title) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/chapters/$novelId'),
      headers: _headers,
      body: jsonEncode({'title': title}),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 201) throw Exception(data['error'] ?? 'Failed to create chapter');
    return data['id'] as String;
  }

  Future<void> updateChapter(String novelId, String chapterId, {String? title, String? content}) async {
    final body = {
      if (title case final t?) 'title': t,
      if (content case final c?) 'content': c,
    };
    try {
      final res = await http
          .put(
            Uri.parse('$baseUrl/api/chapters/$novelId/$chapterId'),
            headers: _headers,
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) throw Exception('Failed to save chapter');
      unawaited(syncPendingQueue());
    } on SocketException {
      await _enqueue('PUT', '/api/chapters/$novelId/$chapterId', body);
    } on TimeoutException {
      await _enqueue('PUT', '/api/chapters/$novelId/$chapterId', body);
    }
  }

  Future<void> deleteChapter(String novelId, String chapterId) async {
    await http.delete(
      Uri.parse('$baseUrl/api/chapters/$novelId/$chapterId'),
      headers: _headers,
    );
  }

  // ── Characters ──
  Future<List<Character>> getCharacters(String novelId) async {
    final res = await http.get(Uri.parse('$baseUrl/api/characters/$novelId'), headers: _headers);
    if (res.statusCode != 200) return [];
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return (data['characters'] as List)
        .map((e) => Character.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveCharacter(String novelId, {
    String? id,
    required String name,
    required String description,
    required String personality,
    required String background,
    required String additionalData,
  }) async {
    final body = jsonEncode({
      'name': name,
      'description': description,
      'personality': personality,
      'background': background,
      'additional_data': additionalData,
    });
    if (id == null) {
      await http.post(Uri.parse('$baseUrl/api/characters/$novelId'), headers: _headers, body: body);
    } else {
      await http.put(Uri.parse('$baseUrl/api/characters/$novelId/$id'), headers: _headers, body: body);
    }
  }

  Future<void> deleteCharacter(String novelId, String id) async {
    await http.delete(Uri.parse('$baseUrl/api/characters/$novelId/$id'), headers: _headers);
  }

  // ── Worldbuilding ──
  Future<List<WorldbuildingEntry>> getWorldbuilding(String novelId) async {
    final res = await http.get(Uri.parse('$baseUrl/api/worldbuilding/$novelId'), headers: _headers);
    if (res.statusCode != 200) return [];
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return (data['entries'] as List)
        .map((e) => WorldbuildingEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveWorldbuilding(String novelId, {
    String? id,
    required String title,
    required String category,
    required String content,
  }) async {
    final body = jsonEncode({'title': title, 'category': category, 'content': content});
    if (id == null) {
      await http.post(Uri.parse('$baseUrl/api/worldbuilding/$novelId'), headers: _headers, body: body);
    } else {
      await http.put(Uri.parse('$baseUrl/api/worldbuilding/$novelId/$id'), headers: _headers, body: body);
    }
  }

  Future<void> deleteWorldbuilding(String novelId, String id) async {
    await http.delete(Uri.parse('$baseUrl/api/worldbuilding/$novelId/$id'), headers: _headers);
  }

  // ── Notes ──
  Future<List<Note>> getNotes(String novelId) async {
    final res = await http.get(Uri.parse('$baseUrl/api/notes/$novelId'), headers: _headers);
    if (res.statusCode != 200) return [];
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return (data['notes'] as List)
        .map((e) => Note.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveNote(String novelId, {String? id, required String title, required String content}) async {
    final body = jsonEncode({'title': title, 'content': content});
    if (id == null) {
      await http.post(Uri.parse('$baseUrl/api/notes/$novelId'), headers: _headers, body: body);
    } else {
      await http.put(Uri.parse('$baseUrl/api/notes/$novelId/$id'), headers: _headers, body: body);
    }
  }

  Future<void> deleteNote(String novelId, String id) async {
    await http.delete(Uri.parse('$baseUrl/api/notes/$novelId/$id'), headers: _headers);
  }
}

