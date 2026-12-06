import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import '../theme.dart';
import 'novel_workspace_screen.dart';

class NovelsScreen extends StatefulWidget {
  final ApiClient api;

  const NovelsScreen({super.key, required this.api});

  @override
  State<NovelsScreen> createState() => _NovelsScreenState();
}

class _NovelsScreenState extends State<NovelsScreen> {
  List<Novel> _novels = [];
  bool _loading = true;
  String _search = '';
  String _statusFilter = 'All';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await widget.api.getNovels();
      if (mounted) setState(() => _novels = list);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showCreateDialog() async {
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final genreCtrl = TextEditingController(text: 'Fantasy');
    String status = 'Draft';

    final createdId = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('Create New Novel', style: TextStyle(fontSize: 18)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: 'Title'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: genreCtrl,
                  decoration: const InputDecoration(labelText: 'Genre'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: status,
                  dropdownColor: AppColors.surface,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: ['Draft', 'In Progress', 'Completed', 'On Hold']
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) => setDlgState(() => status = v ?? 'Draft'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: AppColors.textSecondary)),
            ),
            ElevatedButton(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty) return;
                final id = await widget.api.createNovel(
                  title: titleCtrl.text.trim(),
                  description: descCtrl.text.trim(),
                  genre: genreCtrl.text.trim(),
                  status: status,
                );
                if (ctx.mounted) Navigator.pop(ctx, id);
              },
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );

    if (createdId != null && mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => NovelWorkspaceScreen(api: widget.api, novelId: createdId),
        ),
      );
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _novels.where((n) {
      final matchesStatus = _statusFilter == 'All' || n.status == _statusFilter;
      final q = _search.trim().toLowerCase();
      final matchesSearch = q.isEmpty ||
          n.title.toLowerCase().contains(q) ||
          n.genre.toLowerCase().contains(q) ||
          n.description.toLowerCase().contains(q);
      return matchesStatus && matchesSearch;
    }).toList();

    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.primaryLight,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (v) => setState(() => _search = v),
                    decoration: const InputDecoration(
                      hintText: 'Search novels...',
                      prefixIcon: Icon(Icons.search, size: 18, color: AppColors.textMuted),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  onPressed: _showCreateDialog,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('New'),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: ['All', 'Draft', 'In Progress', 'Completed', 'On Hold'].map((s) {
                final selected = _statusFilter == s;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(s),
                    selected: selected,
                    selectedColor: AppColors.primary,
                    backgroundColor: AppColors.surface,
                    labelStyle: TextStyle(
                      fontSize: 12,
                      color: selected ? Colors.white : AppColors.textSecondary,
                    ),
                    side: const BorderSide(color: AppColors.border),
                    onSelected: (_) => setState(() => _statusFilter = s),
                  ),
                );
              }).toList(),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? const Center(
                        child: Text(
                          'No novels found.',
                          style: TextStyle(color: AppColors.textMuted),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(16),
                        itemCount: filtered.length,
                        itemBuilder: (ctx, i) {
                          final novel = filtered[i];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Card(
                              child: ListTile(
                                contentPadding: const EdgeInsets.all(12),
                                leading: Container(
                                  width: 44,
                                  height: 62,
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
                                title: Text(
                                  novel.title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    '${novel.genre} · ${novel.status} · ${novel.chapterCount} ch · ${novel.totalWords} words',
                                    style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                  ),
                                ),
                                trailing: const Icon(Icons.chevron_right, color: AppColors.textMuted),
                                onTap: () async {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => NovelWorkspaceScreen(
                                        api: widget.api,
                                        novelId: novel.id,
                                      ),
                                    ),
                                  );
                                  _load();
                                },
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

