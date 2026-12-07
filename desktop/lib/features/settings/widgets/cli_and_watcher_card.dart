import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/watcher/launchd_watcher_helper.dart';
import '../../../shared/services/home_path_display.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/confirm_dialog.dart';

/// AI CLI probe + custom executable override + OS watcher (`launchd`/`systemd`)
/// coordination card (`06` `n8lWY0`).
class CliAndWatcherCard extends StatelessWidget {
  const CliAndWatcherCard({
    required this.cliStatuses,
    required this.homeDir,
    required this.isProbingClis,
    required this.isProbingVersions,
    required this.onReprobe,
    required this.onProbeVersions,
    required this.onSaveCliOverride,
    super.key,
  });

  final List<CliProbeStatus> cliStatuses;
  final String homeDir;
  final bool isProbingClis;
  final bool isProbingVersions;
  final VoidCallback onReprobe;
  final VoidCallback onProbeVersions;
  final Future<void> Function(AgentKind agent, String? customPath)
  onSaveCliOverride;

  Future<void> _openOverrideDialog(
    BuildContext context,
    CliProbeStatus status,
  ) async {
    final result = await showDialog<String?>(
      context: context,
      builder: (BuildContext ctx) => _CliOverrideDialog(status: status),
    );
    if (result != null) {
      await onSaveCliOverride(status.agent, result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '智能体 CLI 探测与监听协同',
                style: t.sans(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: t.textPrimary,
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  AppButton.secondary(
                    label: '检测版本',
                    compact: true,
                    isLoading: isProbingClis && isProbingVersions,
                    onPressed: isProbingClis ? null : onProbeVersions,
                  ),
                  AppButton.secondary(
                    label: '重新探测',
                    icon: Icons.refresh,
                    compact: true,
                    isLoading: isProbingClis && !isProbingVersions,
                    onPressed: isProbingClis ? null : onReprobe,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (cliStatuses.isEmpty)
            Text(
              '正在探测本地 AI CLI...',
              style: t.sans(fontSize: 11.5, color: t.textMuted),
            )
          else
            for (final cli in cliStatuses) ...<Widget>[
              _CliProbeRow(
                status: cli,
                homeDir: homeDir,
                onEdit: () => _openOverrideDialog(context, cli),
              ),
              const SizedBox(height: 6),
            ],
        ],
      ),
    );
  }
}

class WatcherControlsCard extends StatelessWidget {
  const WatcherControlsCard({
    required this.isInProcessWatcherRunning,
    required this.watcherDebounceMs,
    required this.watchStatus,
    required this.launchdInfo,
    required this.isWatchMutating,
    required this.isIsolatedTestMode,
    required this.onToggleInProcessWatcher,
    required this.onInstallOsWatcher,
    required this.onUninstallOsWatcher,
    super.key,
  });

  final bool isInProcessWatcherRunning;
  final int watcherDebounceMs;
  final WatchStatus? watchStatus;
  final LaunchdWatcherInfo? launchdInfo;
  final bool isWatchMutating;
  final bool isIsolatedTestMode;
  final ValueChanged<bool> onToggleInProcessWatcher;
  final VoidCallback onInstallOsWatcher;
  final VoidCallback onUninstallOsWatcher;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.bgCanvas,
        borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            '进程内监听：${isInProcessWatcherRunning ? '运行中' : '已暂停'} (${watcherDebounceMs}ms 防抖) · ${_osWatcherSummary()}',
            style: t.sans(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: t.textSecondary,
            ),
          ),
          if (isIsolatedTestMode) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              '隔离模式已启用 --no-load：安装/卸载仅作用于沙箱 plist，不触碰真实系统 LaunchAgents',
              style: t.sans(fontSize: 10.5, color: t.textMuted),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              AppButton.secondary(
                label: isInProcessWatcherRunning ? '暂停进程监听' : '启动进程监听',
                compact: true,
                onPressed: () =>
                    onToggleInProcessWatcher(!isInProcessWatcherRunning),
              ),
              AppButton.secondary(
                label: '安装后台监听',
                compact: true,
                isLoading: isWatchMutating,
                onPressed: onInstallOsWatcher,
              ),
              AppButton.secondary(
                label: '卸载后台监听',
                compact: true,
                isLoading: isWatchMutating,
                onPressed: onUninstallOsWatcher,
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _osWatcherSummary() {
    if (launchdInfo != null) {
      final l = launchdInfo!;
      if (l.legacyLoaded) return '旧版后台任务正在监听';
      if (!l.exists) return 'macOS launchd 未安装';
      final matchStr = l.matchesActiveProfile ? '匹配当前配置' : '指向其他配置';
      final loadStr = l.isLoaded ? '已加载' : '未加载';
      return 'macOS launchd ($matchStr · $loadStr)';
    }
    if (watchStatus != null) {
      final w = watchStatus!;
      return '${w.platform}: ${w.installed ? (w.loaded ? '已安装且运行' : '已安装未加载') : '未安装'}';
    }
    return 'OS 监听状态检测中';
  }
}

class _CliProbeRow extends StatelessWidget {
  const _CliProbeRow({
    required this.status,
    required this.homeDir,
    required this.onEdit,
  });

  final CliProbeStatus status;
  final String homeDir;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final dotColor = status.isAvailable
        ? t.statusHealthy
        : (status.overrideError != null ? t.statusError : t.textMuted);
    final path = status.resolvedPath ?? status.overridePath;
    var pathOrError = status.overrideError;
    if (path != null) {
      final displayPath = abbreviateHomePath(path, homeDir);
      pathOrError = pathOrError?.replaceFirst(path, displayPath) ?? displayPath;
    }
    final pathText = pathOrError ?? '未检测到 ${status.command} CLI';
    final installHint = status.agent == AgentKind.mcode
        ? 'MiniMax Code 桌面版与 mcode CLI 分开安装。'
        : '';
    final tooltip =
        pathOrError ?? '$pathText。$installHint已安装时，点击右侧铅笔指定 CLI 路径。';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: t.bgCanvas,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 86,
            child: Text(
              status.agent.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.sans(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: t.textPrimary,
              ),
            ),
          ),
          if (status.version != null && status.version!.isNotEmpty) ...<Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: t.accentTint,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                status.version!,
                style: t.tabularMono(fontSize: 9.5, color: t.accentPrimary),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Tooltip(
              message: tooltip,
              child: Text(
                pathText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.tabularMono(
                  fontSize: 10.5,
                  color: status.overrideError != null
                      ? t.statusError
                      : t.textSecondary,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: '自定义 ${status.command} 路径',
            child: InkWell(
              onTap: onEdit,
              borderRadius: BorderRadius.circular(5),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.edit_outlined,
                  size: 14,
                  color: t.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CliOverrideDialog extends StatefulWidget {
  const _CliOverrideDialog({required this.status});

  final CliProbeStatus status;

  @override
  State<_CliOverrideDialog> createState() => _CliOverrideDialogState();
}

class _CliOverrideDialogState extends State<_CliOverrideDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.status.overridePath ?? '');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final status = widget.status;
    return ModalDialogShell(
      title: '配置 ${status.agent.displayName} CLI 路径',
      subtitle: '留空保存将恢复自动从 PATH 与标准安装目录探测 (${status.command})',
      maxWidth: 460,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            controller: _ctrl,
            style: t.tabularMono(fontSize: 12, color: t.textPrimary),
            decoration: InputDecoration(
              labelText: '可执行文件路径',
              hintText: '/usr/local/bin/${status.command}',
              labelStyle: t.sans(fontSize: 11, color: t.textSecondary),
              filled: true,
              fillColor: t.bgCanvas,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 9,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(7),
                borderSide: BorderSide(color: t.borderSubtle),
              ),
            ),
          ),
          if (status.overrideError != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              status.overrideError!,
              style: t.sans(fontSize: 11, color: t.statusError),
            ),
          ],
        ],
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          if (status.isCustomOverride)
            AppButton.destructive(
              label: '清除覆盖',
              onPressed: () => Navigator.of(context).pop(''),
            ),
          AppButton.secondary(
            label: '取消',
            onPressed: () => Navigator.of(context).pop(null),
          ),
          AppButton.primary(
            label: '保存路径',
            onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          ),
        ],
      ),
    );
  }
}
