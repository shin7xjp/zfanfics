import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import '../theme.dart';
import '../utils/format_time.dart';
import 'novel_workspace_screen.dart';

class DashboardScreen extends StatefulWidget {
  final ApiClient api;
  final User user;
  final VoidCallback onCreateNovel;

  const DashboardScreen({
    super.key,
    required this.api,
    required this.user,
    required this.onCreateNovel,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  List<Novel> _novels = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final novels = await widget.api.getNovels();
      if (mounted) setState(() => _novels = novels);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalWords = _novels.fold<int>(0, (sum, n) => sum + n.totalWords);
    final totalChapters = _novels.fold<int>(0, (sum, n) => sum + n.chapterCount);
    final totalWritingSeconds = _novels.fold<int>(0, (sum, n) => sum + n.writingTimeSeconds);
    final recent = _novels.take(5).toList();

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
                      'Pick up where you left off or start a new novel.',
                      style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              ElevatedButton.icon(
                onPressed: widget.onCreateNovel,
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
          const SizedBox(height: 24),
          const Text(
            'Recently Edited',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: CircularProgressIndicator(),
              ),
            )
          else if (recent.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  children: [
                    const Icon(Icons.menu_book_outlined, size: 36, color: AppColors.textMuted),
                    const SizedBox(height: 10),
                    const Text('No novels yet', style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    const Text(
                      'Create your first novel to start drafting chapters.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 14),
                    ElevatedButton(
                      onPressed: widget.onCreateNovel,
                      child: const Text('Create Novel'),
                    ),
                  ],
                ),
              ),
            )
          else
            ...recent.map((novel) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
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
                          children: [
                            Container(
                              width: 48,
                              height: 68,
                              decoration: BoxDecoration(
                                color: AppColors.background,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: novel.coverUrl != null
                                  ? ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: Image.network(
                                        '${ApiClient.baseUrl}${novel.coverUrl}',
                                        fit: BoxFit.cover,
                                      ),
                                    )
                                  : const Icon(Icons.menu_book_rounded, color: AppColors.textMuted),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          novel.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: AppColors.surfaceLight,
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          novel.status,
                                          style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    novel.description.isNotEmpty ? novel.description : 'No description yet.',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    '${novel.chapterCount} chapters · ${novel.totalWords} words'
                                    '${novel.writingTimeSeconds > 0 ? ' · ${formatWritingTime(novel.writingTimeSeconds)}' : ''}',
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
                  Text(
                    label.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textMuted,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

