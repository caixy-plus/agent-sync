import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/status_pill.dart';

/// Profile card matching `.pen` `02-Profiles-Templates` (`ir2B9`) with
/// responsive `Wrap` actions below `660px`.
class ProfileCard extends StatelessWidget {
  const ProfileCard({
    required this.profile,
    required this.isActive,
    required this.isSyncing,
    required this.gitStatus,
    required this.onSwitchOrResync,
    required this.onOpenBranchModal,
    required this.onClone,
    required this.onEdit,
    required this.onOpenFolder,
    this.onDelete,
    super.key,
  });

  final AgentProfile profile;
  final bool isActive;
  final bool isSyncing;
  final ProfileGitStatus? gitStatus;
  final VoidCallback? onSwitchOrResync;
  final VoidCallback? onOpenBranchModal;
  final VoidCallback onClone;
  final VoidCallback onEdit;
  final VoidCallback onOpenFolder;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasGit = gitStatus?.isGitRepo ?? false;
    final branchLabel = !hasGit
        ? '无 Git（本地模式）'
        : (gitStatus!.detachedHead
            ? 'detached'
            : (gitStatus!.currentBranch ?? 'main'));
    final metaParts = <String>[
      profile.path,
      if (hasGit)
        (gitStatus!.hasOriginRemote ? 'Git 已连接 origin' : '本地 Git 仓库')
      else
        '支持 .zip 导出',
      if (profile.notes != null && profile.notes!.isNotEmpty) profile.notes!,
    ];

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              profile.name,
              style: t.sans(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: t.textPrimary,
              ),
            ),
            if (isActive)
              const StatusPill(
                severity: HealthSeverity.healthy,
                label: '当前生效',
                compact: true,
              ),
            if (profile.isDefault)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: t.bgMuted,
                  borderRadius: BorderRadius.circular(AppMetrics.pillRadius),
                ),
                child: Text(
                  '默认',
                  style: t.sans(
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    color: t.textSecondary,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Tooltip(
          message: metaParts.join('  ·  '),
          child: Text(
            metaParts.join('  ·  '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.tabularMono(
              fontSize: 11,
              color: t.textMuted,
            ),
          ),
        ),
      ],
    );

    final canDelete = !isActive && !profile.isDefault && onDelete != null;
    final actions = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Tooltip(
          message: hasGit
              ? '点击切换或新建 Git 分支'
              : '当前目录尚未初始化 Git 仓库（点击可初始化本地 Git）',
          child: InkWell(
            onTap: onOpenBranchModal,
            borderRadius: BorderRadius.circular(7),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 160),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: t.bgCanvas,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: hasGit
                      ? t.borderSubtle
                      : t.borderSubtle.withValues(alpha: 0.6),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.alt_route,
                    size: 12,
                    color: hasGit ? t.accentPrimary : t.textMuted,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      branchLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.tabularMono(
                        fontSize: 11,
                        color: hasGit ? t.textPrimary : t.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (isActive)
          AppButton.accentSoft(
            label: '重同步',
            icon: Icons.sync,
            compact: true,
            isLoading: isSyncing,
            onPressed: onSwitchOrResync,
          )
        else
          AppButton.primary(
            label: '切换并同步',
            compact: true,
            isLoading: isSyncing,
            onPressed: onSwitchOrResync,
          ),
        AppButton.secondary(
          label: '复制',
          compact: true,
          onPressed: onClone,
        ),
        AppButton.secondary(
          label: '编辑',
          compact: true,
          onPressed: onEdit,
        ),
        AppButton.secondary(
          label: '打开目录',
          compact: true,
          onPressed: onOpenFolder,
        ),
        if (canDelete)
          AppButton.destructive(
            label: '删除',
            compact: true,
            onPressed: onDelete,
          )
        else
          Tooltip(
            message: isActive ? '不可删除当前生效配置套' : '不可删除默认配置套',
            child: const AppButton.destructive(
              label: '删除',
              compact: true,
              onPressed: null,
            ),
          ),
      ],
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(
          color: isActive ? t.accentPrimary : t.borderSubtle,
        ),
      ),
      child: LayoutBuilder(
        builder: (BuildContext ctx, BoxConstraints constraints) {
          final scale = MediaQuery.textScalerOf(ctx).scale(12) / 12;
          if (constraints.maxWidth >= 660 * scale) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(child: info),
                const SizedBox(width: 12),
                actions,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              info,
              const SizedBox(height: 10),
              actions,
            ],
          );
        },
      ),
    );
  }
}
