import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../app_version.dart';
import '../theme.dart';

class UpdateInfo {
  final String latestVersion;
  final bool hasUpdate;

  const UpdateInfo({required this.latestVersion, required this.hasUpdate});
}

class UpdateService {
  static const _cacheKey = 'zf_latest_release_tag';
  static const _cacheTimeKey = 'zf_latest_release_checked_at';
  static const orionUrl = 'https://rookieenough.github.io/Orion-Data/app/?id=zfanfics';
  static const githubUrl = 'https://github.com/shin7xjp/zfanfics/releases/latest';

  static int _compareVersions(String a, String b) {
    final pa = a.replaceFirst(RegExp(r'^v'), '').split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final pb = b.replaceFirst(RegExp(r'^v'), '').split('.').map((e) => int.tryParse(e) ?? 0).toList();
    for (var i = 0; i < 3; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  static Future<UpdateInfo?> checkForUpdate({bool force = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastChecked = prefs.getInt(_cacheTimeKey) ?? 0;
      final cachedTag = prefs.getString(_cacheKey);

      String? tag = cachedTag;
      final sixHoursMs = 6 * 3600 * 1000;
      if (force || cachedTag == null || DateTime.now().millisecondsSinceEpoch - lastChecked > sixHoursMs) {
        final res = await http
            .get(Uri.parse('https://api.github.com/repos/shin7xjp/zfanfics/releases/latest'))
            .timeout(const Duration(seconds: 6));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          tag = (data['tag_name'] as String?)?.replaceFirst(RegExp(r'^v'), '');
          if (tag != null) {
            await prefs.setString(_cacheKey, tag);
            await prefs.setInt(_cacheTimeKey, DateTime.now().millisecondsSinceEpoch);
          }
        }
      }
      if (tag == null || tag.isEmpty) return null;
      return UpdateInfo(
        latestVersion: tag,
        hasUpdate: _compareVersions(tag, appVersion) > 0,
      );
    } catch (_) {
      return null;
    }
  }

  static void showUpdateDialog(BuildContext context, UpdateInfo info) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          'Update Available (v${info.latestVersion})',
          style: const TextStyle(color: AppColors.textPrimary),
        ),
        content: Text(
          'A new version of ZFanfics is available (you are on v$appVersion). Download it from Orion Store or GitHub Releases.',
          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.5),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Later')),
          OutlinedButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              await launchUrl(Uri.parse(orionUrl), mode: LaunchMode.externalApplication);
            },
            icon: const Icon(Icons.storefront_outlined, size: 17),
            label: const Text('Orion Store'),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              await launchUrl(Uri.parse(githubUrl), mode: LaunchMode.externalApplication);
            },
            icon: const Icon(Icons.code_rounded, size: 17),
            label: const Text('GitHub'),
          ),
        ],
      ),
    );
  }
}

