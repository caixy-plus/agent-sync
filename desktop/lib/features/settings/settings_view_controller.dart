import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app/providers/core_providers.dart';
import '../../app/providers/settings_providers.dart';
import '../../app/providers/workspace_providers.dart';
import '../../core/watcher/launchd_watcher_helper.dart';

class SettingsViewState {
  const SettingsViewState({
    this.cliStatuses = const <CliProbeStatus>[],
    this.isProbingClis = false,
    this.isProbingVersions = false,
    this.watchStatus,
    this.launchdInfo,
    this.isWatchMutating = false,
    this.logEntries = const <LogEntry>[],
    this.levelFilter,
    this.categoryFilter,
    this.logQuery = '',
    this.lastError,
  });

  final List<CliProbeStatus> cliStatuses;
  final bool isProbingClis;
  final bool isProbingVersions;
  final WatchStatus? watchStatus;
  final LaunchdWatcherInfo? launchdInfo;
  final bool isWatchMutating;
  final List<LogEntry> logEntries;
  final LogLevel? levelFilter;
  final LogCategory? categoryFilter;
  final String logQuery;
  final String? lastError;

  SettingsViewState copyWith({
    List<CliProbeStatus>? cliStatuses,
    bool? isProbingClis,
    bool? isProbingVersions,
    WatchStatus? watchStatus,
    bool clearWatchStatus = false,
    LaunchdWatcherInfo? launchdInfo,
    bool clearLaunchdInfo = false,
    bool? isWatchMutating,
    List<LogEntry>? logEntries,
    LogLevel? levelFilter,
    bool clearLevelFilter = false,
    LogCategory? categoryFilter,
    bool clearCategoryFilter = false,
    String? logQuery,
    String? lastError,
    bool clearLastError = false,
  }) {
    return SettingsViewState(
      cliStatuses: cliStatuses ?? this.cliStatuses,
      isProbingClis: isProbingClis ?? this.isProbingClis,
      isProbingVersions: isProbingVersions ?? this.isProbingVersions,
      watchStatus: clearWatchStatus ? null : (watchStatus ?? this.watchStatus),
      launchdInfo: clearLaunchdInfo ? null : (launchdInfo ?? this.launchdInfo),
      isWatchMutating: isWatchMutating ?? this.isWatchMutating,
      logEntries: logEntries ?? this.logEntries,
      levelFilter: clearLevelFilter ? null : (levelFilter ?? this.levelFilter),
      categoryFilter:
          clearCategoryFilter ? null : (categoryFilter ?? this.categoryFilter),
      logQuery: logQuery ?? this.logQuery,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Manages transient screen state for `SettingsScreen`: CLI probes/versions,
/// OS watcher (`watchStatus`/`launchd`), diagnostic bundle generation, and live
/// `AppLogService` filtering/export.
class SettingsViewController extends Notifier<SettingsViewState> {
  StreamSubscription<List<LogEntry>>? _logSub;
  bool _disposed = false;
  bool _bootstrapped = false;
  int _cliProbeGeneration = 0;
  int _buildGen = 0;

  @override
  SettingsViewState build() {
    _disposed = false;
    _buildGen++;
    _logSub?.cancel();

    final logService = ref.watch(appLogServiceProvider);
    _logSub = logService.stream.listen((List<LogEntry> entries) {
      if (_disposed) return;
      state = state.copyWith(logEntries: entries);
    });

    ref.onDispose(() {
      _disposed = true;
      unawaited(_logSub?.cancel());
    });

    ref.listen<String?>(
      workspaceControllerProvider.select((WorkspaceSnapshot s) => s.activeProfile?.path),
      (String? prev, String? next) {
        if (next != null && next != prev) {
          Future<void>.microtask(refreshWatchState);
        }
      },
    );

    final snapshot = ref.read(workspaceControllerProvider);
    if (!_bootstrapped) {
      _bootstrapped = true;
      Future<void>.microtask(() async {
        await probeClis(probeVersions: false);
        await refreshWatchState();
      });
    }

    return SettingsViewState(
      cliStatuses: snapshot.cliStatuses,
      logEntries: logService.entries,
    );
  }

  Future<void> probeClis({bool probeVersions = false}) async {
    if (_disposed) return;
    final generation = ++_cliProbeGeneration;
    state = state.copyWith(
      isProbingClis: true,
      isProbingVersions: probeVersions,
      clearLastError: true,
    );
    try {
      final launcher = ref.read(agentCliLauncherProvider);
      final settings = ref.read(settingsControllerProvider);
      final statuses = await launcher.probeAll(
        settings: settings,
        probeVersions: probeVersions,
      );
      if (_disposed || generation != _cliProbeGeneration) return;
      ref.read(workspaceControllerProvider.notifier).updateCliStatuses(statuses);
      state = state.copyWith(
        cliStatuses: statuses,
        isProbingClis: false,
        isProbingVersions: false,
      );
    } catch (err) {
      if (_disposed || generation != _cliProbeGeneration) return;
      state = state.copyWith(
        isProbingClis: false,
        isProbingVersions: false,
        lastError: '探测 CLI 失败：$err',
      );
    }
  }

  Future<void> saveCliOverride(AgentKind agent, String? customPath) async {
    await ref
        .read(settingsControllerProvider.notifier)
        .updateCliOverride(agent, customPath);
    if (_disposed) return;
    await probeClis(probeVersions: false);
  }

  Future<void> refreshWatchState() async {
    if (_disposed) return;
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return;
    final gen = _buildGen;
    try {
      final engine = ref.read(agentSyncEngineProvider);
      final status = await engine.watchStatus(agentsDir: active.path);
      final launchd = Platform.isMacOS
          ? await ref
              .read(launchdWatcherHelperProvider)
              .inspect(activeAgentsDir: active.path)
          : null;
      if (_disposed || gen != _buildGen) return;
      if (ref.read(workspaceControllerProvider).activeProfile?.path !=
          active.path) {
        return;
      }
      state = state.copyWith(
        watchStatus: status,
        launchdInfo: launchd,
        clearLaunchdInfo: launchd == null,
      );
    } catch (err) {
      if (_disposed || gen != _buildGen) return;
      state = state.copyWith(lastError: '读取监听服务状态失败：$err');
    }
  }

  Future<void> installOsWatcher() async {
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null || _disposed || state.isWatchMutating) return;
    state = state.copyWith(isWatchMutating: true, clearLastError: true);
    try {
      final env = ref.read(envContextProvider);
      final res = await ref.read(agentSyncEngineProvider).watchInstall(
            agentsDir: active.path,
            noLoad: env.isIsolatedTestMode,
          );
      if (_disposed) return;
      if (!res.isSuccess) {
        state = state.copyWith(
          isWatchMutating: false,
          lastError: res.combinedOutput.isEmpty
              ? '安装后台监听失败 (exit ${res.exitCode})'
              : res.combinedOutput,
        );
      } else {
        ref.read(appLogServiceProvider).log(
              LogLevel.info,
              LogCategory.watch,
              'Installed OS watcher for ${active.name}${env.isIsolatedTestMode ? ' (--no-load)' : ''}',
            );
        state = state.copyWith(isWatchMutating: false);
      }
      await refreshWatchState();
    } catch (err) {
      if (_disposed) return;
      state = state.copyWith(
        isWatchMutating: false,
        lastError: '安装后台监听异常：$err',
      );
    }
  }

  Future<void> uninstallOsWatcher() async {
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null || _disposed || state.isWatchMutating) return;
    state = state.copyWith(isWatchMutating: true, clearLastError: true);
    try {
      final env = ref.read(envContextProvider);
      final res = await ref.read(agentSyncEngineProvider).watchUninstall(
            agentsDir: active.path,
            noLoad: env.isIsolatedTestMode,
          );
      if (_disposed) return;
      if (!res.isSuccess) {
        state = state.copyWith(
          isWatchMutating: false,
          lastError: res.combinedOutput.isEmpty
              ? '卸载后台监听失败 (exit ${res.exitCode})'
              : res.combinedOutput,
        );
      } else {
        ref.read(appLogServiceProvider).log(
              LogLevel.info,
              LogCategory.watch,
              'Uninstalled OS watcher for ${active.name}${env.isIsolatedTestMode ? ' (--no-load)' : ''}',
            );
        state = state.copyWith(isWatchMutating: false);
      }
      await refreshWatchState();
    } catch (err) {
      if (_disposed) return;
      state = state.copyWith(
        isWatchMutating: false,
        lastError: '卸载后台监听异常：$err',
      );
    }
  }

  Future<void> toggleInProcessWatcher(bool enabled) async {
    final watcher = ref.read(directoryWatcherServiceProvider);
    if (!enabled) {
      await watcher.stop();
      return;
    }
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return;
    final canWatch = ref.read(directoryWatcherEnabledProvider) ||
        ref.read(directoryWatcherFactoryProvider) != null;
    if (!canWatch) {
      state = state.copyWith(
        lastError: '隔离测试模式默认未开启系统 FSEvents 监听。',
      );
      return;
    }
    await watcher.start(agentsDir: active.path);
  }

  Future<String> buildDiagnosticBundle() async {
    final snapshot = ref.read(workspaceControllerProvider);
    final env = ref.read(envContextProvider);
    final launcher = ref.read(agentCliLauncherProvider);
    final allLogs = ref.read(appLogServiceProvider).entries;
    final recent = allLogs.length <= 50
        ? allLogs
        : allLogs.sublist(allLogs.length - 50);

    return launcher.buildDiagnosticBundle(
      activeAgentsDir: snapshot.activeProfile?.path ?? env.defaultAgentsDir,
      activeProfileName: snapshot.activeProfile?.name,
      gitBranch: snapshot.activeGitStatus?.currentBranch,
      doctorReport: snapshot.lastDoctorReport,
      budgetMetrics: snapshot.budgetMetrics,
      agentStatuses: snapshot.agentStatuses,
      cliStatuses:
          state.cliStatuses.isNotEmpty ? state.cliStatuses : snapshot.cliStatuses,
      recentLogs: recent,
    );
  }

  void setLevelFilter(LogLevel? level) {
    if (state.levelFilter == level) {
      state = state.copyWith(clearLevelFilter: true);
    } else {
      state = state.copyWith(levelFilter: level);
    }
  }

  void setCategoryFilter(LogCategory? category) {
    if (category == null) {
      state = state.copyWith(clearCategoryFilter: true);
    } else {
      state = state.copyWith(categoryFilter: category);
    }
  }

  void setLogQuery(String query) {
    state = state.copyWith(logQuery: query);
  }

  List<LogEntry> filteredLogs() {
    return ref.read(appLogServiceProvider).filter(
          level: state.levelFilter,
          category: state.categoryFilter,
          query: state.logQuery,
        );
  }

  void clearLogs() {
    ref.read(appLogServiceProvider).clear();
  }

  Future<String?> exportLogsToFile(String outputPath) async {
    try {
      final text = ref.read(appLogServiceProvider).exportText(
            level: state.levelFilter,
            category: state.categoryFilter,
            query: state.logQuery,
          );
      final file = File(p.normalize(outputPath));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(text, flush: true);
      state = state.copyWith(clearLastError: true);
      return file.path;
    } catch (err) {
      if (!_disposed) {
        state = state.copyWith(lastError: '导出日志失败：$err');
      }
      return null;
    }
  }

  void clearError() {
    state = state.copyWith(clearLastError: true);
  }
}

final settingsViewControllerProvider =
    NotifierProvider<SettingsViewController, SettingsViewState>(
  SettingsViewController.new,
);
