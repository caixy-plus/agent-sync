import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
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
import 'widgets/rules_budget_tab.dart';
import 'widgets/skill_management_dialog.dart';
import 'widgets/skills_exclusion_tab.dart';
import 'widgets/subagents_tab.dart';

/// Skills & Rules segmented view (`03`, `03b`, `03c`).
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
          '管理共享技能及各智能体的技能排除规则',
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
      _ => (
          '检查 agents/*.md 自定义 Subagents 的模型配置、工具权限与跨平台分发状态',
          '打开 agents/',
          activePath != null
              ? p.join(activePath, 'agents')
              : env.defaultAgentsDir,
        ),
    };

    final tabLabels = <String>[
      'Skills 排除矩阵 (${skillsState.totalCount})',
      '全局指令 & Rules (3D 预算)',
      'Subagents (${skillsState.subagents.length})',
    ];

    return LayoutBuilder(
      builder: (BuildContext layoutContext, BoxConstraints constraints) {
        final hasErrorBanner =
            skillsState.errorMessage != null || snapshot.errorMessage != null;
        final textScale =
            MediaQuery.textScalerOf(layoutContext).scale(1.0).clamp(1.0, 2.0);
        final useOuterScroll = !constraints.hasBoundedHeight ||
            constraints.maxHeight < 420 * textScale ||
            (hasErrorBanner && constraints.maxHeight < 600 * textScale);

        final headerWidget = LayoutBuilder(
          builder: (BuildContext _, BoxConstraints box) {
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

            final openFolder = AppButton.secondary(
              label: folderBtnLabel,
              icon: Icons.folder_open_outlined,
              onPressed: () => unawaited(opener.openDirectory(targetDir)),
            );

            final manageSkills = subTab == 0
                ? AppButton.primary(
                    label: '管理技能',
                    icon: Icons.tune,
                    onPressed: skillsState.agentsDir == null
                        ? null
                        : () => unawaited(showSkillManagement(context, ref)),
                  )
                : null;
            final actions = Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 8,
              children: [?manageSkills, openFolder],
            );

            // Give the matrix and its pinned save bar room under an error banner.
            if (manageSkills != null && (!hasErrorBanner || box.maxWidth < 580)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [titleCol, const SizedBox(height: 10), actions],
              );
            }

            if (box.maxWidth < 580) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  titleCol,
                  const SizedBox(height: 10),
                  actions,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(child: titleCol),
                const SizedBox(width: 12),
                actions,
              ],
            );
          },
        );

        final segmentedTabsWidget = Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: CupertinoSlidingSegmentedControl<int>(
                groupValue: subTab,
                proportionalWidth: true,
                backgroundColor: t.bgMuted,
                thumbColor: t.bgSurface,
                onValueChanged: (index) {
                  if (index != null) ref.read(skillsSubTabProvider.notifier).select(index);
                },
                children: {
                  for (var i = 0; i < tabLabels.length; i++)
                    i: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      child: AnimatedDefaultTextStyle(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero : const Duration(milliseconds: 150),
                        curve: Curves.easeOutCubic,
                        style: t.sans(fontSize: 12, fontWeight: FontWeight.w600,
                            color: subTab == i ? t.textPrimary : t.textSecondary),
                        child: Text(tabLabels[i], maxLines: 1),
                      ),
                    ),
                },
              ),
            ),
          ),
        );

        final tabContent = switch (subTab) {
          0 => const SkillsExclusionTab(),
          1 => const RulesBudgetTab(),
          _ => const SubagentsTab(),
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
