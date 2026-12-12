import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'models/models.dart';
import 'screens/admin_screen.dart';
import 'screens/auth_screens.dart';
import 'screens/dashboard_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/splash_screen.dart';
import 'services/api_client.dart';
import 'services/update_service.dart';
import 'theme.dart';
import 'widgets/zfanfics_logo.dart';

void main() {
  runApp(const ZFanficsApp());
}

class ZFanficsApp extends StatelessWidget {
  const ZFanficsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ZFanfics',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: const AppRoot(),
    );
  }
}

class AppRoot extends StatefulWidget {
  const AppRoot({super.key});

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  final ApiClient _api = ApiClient();
  User? _user;
  bool _initializing = true;
  int _navIndex = 0;
  int _tourStep = -1; // -1 = inactive, 0..2 = active screen-to-screen tour
  Timer? _offlineSyncTimer;
  int _lastPendingOps = 0;

  @override
  void initState() {
    super.initState();
    _api.addListener(_onApiStateChanged);
    _bootstrap();
    _offlineSyncTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      _api.syncPendingQueue();
    });
  }

  void _onApiStateChanged() {
    final pending = _api.pendingOps;
    if (_lastPendingOps > 0 && pending == 0 && mounted && _user != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All changes synced.'),
          duration: Duration(seconds: 2),
        ),
      );
    }
    _lastPendingOps = pending;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _offlineSyncTimer?.cancel();
    _api.removeListener(_onApiStateChanged);
    _api.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final minSplash = Future.delayed(const Duration(milliseconds: 1100));
    await _api.init();
    final me = await _api.getMe();
    await minSplash;
    if (mounted) {
      setState(() {
        _user = me;
        _initializing = false;
      });
      if (me != null) {
        _maybeShowTutorial();
        _checkUpdates();
      }
    }
  }

  Future<void> _checkUpdates() async {
    final info = await UpdateService.checkForUpdate();
    if (info != null && info.hasUpdate && mounted) {
      UpdateService.showUpdateDialog(context, info);
    }
  }

  Future<void> _maybeShowTutorial() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('zf_tutorial_seen') == true) return;
    await prefs.setBool('zf_tutorial_seen', true);
    if (mounted) {
      setState(() {
        _navIndex = 0;
        _tourStep = 0;
      });
    }
  }

  void _advanceTour(int totalScreens) {
    if (_tourStep == 0) {
      setState(() {
        _tourStep = 1;
        _navIndex = totalScreens - 1; // Settings screen
      });
    } else if (_tourStep == 1) {
      setState(() {
        _tourStep = 2;
        _navIndex = 0; // Back to Dashboard
      });
    } else {
      setState(() => _tourStep = -1);
    }
  }

  Future<void> _logout() async {
    await _api.logout();
    if (mounted) {
      setState(() {
        _user = null;
        _navIndex = 0;
      });
    }
  }

  Widget _buildSyncBanner() {
    final offline = !_api.isOnline;
    final pending = _api.pendingOps;
    if (!offline && pending == 0) return const SizedBox.shrink();

    final IconData icon;
    final String text;
    final Color color;
    if (offline) {
      icon = Icons.cloud_off_outlined;
      text = pending > 0
          ? 'Offline — $pending change${pending == 1 ? '' : 's'} will sync when you reconnect'
          : 'Offline — showing saved content';
      color = AppColors.textSecondary;
    } else {
      icon = Icons.sync_outlined;
      text = 'Syncing $pending change${pending == 1 ? '' : 's'}…';
      color = AppColors.primaryLight;
    }

    return Container(
      width: double.infinity,
      color: AppColors.surfaceLight,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12, color: color),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_initializing) {
      return const SplashScreen();
    }

    if (_user == null) {
      return AuthScreen(
        api: _api,
        onAuthenticated: (user) {
          setState(() => _user = user);
          _maybeShowTutorial();
        },
      );
    }

    final screens = <Widget>[
      DashboardScreen(api: _api, user: _user!),
      if (_user!.isAdmin) AdminScreen(api: _api),
      SettingsScreen(
        api: _api,
        user: _user!,
        onUserUpdated: (updated) => setState(() => _user = updated),
        onLogout: _logout,
      ),
    ];

    final navDestinations = <NavigationDestination>[
      const NavigationDestination(
        icon: Icon(Icons.home_outlined),
        selectedIcon: Icon(Icons.home_rounded),
        label: 'Dashboard',
      ),
      if (_user!.isAdmin)
        const NavigationDestination(
          icon: Icon(Icons.admin_panel_settings_outlined),
          selectedIcon: Icon(Icons.admin_panel_settings_rounded),
          label: 'Admin',
        ),
      const NavigationDestination(
        icon: Icon(Icons.settings_outlined),
        selectedIcon: Icon(Icons.settings_rounded),
        label: 'Settings',
      ),
    ];

    final safeIndex = _navIndex >= screens.length ? 0 : _navIndex;

    return Scaffold(
      appBar: AppBar(
        title: const ZFanficsLogo(fontSize: 20),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1),
        ),
      ),
      body: Column(
        children: [
          _buildSyncBanner(),
          Expanded(
            child: Stack(
        children: [
          screens[safeIndex],
          if (_tourStep >= 0)
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: Card(
                color: AppColors.surface,
                elevation: 8,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: AppColors.primary, width: 1.5),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _tourStep == 0
                                ? '1/3 · Your Dashboard'
                                : _tourStep == 1
                                    ? '2/3 · Settings & Preferences'
                                    : '3/3 · Novel Workspace & Export',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primaryLight,
                            ),
                          ),
                          TextButton(
                            onPressed: () => setState(() => _tourStep = -1),
                            child: const Text('Skip'),
                          ),
                        ],
                      ),
                      Text(
                        _tourStep == 0
                            ? 'View your writing stats and all your novels here. Tap "New Novel" to start a story.'
                            : _tourStep == 1
                                ? 'Update your pen name, email, font size, auto-save, or view Terms & Conditions.'
                                : 'Tap any novel to write offline, manage characters & worldbuilding, share previews, or export as PDF, DOCX, MD, or HTML.',
                        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.4),
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: ElevatedButton(
                          onPressed: () => _advanceTour(screens.length),
                          child: Text(_tourStep == 2 ? 'Done' : 'Next'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border, width: 1)),
        ),
        child: NavigationBar(
          backgroundColor: AppColors.surface,
          indicatorColor: AppColors.primary.withValues(alpha: 0.2),
          selectedIndex: safeIndex,
          onDestinationSelected: (i) => setState(() => _navIndex = i),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: navDestinations,
        ),
      ),
    );
  }
}
