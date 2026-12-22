import 'dart:async';
import 'dart:ui';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/system/window_tray_coordinator.dart';
import '../../features/overview/widgets/doctor_report_drawer.dart';
import '../navigation.dart';
import 'core_providers.dart';
import 'settings_providers.dart';
import 'skill_change_providers.dart';
import 'workspace_providers.dart';

/// Mutable callback bridge passed to `WindowTrayCoordinator` at `main.dart`
/// startup before `ProviderScope` mounts.
class TrayActionBridge {
  VoidCallback? onSyncRequested;
  VoidCallback? onDoctorRequested;
  FutureOr<void> Function()? onBeforeQuit;
}

/// Synchronizes `WorkspaceSnapshot` + `DesktopSettings` to an initialized
/// `WindowTrayCoordinator` and routes all live tray menu actions into Riverpod.
class TraySyncHost extends ConsumerStatefulWidget {
  const TraySyncHost({
    required this.child,
    this.trayActionBridge,
    super.key,
  });

  final Widget child;
  final TrayActionBridge? trayActionBridge;

  @override
  ConsumerState<TraySyncHost> createState() => _TraySyncHostState();
}

class _TraySyncHostState extends ConsumerState<TraySyncHost> {
  TrayMenuSnapshot? _lastSentSnapshot;
  TrayActionDelegate? _boundDelegate;
  WindowTrayCoordinator? _boundCoordinator;
  StreamSubscription<String>? _notificationSubscription;
  AppLifecycleListener? _lifecycleListener;
  Future<void>? _disposeSidecarsFuture;
  bool _isSwitchingProfileFromTray = false;

  @override
  void initState() {
    super.initState();
    _bindHandlers();
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: () async {
        await _disposeSidecars();
        return AppExitResponse.exit;
      },
    );
    final notifications = ref.read(skillSystemNotificationsProvider);
    _notificationSubscription = notifications.openedPaths.listen(
      (path) => unawaited(_openSkillChange(path)),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(notifications.initialize());
      _syncTrayIfNeeded(
        ref.read(workspaceControllerProvider),
        ref.read(settingsControllerProvider),
      );
    });
  }

  @override
  void didUpdateWidget(covariant TraySyncHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trayActionBridge != widget.trayActionBridge) {
      _bindHandlers();
    }
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    unawaited(_notificationSubscription?.cancel());
    _boundCoordinator?.bindDelegate(null);
    _boundCoordinator = null;
    _boundDelegate = null;
    super.dispose();
  }

  Future<void> _openSkillChange(String path) async {
    if (!mounted) return;
    final coordinator = ref.read(windowTrayCoordinatorProvider);
    if (coordinator.isInitialized) await coordinator.showMainWindow();
    if (!mounted) return;
    await navigateWithGuard(context, ref, AppTab.diff);
    if (mounted && ref.read(navigationProvider) == AppTab.diff) {
      ref.read(skillChangeInboxProvider.notifier).focus(path);
    }
  }

  void _bindHandlers() {
    final delegate = TrayActionDelegate(
      onSyncRequested: () {
        if (!mounted) return;
        unawaited(ref.read(workspaceControllerProvider.notifier).syncNow());
      },
      onDoctorRequested: () {
        if (!mounted) return;
        unawaited(_handleDoctorFromTray());
      },
      onOpenDiffRequested: () {
        if (!mounted) return;
        unawaited(_navigateGuardedFromTray(AppTab.diff));
      },
      onSwitchProfileRequested: (String profileId) {
        if (!mounted) return;
        unawaited(_handleSwitchProfileFromTray(profileId));
      },
      onLaunchCliRequested: (AgentKind agent) {
        if (!mounted) return;
        unawaited(_handleLaunchCliFromTray(agent));
      },
      onBackupNowRequested: () {
        if (!mounted) return;
        unawaited(_handleBackupNowFromTray());
      },
      onExportZipRequested: () {
        if (!mounted) return;
        unawaited(_navigateGuardedFromTray(AppTab.backup));
      },
      onToggleWatcherRequested: (bool enabled) {
        if (!mounted) return;
        unawaited(_handleToggleWatcherFromTray(enabled));
      },
      onToggleAutoLaunchRequested: (bool enabled) {
        if (!mounted) return;
        unawaited(
          ref
              .read(settingsControllerProvider.notifier)
              .updateLaunchAtStartup(enabled),
        );
      },
      onOpenActiveDirRequested: () {
        if (!mounted) return;
        final active = ref.read(workspaceControllerProvider).activeProfile;
        if (active == null) return;
        unawaited(ref.read(desktopOpenerProvider).openDirectory(active.path));
      },
      onBeforeQuit: _disposeSidecars,
    );

    _boundDelegate = delegate;
    final coordinator = ref.read(windowTrayCoordinatorProvider);
    _boundCoordinator = coordinator;
    coordinator.bindDelegate(delegate);

    final bridge = widget.trayActionBridge;
    if (bridge != null) {
      bridge.onSyncRequested = delegate.onSyncRequested;
      bridge.onDoctorRequested = delegate.onDoctorRequested;
      bridge.onBeforeQuit = _disposeSidecars;
    }
  }

  Future<void> _navigateGuardedFromTray(AppTab tab) async {
    if (!mounted) return;
    final coordinator = ref.read(windowTrayCoordinatorProvider);
    if (coordinator.isInitialized) await coordinator.showMainWindow();
    if (!mounted) return;
    await navigateWithGuard(context, ref, tab);
  }

  Future<void> _disposeSidecars() {
    if (!mounted) return Future<void>.value();
    final existing = _disposeSidecarsFuture;
    if (existing != null) return existing;
    final watcher = ref.read(directoryWatcherServiceProvider);
    final scheduler = ref.read(backupSchedulerProvider);
    final logs = ref.read(appLogServiceProvider);
    final profiles = ref.read(profileManagerProvider);
    // Execute synchronously up to the first await (no Future<void>(() ...)
    // Timer) so callers inside testWidgets/FakeAsync never deadlock on quit().
    final run = () async {
      Object? firstError;
      for (final disposeFn in <Future<void> Function()>[
        watcher.dispose,
        scheduler.dispose,
        logs.dispose,
        profiles.dispose,
      ]) {
        try {
          await disposeFn();
        } catch (err) {
          firstError ??= err;
        }
      }
      if (firstError != null) {
        throw firstError;
      }
    }();
    _disposeSidecarsFuture = run;
    unawaited(
      run.catchError((Object _) {
        if (identical(_disposeSidecarsFuture, run)) {
          _disposeSidecarsFuture = null;
        }
      }),
    );
    return run;
  }

  Future<void> _handleDoctorFromTray() async {
    final coordinator = ref.read(windowTrayCoordinatorProvider);
    if (coordinator.isInitialized) {
      await coordinator.showMainWindow();
    }
    final report =
        await ref.read(workspaceControllerProvider.notifier).runDoctor();
    if (!mounted || report == null) return;
    await DoctorReportDrawer.show(context, report);
  }

  Future<void> _handleSwitchProfileFromTray(String profileId) async {
    if (_isSwitchingProfileFromTray) return;
    final snapshot = ref.read(workspaceControllerProvider);
    if (snapshot.activeProfile?.id == profileId || snapshot.isSyncing) return;

    _isSwitchingProfileFromTray = true;
    try {
      final coordinator = ref.read(windowTrayCoordinatorProvider);
      final isDirty = ref.read(unsavedChangesGuardProvider).isDirty;
      if (isDirty) {
        if (coordinator.isInitialized) {
          await coordinator.showMainWindow();
        }
        if (!mounted) return;
        final canProceed = await confirmUnsavedChangesIfNeeded(context, ref);
        if (!canProceed || !mounted) return;
      }

      final result = await ref
          .read(workspaceControllerProvider.notifier)
          .switchProfile(profileId);
      if (!result.success && mounted && coordinator.isInitialized) {
        await coordinator.showMainWindow();
      }
    } finally {
      _isSwitchingProfileFromTray = false;
    }
  }

  Future<void> _handleLaunchCliFromTray(AgentKind agent) async {
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return;
    final launcher = ref.read(agentCliLauncherProvider);
    final result = await launcher.launch(
      CliLaunchRequest(
        agent: agent,
        activeProfilePath: active.path,
        inTerminal: true,
        separateConsole: true,
      ),
    );
    if (!result.launched) {
      ref.read(appLogServiceProvider).log(
            LogLevel.warn,
            LogCategory.system,
            'Tray CLI launch failed (${agent.cliCommand}): ${result.errorMessage ?? 'unavailable'}',
          );
    }
  }

  Future<void> _handleBackupNowFromTray() async {
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return;
    final helper = ref.read(gitBackupHelperProvider);
    final logService = ref.read(appLogServiceProvider);
    try {
      final result = await helper.push(
        agentsDir: active.path,
        message: 'chore(agent-config): tray backup',
      );
      if (!mounted) return;
      if (result.success) {
        logService.log(
          LogLevel.info,
          LogCategory.backup,
          result.wasNoOp
              ? 'Tray backup: working tree clean'
              : 'Tray backup pushed ${result.commitSha ?? ''}'.trim(),
        );
        await ref
            .read(workspaceControllerProvider.notifier)
            .refreshSnapshotOnly();
      } else {
        logService.log(
          LogLevel.warn,
          LogCategory.backup,
          'Tray backup did not push (${result.status.name}): ${result.errorMessage ?? ''}',
        );
        final coordinator = ref.read(windowTrayCoordinatorProvider);
        if (coordinator.isInitialized) {
          await coordinator.showMainWindow();
        }
        if (mounted) {
          ref.read(navigationProvider.notifier).goTo(AppTab.backup);
        }
      }
    } catch (err) {
      logService.log(
        LogLevel.warn,
        LogCategory.backup,
        'Tray backup failed: $err',
      );
    }
  }

  Future<void> _handleToggleWatcherFromTray(bool enabled) async {
    final watcher = ref.read(directoryWatcherServiceProvider);
    if (!enabled) {
      await watcher.stop();
      return;
    }
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return;
    final canWatch = ref.read(directoryWatcherEnabledProvider) ||
        ref.read(directoryWatcherFactoryProvider) != null;
    if (!canWatch) return;
    await watcher.start(agentsDir: active.path);
  }

  void _syncTrayIfNeeded(
    WorkspaceSnapshot snapshot,
    DesktopSettings settings,
  ) {
    final coordinator = ref.read(windowTrayCoordinatorProvider);
    if (!identical(_boundCoordinator, coordinator)) {
      _boundCoordinator?.bindDelegate(null);
      _boundCoordinator = coordinator;
      coordinator.bindDelegate(_boundDelegate);
    }
    // Crucial for widget tests where `WindowTrayCoordinator` is constructed
    // without calling `initialize()` (avoids MissingPluginException).
    if (!coordinator.isInitialized) return;

    final trayStatus = switch (snapshot.overallHealth) {
      HealthSeverity.healthy => TrayHealthStatus.healthy,
      HealthSeverity.syncing => TrayHealthStatus.syncing,
      HealthSeverity.warning => TrayHealthStatus.warning,
      HealthSeverity.error => TrayHealthStatus.error,
    };

    final active = snapshot.activeProfile;
    final branch = snapshot.activeGitStatus?.currentBranch;
    final isDiverged = snapshot.hasGitConflictOrDivergence;
    final statusSummaryText = isDiverged
        ? 'origin 分叉 · 请先 pull --rebase'
        : snapshot.statusLabel;
    final summary = active == null
        ? '未初始化配置目录'
        : snapshot.switchingProfileId != null
            ? '${active.name} · 正在切换…'
            : snapshot.isSyncing
                ? '${active.name} · 正在同步...'
                : '${active.name}'
                    '${branch != null ? ' ($branch)' : ''}'
                    ' · $statusSummaryText';

    final profileItems = <TrayProfileItem>[
      for (final profile in snapshot.registry.profiles)
        TrayProfileItem(
          id: profile.id,
          name: profile.name,
          isActive: profile.id == active?.id,
          branch: snapshot.gitStatusByProfileId[profile.id]?.currentBranch,
        ),
    ];

    final availableAgents = <AgentKind>{
      for (final cli in snapshot.cliStatuses)
        if (cli.isAvailable) cli.agent,
    };

    final gitStatus = snapshot.activeGitStatus;
    final hasGitRemote = gitStatus != null &&
        gitStatus.isGitRepo &&
        gitStatus.hasOriginRemote &&
        !gitStatus.detachedHead;

    final nextSnapshot = TrayMenuSnapshot(
      status: trayStatus,
      summary: summary,
      activeProfilePath: active?.path,
      profiles: List<TrayProfileItem>.unmodifiable(profileItems),
      diffCount: snapshot.totalDiffCenterBadgeCount,
      hasGitRemote: hasGitRemote,
      isWatcherRunning: snapshot.isWatcherRunning,
      isLaunchAtStartup: settings.launchAtStartup,
      availableAgents: Set<AgentKind>.unmodifiable(availableAgents),
    );

    if (_lastSentSnapshot == nextSnapshot) {
      return;
    }
    _lastSentSnapshot = nextSnapshot;
    unawaited(coordinator.updateTraySnapshot(nextSnapshot));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<WorkspaceSnapshot>(
      workspaceControllerProvider,
      (WorkspaceSnapshot? prev, WorkspaceSnapshot next) {
        _syncTrayIfNeeded(next, ref.read(settingsControllerProvider));
      },
    );
    ref.listen<DesktopSettings>(
      settingsControllerProvider,
      (DesktopSettings? prev, DesktopSettings next) {
        _syncTrayIfNeeded(ref.read(workspaceControllerProvider), next);
      },
    );
    return widget.child;
  }
}
