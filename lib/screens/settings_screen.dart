import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_version.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import '../services/update_service.dart';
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
  late final TextEditingController _nameCtrl;
  late final TextEditingController _emailCtrl;
  bool _saving = false;
  bool _deletingAccount = false;
  String _fontSize = 'medium';
  bool _autoSave = true;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.user.username);
    _emailCtrl = TextEditingController(text: widget.user.email ?? '');
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _fontSize = prefs.getString('zf_editor_font_size') ?? 'medium';
        _autoSave = prefs.getBool('zf_auto_save') ?? true;
      });
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white)),
        backgroundColor: isError ? AppColors.danger : AppColors.surfaceLight,
      ),
    );
  }

  Future<void> _saveProfile() async {
    final name = _nameCtrl.text.trim();
    final email = _emailCtrl.text.trim();
    if (name.length < 3 || name.length > 30) {
      _showSnack('Pen name must be 3–30 characters.', isError: true);
      return;
    }
    if (email.isEmpty || !email.contains('@')) {
      _showSnack('Please enter a valid email address.', isError: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final updated = await widget.api.updateProfile(
        username: name,
        email: email,
      );
      widget.onUserUpdated(updated);
      _showSnack('Account details updated.');
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openTerms() async {
    await launchUrl(
      Uri.parse('https://zfanfics.fun/terms'),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _confirmDeleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          'Delete account?',
          style: TextStyle(color: AppColors.textPrimary),
        ),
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
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Settings',
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'AUTHOR ACCOUNT',
                  style: TextStyle(
                    fontSize: 10,
                    color: AppColors.textMuted,
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Pen Name',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Email Address',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: _saving ? null : _saveProfile,
                  child: Text(_saving ? 'Saving...' : 'Save Account Details'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'WRITING PREFERENCES',
                  style: TextStyle(
                    fontSize: 10,
                    color: AppColors.textMuted,
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Editor Font Size',
                      style: TextStyle(
                        fontSize: 14,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    DropdownButton<String>(
                      value: _fontSize,
                      dropdownColor: AppColors.surface,
                      items: const [
                        DropdownMenuItem(value: 'small', child: Text('Small')),
                        DropdownMenuItem(
                          value: 'medium',
                          child: Text('Medium'),
                        ),
                        DropdownMenuItem(value: 'large', child: Text('Large')),
                      ],
                      onChanged: (v) async {
                        if (v == null) return;
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setString('zf_editor_font_size', v);
                        setState(() => _fontSize = v);
                      },
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Auto-Save Drafts',
                    style: TextStyle(
                      fontSize: 14,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  value: _autoSave,
                  onChanged: (v) async {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setBool('zf_auto_save', v);
                    setState(() => _autoSave = v);
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(
                  Icons.system_update_outlined,
                  color: AppColors.primaryLight,
                ),
                title: Text(
                  'Check for Updates',
                  style: const TextStyle(color: AppColors.textPrimary),
                ),
                subtitle: Text(
                  'Current: v$appVersion',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textPrimary,
                  ),
                ),
                onTap: () async {
                  final info = await UpdateService.checkForUpdate(force: true);
                  if (!context.mounted) return;
                  if (info == null) {
                    _showSnack(
                      'Could not check for updates right now.',
                      isError: true,
                    );
                  } else if (info.hasUpdate) {
                    UpdateService.showUpdateDialog(context, info);
                  } else {
                    // make the color of the text white
                    _showSnack('You are up to date (v$appVersion).');
                  }
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: Image.asset('assets/icon/kofi_symbol.png', width: 24, height: 24),
                title: const Text('Support ZFanfics on Ko-fi', style: TextStyle(color: AppColors.textPrimary)),
                subtitle: const Text('Open-source & ad-free · Help keep the platform running', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                onTap: () => launchUrl(
                  Uri.parse('https://ko-fi.com/zfanfics'),
                  mode: LaunchMode.externalApplication,
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(
                  Icons.description_outlined,
                  color: AppColors.primaryLight,
                ),
                title: Text(
                  'Terms & Conditions',
                  style: const TextStyle(color: AppColors.textPrimary),
                ),
                onTap: _openTerms,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(
                  Icons.logout,
                  color: AppColors.textSecondary,
                ),
                title: Text(
                  'Sign out',
                  style: const TextStyle(color: AppColors.textPrimary),
                ),
                onTap: widget.onLogout,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(
                  Icons.delete_forever_outlined,
                  color: AppColors.danger,
                ),
                title: Text(
                  _deletingAccount ? 'Deleting account...' : 'Delete account',
                  style: const TextStyle(color: AppColors.danger),
                ),
                onTap: _deletingAccount ? null : _confirmDeleteAccount,
              ),
            ],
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
