import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/status_pill.dart';

/// Git cloud backup card supporting both connected Git+origin (`05`) and
/// soft No-Git / missing-origin / detached-HEAD guidance + init wizard (`05b`).
class GitBackupCard extends StatefulWidget {
  const GitBackupCard({
    required this.inspection,
    required this.preview,
    required this.lastPushResult,
    required this.isLoadingPreview,
    required this.isPushing,
    required this.isMutatingProfile,
    required this.onRefreshPreview,
    required this.onBackupNow,
    required this.onInitGitAndBindRemote,
    required this.onOpenProfilesForBranch,
    this.agentsDir,
    super.key,
  });

  final String? agentsDir;
  final GitRepoInspection? inspection;
  final BackupPreview? preview;
  final BackupResult? lastPushResult;
  final bool isLoadingPreview;
  final bool isPushing;
  final bool isMutatingProfile;
  final VoidCallback onRefreshPreview;
  final ValueChanged<String> onBackupNow;
  final ValueChanged<String?> onInitGitAndBindRemote;
  final VoidCallback onOpenProfilesForBranch;

  @override
  State<GitBackupCard> createState() => _GitBackupCardState();
}

class _GitBackupCardState extends State<GitBackupCard> {
  late TextEditingController _commitController;
  late TextEditingController _remoteController;

  @override
  void initState() {
    super.initState();
    _commitController = TextEditingController(text: _defaultCommitMessage());
    _remoteController = TextEditingController(
      text: widget.inspection?.originUrl ?? '',
    );
  }

  @override
  void didUpdateWidget(covariant GitBackupCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final dirChanged = oldWidget.agentsDir != widget.agentsDir;
    final oldOrigin = oldWidget.inspection?.originUrl;
    final nextOrigin = widget.inspection?.originUrl;
    if (dirChanged) {
      _remoteController.text = nextOrigin ?? '';
      _commitController.text = _defaultCommitMessage();
      return;
    }
    if (oldOrigin != nextOrigin) {
      _remoteController.text = nextOrigin ?? '';
    }
  }

  @override
  void dispose() {
    _commitController.dispose();
    _remoteController.dispose();
    super.dispose();
  }

  static String _defaultCommitMessage() {
    final now = DateTime.now();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return 'chore(agent-config): backup $y-$m-$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final inspection = widget.inspection;

    if (inspection == null && widget.isLoadingPreview) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: t.bgSurface,
          borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
          border: Border.all(color: t.borderSubtle),
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(t.accentPrimary),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '正在检测当前配置套 Git 与远端状态...',
              style: t.sans(fontSize: 12, color: t.textSecondary),
            ),
          ],
        ),
      );
    }

    final isGit = inspection?.isGitRepo ?? false;
    final hasOrigin = inspection?.hasOriginRemote ?? false;
    final isDetached = inspection?.detachedHead ?? false;

    if (!isGit || !hasOrigin || isDetached) {
      return _buildNoGitOrDetachedCard(
        context,
        isGit: isGit,
        hasOrigin: hasOrigin,
        isDetached: isDetached,
      );
    }

    final branch = inspection!.branch ?? 'main';
    final originUrl = inspection.originUrl ?? '';
    final uncommitted = widget.preview?.uncommittedFiles ??
        inspection.uncommittedFiles;
    final unpushed = widget.preview?.unpushedCommits ??
        inspection.unpushedCommits;
    final isClean = uncommitted.isEmpty && unpushed.isEmpty;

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
                'Git 云端备份',
                style: t.sans(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: t.textPrimary,
                ),
              ),
              Text(
                '$branch · origin',
                style: t.tabularMono(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: t.accentPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            originUrl,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.tabularMono(fontSize: 11, color: t.textMuted),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: t.bgCanvas,
              borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
              border: Border.all(color: t.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  isClean
                      ? '--dry-run 预览：工作区干净，暂无待提交或未推送变更'
                      : '--dry-run 预览：${uncommitted.length} 个未提交改动 · ${unpushed.length} 个未推送提交',
                  style: t.tabularMono(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: t.textPrimary,
                  ),
                ),
                if (uncommitted.isNotEmpty || unpushed.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 130),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          for (final line in uncommitted)
                            Text(
                              line,
                              style: t.tabularMono(
                                fontSize: 10.5,
                                color: _statusLineColor(t, line),
                              ),
                            ),
                          for (final commit in unpushed)
                            Text(
                              '↑ $commit',
                              style: t.tabularMono(
                                fontSize: 10.5,
                                color: t.accentPrimary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (widget.lastPushResult != null &&
              widget.lastPushResult!.success) ...<Widget>[
            const SizedBox(height: 8),
            StatusPill(
              severity: HealthSeverity.healthy,
              label: widget.lastPushResult!.wasNoOp
                  ? '已是最新状态，无需重复推送'
                  : '已推送至 origin/$branch (${widget.lastPushResult!.commitSha ?? 'ok'})',
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _commitController,
            enabled: !widget.isPushing,
            style: t.tabularMono(fontSize: 11.5, color: t.textPrimary),
            decoration: InputDecoration(
              labelText: '提交说明 (Commit Message)',
              labelStyle: t.sans(fontSize: 11, color: t.textSecondary),
              isDense: true,
              filled: true,
              fillColor: t.bgCanvas,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 9,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                borderSide: BorderSide(color: t.borderSubtle),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                borderSide: BorderSide(color: t.borderSubtle),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '先校验后提交 · 绝不强推',
                style: t.sans(fontSize: 11, color: t.textMuted),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  AppButton.secondary(
                    label: '刷新预览',
                    icon: Icons.visibility_outlined,
                    isLoading: widget.isLoadingPreview,
                    onPressed: widget.isPushing ? null : widget.onRefreshPreview,
                  ),
                  AppButton.primary(
                    label: '立即安全备份',
                    icon: Icons.cloud_upload_outlined,
                    isLoading: widget.isPushing,
                    onPressed: () =>
                        widget.onBackupNow(_commitController.text),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNoGitOrDetachedCard(
    BuildContext context, {
    required bool isGit,
    required bool hasOrigin,
    required bool isDetached,
  }) {
    final t = context.tokens;
    final title = !isGit
        ? '未启用 Git 云端备份（不影响本地同步）'
        : isDetached
            ? '当前处于 Detached HEAD，已暂停自动推送'
            : '已初始化本地 Git，尚未绑定 origin 远端';
    final desc = !isGit
        ? '当前配置套尚未初始化 Git 仓库。您仍可正常同步 ${AgentKind.values.length} 个智能体并使用右侧的本地 .zip 导出/导入。如需跨设备版本回溯，可在此一键初始化 Git 并绑定私有仓库。'
        : isDetached
            ? '请先在「配置与模板」页面切回具名分支（如 main），再执行云端安全推送或启用定时备份。'
            : '本地 Git 已就绪，绑定私有 origin 远端仓库后即可启用一键安全推送与定时 Git 备份。';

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
          Row(
            children: <Widget>[
              Icon(
                isDetached ? Icons.call_split : Icons.cloud_off_outlined,
                size: 16,
                color: t.statusWarning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: t.sans(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: t.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            desc,
            style: t.sans(
              fontSize: 11.5,
              color: t.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 10),
          if (isDetached)
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton.primary(
                label: '前往切换 Git 分支',
                icon: Icons.alt_route,
                onPressed: widget.onOpenProfilesForBranch,
              ),
            )
          else ...<Widget>[
            TextField(
              controller: _remoteController,
              enabled: !widget.isMutatingProfile,
              style: t.tabularMono(fontSize: 11.5, color: t.textPrimary),
              decoration: InputDecoration(
                hintText: '输入私有仓库 SSH/HTTPS URL（可选，如 git@github.com:org/repo.git）',
                hintStyle: t.sans(fontSize: 11, color: t.textMuted),
                isDense: true,
                filled: true,
                fillColor: t.bgCanvas,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                  borderSide: BorderSide(color: t.borderSubtle),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                  borderSide: BorderSide(color: t.borderSubtle),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: <Widget>[
                AppButton.secondary(
                  label: '重新检测',
                  icon: Icons.refresh,
                  isLoading: widget.isLoadingPreview,
                  onPressed: widget.onRefreshPreview,
                ),
                AppButton.primary(
                  label: !isGit ? '初始化 Git 并绑定私有仓库' : '绑定 origin 远端',
                  icon: Icons.account_tree_outlined,
                  isLoading: widget.isMutatingProfile,
                  onPressed: () {
                    final raw = _remoteController.text.trim();
                    widget.onInitGitAndBindRemote(raw.isEmpty ? null : raw);
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static Color _statusLineColor(AppThemeTokens t, String line) {
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('D') || trimmed.startsWith('!')) {
      return t.statusError;
    }
    if (trimmed.startsWith('A') || trimmed.startsWith('?')) {
      return t.statusHealthy;
    }
    return t.textSecondary;
  }
}
