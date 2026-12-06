import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/core_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/budget_meter.dart';
import '../../../shared/widgets/empty_state_view.dart';
import '../../../shared/widgets/status_pill.dart';
import '../skills_controller.dart';

/// Tab 1 (`03b-Skills-Rules-Budget`, `axA6u`): Global instructions
/// (`global/instructions.md`, `global/claude/instructions.md`), 3D budget
/// meters, `Rules 总体积`, and `rules/*.md` table.
class RulesBudgetTab extends ConsumerWidget {
  const RulesBudgetTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final state = ref.watch(skillsControllerProvider);
    final opener = ref.read(desktopOpenerProvider);
    final budget = state.budgetMetrics;
    final primary = budget?.primaryFile;
    final claude = budget?.claudeFile;
    final consolidated = budget?.consolidatedFile;

    final overall = budget?.overallStatus ?? BudgetStatus.healthy;
    final overallSeverity = switch (overall) {
      BudgetStatus.healthy => HealthSeverity.healthy,
      BudgetStatus.warning => HealthSeverity.warning,
      BudgetStatus.error => HealthSeverity.error,
    };
    final overallLabel = switch (overall) {
      BudgetStatus.healthy => '3D 预算全部达标',
      BudgetStatus.warning => '接近上限',
      BudgetStatus.error => '超出预算',
    };

    final lines = primary?.lines ?? 0;
    final maxLines = primary?.maxLines ?? BudgetCalculator.defaultMaxLines;
    final bytes = primary?.bytes ?? 0;
    final maxBytes = primary?.maxBytes ?? BudgetCalculator.defaultMaxBytes;
    final maxLineChars = primary?.maxLineChars ?? 0;
    final maxAllowedLineChars =
        primary?.maxAllowedLineChars ?? BudgetCalculator.defaultMaxLineChars;
    final rulesTotalBytes = budget?.rulesTotalBytes ?? 0;
    final rulesTotalCapBytes =
        budget?.rulesTotalCapBytes ?? BudgetCalculator.defaultMaxRuleBytes;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Global Budget Card (`y2kHqa`)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                LayoutBuilder(
                  builder: (BuildContext ctx, BoxConstraints box) {
                    final headerTitle = Text(
                      '全局指令 3D 预算 (global/instructions.md${claude != null ? ' · global/claude/instructions.md' : ''}${consolidated != null ? ' · .generated/AGENTS.consolidated.md' : ''})',
                      style: t.sans(
                        fontSize: AppMetrics.fontBody,
                        fontWeight: FontWeight.w600,
                        color: t.textPrimary,
                      ),
                    );
                    final headerActions = Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        StatusPill(
                          severity: overallSeverity,
                          label: overallLabel,
                          compact: true,
                        ),
                        if (primary != null)
                          AppButton.secondary(
                            label: '打开文件',
                            icon: Icons.open_in_new,
                            compact: true,
                            onPressed: () => opener.openFile(primary.path),
                          ),
                      ],
                    );
                    if (box.maxWidth >= 600) {
                      return Row(
                        children: <Widget>[
                          Expanded(child: headerTitle),
                          const SizedBox(width: AppMetrics.spaceMd),
                          headerActions,
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        headerTitle,
                        const SizedBox(height: AppMetrics.spaceSm),
                        headerActions,
                      ],
                    );
                  },
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                LayoutBuilder(
                  builder: (BuildContext ctx, BoxConstraints constraints) {
                    final cols = constraints.maxWidth >= 650 ? 4 : 2;
                    const gap = AppMetrics.spaceSm;
                    final meters = <Widget>[
                      BudgetMeter(
                        density: BudgetMeterDensity.card,
                        label: '行数',
                        valueText: '$lines / $maxLines 行',
                        value: lines,
                        max: maxLines,
                      ),
                      BudgetMeter(
                        density: BudgetMeterDensity.card,
                        label: '体积',
                        valueText:
                            '${(bytes / 1024).toStringAsFixed(1)} / ${(maxBytes / 1024).toStringAsFixed(1)} KB',
                        value: bytes,
                        max: maxBytes,
                      ),
                      BudgetMeter(
                        density: BudgetMeterDensity.card,
                        label: '单行最长',
                        valueText: '$maxLineChars / $maxAllowedLineChars 字符',
                        value: maxLineChars,
                        max: maxAllowedLineChars,
                      ),
                      BudgetMeter(
                        density: BudgetMeterDensity.card,
                        label: 'Rules 总体积',
                        valueText:
                            '${(rulesTotalBytes / 1024).toStringAsFixed(1)} / ${(rulesTotalCapBytes / 1024).toStringAsFixed(1)} KB',
                        value: rulesTotalBytes,
                        max: rulesTotalCapBytes,
                      ),
                    ];
                    final rows = <Widget>[];
                    for (var i = 0; i < meters.length; i += cols) {
                      final slice = meters.sublist(i, i + cols);
                      rows.add(
                        Row(
                          children: <Widget>[
                            for (var j = 0; j < slice.length; j++) ...<Widget>[
                              if (j > 0) const SizedBox(width: gap),
                              Expanded(child: slice[j]),
                            ],
                          ],
                        ),
                      );
                      if (i + cols < meters.length) {
                        rows.add(const SizedBox(height: gap));
                      }
                    }
                    return Column(children: rows);
                  },
                ),

                if (claude != null || consolidated != null) ...<Widget>[
                  const SizedBox(height: AppMetrics.spaceMd),
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    children: <Widget>[
                      if (claude != null)
                        _SecondaryFileChip(
                          label:
                              'global/claude/instructions.md: ${claude.lines} 行 · ${(claude.bytes / 1024).toStringAsFixed(1)} KB',
                          status: claude.status,
                          onOpen: () => opener.openFile(claude.path),
                        ),
                      if (consolidated != null)
                        _SecondaryFileChip(
                          label:
                              '.generated/AGENTS.consolidated.md: ${consolidated.lines} 行 · ${(consolidated.bytes / 1024).toStringAsFixed(1)} KB',
                          status: consolidated.status,
                          onOpen: () => opener.openFile(consolidated.path),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppMetrics.spaceLg),

          // Rules Table Card (`CtnJA`)
          if (state.rules.isEmpty)
            const EmptyStateView(
              icon: Icons.rule_folder_outlined,
              title: '暂无模块化 Rules (rules/*.md)',
              subtitle: '在配置目录 rules/ 下添加带有 trigger frontmatter 的规则文件即可自动同步。',
            )
          else
            AppCard(
              padding: EdgeInsets.zero,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
                child: LayoutBuilder(
                  builder: (BuildContext ctx, BoxConstraints box) {
                    final tableWidth = box.maxWidth < 660
                        ? 660.0
                        : box.maxWidth;
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: tableWidth,
                        child: Column(
                          children: <Widget>[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: t.bgSidebar,
                                border: Border(
                                  bottom: BorderSide(color: t.borderSubtle),
                                ),
                              ),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      '规则文件',
                                      style: t.sans(
                                        fontSize: AppMetrics.fontCaption,
                                        fontWeight: FontWeight.w600,
                                        color: t.textSecondary,
                                      ),
                                    ),
                                  ),
                                  _hdr(t, 'Trigger', 110),
                                  _hdr(t, 'Globs / 作用域', 140),
                                  _hdr(t, '体积 / 行数', 98),
                                  _hdr(t, '校验状态', 96),
                                  _hdr(t, '操作', 64),
                                ],
                              ),
                            ),
                            for (final rule in state.rules)
                              _RuleTableRow(
                                rule: rule,
                                onOpen: () => opener.openFile(rule.path),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  static Widget _hdr(AppThemeTokens t, String label, double width) {
    return SizedBox(
      width: width,
      child: Text(
        label,
        style: t.sans(
          fontSize: AppMetrics.fontCaption,
          fontWeight: FontWeight.w600,
          color: t.textSecondary,
        ),
      ),
    );
  }
}

class _SecondaryFileChip extends StatelessWidget {
  const _SecondaryFileChip({
    required this.label,
    required this.status,
    required this.onOpen,
  });

  final String label;
  final BudgetStatus status;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final dotColor = switch (status) {
      BudgetStatus.healthy => t.statusHealthy,
      BudgetStatus.warning => t.statusWarning,
      BudgetStatus.error => t.statusError,
    };

    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: t.bgCanvas,
            borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
            border: Border.all(color: t.borderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: AppMetrics.spaceXs),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.tabularMono(
                    fontSize: AppMetrics.fontMicro,
                    color: t.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: AppMetrics.spaceXs),
              Icon(Icons.open_in_new, size: 11, color: t.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _RuleTableRow extends StatelessWidget {
  const _RuleTableRow({required this.rule, required this.onOpen});

  final RuleFile rule;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final overCap = rule.bytes > BudgetCalculator.defaultMaxRuleBytes;
    final valid = rule.isValid && !overCap;
    final globsText = rule.globs.isEmpty ? '—' : rule.globs.join(', ');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.borderSubtle)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Tooltip(
              message: rule.description.isNotEmpty
                  ? rule.description
                  : rule.path,
              child: Text(
                rule.fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.tabularMono(
                  fontSize: AppMetrics.fontCaption,
                  fontWeight: FontWeight.w600,
                  color: t.textPrimary,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 110,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: t.bgMuted,
                  borderRadius: BorderRadius.circular(AppMetrics.chipRadius),
                ),
                child: Text(
                  rule.trigger?.cliValue ?? 'unknown',
                  style: t.tabularMono(
                    fontSize: AppMetrics.fontMicro,
                    color: t.textPrimary,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 140,
            child: Text(
              globsText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.tabularMono(
                fontSize: AppMetrics.fontMicro,
                color: t.textSecondary,
              ),
            ),
          ),
          SizedBox(
            width: 98,
            child: Text(
              '${(rule.bytes / 1024).toStringAsFixed(1)} KB · ${rule.lineCount}行',
              style: t.tabularMono(
                fontSize: AppMetrics.fontMicro,
                color: t.textSecondary,
              ),
            ),
          ),
          SizedBox(
            width: 96,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: rule.validationErrors.isNotEmpty
                    ? rule.validationErrors.join('\n')
                    : (overCap ? '超过单文件 24,000 B 上限' : 'YAML 校验通过'),
                child: StatusPill(
                  severity: valid
                      ? HealthSeverity.healthy
                      : HealthSeverity.error,
                  label: valid
                      ? '✓ 有效'
                      : (rule.validationErrors.isNotEmpty ? 'YAML 错误' : '超限'),
                  compact: true,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 64,
            child: AppButton.secondary(
              label: '打开',
              compact: true,
              onPressed: onOpen,
            ),
          ),
        ],
      ),
    );
  }
}
