import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import '../theme.dart';
import '../utils/format_time.dart';
import '../widgets/loading_view.dart';

// ── Novel Workspace ──────────────────────────────────────────────────────────

class NovelWorkspaceScreen extends StatefulWidget {
  final ApiClient api;
  final String novelId;

  const NovelWorkspaceScreen({super.key, required this.api, required this.novelId});

  @override
  State<NovelWorkspaceScreen> createState() => _NovelWorkspaceScreenState();
}

class _NovelWorkspaceScreenState extends State<NovelWorkspaceScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  Novel? _novel;
  List<Chapter> _chapters = [];
  List<Character> _characters = [];
  List<WorldbuildingEntry> _worldbuilding = [];
  List<Note> _notes = [];
  bool _loading = true;
  Timer? _writingTimer;
  final String _sessionId = DateTime.now().millisecondsSinceEpoch.toString();
  int _lastPendingOps = -1;
  bool _lastOnline = true;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 5, vsync: this);
    _lastPendingOps = widget.api.pendingOps;
    _lastOnline = widget.api.isOnline;
    widget.api.addListener(_onApiStateChanged);
    _loadAll();
    _writingTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      widget.api.pingWritingTime(widget.novelId, _sessionId, 60);
    });
  }

  void _onApiStateChanged() {
    final pending = widget.api.pendingOps;
    final online = widget.api.isOnline;
    final synced = (_lastPendingOps > 0 && pending == 0) || (!_lastOnline && online);
    _lastPendingOps = pending;
    _lastOnline = online;
    if (synced && mounted) _loadAll();
  }

  @override
  void dispose() {
    widget.api.removeListener(_onApiStateChanged);
    _writingTimer?.cancel();
    _tabCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    // Paint locally stored content immediately, then refresh from the server.
    final peeked = await widget.api.peekNovel(widget.novelId);
    if (peeked != null && mounted) {
      setState(() {
        _novel = peeked.$1;
        _chapters = peeked.$2;
        _loading = false;
      });
    } else {
      setState(() => _loading = true);
    }
    try {
      final (novel, chapters) = await widget.api.getNovel(widget.novelId);
      final chars = await widget.api.getCharacters(widget.novelId);
      final world = await widget.api.getWorldbuilding(widget.novelId);
      final notes = await widget.api.getNotes(widget.novelId);
      if (mounted) {
        setState(() {
          _novel = novel;
          _chapters = chapters;
          _characters = chars;
          _worldbuilding = world;
          _notes = notes;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createChapter() async {
    final nextNum = _chapters.length + 1;
    final id = await widget.api.createChapter(widget.novelId, 'Chapter $nextNum');
    await _loadAll();
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChapterEditorScreen(
          api: widget.api,
          novelId: widget.novelId,
          chapterId: id,
        ),
      ),
    );
    _loadAll();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(),
        body: const LoadingView(message: 'Opening your novel...'),
      );
    }
    if (_novel == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Novel not found.')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _novel!.title,
              style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
            ),
            Text(
              '${_novel!.genre} · ${_novel!.status}',
              style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Share & Review',
            icon: const Icon(Icons.share_outlined, color: AppColors.primaryLight),
            onPressed: _chapters.isEmpty ? null : _showShareAndReviewSheet,
          ),
          IconButton(
            tooltip: 'Read Novel',
            icon: const Icon(Icons.auto_stories_rounded, color: AppColors.primaryLight),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => NovelPreviewScreen(
                    api: widget.api,
                    novel: _novel!,
                    chapters: _chapters,
                  ),
                ),
              );
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabCtrl,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicatorColor: AppColors.primaryLight,
          indicatorWeight: 2,
          labelColor: AppColors.textPrimary,
          unselectedLabelColor: AppColors.textMuted,
          labelStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
          unselectedLabelStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500),
          tabs: const [
            Tab(text: 'Chapters'),
            Tab(text: 'Characters'),
            Tab(text: 'World'),
            Tab(text: 'Notes'),
            Tab(text: 'Details'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          _buildChaptersTab(),
          _buildCharactersTab(),
          _buildWorldbuildingTab(),
          _buildNotesTab(),
          _buildDetailsTab(),
        ],
      ),
    );
  }

  Widget _buildChaptersTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${_chapters.length} ${_chapters.length == 1 ? 'Chapter' : 'Chapters'}',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
              TextButton.icon(
                onPressed: _createChapter,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('New Chapter'),
                style: TextButton.styleFrom(foregroundColor: AppColors.primaryLight),
              ),
            ],
          ),
        ),
        Expanded(
          child: _chapters.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
                        ),
                        child: const Icon(Icons.edit_note_rounded, size: 36, color: AppColors.primaryLight),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Your story awaits its first chapter',
                        style: GoogleFonts.inter(color: AppColors.textSecondary, fontSize: 14, fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Tap "Quick Write" to begin',
                        style: GoogleFonts.inter(color: AppColors.textMuted, fontSize: 12),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                  itemCount: _chapters.length,
                  itemBuilder: (ctx, i) {
                    final ch = _chapters[i];
                    final num = (i + 1).toString().padLeft(2, '0');
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          leading: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
                            ),
                            child: Center(
                              child: Text(
                                num,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primaryLight,
                                ),
                              ),
                            ),
                          ),
                          title: Text(
                            ch.title,
                            style: GoogleFonts.inter(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            '${ch.wordCount} words',
                            style: GoogleFonts.inter(fontSize: 12, color: AppColors.textMuted),
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.textMuted),
                            onPressed: () async {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (c) => AlertDialog(
                                  backgroundColor: AppColors.surface,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                  title: Text('Delete chapter?', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
                                  content: Text('"${ch.title}" will be permanently deleted.', style: GoogleFonts.inter(fontSize: 13, color: AppColors.textSecondary)),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                                    ElevatedButton(
                                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
                                      onPressed: () => Navigator.pop(c, true),
                                      child: const Text('Delete'),
                                    ),
                                  ],
                                ),
                              );
                              if (ok == true) {
                                await widget.api.deleteChapter(widget.novelId, ch.id);
                                _loadAll();
                              }
                            },
                          ),
                          onTap: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ChapterEditorScreen(
                                  api: widget.api,
                                  novelId: widget.novelId,
                                  chapterId: ch.id,
                                ),
                              ),
                            );
                            _loadAll();
                          },
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildCharactersTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${_characters.length} Characters',
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
              ),
              TextButton.icon(
                onPressed: () => _showCharacterDialog(),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add'),
                style: TextButton.styleFrom(foregroundColor: AppColors.primaryLight),
              ),
            ],
          ),
        ),
        Expanded(
          child: _characters.isEmpty
              ? _emptyState(Icons.person_outline_rounded, 'No characters yet', 'Add the people who populate your world')
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _characters.length,
                  itemBuilder: (ctx, i) {
                    final c = _characters[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            radius: 18,
                            backgroundColor: AppColors.primary.withValues(alpha: 0.15),
                            child: Text(
                              c.name.isNotEmpty ? c.name[0].toUpperCase() : '?',
                              style: GoogleFonts.inter(color: AppColors.primaryLight, fontWeight: FontWeight.w700, fontSize: 14),
                            ),
                          ),
                          title: Text(c.name, style: GoogleFonts.inter(color: AppColors.textPrimary, fontWeight: FontWeight.w600, fontSize: 14)),
                          subtitle: c.description.isNotEmpty
                              ? Text(c.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary))
                              : null,
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.textMuted),
                            onPressed: () async {
                              await widget.api.deleteCharacter(widget.novelId, c.id);
                              _loadAll();
                            },
                          ),
                          onTap: () => _showCharacterProfile(c),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildWorldbuildingTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${_worldbuilding.length} Entries',
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
              ),
              TextButton.icon(
                onPressed: () => _showWorldDialog(),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add'),
                style: TextButton.styleFrom(foregroundColor: AppColors.primaryLight),
              ),
            ],
          ),
        ),
        Expanded(
          child: _worldbuilding.isEmpty
              ? _emptyState(Icons.public_outlined, 'No worldbuilding yet', 'Build the lore, locations, and history of your world')
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _worldbuilding.length,
                  itemBuilder: (ctx, i) {
                    final w = _worldbuilding[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: ListTile(
                          leading: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E3A5F).withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.public_rounded, size: 18, color: Color(0xFF60A5FA)),
                          ),
                          title: Text(w.title, style: GoogleFonts.inter(color: AppColors.textPrimary, fontWeight: FontWeight.w600, fontSize: 14)),
                          subtitle: Text(w.category, style: GoogleFonts.inter(fontSize: 12, color: AppColors.textMuted)),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.textMuted),
                            onPressed: () async {
                              await widget.api.deleteWorldbuilding(widget.novelId, w.id);
                              _loadAll();
                            },
                          ),
                          onTap: () => _showWorldDialog(existing: w),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildNotesTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${_notes.length} Notes',
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
              ),
              TextButton.icon(
                onPressed: () => _showNoteDialog(),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add'),
                style: TextButton.styleFrom(foregroundColor: AppColors.primaryLight),
              ),
            ],
          ),
        ),
        Expanded(
          child: _notes.isEmpty
              ? _emptyState(Icons.note_alt_outlined, 'No notes yet', 'Jot down ideas, reminders, or plot points')
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _notes.length,
                  itemBuilder: (ctx, i) {
                    final n = _notes[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: ListTile(
                          leading: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: const Color(0xFF3A2D1E).withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.note_alt_rounded, size: 18, color: Color(0xFFFBBF24)),
                          ),
                          title: Text(n.title, style: GoogleFonts.inter(color: AppColors.textPrimary, fontWeight: FontWeight.w600, fontSize: 14)),
                          subtitle: n.content.isNotEmpty
                              ? Text(n.content, maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary))
                              : null,
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.textMuted),
                            onPressed: () async {
                              await widget.api.deleteNote(widget.novelId, n.id);
                              _loadAll();
                            },
                          ),
                          onTap: () => _showNoteDialog(existing: n),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildDetailsTab() {
    final titleCtrl = TextEditingController(text: _novel!.title);
    final genreCtrl = TextEditingController(text: _novel!.genre);
    final descCtrl = TextEditingController(text: _novel!.description);
    String status = _novel!.status;

    return StatefulBuilder(
      builder: (ctx, setTabState) {
        final coverUrl = _novel!.coverUrl;
        final fullCoverUrl = coverUrl != null && coverUrl.isNotEmpty
            ? (coverUrl.startsWith('http') ? coverUrl : '${ApiClient.baseUrl}$coverUrl')
            : null;
        return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 84,
                    height: 126,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceLight,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.border),
                      image: fullCoverUrl != null
                          ? DecorationImage(
                              image: NetworkImage(fullCoverUrl),
                              fit: BoxFit.cover,
                            )
                          : null,
                    ),
                    child: fullCoverUrl == null
                        ? const Icon(Icons.menu_book_rounded, size: 30, color: AppColors.textMuted)
                        : null,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Cover & Stats', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textSecondary)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Icon(Icons.schedule_outlined, size: 15, color: AppColors.primaryLight),
                            const SizedBox(width: 6),
                            Text(
                              'Writing time: ${formatWritingTime(_novel!.writingTimeSeconds)}',
                              style: GoogleFonts.inter(fontSize: 12, color: AppColors.textPrimary),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () async {
                                final picked = await ImagePicker().pickImage(
                                  source: ImageSource.gallery,
                                  maxWidth: 1200,
                                  imageQuality: 85,
                                );
                                if (picked == null) return;
                                try {
                                  await widget.api.uploadNovelCover(widget.novelId, picked.path);
                                  await _loadAll();
                                } catch (_) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Cover upload needs an internet connection.')),
                                    );
                                  }
                                }
                              },
                              icon: const Icon(Icons.upload_outlined, size: 16),
                              label: Text(fullCoverUrl != null ? 'Change Cover' : 'Add Cover'),
                            ),
                            if (fullCoverUrl != null)
                              TextButton.icon(
                                onPressed: () async {
                                  try {
                                    await widget.api.deleteNovelCover(widget.novelId);
                                    await _loadAll();
                                  } catch (_) {
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Removing a cover needs an internet connection.')),
                                      );
                                    }
                                  }
                                },
                                style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                                icon: const Icon(Icons.delete_outline, size: 16),
                                label: const Text('Remove'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Reader & Sharing', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textSecondary)),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ElevatedButton.icon(
                        onPressed: _chapters.isEmpty
                            ? null
                            : () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => NovelPreviewScreen(
                                      api: widget.api,
                                      novel: _novel!,
                                      chapters: _chapters,
                                    ),
                                  ),
                                );
                              },
                        icon: const Icon(Icons.auto_stories_rounded, size: 17),
                        label: const Text('Read Novel'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _chapters.isEmpty ? null : _showShareAndReviewSheet,
                        icon: const Icon(Icons.share_outlined, size: 17),
                        label: const Text('Share & Review'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Export Novel', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textSecondary)),
                  const SizedBox(height: 4),
                  Text('Save your manuscript as a file on your device.', style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted)),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ['pdf', 'docx', 'md', 'html'].map((fmt) {
                      return OutlinedButton.icon(
                        onPressed: _chapters.isEmpty ? null : () => _exportNovel(fmt),
                        icon: const Icon(Icons.download_outlined, size: 16),
                        label: Text(fmt.toUpperCase()),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Novel Details', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textSecondary)),
                  const SizedBox(height: 16),
                  TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title')),
                  const SizedBox(height: 12),
                  TextField(controller: genreCtrl, decoration: const InputDecoration(labelText: 'Genre')),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: status,
                    dropdownColor: AppColors.surface,
                    decoration: const InputDecoration(labelText: 'Status'),
                    items: ['Draft', 'In Progress', 'Completed', 'On Hold']
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (v) => setTabState(() => status = v ?? 'Draft'),
                  ),
                  const SizedBox(height: 12),
                  TextField(controller: descCtrl, maxLines: 4, decoration: const InputDecoration(labelText: 'Description')),
                  const SizedBox(height: 18),
                  ElevatedButton(
                    onPressed: () async {
                      await widget.api.updateNovel(
                        widget.novelId,
                        title: titleCtrl.text.trim(),
                        description: descCtrl.text,
                        genre: genreCtrl.text.trim(),
                        status: status,
                      );
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Details saved', style: GoogleFonts.inter()),
                            backgroundColor: AppColors.success.withValues(alpha: 0.15),
                            behavior: SnackBarBehavior.floating,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        );
                        _loadAll();
                      }
                    },
                    child: const Text('Save Details'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          Card(
            child: ListTile(
              leading: const Icon(Icons.delete_forever_rounded, color: AppColors.danger),
              title: Text('Delete Novel', style: GoogleFonts.inter(color: AppColors.danger, fontWeight: FontWeight.w600)),
              subtitle: Text('Permanently delete this novel and all its data.', style: GoogleFonts.inter(fontSize: 12, color: AppColors.textMuted)),
              onTap: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (c) => AlertDialog(
                    backgroundColor: AppColors.surface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    title: Text('Delete Novel?', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
                    content: Text('This cannot be undone. All chapters, characters, and notes will be lost.', style: GoogleFonts.inter(fontSize: 13, color: AppColors.textSecondary)),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('Delete Forever'),
                      ),
                    ],
                  ),
                );
                if (ok == true) {
                  await widget.api.deleteNovel(widget.novelId);
                  if (mounted) Navigator.pop(context);
                }
              },
            ),
          ),
        ],
      );
      },
    );
  }

  Future<void> _exportNovel(String format) async {
    final chapters = <Chapter>[];
    for (final ch in _chapters) {
      try {
        chapters.add(await widget.api.getChapter(widget.novelId, ch.id));
      } catch (_) {
        chapters.add(ch);
      }
    }
    String stripHtml(String html) => html.replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

    late final List<int> bytes;
    if (format == 'md') {
      final md = '# ${_novel!.title}\n\n${chapters.asMap().entries.map((e) => '## Chapter ${e.key + 1}: ${e.value.title}\n\n${stripHtml(e.value.content)}').join('\n\n---\n\n')}';
      bytes = utf8.encode(md);
    } else if (format == 'html' || format == 'docx') {
      final html = '<!doctype html><html><head><meta charset="utf-8"><title>${_novel!.title}</title></head><body><h1>${_novel!.title}</h1>${chapters.map((c) => '<h2>${c.title}</h2>${c.content}').join('<hr/>')}</body></html>';
      bytes = utf8.encode(html);
    } else {
      // Minimal valid PDF document containing the novel text
      final text = '${_novel!.title}\n\n${chapters.asMap().entries.map((e) => 'Chapter ${e.key + 1}: ${e.value.title}\n\n${stripHtml(e.value.content)}').join('\n\n')}';
      final escaped = text.replaceAll(r'\', r'\\').replaceAll('(', r'\(').replaceAll(')', r'\)');
      final pdf = '%PDF-1.4\n1 0 obj<< /Type /Catalog /Pages 2 0 R >>endobj\n2 0 obj<< /Type /Pages /Kids [3 0 R] /Count 1 >>endobj\n3 0 obj<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>endobj\n4 0 obj<< /Length ${escaped.length + 44} >>stream\nBT /F1 12 Tf 50 740 Td ($escaped) Tj ET\nendstream\nendobj\n5 0 obj<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>endobj\nxref\n0 6\n0000000000 65535 f \n0000000009 00000 n \n0000000058 00000 n \n0000000115 00000 n \n0000000241 00000 n \ntrailer<< /Size 6 /Root 1 0 R >>\nstartxref\n350\n%%EOF';
      bytes = utf8.encode(pdf);
    }

    final safeName = _novel!.title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_').toLowerCase();
    final outputPath = await FilePicker.platform.saveFile(
      dialogTitle: 'Save Novel as ${format.toUpperCase()}',
      fileName: '$safeName.$format',
      bytes: Uint8List.fromList(bytes),
    );
    if (outputPath != null && mounted) {
      try {
        await File(outputPath).writeAsBytes(bytes);
      } catch (_) {}
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved $safeName.$format')),
        );
      }
    }
  }

  Future<void> _showShareAndReviewSheet() async {
    String selectedChapterId = _chapters.first.id;
    int? expiresInHours = 168;
    bool loading = true;
    List<dynamic> shares = [];
    List<dynamic> suggestions = [];

    Future<void> loadData(StateSetter setModalState) async {
      try {
        final data = await widget.api.getNovelShares(widget.novelId);
        setModalState(() {
          shares = (data['shares'] as List?) ?? [];
          suggestions = (data['suggestions'] as List?) ?? [];
          loading = false;
        });
      } catch (_) {
        setModalState(() => loading = false);
      }
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          if (loading) {
            loadData(setModalState);
          }
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.75,
            maxChildSize: 0.92,
            builder: (_, scrollCtrl) => ListView(
              controller: scrollCtrl,
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  'Share Chapter Preview & Review',
                  style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedChapterId,
                  dropdownColor: AppColors.surface,
                  decoration: const InputDecoration(labelText: 'Chapter'),
                  items: _chapters
                      .map((ch) => DropdownMenuItem(value: ch.id, child: Text(ch.title, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setModalState(() => selectedChapterId = v);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int?>(
                  initialValue: expiresInHours,
                  dropdownColor: AppColors.surface,
                  decoration: const InputDecoration(labelText: 'Expiration'),
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('1 hour')),
                    DropdownMenuItem(value: 24, child: Text('24 hours')),
                    DropdownMenuItem(value: 168, child: Text('7 days')),
                    DropdownMenuItem(value: 720, child: Text('30 days')),
                    DropdownMenuItem(value: null, child: Text('Never expires')),
                  ],
                  onChanged: (v) => setModalState(() => expiresInHours = v),
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: () async {
                    try {
                      await widget.api.createChapterShare(
                        widget.novelId,
                        selectedChapterId,
                        expiresInHours: expiresInHours,
                      );
                    } catch (_) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('Sharing needs an internet connection.')),
                        );
                      }
                      return;
                    }
                    await loadData(setModalState);
                  },
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: const Text('Create Preview Link'),
                ),
                if (shares.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text('ACTIVE LINKS', style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted)),
                  const SizedBox(height: 8),
                  ...shares.map((s) {
                    final token = s['token'] as String;
                    final url = 'https://zfanfics.fun/share/$token';
                    return Card(
                      child: ListTile(
                        title: Text(s['chapter_title'] ?? '', style: const TextStyle(fontSize: 13)),
                        subtitle: Text(url, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.copy_rounded, size: 18, color: AppColors.primaryLight),
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: url));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Preview link copied')),
                                );
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.danger),
                              onPressed: () async {
                                try {
                                  await widget.api.deleteChapterShare(s['id'] as String);
                                } catch (_) {}
                                await loadData(setModalState);
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
                const SizedBox(height: 20),
                Text('REVIEW FEEDBACK', style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted)),
                const SizedBox(height: 8),
                if (suggestions.isEmpty)
                  const Text('No feedback yet.', style: TextStyle(fontSize: 12, color: AppColors.textMuted))
                else
                  ...suggestions.map((sg) {
                    final status = sg['status'] as String? ?? 'pending';
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${sg['reviewer_name']} · ${sg['chapter_title']}',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  status.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: status == 'accepted' ? AppColors.success : AppColors.primaryLight,
                                  ),
                                ),
                              ],
                            ),
                            if ((sg['selected_text'] as String? ?? '').isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                '"${sg['selected_text']}"',
                                style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: AppColors.textMuted),
                              ),
                            ],
                            if ((sg['suggested_text'] as String? ?? '').isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                '→ ${sg['suggested_text']}',
                                style: const TextStyle(fontSize: 12, color: AppColors.success),
                              ),
                            ],
                            if ((sg['comment'] as String? ?? '').isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(sg['comment'] as String, style: const TextStyle(fontSize: 12)),
                            ],
                            if (status == 'pending') ...[
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  ElevatedButton(
                                    onPressed: () async {
                                      try {
                                        await widget.api.resolveSuggestion(sg['id'] as String, 'accept');
                                      } catch (_) {
                                        return;
                                      }
                                      await loadData(setModalState);
                                      await _loadAll();
                                    },
                                    child: const Text('Accept'),
                                  ),
                                  const SizedBox(width: 8),
                                  TextButton(
                                    onPressed: () async {
                                      try {
                                        await widget.api.resolveSuggestion(sg['id'] as String, 'dismiss');
                                      } catch (_) {
                                        return;
                                      }
                                      await loadData(setModalState);
                                    },
                                    child: const Text('Dismiss'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _emptyState(IconData icon, String title, String subtitle) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
              ),
              child: Icon(icon, size: 28, color: AppColors.textMuted),
            ),
            const SizedBox(height: 14),
            Text(title, style: GoogleFonts.inter(color: AppColors.textSecondary, fontSize: 14, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(subtitle, style: GoogleFonts.inter(color: AppColors.textMuted, fontSize: 12), textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  Future<void> _showCharacterProfile(Character c) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.92,
        builder: (_, scrollCtrl) => ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 20),
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: AppColors.primary.withValues(alpha: 0.18),
                  child: Text(
                    c.name.isNotEmpty ? c.name[0].toUpperCase() : '?',
                    style: GoogleFonts.lora(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryLight,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.name,
                        style: GoogleFonts.lora(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (c.description.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            c.description,
                            style: GoogleFonts.inter(fontSize: 13, color: AppColors.textSecondary),
                          ),
                        ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showCharacterDialog(existing: c);
                  },
                  icon: const Icon(Icons.edit_outlined, size: 15),
                  label: const Text('Edit'),
                ),
              ],
            ),
            const SizedBox(height: 20),
            const Divider(),
            const SizedBox(height: 16),
            _profileSection('Personality', c.personality),
            _profileSection('Background & History', c.background),
            _profileSection('Relationships & Additional Notes', c.additionalData),
          ],
        ),
      ),
    );
  }

  Widget _profileSection(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value.trim().isEmpty ? 'Not specified yet.' : value,
            style: GoogleFonts.inter(
              fontSize: 14,
              height: 1.6,
              color: value.trim().isEmpty ? AppColors.textMuted : AppColors.textPrimary,
              fontStyle: value.trim().isEmpty ? FontStyle.italic : FontStyle.normal,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showCharacterDialog({Character? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final persCtrl = TextEditingController(text: existing?.personality ?? '');
    final bgCtrl = TextEditingController(text: existing?.background ?? '');
    final addCtrl = TextEditingController(text: existing?.additionalData ?? '');

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(existing == null ? 'New Character' : 'Edit ${existing.name}', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Name')),
              const SizedBox(height: 10),
              TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Description')),
              const SizedBox(height: 10),
              TextField(controller: persCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Personality')),
              const SizedBox(height: 10),
              TextField(controller: bgCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Background')),
              const SizedBox(height: 10),
              TextField(controller: addCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Additional Notes')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              await widget.api.saveCharacter(
                widget.novelId,
                id: existing?.id,
                name: nameCtrl.text.trim(),
                description: descCtrl.text,
                personality: persCtrl.text,
                background: bgCtrl.text,
                additionalData: addCtrl.text,
              );
              if (ctx.mounted) Navigator.pop(ctx);
              _loadAll();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _showWorldDialog({WorldbuildingEntry? existing}) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final contentCtrl = TextEditingController(text: existing?.content ?? '');
    String cat = existing?.category ?? 'Location';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(existing == null ? 'New Entry' : 'Edit ${existing.title}', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title')),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: cat,
                  dropdownColor: AppColors.surface,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: ['Location', 'Organization', 'Faction', 'Object', 'Lore', 'General']
                      .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                      .toList(),
                  onChanged: (v) => setDlgState(() => cat = v ?? 'Location'),
                ),
                const SizedBox(height: 10),
                TextField(controller: contentCtrl, maxLines: 5, decoration: const InputDecoration(labelText: 'Content')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty) return;
                await widget.api.saveWorldbuilding(
                  widget.novelId,
                  id: existing?.id,
                  title: titleCtrl.text.trim(),
                  category: cat,
                  content: contentCtrl.text,
                );
                if (ctx.mounted) Navigator.pop(ctx);
                _loadAll();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showNoteDialog({Note? existing}) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final contentCtrl = TextEditingController(text: existing?.content ?? '');

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(existing == null ? 'New Note' : 'Edit ${existing.title}', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title')),
              const SizedBox(height: 10),
              TextField(controller: contentCtrl, maxLines: 6, decoration: const InputDecoration(labelText: 'Content')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              await widget.api.saveNote(
                widget.novelId,
                id: existing?.id,
                title: titleCtrl.text.trim().isEmpty ? 'Untitled Note' : titleCtrl.text.trim(),
                content: contentCtrl.text,
              );
              if (ctx.mounted) Navigator.pop(ctx);
              _loadAll();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}

// ── Chapter Editor ───────────────────────────────────────────────────────────

class ChapterEditorScreen extends StatefulWidget {
  final ApiClient api;
  final String novelId;
  final String chapterId;

  const ChapterEditorScreen({
    super.key,
    required this.api,
    required this.novelId,
    required this.chapterId,
  });

  @override
  State<ChapterEditorScreen> createState() => _ChapterEditorScreenState();
}

class _ChapterEditorScreenState extends State<ChapterEditorScreen> {
  final _titleCtrl = TextEditingController();
  final _contentCtrl = TextEditingController();
  bool _loading = true;
  bool _dirty = false;
  bool _contentUnavailableOffline = false;
  String _saveState = 'Saved';
  Timer? _syncTimer;

  String get _cacheKey => 'zf_draft_${widget.chapterId}';

  @override
  void initState() {
    super.initState();
    _loadChapter();
    _syncTimer = Timer.periodic(const Duration(minutes: 3), (_) {
      if (_dirty) _save();
    });
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadChapter() async {
    try {
      final ch = await widget.api.getChapter(widget.novelId, widget.chapterId);
      final plain = ch.content
          .replaceAll(RegExp(r'</p>'), '\n\n')
          .replaceAll(RegExp(r'<[^>]*>'), '')
          .replaceAll(RegExp(r'\n{3,}'), '\n\n')
          .trim();
      String title = ch.title;
      String content = plain;
      bool hasDraft = false;

      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_cacheKey);
      if (cached != null) {
        final decoded = jsonDecode(cached) as Map<String, dynamic>;
        final cachedTitle = decoded['title'] as String?;
        final cachedContent = decoded['content'] as String?;
        if (cachedContent != null && (cachedContent != plain || cachedTitle != ch.title)) {
          title = cachedTitle ?? ch.title;
          content = cachedContent;
          hasDraft = true;
        }
      }

      _titleCtrl.text = title;
      _contentCtrl.text = content;
      _dirty = hasDraft;
      _contentUnavailableOffline =
          !widget.api.isOnline && ch.wordCount > 0 && plain.isEmpty && !hasDraft;
      if (hasDraft) _saveState = 'Draft cached';
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _onChanged() async {
    _dirty = true;
    if (mounted) setState(() => _saveState = 'Draft cached');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _cacheKey,
      jsonEncode({
        'title': _titleCtrl.text,
        'content': _contentCtrl.text,
        'ts': DateTime.now().millisecondsSinceEpoch,
      }),
    );
  }

  Future<void> _save() async {
    if (!mounted) return;
    setState(() => _saveState = 'Syncing...');
    try {
      final html = _contentCtrl.text
          .split('\n\n')
          .where((p) => p.trim().isNotEmpty)
          .map((p) {
            final t = p.trim();
            if (t.startsWith('# ')) return '<h1>${t.substring(2)}</h1>';
            if (t.startsWith('## ')) return '<h2>${t.substring(3)}</h2>';
            return '<p>$t</p>';
          })
          .join('');
      final synced = await widget.api.updateChapter(
        widget.novelId,
        widget.chapterId,
        title: _titleCtrl.text.trim(),
        content: html,
      );
      _dirty = false;
      _contentUnavailableOffline = false;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cacheKey);
      if (mounted) {
        setState(() => _saveState = synced ? 'Saved to cloud' : 'Saved offline');
      }
    } catch (_) {
      if (mounted) setState(() => _saveState = 'Sync failed');
    }
  }

  void _insertFormatting(String prefix, [String suffix = '']) {
    final ctrl = _contentCtrl;
    final text = ctrl.text;
    final sel = ctrl.selection;
    if (!sel.isValid) {
      // Just insert at end
      ctrl.text = text + prefix + suffix;
      ctrl.selection = TextSelection.collapsed(offset: ctrl.text.length - suffix.length);
      _onChanged();
      return;
    }
    final selectedText = sel.textInside(text);
    final replacement = '$prefix$selectedText$suffix';
    final newText = text.replaceRange(sel.start, sel.end, replacement);
    ctrl.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(
        offset: sel.start + replacement.length - suffix.length,
      ),
    );
    _onChanged();
  }

  int get _wordCount {
    final text = _contentCtrl.text.trim();
    if (text.isEmpty) return 0;
    return text.split(RegExp(r'\s+')).length;
  }

  Color get _saveColor {
    switch (_saveState) {
      case 'Saved to cloud':
        return AppColors.success;
      case 'Saved offline':
        return AppColors.primaryLight;
      case 'Syncing...':
        return AppColors.primaryLight;
      case 'Sync failed':
        return AppColors.danger;
      default:
        return AppColors.textSecondary;
    }
  }

  IconData get _saveIconData {
    switch (_saveState) {
      case 'Saved to cloud':
      case 'Saved':
        return Icons.cloud_done_outlined;
      case 'Saved offline':
        return Icons.cloud_upload_outlined;
      case 'Syncing...':
        return Icons.cloud_upload_outlined;
      case 'Sync failed':
        return Icons.error_outline_rounded;
      default:
        return Icons.edit_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.editorBg,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(
          children: [
            Icon(_saveIconData, size: 15, color: _saveColor),
            const SizedBox(width: 6),
            Text(
              _saveState,
              style: GoogleFonts.inter(fontSize: 13, color: _saveColor, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.cloud_upload_outlined, size: 17, color: AppColors.primaryLight),
            label: Text('Save', style: GoogleFonts.inter(color: AppColors.primaryLight, fontWeight: FontWeight.w600, fontSize: 13)),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _loading
          ? const LoadingView(message: 'Opening your chapter...')
          : Column(
              children: [
                // Title field
                Container(
                  color: AppColors.editorBg,
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
                  child: TextField(
                    controller: _titleCtrl,
                    onChanged: (_) => _onChanged(),
                    style: GoogleFonts.lora(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                      height: 1.3,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Chapter Title',
                      hintStyle: GoogleFonts.lora(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textMuted.withValues(alpha: 0.5),
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),

                // Divider
                Container(
                  height: 1,
                  margin: const EdgeInsets.symmetric(horizontal: 24),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Colors.transparent, AppColors.border, Colors.transparent],
                    ),
                  ),
                ),

                if (_contentUnavailableOffline)
                  Container(
                    width: double.infinity,
                    color: AppColors.danger.withValues(alpha: 0.10),
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                    child: Row(
                      children: [
                        const Icon(Icons.cloud_off_outlined, size: 15, color: AppColors.danger),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Full content isn\'t downloaded and you\'re offline. Connect once to fetch it before heavy edits.',
                            style: GoogleFonts.inter(fontSize: 11, color: AppColors.danger),
                          ),
                        ),
                      ],
                    ),
                  ),

                // Content field
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
                    child: TextField(
                      controller: _contentCtrl,
                      onChanged: (_) => _onChanged(),
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      style: GoogleFonts.lora(
                        fontSize: 17,
                        height: 1.95,
                        color: const Color(0xFFE8E4F0),
                      ),
                      decoration: InputDecoration(
                        hintText: 'Once upon a time...',
                        hintStyle: GoogleFonts.lora(
                          fontSize: 17,
                          height: 1.95,
                          color: AppColors.textMuted.withValues(alpha: 0.4),
                          fontStyle: FontStyle.italic,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ),

                // Formatting toolbar
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: const Border(top: BorderSide(color: AppColors.border)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Toolbar buttons
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          child: Row(
                            children: [
                              _toolbarBtn(
                                label: 'B',
                                bold: true,
                                tooltip: 'Bold',
                                onTap: () => _insertFormatting('**', '**'),
                              ),
                              _toolbarBtn(
                                label: 'I',
                                italic: true,
                                tooltip: 'Italic',
                                onTap: () => _insertFormatting('*', '*'),
                              ),
                              _toolbarDivider(),
                              _toolbarBtn(
                                label: 'H1',
                                tooltip: 'Heading 1',
                                onTap: () => _insertFormatting('\n# '),
                              ),
                              _toolbarBtn(
                                label: 'H2',
                                tooltip: 'Heading 2',
                                onTap: () => _insertFormatting('\n## '),
                              ),
                              _toolbarDivider(),
                              _toolbarIconBtn(
                                icon: Icons.format_quote_rounded,
                                tooltip: 'Dialogue quotes',
                                onTap: () => _insertFormatting('"', '"'),
                              ),
                              _toolbarBtn(
                                label: '—',
                                tooltip: 'Em dash',
                                onTap: () => _insertFormatting('—'),
                              ),
                              _toolbarBtn(
                                label: '…',
                                tooltip: 'Ellipsis',
                                onTap: () => _insertFormatting('…'),
                              ),
                              _toolbarDivider(),
                              _toolbarIconBtn(
                                icon: Icons.undo_rounded,
                                tooltip: 'Undo',
                                onTap: () {
                                  // Undo is handled natively by the TextField
                                },
                              ),
                            ],
                          ),
                        ),
                        // Status bar
                        Container(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '$_wordCount words · ${_contentCtrl.text.length} chars',
                                style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(_saveIconData, size: 13, color: _saveColor),
                                  const SizedBox(width: 4),
                                  Text(
                                    _saveState,
                                    style: GoogleFonts.inter(fontSize: 11, color: _saveColor, fontWeight: FontWeight.w600),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _toolbarBtn({
    required String label,
    required String tooltip,
    required VoidCallback onTap,
    bool bold = false,
    bool italic = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: bold ? FontWeight.w900 : FontWeight.w600,
              fontStyle: italic ? FontStyle.italic : FontStyle.normal,
              color: AppColors.primaryLight,
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbarIconBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Icon(icon, size: 18, color: AppColors.primaryLight),
        ),
      ),
    );
  }

  Widget _toolbarDivider() {
    return Container(
      width: 1,
      height: 20,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      color: AppColors.border,
    );
  }
}

// ── Novel Preview / Reader ───────────────────────────────────────────────────

class NovelPreviewScreen extends StatefulWidget {
  final ApiClient api;
  final Novel novel;
  final List<Chapter> chapters;

  const NovelPreviewScreen({
    super.key,
    required this.api,
    required this.novel,
    required this.chapters,
  });

  @override
  State<NovelPreviewScreen> createState() => _NovelPreviewScreenState();
}

class _NovelPreviewScreenState extends State<NovelPreviewScreen> {
  int _index = 0;
  Chapter? _active;
  bool _loading = true;
  final ScrollController _scrollCtrl = ScrollController();
  double _pendingScrollFrac = 0;
  bool _progressRestored = false;
  double _lastFrac = 0;
  DateTime _lastProgressWrite = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _scrollCtrl.addListener(_onScroll);
    _restoreProgressAndLoad();
  }

  @override
  void dispose() {
    _saveProgress(_lastFrac);
    _scrollCtrl.removeListener(_onScroll);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _restoreProgressAndLoad() async {
    int startIdx = 0;
    double frac = 0;
    try {
      final progress = await widget.api.getReadingProgress(widget.novel.id);
      if (progress != null) {
        final chapterId = progress['chapter_id'] as String?;
        final idx = widget.chapters.indexWhere((c) => c.id == chapterId);
        if (idx >= 0) {
          startIdx = idx;
          frac = (progress['scroll'] as num?)?.toDouble() ?? 0;
        }
      }
    } catch (_) {}
    _pendingScrollFrac = frac;
    _loadChapter(startIdx);
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients || _active == null) return;
    final max = _scrollCtrl.position.maxScrollExtent;
    final frac = max > 0 ? (_scrollCtrl.offset / max).clamp(0.0, 1.0) : 0.0;
    _lastFrac = frac;
    final now = DateTime.now();
    if (now.difference(_lastProgressWrite).inMilliseconds < 800) return;
    _lastProgressWrite = now;
    _saveProgress(frac);
  }

  void _saveProgress(double frac) {
    final chapter = _active;
    if (chapter == null) return;
    widget.api
        .saveReadingProgress(widget.novel.id, {
          'chapter_id': chapter.id,
          'index': _index,
          'scroll': frac,
        })
        .catchError((_) {});
  }

  Future<void> _loadChapter(int idx) async {
    if (widget.chapters.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _index = idx;
      _active = null;
      _loading = true;
    });
    try {
      final ch = await widget.api.getChapter(widget.novel.id, widget.chapters[idx].id);
      if (mounted) {
        setState(() => _active = ch);
        _saveProgress(0);
        if (!_progressRestored && _pendingScrollFrac > 0) {
          _progressRestored = true;
          final frac = _pendingScrollFrac;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_scrollCtrl.hasClients) {
              _scrollCtrl.jumpTo(frac * _scrollCtrl.position.maxScrollExtent);
            }
          });
        }
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _goToChapter(int idx) async {
    _scrollCtrl.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    await Future.delayed(const Duration(milliseconds: 150));
    _loadChapter(idx);
  }

  @override
  Widget build(BuildContext context) {
    final plain = (_active?.content ?? '')
        .replaceAll(RegExp(r'</p>'), '\n\n')
        .replaceAll(RegExp(r'</h[1-3]>'), '\n\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();

    return Scaffold(
      backgroundColor: AppColors.editorBg,
      appBar: AppBar(
        backgroundColor: AppColors.editorBg,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: AppColors.textMuted),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          widget.novel.title,
          style: GoogleFonts.lora(fontSize: 15, color: AppColors.textSecondary),
        ),
        actions: [
          if (widget.chapters.isNotEmpty)
            PopupMenuButton<int>(
              icon: const Icon(Icons.list_rounded, color: AppColors.textMuted),
              color: AppColors.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              onSelected: _goToChapter,
              itemBuilder: (ctx) => List.generate(
                widget.chapters.length,
                (i) => PopupMenuItem(
                  value: i,
                  child: Text(
                    '${i + 1}. ${widget.chapters[i].title}',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: i == _index ? AppColors.primaryLight : AppColors.textPrimary,
                      fontWeight: i == _index ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: widget.chapters.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.auto_stories_rounded, size: 48, color: AppColors.textMuted),
                  const SizedBox(height: 16),
                  Text('No chapters written yet.', style: GoogleFonts.inter(color: AppColors.textMuted, fontSize: 15)),
                ],
              ),
            )
          : _loading
              ? const LoadingView(message: 'Turning the page...')
              : AnimatedSwitcher(
                  duration: const Duration(milliseconds: 350),
                  child: ListView(
                    key: ValueKey(_index),
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
                    children: [
                      // Chapter title with decorative lines
                      Row(
                        children: [
                          const Expanded(child: Divider(color: AppColors.border)),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              _active?.title ?? '',
                              style: GoogleFonts.lora(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFFF0EEF8),
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const Expanded(child: Divider(color: AppColors.border)),
                        ],
                      ),

                      const SizedBox(height: 10),
                      Text(
                        '${_index + 1} of ${widget.chapters.length}',
                        style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 36),

                      // Chapter content
                      Text(
                        plain.isNotEmpty
                            ? plain
                            : _active != null &&
                                    !widget.api.isOnline &&
                                    _active!.wordCount > 0
                                ? 'This chapter isn\'t available offline. Connect to the internet to download it.'
                                : 'This chapter is empty.',
                        style: GoogleFonts.lora(
                          fontSize: 17.5,
                          height: 2.0,
                          color: const Color(0xFFE8E4F0),
                          letterSpacing: 0.1,
                        ),
                      ),

                      const SizedBox(height: 48),

                      // Navigation
                      if (widget.chapters.length > 1)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _index > 0 ? () => _goToChapter(_index - 1) : null,
                              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 14),
                              label: const Text('Previous'),
                            ),
                            Text(
                              '${_index + 1} / ${widget.chapters.length}',
                              style: GoogleFonts.inter(fontSize: 12, color: AppColors.textMuted),
                            ),
                            OutlinedButton.icon(
                              onPressed: _index < widget.chapters.length - 1 ? () => _goToChapter(_index + 1) : null,
                              icon: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                              label: const Text('Next'),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
    );
  }
}
