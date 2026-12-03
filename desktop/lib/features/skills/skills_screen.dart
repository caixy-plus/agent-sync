import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app/navigation.dart';
import '../../app/providers/core_providers.dart';
import '../../app/providers/workspace_providers.dart';
import '../../app/theme/app_theme.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/error_banner.dart';
import 'skills_controller.dart';
import 'widgets/hooks_tab.dart';
import 'widgets/rules_budget_tab.dart';
import 'widgets/skills_exclusion_tab.dart';
import 'widgets/subagents_tab.dart';

/// Skills & Rules segmented 4-tab view (`03`, `03b`, `03c`, `03d`).
class SkillsScreen extends ConsumerWidget {
  const SkillsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final subTab = ref.watch(skillsSubTabProvider);
    final skillsState = ref.watch(skillsControllerProvider);
    final snapshot = ref.watch(workspaceControllerProvider);
    final env = ref.watch(envContextProvider);
    final activePath = snapshot.activeProfile?.path;
    final opener = ref.read(desktopOpenerProvider);

    final (String subtitle, String folderBtnLabel, String targetDir) =
        switch (subTab) {
      0 => (
          '可视化管理 skills/skills-exclude.md 与 Rules 3D 指令预算',
          '打开 skills/',
          activePath != null
              ? p.join(activePath, 'skills')
              : env.defaultAgentsDir,
        ),
      1 => (
          '全局指令 3D 预算检测与 Rules 触发条件检查',
          '打开 rules/',
          activePath != null
              ? p.join(activePath, 'rules')
              : env.defaultAgentsDir,
        ),
      2 => (
          '检查 agents/*.md 自定义 Subagents 的模型配置、工具权限与跨平台分发状态',
          '打开 agents/',
          activePath != null
              ? p.join(activePath, 'agents')
              : env.defaultAgentsDir,
        ),
      _ => (
          '检查 5 个智能体生命周期守护脚本 (hooks) 挂载状态与配置文件路径',
          '打开 hooks/',
          p.join(env.toolDir, 'hooks'),
        ),
    };

    final hookCount =
        snapshot.agentStatuses.isNotEmpty ? snapshot.agentStatuses.length : 5;
    final tabLabels = <String>[
      'Skills 排除矩阵 (${skillsState.totalCount})',
      '全局指令 & Rules (3D 预算)',
      'Subagents (${skillsState.subagents.length})',
      'Hooks ($hookCount)',
    ];

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final hasErrorBanner =
            skillsState.errorMessage != null || snapshot.errorMessage != null;
        final textScale =
            MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
        final useOuterScroll = !constraints.hasBoundedHeight ||
            constraints.maxHeight < 420 * textScale ||
            (hasErrorBanner && constraints.maxHeight < 600 * textScale);

        final headerWidget = LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) {
            final titleCol = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Skills 排除规则与内容校验',
                  style: t.sans(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: t.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: t.sans(fontSize: 12, color: t.textSecondary),
                ),
              ],
            );

            final openBtn = AppButton.secondary(
              label: folderBtnLabel,
              icon: Icons.folder_open_outlined,
              onPressed: () => unawaited(opener.openDirectory(targetDir)),
            );

            if (box.maxWidth < 580) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  titleCol,
                  const SizedBox(height: 10),
                  openBtn,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(child: titleCol),
                const SizedBox(width: 12),
                openBtn,
              ],
            );
          },
        );

        final segmentedTabsWidget = Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: t.bgMuted,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  for (var i = 0; i < tabLabels.length; i++) ...<Widget>[
                    if (i > 0) const SizedBox(width: 4),
                    _SegmentedTabButton(
                      label: tabLabels[i],
                      selected: subTab == i,
                      onTap: () =>
                          ref.read(skillsSubTabProvider.notifier).select(i),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );

        final tabContent = switch (subTab) {
          0 => const SkillsExclusionTab(),
          1 => const RulesBudgetTab(),
          2 => const SubagentsTab(),
          _ => const HooksTab(),
        };

        final children = <Widget>[
          headerWidget,
          const SizedBox(height: 14),
          segmentedTabsWidget,
          const SizedBox(height: 14),
          if (hasErrorBanner) ...<Widget>[
            ErrorBanner(
              title: snapshot.errorTitle ??
                  (skillsState.errorMessage != null
                      ? '规则保存或同步失败'
                      : '同步操作失败'),
              message: skillsState.errorMessage ?? snapshot.errorMessage!,
              commandSnippet: snapshot.errorCommand,
              retryLabel: snapshot.lockBusy ? '重试同步' : null,
              onRetry: snapshot.lockBusy
                  ? () {
                      final parser = ref.read(skillsExcludeParserProvider);
                      if (skillsState.pendingSyncAfterSave ||
                          skillsState.hasUnsavedChanges(parser)) {
                        unawaited(
                          ref
                              .read(skillsControllerProvider.notifier)
                              .saveAndSync(),
                        );
                      } else {
                        unawaited(
                          ref
                              .read(workspaceControllerProvider.notifier)
                              .syncNow(),
                        );
                      }
                    }
                  : null,
              onDismiss: () {
                ref.read(skillsControllerProvider.notifier).clearError();
                ref.read(workspaceControllerProvider.notifier).dismissError();
              },
            ),
            const SizedBox(height: 12),
          ],
          if (useOuterScroll) tabContent else Expanded(child: tabContent),
        ];

        if (useOuterScroll) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        );
      },
    );
  }
}

class _SegmentedTabButton extends StatelessWidget {
  const _SegmentedTabButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? t.bgSurface : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            label,
            style: t.sans(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? t.textPrimary : t.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
