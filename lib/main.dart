import 'dart:async';
import 'package:flutter/material.dart';
import 'models/models.dart';
import 'screens/auth_screens.dart';
import 'screens/dashboard_screen.dart';
import 'screens/novels_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/splash_screen.dart';
import 'services/api_client.dart';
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
  Timer? _offlineSyncTimer;

  @override
  void initState() {
    super.initState();
    _bootstrap();
    _offlineSyncTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      _api.syncPendingQueue();
    });
  }

  @override
  void dispose() {
    _offlineSyncTimer?.cancel();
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

  @override
  Widget build(BuildContext context) {
    if (_initializing) {
      return const SplashScreen();
    }

    if (_user == null) {
      return AuthScreen(
        api: _api,
        onAuthenticated: (user) => setState(() => _user = user),
      );
    }

    final screens = [
      DashboardScreen(
        api: _api,
        user: _user!,
        onCreateNovel: () => setState(() => _navIndex = 1),
      ),
      NovelsScreen(api: _api),
      SettingsScreen(
        api: _api,
        user: _user!,
        onUserUpdated: (updated) => setState(() => _user = updated),
        onLogout: _logout,
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const ZFanficsLogo(fontSize: 20),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1),
        ),
      ),
      body: screens[_navIndex],
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border, width: 1)),
        ),
        child: NavigationBar(
          backgroundColor: AppColors.surface,
          indicatorColor: AppColors.primary.withValues(alpha: 0.2),
          selectedIndex: _navIndex,
          onDestinationSelected: (i) => setState(() => _navIndex = i),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded, color: AppColors.primaryLight),
              label: 'Dashboard',
            ),
            NavigationDestination(
              icon: Icon(Icons.library_books_outlined),
              selectedIcon: Icon(Icons.library_books_rounded, color: AppColors.primaryLight),
              label: 'My Novels',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings_rounded, color: AppColors.primaryLight),
              label: 'Settings',
            ),
          ],
        ),
      ),
    );
  }
}
