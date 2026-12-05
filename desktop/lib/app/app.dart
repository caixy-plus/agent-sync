import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../features/backup/backup_screen.dart';
import '../features/diff/diff_screen.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/overview/overview_screen.dart';
import '../features/profiles/profiles_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/skills/skills_screen.dart';
import '../shared/widgets/app_shell.dart';
import 'navigation.dart';
import 'providers/core_providers.dart';
import 'providers/settings_providers.dart';
import 'providers/tray_sync_bridge.dart';
import 'providers/workspace_providers.dart';
import 'theme/app_theme.dart';
import 'theme/window_theme.dart';

export 'providers/core_providers.dart';
export 'providers/settings_providers.dart';
export 'providers/workspace_providers.dart';

class AgentSyncApp extends ConsumerWidget {
  const AgentSyncApp({
    this.trayActionBridge,
    super.key,
  });

  final TrayActionBridge? trayActionBridge;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      title: 'Agent Sync',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      builder: (context, child) => WindowTheme(mode: themeMode, child: child!),
      home: TraySyncHost(
        trayActionBridge: trayActionBridge,
        child: const _AppRootView(),
      ),
    );
  }
}

class _AppRootView extends ConsumerWidget {
  const _AppRootView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final snapshot = ref.watch(workspaceControllerProvider);

    if (snapshot.isInitialLoading) {
      return Scaffold(
        backgroundColor: t.bgCanvas,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  valueColor: AlwaysStoppedAnimation<Color>(t.accentPrimary),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '正在加载 agent-sync 配置...',
                style: t.sans(fontSize: 12, color: t.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    if (snapshot.needsOnboarding) {
      final defaultPath = ref.watch(envContextProvider).defaultAgentsDir;
      final active = snapshot.activeProfile;
      final hasIncompleteDefault = snapshot.registry.profiles.length == 1 &&
          active != null &&
          active.isDefault &&
          p.equals(active.path, defaultPath) &&
          Directory(active.path).existsSync();
      if (snapshot.registry.profiles.isEmpty || hasIncompleteDefault) {
        return const OnboardingScreen();
      }
    }

    final activeTab = ref.watch(navigationProvider);
    return AppShell(
      child: switch (activeTab) {
        AppTab.overview => const OverviewScreen(),
        AppTab.profiles => const ProfilesScreen(),
        AppTab.skills => const SkillsScreen(),
        AppTab.diff => const DiffScreen(),
        AppTab.backup => const BackupScreen(),
        AppTab.settings => const SettingsScreen(),
      },
    );
  }
}
