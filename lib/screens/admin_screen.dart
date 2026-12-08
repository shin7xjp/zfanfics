import 'package:flutter/material.dart';
import '../services/api_client.dart';
import '../theme.dart';
import '../utils/format_time.dart';
import '../widgets/loading_view.dart';

class AdminScreen extends StatefulWidget {
  final ApiClient api;
  const AdminScreen({super.key, required this.api});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  bool _loading = true;
  String? _error;
  List<dynamic> _users = [];
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.api.getAdminUsers();
      if (mounted) {
        setState(() {
          _users = (data['users'] as List?) ?? [];
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  Future<void> _inspectNovel(String novelId, String title) async {
    try {
      final data = await widget.api.getAdminNovelChapters(novelId);
      final chapters = (data['chapters'] as List?) ?? [];
      if (!mounted) return;
      int idx = 0;
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModalState) => DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.8,
            maxChildSize: 0.95,
            builder: (_, scrollCtrl) => ListView(
              controller: scrollCtrl,
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  'Inspect: $title',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 12),
                if (chapters.isEmpty)
                  const Text('No chapters yet.', style: TextStyle(color: AppColors.textMuted))
                else ...[
                  DropdownButton<int>(
                    value: idx,
                    isExpanded: true,
                    dropdownColor: AppColors.surface,
                    items: List.generate(
                      chapters.length,
                      (i) => DropdownMenuItem(
                        value: i,
                        child: Text(
                          '${i + 1}. ${chapters[i]['title']} (${chapters[i]['word_count']}w)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    onChanged: (v) {
                      if (v != null) setModalState(() => idx = v);
                    },
                  ),
                  const SizedBox(height: 14),
                  SelectableText(
                    ((chapters[idx]['content'] as String?) ?? '')
                        .replaceAll(RegExp(r'<[^>]*>'), '\n')
                        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
                        .trim(),
                    style: const TextStyle(fontSize: 14, height: 1.7, color: AppColors.textPrimary),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Future<void> _deleteUser(Map<String, dynamic> u) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Delete user?', style: TextStyle(color: AppColors.textPrimary)),
        content: Text(
          'Delete "${u['username']}" (${u['email']}) and all their novels?',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.api.deleteAdminUser(u['id'] as String);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingView(message: 'Loading platform users...');
    if (_error != null) {
      return Center(child: Text(_error!, style: const TextStyle(color: AppColors.danger)));
    }

    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.primaryLight,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Admin Dashboard',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '${_users.length} users',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.primaryLight),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(
              hintText: 'Search users by name or email...',
              prefixIcon: Icon(Icons.search, size: 19),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
          ),
          const SizedBox(height: 16),
          ..._users.where((raw) {
            if (_search.isEmpty) return true;
            final u = raw as Map<String, dynamic>;
            final name = (u['username'] as String? ?? '').toLowerCase();
            final email = (u['email'] as String? ?? '').toLowerCase();
            return name.contains(_search) || email.contains(_search);
          }).map((raw) {
            final u = raw as Map<String, dynamic>;
            final isAdmin = u['is_admin'] == true;
            final novels = (u['novels'] as List?) ?? [];
            final timeSec = (u['writing_time_seconds'] as num?)?.toInt() ?? 0;

            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    u['username'] as String? ?? '',
                                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                                  ),
                                  if (isAdmin) ...[
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: AppColors.primary.withValues(alpha: 0.2),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text('ADMIN', style: TextStyle(fontSize: 9, color: AppColors.primaryLight)),
                                    ),
                                  ],
                                ],
                              ),
                              Text(
                                u['email'] as String? ?? '',
                                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                        if (!isAdmin)
                          IconButton(
                            icon: const Icon(Icons.delete_outline, color: AppColors.danger, size: 20),
                            onPressed: () => _deleteUser(u),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${u['novel_count']} novels · ${u['chapter_count']} chapters · ${u['total_words']} words · ${formatWritingTime(timeSec)}',
                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                    if (novels.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      const Divider(height: 1),
                      const SizedBox(height: 8),
                      ...novels.map((nRaw) {
                        final n = nRaw as Map<String, dynamic>;
                        return InkWell(
                          onTap: () => _inspectNovel(n['id'] as String, n['title'] as String? ?? ''),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    n['title'] as String? ?? '',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12, color: AppColors.primaryLight),
                                  ),
                                ),
                                Text(
                                  '${n['chapter_count']}ch · ${n['total_words']}w',
                                  style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

