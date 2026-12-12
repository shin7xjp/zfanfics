import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import '../theme.dart';
import '../utils/format_time.dart';
import '../widgets/loading_view.dart';
import 'novel_workspace_screen.dart';

class DashboardScreen extends StatefulWidget {
  final ApiClient api;
  final User user;

  const DashboardScreen({
    super.key,
    required this.api,
    required this.user,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  List<Novel> _novels = [];
  bool _loading = true;
  bool _showWebBanner = false;

  @override
  void initState() {
    super.initState();
    _loadBannerPref();
    _load();
  }

  Future<void> _loadBannerPref() async {
    final prefs = await SharedPreferences.getInstance();
    final hidden = prefs.getBool('zf_hide_web_banner') ?? false;
    if (mounted) setState(() => _showWebBanner = !hidden);
  }

  Future<void> _dismissWebBanner() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('zf_hide_web_banner', true);
    if (mounted) setState(() => _showWebBanner = false);
  }

  Future<void> _load() async {
    // Paint locally stored novels immediately, then refresh from the server.
    if (_novels.isEmpty) setState(() => _loading = true);
    try {
      final cached = await widget.api.getCachedNovels();
      if (mounted && _novels.isEmpty) setState(() => _novels = cached);
    } catch (_) {}
    try {
      final novels = await widget.api.getNovels(forceRefresh: true);
      if (mounted) setState(() => _novels = novels);
    } catch (_) {
      // handled silently — local data (if any) stays on screen
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createNovelDialog() async {
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('New Novel', style: TextStyle(color: AppColors.textPrimary)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              decoration: const InputDecoration(labelText: 'Title'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: descCtrl,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Description (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (titleCtrl.text.trim().isEmpty) return;
              await widget.api.createNovel(
                title: titleCtrl.text.trim(),
                description: descCtrl.text.trim(),
                genre: '',
                status: 'Draft',
              );
              if (ctx.mounted) Navigator.pop(ctx, true);
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (created == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const LoadingView(message: 'Opening your studio...');
    }

    final totalWords = _novels.fold<int>(0, (sum, n) => sum + n.totalWords);
    final totalChapters = _novels.fold<int>(0, (sum, n) => sum + n.chapterCount);
    final totalWritingSeconds = _novels.fold<int>(0, (sum, n) => sum + n.writingTimeSeconds);

    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.primaryLight,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Welcome back, ${widget.user.username}',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Your novels and writing progress.',
                      style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              ElevatedButton.icon(
                onPressed: _createNovelDialog,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Novel'),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              _StatCard(label: 'Novels', value: '${_novels.length}', icon: Icons.library_books_outlined),
              const SizedBox(width: 10),
              _StatCard(label: 'Chapters', value: '$totalChapters', icon: Icons.article_outlined),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _StatCard(label: 'Words', value: '$totalWords', icon: Icons.edit_outlined),
              const SizedBox(width: 10),
              _StatCard(label: 'Writing Time', value: formatWritingTime(totalWritingSeconds), icon: Icons.schedule_outlined),
            ],
          ),
          const SizedBox(height: 16),

          // Web App Showcase Banner (dismissible)
          if (_showWebBanner) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.laptop_mac_outlined, color: AppColors.primaryLight, size: 22),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Write on Web Too',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Need a break from your phone? Continue at app.zfanfics.fun — everything stays in sync.',
                            style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy web URL',
                      icon: const Icon(Icons.copy_rounded, size: 18, color: AppColors.primaryLight),
                      onPressed: () {
                        Clipboard.setData(const ClipboardData(text: 'https://app.zfanfics.fun'));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Copied https://app.zfanfics.fun')),
                        );
                      },
                    ),
                    IconButton(
                      tooltip: 'Dismiss',
                      icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
                      onPressed: _dismissWebBanner,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],

          const SizedBox(height: 20),
          const Text(
            'Your Novels',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 10),
          if (_novels.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  children: [
                    const Icon(Icons.menu_book_outlined, size: 34, color: AppColors.textMuted),
                    const SizedBox(height: 10),
                    const Text('No novels yet', style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    const Text('Tap New Novel to start your first story.', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  ],
                ),
              ),
            )
          else
            ..._novels.map((novel) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => NovelWorkspaceScreen(api: widget.api, novelId: novel.id),
                          ),
                        );
                        _load();
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          novel.title,
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: AppColors.primary.withValues(alpha: 0.15),
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: Text(
                                          novel.status,
                                          style: const TextStyle(fontSize: 11, color: AppColors.primaryLight),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (novel.description.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      novel.description,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  Text(
                                    '${novel.chapterCount} chapters · ${novel.totalWords} words · ${formatWritingTime(novel.writingTimeSeconds)}',
                                    style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                )),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;

  const _StatCard({required this.label, required this.value, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 15, color: AppColors.primaryLight),
                  const SizedBox(width: 6),
                  Text(label, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                value,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
