import 'dart:async';
import 'dart:math' as math;

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../app/providers/core_providers.dart';
import '../../../app/providers/settings_providers.dart';
import '../../../app/providers/workspace_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_snack_bar.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/error_banner.dart';
import '../../../shared/widgets/page_header.dart';
import 'settings_view_controller.dart';
import 'widgets/cli_and_watcher_card.dart';
import 'widgets/live_logs_card.dart';
import 'widgets/residency_settings_card.dart';

/// System Residency, AI CLI Probes, Watcher Coordination, and Live Logs screen (`06`).
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _copyDiagnostics(BuildContext context, WidgetRef ref) async {
    final bundle = await ref
        .read(settingsViewControllerProvider.notifier)
        .buildDiagnosticBundle();
    unawaited(Clipboard.setData(ClipboardData(text: bundle)));
    if (!context.mounted) return;
    showAppSnackBar(context, '已复制脱敏诊断信息到剪贴板');
  }

  Future<void> _exportLogs(BuildContext context, WidgetRef ref) async {
    final env = ref.read(envContextProvider);
    final picker = ref.read(nativeFilePickerProvider);
    var savePath = await picker.pickSaveFile(
      initialDirectory: env.homeDir,
      defaultFileName: 'agent-sync-logs.log',
      prompt: '导出同步与事件日志',
      allowedExtensions: const <String>['log', 'txt'],
    );
    if (!context.mounted) return;

    if (savePath == null || savePath.trim().isEmpty) {
      savePath = await showDialog<String>(
        context: context,
        builder: (BuildContext ctx) => _ExportLogsDialog(
          initialPath: p.join(env.homeDir, 'agent-sync-logs.log'),
        ),
      );
    }

    if (!context.mounted || savePath == null || savePath.trim().isEmpty) {
      return;
    }

    final writtenPath = await ref
        .read(settingsViewControllerProvider.notifier)
        .exportLogsToFile(savePath.trim());
    if (!context.mounted) return;
    showAppSnackBar(context, '日志已导出至 $writtenPath');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final env = ref.watch(envContextProvider);
    final settings = ref.watch(settingsControllerProvider);
    final settingsCtrl = ref.read(settingsControllerProvider.notifier);
    final workspace = ref.watch(workspaceControllerProvider);
    final viewState = ref.watch(settingsViewControllerProvider);
    final viewCtrl = ref.read(settingsViewControllerProvider.notifier);

    final filteredEntries = viewCtrl.filteredLogs();
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1.0).clamp(1.0, 2.0);

    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        final hasError = viewState.lastError != null;
        final estimatedReserved = (hasError ? 760.0 : 640.0) * textScale;
        final availableForStream =
            constraints.hasBoundedHeight && constraints.maxWidth >= 660
            ? constraints.maxHeight - estimatedReserved
            : 0.0;
        final streamHeight = math.max(240.0, availableForStream);

        final topCards = LayoutBuilder(
          builder: (BuildContext c, BoxConstraints topConstraints) {
            final residencyCard = ResidencySettingsCard(
              settings: settings,
              isIsolatedTestMode: env.isIsolatedTestMode,
              onToggleLaunchAtStartup: (bool v) =>
                  unawaited(settingsCtrl.updateLaunchAtStartup(v)),
              onToggleStartHidden: (bool v) =>
                  unawaited(settingsCtrl.updateStartHiddenInTray(v)),
              onToggleMinimizeToTray: (bool v) =>
                  unawaited(settingsCtrl.updateMinimizeToTrayOnClose(v)),
              onSelectTheme: (AppThemePreference p) =>
                  unawaited(settingsCtrl.updateThemePreference(p)),
              onSelectTerminal: (TerminalKind k) =>
                  unawaited(settingsCtrl.updateDefaultTerminal(k)),
              onSelectDebounceMs: (int ms) =>
                  unawaited(settingsCtrl.updateWatcherDebounceMs(ms)),
            );

            final cliCard = CliAndWatcherCard(
              cliStatuses: viewState.cliStatuses,
              isProbingClis: viewState.isProbingClis,
              isProbingVersions: viewState.isProbingVersions,
              onReprobe: () =>
                  unawaited(viewCtrl.probeClis(probeVersions: false)),
              onProbeVersions: () =>
                  unawaited(viewCtrl.probeClis(probeVersions: true)),
              onSaveCliOverride: viewCtrl.saveCliOverride,
            );

            if (topConstraints.maxWidth >= 660 * textScale) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(child: residencyCard),
                  const SizedBox(width: AppMetrics.spaceMd),
                  Expanded(child: cliCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                residencyCard,
                const SizedBox(height: AppMetrics.spaceMd),
                cliCard,
              ],
            );
          },
        );

        final logsCard = LiveLogsCard(
          entries: filteredEntries,
          levelFilter: viewState.levelFilter,
          categoryFilter: viewState.categoryFilter,
          searchQuery: viewState.logQuery,
          boundedStreamHeight: streamHeight,
          onLevelSelected: viewCtrl.setLevelFilter,
          onCategorySelected: viewCtrl.setCategoryFilter,
          onQueryChanged: viewCtrl.setLogQuery,
          onClear: viewCtrl.clearLogs,
          onExport: () => unawaited(_exportLogs(context, ref)),
        );

        final header = PageHeader(
          title: '后台常驻、CLI 探测与实时日志',
          subtitle: '配置开机自启、托盘驻留策略、AI CLI 路径及查看同步日志流',
          actions: <Widget>[
            AppButton.secondary(
              label: '复制诊断信息',
              icon: Icons.copy,
              onPressed: () => unawaited(_copyDiagnostics(context, ref)),
            ),
          ],
        );

        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              header,
              const SizedBox(height: AppMetrics.spaceLg),
              if (viewState.lastError != null) ...<Widget>[
                ErrorBanner(
                  title: '设置或监听操作异常',
                  message: viewState.lastError!,
                  isWarning: true,
                  onDismiss: viewCtrl.clearError,
                ),
                const SizedBox(height: AppMetrics.spaceMd),
              ],
              topCards,
              const SizedBox(height: AppMetrics.spaceMd),
              logsCard,
              const SizedBox(height: AppMetrics.spaceMd),
              WatcherControlsCard(
                isInProcessWatcherRunning: workspace.isWatcherRunning,
                watcherDebounceMs: settings.watcherDebounceMs,
                watchStatus: viewState.watchStatus,
                launchdInfo: viewState.launchdInfo,
                isWatchMutating: viewState.isWatchMutating,
                isIsolatedTestMode: env.isIsolatedTestMode,
                onToggleInProcessWatcher: (bool v) =>
                    unawaited(viewCtrl.toggleInProcessWatcher(v)),
                onInstallOsWatcher: () =>
                    unawaited(viewCtrl.installOsWatcher()),
                onUninstallOsWatcher: () =>
                    unawaited(viewCtrl.uninstallOsWatcher()),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ExportLogsDialog extends StatefulWidget {
  const _ExportLogsDialog({required this.initialPath});

  final String initialPath;

  @override
  State<_ExportLogsDialog> createState() => _ExportLogsDialogState();
}

class _ExportLogsDialogState extends State<_ExportLogsDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialPath);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ModalDialogShell(
      title: '导出日志到文件',
      maxWidth: 440,
      body: AppTextField(
        controller: _ctrl,
        labelText: '日志文件保存路径',
        mono: true,
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: AppMetrics.spaceSm,
        children: <Widget>[
          AppButton.secondary(
            label: '取消',
            onPressed: () => Navigator.of(context).pop(),
          ),
          AppButton.primary(
            label: '导出',
            onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          ),
        ],
      ),
    );
  }
}
