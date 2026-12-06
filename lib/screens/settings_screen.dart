import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../app_version.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import '../theme.dart';

class SettingsScreen extends StatefulWidget {
  final ApiClient api;
  final User user;
  final ValueChanged<User> onUserUpdated;
  final VoidCallback onLogout;

  const SettingsScreen({
    super.key,
    required this.api,
    required this.user,
    required this.onUserUpdated,
    required this.onLogout,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _picker = ImagePicker();
  late final TextEditingController _nameCtrl;
  bool _savingName = false;
  bool _uploadingAvatar = false;
  bool _deletingAccount = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.user.username);
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user.username != widget.user.username &&
        _nameCtrl.text != widget.user.username) {
      _nameCtrl.text = widget.user.username;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppColors.danger : AppColors.surfaceLight,
      ),
    );
  }

  Future<void> _pickAndUploadAvatar() async {
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      imageQuality: 85,
    );
    if (picked == null) return;

    setState(() => _uploadingAvatar = true);
    try {
      final url = await widget.api.uploadAvatar(picked.path);
      widget.onUserUpdated(User(
        id: widget.user.id,
        username: widget.user.username,
        email: widget.user.email,
        avatarUrl: url,
      ));
      _showSnack('Profile picture updated.');
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  Future<void> _removeAvatar() async {
    setState(() => _uploadingAvatar = true);
    try {
      await widget.api.deleteAvatar();
      widget.onUserUpdated(User(
        id: widget.user.id,
        username: widget.user.username,
        email: widget.user.email,
        avatarUrl: null,
      ));
      _showSnack('Profile picture removed.');
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  Future<void> _saveName() async {
    final name = _nameCtrl.text.trim();
    if (name.length < 3 || name.length > 30) {
      _showSnack('Name must be 3–30 characters.', isError: true);
      return;
    }
    setState(() => _savingName = true);
    try {
      final updated = await widget.api.updateUsername(name);
      widget.onUserUpdated(updated);
      _showSnack('Author name updated.');
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _savingName = false);
    }
  }

  Future<void> _confirmDeleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Delete account?', style: TextStyle(color: AppColors.textPrimary)),
        content: const Text(
          'This will permanently delete your account, all your novels, chapters, characters, and notes. This cannot be undone.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('Delete permanently'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _deletingAccount = true);
    try {
      await widget.api.deleteAccount();
      widget.onLogout();
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), isError: true);
      if (mounted) setState(() => _deletingAccount = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final avatarUrl = widget.user.avatarUrl;
    final fullAvatarUrl = avatarUrl != null && avatarUrl.isNotEmpty
        ? (avatarUrl.startsWith('http') ? avatarUrl : '${ApiClient.baseUrl}$avatarUrl')
        : null;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Settings',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 30,
                      backgroundColor: AppColors.surfaceLight,
                      backgroundImage: fullAvatarUrl != null ? NetworkImage(fullAvatarUrl) : null,
                      child: fullAvatarUrl == null
                          ? const Icon(Icons.person_outline, size: 28, color: AppColors.primaryLight)
                          : null,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'PROFILE PICTURE',
                            style: TextStyle(fontSize: 10, color: AppColors.textMuted, letterSpacing: 0.6),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _uploadingAvatar ? null : _pickAndUploadAvatar,
                                icon: const Icon(Icons.photo_library_outlined, size: 16),
                                label: Text(_uploadingAvatar ? 'Uploading...' : (fullAvatarUrl != null ? 'Change' : 'Add photo')),
                              ),
                              if (fullAvatarUrl != null)
                                TextButton(
                                  onPressed: _uploadingAvatar ? null : _removeAvatar,
                                  style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                                  child: const Text('Remove'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text(
                  'AUTHOR NAME',
                  style: TextStyle(fontSize: 10, color: AppColors.textMuted, letterSpacing: 0.6),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(
                          hintText: 'Your pen name',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton(
                      onPressed: _savingName ? null : _saveName,
                      child: _savingName
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Text('Save'),
                    ),
                  ],
                ),
                if (widget.user.email != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    widget.user.email!,
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            leading: const Icon(Icons.logout, color: AppColors.textSecondary),
            title: const Text('Sign out', style: TextStyle(color: AppColors.textPrimary)),
            onTap: widget.onLogout,
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.delete_forever_outlined, color: AppColors.danger),
            title: Text(
              _deletingAccount ? 'Deleting account...' : 'Delete account',
              style: const TextStyle(color: AppColors.danger),
            ),
            subtitle: const Text(
              'Permanently remove your account and all novels',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
            onTap: _deletingAccount ? null : _confirmDeleteAccount,
          ),
        ),
        const SizedBox(height: 24),
        Center(
          child: Text(
            'ZFanfics v$appVersion',
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ),
      ],
    );
  }
}
