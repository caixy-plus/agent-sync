import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../../app/theme/app_theme.dart';

enum TrayHealthStatus { healthy, syncing, warning, error }

@immutable
class TrayProfileItem {
  const TrayProfileItem({
    required this.id,
    required this.name,
    required this.isActive,
    this.branch,
  });

  final String id;
  final String name;
  final bool isActive;
  final String? branch;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is TrayProfileItem &&
            other.id == id &&
            other.name == name &&
            other.isActive == isActive &&
            other.branch == branch;
  }

  @override
  int get hashCode => Object.hash(id, name, isActive, branch);
}

@immutable
class TrayMenuSnapshot {
  const TrayMenuSnapshot({
    this.status = TrayHealthStatus.healthy,
    this.summary = 'default-config (main) · 6 Agent 一致',
    this.activeProfilePath,
    this.profiles = const <TrayProfileItem>[],
    this.diffCount = 0,
    this.hasGitRemote = false,
    this.isWatcherRunning = false,
    this.isLaunchAtStartup = false,
    this.availableAgents = const <AgentKind>{},
  });

  final TrayHealthStatus status;
  final String summary;
  final String? activeProfilePath;
  final List<TrayProfileItem> profiles;
  final int diffCount;
  final bool hasGitRemote;
  final bool isWatcherRunning;
  final bool isLaunchAtStartup;
  final Set<AgentKind> availableAgents;

  TrayMenuSnapshot copyWith({
    TrayHealthStatus? status,
    String? summary,
    List<TrayProfileItem>? profiles,
    int? diffCount,
    bool? hasGitRemote,
    bool? isWatcherRunning,
    bool? isLaunchAtStartup,
    Set<AgentKind>? availableAgents,
  }) {
    return TrayMenuSnapshot(
      status: status ?? this.status,
      summary: summary ?? this.summary,
      activeProfilePath: activeProfilePath,
      profiles: profiles ?? this.profiles,
      diffCount: diffCount ?? this.diffCount,
      hasGitRemote: hasGitRemote ?? this.hasGitRemote,
      isWatcherRunning: isWatcherRunning ?? this.isWatcherRunning,
      isLaunchAtStartup: isLaunchAtStartup ?? this.isLaunchAtStartup,
      availableAgents: availableAgents ?? this.availableAgents,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is TrayMenuSnapshot &&
            other.status == status &&
            other.summary == summary &&
            other.activeProfilePath == activeProfilePath &&
            listEquals(other.profiles, profiles) &&
            other.diffCount == diffCount &&
            other.hasGitRemote == hasGitRemote &&
            other.isWatcherRunning == isWatcherRunning &&
            other.isLaunchAtStartup == isLaunchAtStartup &&
            setEquals(other.availableAgents, availableAgents);
  }

  @override
  int get hashCode => Object.hash(
    status,
    summary,
    activeProfilePath,
    Object.hashAll(profiles),
    diffCount,
    hasGitRemote,
    isWatcherRunning,
    isLaunchAtStartup,
    Object.hashAllUnordered(availableAgents),
  );
}

class TrayActionDelegate {
  const TrayActionDelegate({
    this.onSyncRequested,
    this.onDoctorRequested,
    this.onOpenDiffRequested,
    this.onSwitchProfileRequested,
    this.onLaunchCliRequested,
    this.onBackupNowRequested,
    this.onExportZipRequested,
    this.onToggleWatcherRequested,
    this.onToggleAutoLaunchRequested,
    this.onOpenActiveDirRequested,
    this.onBeforeQuit,
  });

  final VoidCallback? onSyncRequested;
  final VoidCallback? onDoctorRequested;
  final VoidCallback? onOpenDiffRequested;
  final ValueChanged<String>? onSwitchProfileRequested;
  final ValueChanged<AgentKind>? onLaunchCliRequested;
  final VoidCallback? onBackupNowRequested;
  final VoidCallback? onExportZipRequested;
  final ValueChanged<bool>? onToggleWatcherRequested;
  final ValueChanged<bool>? onToggleAutoLaunchRequested;
  final VoidCallback? onOpenActiveDirRequested;
  final FutureOr<void> Function()? onBeforeQuit;
}

abstract interface class WindowBridge {
  Future<void> ensureInitialized();
  Future<void> waitUntilReadyToShow(
    WindowOptions options,
    VoidCallback callback,
  );
  Future<void> setSize(Size size);
  Future<void> setMinimumSize(Size size);
  Future<void> center();
  Future<void> setTitle(String title);
  Future<void> setPreventClose(bool isPreventClose);
  Future<void> show({bool inactive = false});
  Future<void> hide();
  Future<void> focus();
  Future<void> destroy();
  Future<void> setSkipTaskbar(bool isSkipTaskbar);
  void addListener(WindowListener listener);
  void removeListener(WindowListener listener);
}

abstract interface class TrayBridge {
  Future<void> setIcon(
    String iconPath, {
    bool isTemplate = false,
    int iconSize = 18,
  });
  Future<void> setToolTip(String toolTip);
  Future<void> setContextMenu(Menu menu);
  Future<void> popUpContextMenu();
  Future<void> destroy();
  void addListener(TrayListener listener);
  void removeListener(TrayListener listener);
}

abstract interface class AutoLaunchBridge {
  void setup({
    required String appName,
    required String appPath,
    List<String> args = const <String>[],
  });
  Future<bool> isEnabled();
  Future<bool> enable();
  Future<bool> disable();
}

class RealWindowBridge implements WindowBridge {
  @override
  Future<void> ensureInitialized() => windowManager.ensureInitialized();

  @override
  Future<void> waitUntilReadyToShow(
    WindowOptions options,
    VoidCallback callback,
  ) => windowManager.waitUntilReadyToShow(options, callback);

  @override
  Future<void> setSize(Size size) => windowManager.setSize(size);

  @override
  Future<void> setMinimumSize(Size size) => windowManager.setMinimumSize(size);

  @override
  Future<void> center() => windowManager.center();

  @override
  Future<void> setTitle(String title) => windowManager.setTitle(title);

  @override
  Future<void> setPreventClose(bool isPreventClose) =>
      windowManager.setPreventClose(isPreventClose);

  @override
  Future<void> show({bool inactive = false}) =>
      windowManager.show(inactive: inactive);

  @override
  Future<void> hide() => windowManager.hide();

  @override
  Future<void> focus() => windowManager.focus();

  @override
  Future<void> destroy() => windowManager.destroy();

  @override
  Future<void> setSkipTaskbar(bool isSkipTaskbar) =>
      windowManager.setSkipTaskbar(isSkipTaskbar);

  @override
  void addListener(WindowListener listener) =>
      windowManager.addListener(listener);

  @override
  void removeListener(WindowListener listener) =>
      windowManager.removeListener(listener);
}

class RealTrayBridge implements TrayBridge {
  @override
  Future<void> setIcon(
    String iconPath, {
    bool isTemplate = false,
    int iconSize = 18,
  }) {
    return trayManager.setIcon(
      iconPath,
      isTemplate: isTemplate,
      iconSize: iconSize,
    );
  }

  @override
  Future<void> setToolTip(String toolTip) async {
    // AppIndicator exposes the status through the tray menu on Linux.
    if (!Platform.isLinux) await trayManager.setToolTip(toolTip);
  }

  @override
  Future<void> setContextMenu(Menu menu) => trayManager.setContextMenu(menu);

  @override
  Future<void> popUpContextMenu() => trayManager.popUpContextMenu();

  @override
  Future<void> destroy() => trayManager.destroy();

  @override
  void addListener(TrayListener listener) => trayManager.addListener(listener);

  @override
  void removeListener(TrayListener listener) =>
      trayManager.removeListener(listener);
}

class RealAutoLaunchBridge implements AutoLaunchBridge {
  static const MethodChannel _macOsChannel = MethodChannel('launch_at_startup');
  List<String> _args = const <String>[];

  @override
  void setup({
    required String appName,
    required String appPath,
    List<String> args = const <String>[],
  }) {
    _args = List<String>.unmodifiable(args);
    // The Linux backend inserts the executable directly into the desktop
    // entry's Exec field. Escape both its quoted argument and string layers.
    var launchPath = appPath;
    if (Platform.isWindows &&
        !appPath.startsWith('"') &&
        !appPath.contains('WindowsApps')) {
      launchPath = '"$appPath"';
    } else if (Platform.isLinux) {
      final escaped = appPath
          .replaceAll(r'\', r'\\\\')
          .replaceAll('"', r'\\"')
          .replaceAll(r'$', r'\\$')
          .replaceAll('`', r'\\`')
          .replaceAll('%', '%%');
      launchPath = '"$escaped"';
    }
    launchAtStartup.setup(appName: appName, appPath: launchPath, args: args);
  }

  @override
  Future<bool> isEnabled() => launchAtStartup.isEnabled();

  @override
  Future<bool> enable() async {
    if (Platform.isMacOS) {
      // Bypass AppAutoLauncherImplMacOS.enable()'s early return when already
      // enabled so toggling --hidden rewrites the LaunchAgent plist.
      final res = await _macOsChannel.invokeMethod<bool>(
        'launchAtStartupSetEnabled',
        <String, Object>{
          'setEnabledValue': true,
          'startHidden': _args.contains('--hidden'),
        },
      );
      return res ?? true;
    }
    return launchAtStartup.enable();
  }

  @override
  Future<bool> disable() => launchAtStartup.disable();
}

/// Coordinates native desktop window lifecycle, system tray residency,
/// `--hidden` launch flag, Dock activation policy, and login auto-start.
class WindowTrayCoordinator with WindowListener, TrayListener {
  WindowTrayCoordinator({
    required this.env,
    WindowBridge? windowBridge,
    TrayBridge? trayBridge,
    AutoLaunchBridge? autoLaunchBridge,
    bool? isMacOSOverride,
    FutureOr<void> Function()? onBeforeQuit,
    VoidCallback? onSyncRequested,
    VoidCallback? onDoctorRequested,
  }) : _window = windowBridge ?? RealWindowBridge(),
       _tray = trayBridge ?? RealTrayBridge(),
       _autoLaunch = autoLaunchBridge ?? RealAutoLaunchBridge(),
       _isMacOS = isMacOSOverride ?? Platform.isMacOS,
       _onBeforeQuit = onBeforeQuit,
       _onSyncRequested = onSyncRequested,
       _onDoctorRequested = onDoctorRequested;

  static const List<AgentKind> trayCliAgents = <AgentKind>[
    AgentKind.agy,
    AgentKind.claude,
    AgentKind.opencode,
    AgentKind.codex,
  ];

  final EnvContext env;
  final WindowBridge _window;
  final TrayBridge _tray;
  final AutoLaunchBridge _autoLaunch;
  final bool _isMacOS;
  final FutureOr<void> Function()? _onBeforeQuit;
  final VoidCallback? _onSyncRequested;
  final VoidCallback? _onDoctorRequested;

  TrayActionDelegate? _delegate;
  bool _initialized = false;
  bool _minimizeToTrayOnClose = true;
  bool _startHiddenInTray = true;
  TrayMenuSnapshot _snapshot = const TrayMenuSnapshot();

  bool get isInitialized => _initialized;
  bool get minimizeToTrayOnClose => _minimizeToTrayOnClose;
  TrayHealthStatus get status => _snapshot.status;
  TrayMenuSnapshot get snapshot => _snapshot;

  void bindDelegate(TrayActionDelegate? delegate) {
    _delegate = delegate;
  }

  static String trayAssetPath(
    TrayHealthStatus status, {
    required bool isMacOS,
  }) {
    final ext = isMacOS ? 'pdf' : 'ico';
    return 'assets/icons/tray_${status.name}.$ext';
  }

  Future<void> initialize({
    required bool startHidden,
    bool minimizeToTrayOnClose = true,
    bool startHiddenInTray = true,
  }) async {
    if (_initialized) return;
    _minimizeToTrayOnClose = minimizeToTrayOnClose;
    _startHiddenInTray = startHiddenInTray;

    await _window.ensureInitialized();
    _window.addListener(this);
    _tray.addListener(this);

    const windowOptions = WindowOptions(
      size: AppMetrics.defaultWindowSize,
      minimumSize: AppMetrics.minWindowSize,
      center: true,
      title: 'Agent Sync',
    );

    final readyCompleter = Completer<void>();
    await _window.waitUntilReadyToShow(windowOptions, () async {
      try {
        await _window.setSize(AppMetrics.defaultWindowSize);
        await _window.setMinimumSize(AppMetrics.minWindowSize);
        await _window.center();
        await _window.setTitle('Agent Sync');
        await _window.setPreventClose(_minimizeToTrayOnClose);

        if (startHidden) {
          await _window.hide();
          if (_isMacOS) {
            await _window.setSkipTaskbar(true);
          }
        } else {
          if (_isMacOS) {
            await _window.setSkipTaskbar(false);
          }
          await _window.show();
          await _window.focus();
        }
        if (!readyCompleter.isCompleted) {
          readyCompleter.complete();
        }
      } catch (err, st) {
        if (!readyCompleter.isCompleted) {
          readyCompleter.completeError(err, st);
        }
      }
    });
    await readyCompleter.future;

    await _applyTrayStatus(_snapshot.status);
    await _tray.setToolTip('Agent Sync — ${_snapshot.summary}');
    await _rebuildMenu();

    if (!env.isIsolatedTestMode) {
      _autoLaunch.setup(
        appName: 'Agent Sync',
        appPath: Platform.resolvedExecutable,
        args: _startHiddenInTray
            ? const <String>['--hidden']
            : const <String>[],
      );
    }

    _initialized = true;
  }

  Future<void> setStartHiddenInTray(bool value) async {
    _startHiddenInTray = value;
    if (env.isIsolatedTestMode) return;
    // Check enabled state BEFORE updating setup() args so Windows Registry
    // comparisons run against the currently registered value.
    final wasEnabled = await _autoLaunch.isEnabled();
    _autoLaunch.setup(
      appName: 'Agent Sync',
      appPath: Platform.resolvedExecutable,
      args: value ? const <String>['--hidden'] : const <String>[],
    );
    if (wasEnabled) {
      await _autoLaunch.enable();
    }
  }

  Future<void> setMinimizeToTrayOnClose(bool value) async {
    _minimizeToTrayOnClose = value;
    await _window.setPreventClose(value);
  }

  Future<void> updateTrayState({
    required TrayHealthStatus status,
    String? summary,
  }) async {
    await updateTraySnapshot(
      _snapshot.copyWith(status: status, summary: summary ?? _snapshot.summary),
    );
  }

  Future<void> updateTraySnapshot(TrayMenuSnapshot nextSnapshot) async {
    _snapshot = nextSnapshot;
    await _applyTrayStatus(_snapshot.status);
    await _tray.setToolTip('Agent Sync — ${_snapshot.summary}');
    await _rebuildMenu();
  }

  Future<void> showMainWindow() async {
    if (_isMacOS) {
      await _window.setSkipTaskbar(false);
    }
    await _window.show();
    await _window.focus();
  }

  Future<void> hideToTray() async {
    await _window.hide();
    if (_isMacOS) {
      await _window.setSkipTaskbar(true);
    }
  }

  Future<bool> isLaunchAtStartupEnabled() async {
    if (env.isIsolatedTestMode) return false;
    return _autoLaunch.isEnabled();
  }

  /// Never touches `~/Library/LaunchAgents` or Windows Registry when
  /// [EnvContext.isIsolatedTestMode] is true.
  Future<bool> setLaunchAtStartup(bool enabled) async {
    if (env.isIsolatedTestMode) {
      return false;
    }
    if (enabled) {
      return _autoLaunch.enable();
    }
    return _autoLaunch.disable();
  }

  Future<void> quit() async {
    final hook = _delegate?.onBeforeQuit ?? _onBeforeQuit;
    await hook?.call();
    _window.removeListener(this);
    _tray.removeListener(this);
    await _tray.destroy();
    await _window.destroy();
  }

  @override
  void onWindowClose() {
    if (_minimizeToTrayOnClose) {
      unawaited(hideToTray());
    } else {
      unawaited(quit());
    }
  }

  @override
  void onTrayIconMouseDown() {
    if (_isMacOS) {
      unawaited(_tray.popUpContextMenu());
    } else {
      unawaited(showMainWindow());
    }
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(_tray.popUpContextMenu());
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final key = menuItem.key ?? '';
    if (key == 'sync_now') {
      (_delegate?.onSyncRequested ?? _onSyncRequested)?.call();
      return;
    }
    if (key == 'doctor') {
      (_delegate?.onDoctorRequested ?? _onDoctorRequested)?.call();
      return;
    }
    if (key == 'open_diff') {
      final handler = _delegate?.onOpenDiffRequested;
      if (handler != null) {
        handler();
      } else {
        unawaited(showMainWindow());
      }
      return;
    }
    if (key.startsWith('switch_profile:')) {
      final profileId = key.substring('switch_profile:'.length);
      _delegate?.onSwitchProfileRequested?.call(profileId);
      return;
    }
    if (key.startsWith('launch_cli:')) {
      final agentName = key.substring('launch_cli:'.length);
      for (final agent in AgentKind.values) {
        if (agent.name == agentName) {
          _delegate?.onLaunchCliRequested?.call(agent);
          break;
        }
      }
      return;
    }
    if (key == 'backup_now') {
      _delegate?.onBackupNowRequested?.call();
      return;
    }
    if (key == 'export_zip') {
      final handler = _delegate?.onExportZipRequested;
      if (handler != null) {
        handler();
      } else {
        unawaited(showMainWindow());
      }
      return;
    }
    if (key == 'toggle_watcher') {
      _delegate?.onToggleWatcherRequested?.call(!_snapshot.isWatcherRunning);
      return;
    }
    if (key == 'toggle_auto_launch') {
      if (!env.isIsolatedTestMode) {
        _delegate?.onToggleAutoLaunchRequested?.call(
          !_snapshot.isLaunchAtStartup,
        );
      }
      return;
    }
    if (key == 'show_window') {
      unawaited(showMainWindow());
      return;
    }
    if (key == 'hide_window') {
      unawaited(hideToTray());
      return;
    }
    if (key == 'open_active_dir') {
      _delegate?.onOpenActiveDirRequested?.call();
      return;
    }
    if (key == 'quit') {
      unawaited(quit());
    }
  }

  Future<void> _applyTrayStatus(TrayHealthStatus status) {
    return _tray.setIcon(
      trayAssetPath(status, isMacOS: _isMacOS),
      isTemplate: _isMacOS,
      iconSize: 18,
    );
  }

  Future<void> _rebuildMenu() {
    TrayProfileItem? activeProfile;
    for (final profile in _snapshot.profiles) {
      if (profile.isActive) {
        activeProfile = profile;
        break;
      }
    }
    final activeTitle = activeProfile?.name ?? '未初始化';

    final profileItems = _snapshot.profiles.isEmpty
        ? <MenuItem>[
            MenuItem(
              key: 'switch_profile_empty',
              label: '暂无已注册配置套',
              disabled: true,
            ),
          ]
        : <MenuItem>[
            for (final profile in _snapshot.profiles)
              MenuItem(
                key: 'switch_profile:${profile.id}',
                disabled: profile.isActive ||
                    _snapshot.status == TrayHealthStatus.syncing,
                label:
                    '${profile.isActive ? '✓ ' : ''}${profile.name}${profile.branch != null ? ' (${profile.branch})' : ''}',
              ),
          ];

    final cliItems = <MenuItem>[
      for (final agent in trayCliAgents)
        MenuItem(
          key: 'launch_cli:${agent.name}',
          label: _snapshot.availableAgents.contains(agent)
              ? '${agent.displayName} (${agent.cliCommand})'
              : '${agent.displayName} (未探测)',
        ),
    ];

    final menu = Menu(
      items: <MenuItem>[
        MenuItem(
          key: 'status_summary',
          label: _snapshot.summary,
          disabled: true,
        ),
        if (_snapshot.activeProfilePath case final String path)
          MenuItem(key: 'active_profile_path', label: path, disabled: true),
        MenuItem.separator(),
        MenuItem(key: 'sync_now', label: '立即同步全部智能体'),
        MenuItem(key: 'doctor', label: '健康检查 (Doctor)'),
        if (_snapshot.diffCount > 0)
          MenuItem(
            key: 'open_diff',
            label: '发现 ${_snapshot.diffCount} 个差异 · 查看与转交 AI',
          ),
        MenuItem.separator(),
        MenuItem.submenu(
          key: 'switch_profile_menu',
          label: '切换配置套 ($activeTitle)',
          submenu: Menu(items: profileItems),
        ),
        MenuItem.submenu(
          key: 'ai_launch_menu',
          label: 'AI 管理配置',
          submenu: Menu(items: cliItems),
        ),
        MenuItem.separator(),
        if (_snapshot.hasGitRemote)
          MenuItem(key: 'backup_now', label: '立即 Git 备份'),
        MenuItem(key: 'export_zip', label: '导出配置包 (.zip)...'),
        MenuItem.checkbox(
          key: 'toggle_watcher',
          label: '自动监听与技能探测',
          checked: _snapshot.isWatcherRunning,
        ),
        MenuItem.checkbox(
          key: 'toggle_auto_launch',
          label: '开机自动启动 (--hidden)',
          checked: _snapshot.isLaunchAtStartup,
          disabled: env.isIsolatedTestMode,
        ),
        MenuItem.separator(),
        MenuItem(key: 'show_window', label: '打开主面板'),
        MenuItem(key: 'hide_window', label: '隐藏到托盘'),
        MenuItem(key: 'open_active_dir', label: '打开配置目录'),
        MenuItem(key: 'quit', label: '退出 Agent Sync'),
      ],
    );
    return _tray.setContextMenu(menu);
  }
}
