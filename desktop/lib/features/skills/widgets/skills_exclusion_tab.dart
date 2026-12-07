import 'dart:async';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/core_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/empty_state_view.dart';
import '../skills_controller.dart';
import 'skill_actions.dart';

const double _targetColumnWidth = 48;

/// Tab 0 (`03-Skills-Exclusion`, `uJr1k`): Search, filter chips and
/// exclusion matrix, inline reason
/// editor, legend footer, and floating save/discard bar.
class SkillsExclusionTab extends ConsumerWidget {
  const SkillsExclusionTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final state = ref.watch(skillsControllerProvider);
    final ctrl = ref.read(skillsControllerProvider.notifier);
    final parser = ref.watch(skillsExcludeParserProvider);
    final dirtyCount = state.computeDirtyCount(parser);
    final showDirtyBar = state.hasPendingChanges(parser);
    final filtered = state.filteredRules;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints tabConstraints) {
        final textScale =
            MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
        final minPinnedHeight = (showDirtyBar
                ? (tabConstraints.maxWidth >= 620 ? 225.0 : 320.0)
                : 210.0) *
            textScale;
        final usePinnedLayout = tabConstraints.hasBoundedHeight &&
            tabConstraints.maxHeight >= minPinnedHeight;

        final filterRow = LayoutBuilder(
          builder: (BuildContext ctx, BoxConstraints constraints) {
            final searchBox = _SkillsSearchField(
              key: ValueKey<String>('skills-search-${state.agentsDir ?? ''}'),
              searchQuery: state.searchQuery,
              onChanged: ctrl.setSearchQuery,
            );

            final chips = Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                _FilterChip(
                  label: '全部 (${state.totalCount})',
                  selected: state.filterMode == SkillsFilterMode.all,
                  onTap: () => ctrl.setFilterMode(SkillsFilterMode.all),
                ),
                _FilterChip(
                  label: '含排除项 (${state.excludedCount})',
                  selected: state.filterMode == SkillsFilterMode.excludedOnly,
                  onTap: () =>
                      ctrl.setFilterMode(SkillsFilterMode.excludedOnly),
                ),
                _FilterChip(
                  label: '全平台启用 (${state.enabledCount})',
                  selected: state.filterMode == SkillsFilterMode.enabledOnly,
                  onTap: () => ctrl.setFilterMode(SkillsFilterMode.enabledOnly),
                ),
              ],
            );

            if (constraints.maxWidth >= 620) {
              return Row(
                children: <Widget>[
                  Expanded(child: searchBox),
                  const SizedBox(width: 10),
                  chips,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                searchBox,
                const SizedBox(height: 8),
                chips,
              ],
            );
          },
        );

        Widget buildEmptyStateCardBody({required bool fillViewport}) {
          final emptyCard = Padding(
            padding: const EdgeInsets.all(16),
            child: EmptyStateView(
              icon: Icons.extension_outlined,
              title: state.totalCount == 0
                  ? '当前配置套暂无技能'
                  : '没有匹配的技能条目',
              subtitle: state.totalCount == 0
                  ? '可在 skills/<name>/SKILL.md 下新增跨平台通用技能。'
                  : '尝试清空搜索关键字或切换上方过滤条件。',
            ),
          );
          if (!fillViewport) {
            return emptyCard;
          }
          return LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints emptyBox) {
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: emptyBox.maxHeight),
                  child: Center(child: emptyCard),
                ),
              );
            },
          );
        }

        Widget buildMatrixTable({required bool fillViewport}) {
          return LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints box) {
              final tableWidth = box.maxWidth < 576 ? 576.0 : box.maxWidth;
              final header = Container(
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
                        '技能名称 / 排除原因备注',
                        style: t.sans(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: t.textSecondary,
                        ),
                      ),
                    ),
                    const _MatrixHeaderCell('全部排除'),
                    const _MatrixHeaderCell('AGY'),
                    const _MatrixHeaderCell('Claude'),
                    const _MatrixHeaderCell('Codex'),
                    const _MatrixHeaderCell('MCode'),
                    const _MatrixHeaderCell('Public'),
                  ],
                ),
              );

              final rowsList = ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (BuildContext ctx, int i) {
                  final rule = filtered[i];
                  final skill = state.skillsByName[rule.skillName];
                  return _SkillMatrixRow(
                    key: ValueKey<String>(rule.skillName),
                    rule: rule,
                    skillItem: skill,
                    pendingReason: state.pendingReasons[rule.skillName],
                    onEditSkill: skill == null
                        ? null
                        : () => unawaited(
                              showSkillConversation(context, ref, skill: skill),
                            ),
                    onRemoveSkill: skill == null
                        ? null
                        : () => unawaited(
                              confirmSkillRemoval(context, ref, skill),
                            ),
                    onToggle: (ExclusionTarget target) =>
                        ctrl.toggleTarget(rule.skillName, target),
                    onUpdateReason: (String value) =>
                        ctrl.updateReason(rule.skillName, value),
                  );
                },
              );

              final tableContent = SizedBox(
                width: tableWidth,
                height: fillViewport ? null : 240,
                child: Column(
                  children: <Widget>[
                    header,
                    Expanded(child: rowsList),
                  ],
                ),
              );

              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: tableContent,
              );
            },
          );
        }

        final legendFooter = Container(
          padding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 8,
          ),
          decoration: BoxDecoration(
            color: t.bgSidebar,
            border: Border(top: BorderSide(color: t.borderSubtle)),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: <Widget>[
              Wrap(
                spacing: 14,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: t.statusWarning,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Icon(
                          Icons.close,
                          size: 10,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '= 已排除 (写入 skills-exclude.md)',
                          softWrap: true,
                          style: t.sans(
                            fontSize: 11,
                            color: t.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: t.bgCanvas,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: t.borderSubtle),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '= 全智能体启用分发',
                          softWrap: true,
                          style: t.sans(
                            fontSize: 11,
                            color: t.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Text(
                '显示 ${filtered.length} / ${state.totalCount} 项 · 表格区域支持上下滚动',
                style: t.tabularMono(
                  fontSize: 10,
                  color: t.textMuted,
                ),
              ),
            ],
          ),
        );

        final matrixBody = filtered.isEmpty
            ? buildEmptyStateCardBody(fillViewport: usePinnedLayout)
            : buildMatrixTable(fillViewport: usePinnedLayout);

        final matrixCard = Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: t.bgSurface,
            borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
            border: Border.all(color: t.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: usePinnedLayout ? MainAxisSize.max : MainAxisSize.min,
            children: <Widget>[
              if (usePinnedLayout)
                Expanded(child: matrixBody)
              else
                matrixBody,
              legendFooter,
            ],
          ),
        );

        final dirtyBar = Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: t.accentTint,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: t.accentPrimary),
          ),
          child: LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints constraints) {
              final label = Text(
                dirtyCount > 0
                    ? '有 $dirtyCount 项排除规则修改尚未同步至各智能体'
                    : '排除规则已写入 skills-exclude.md，但尚未同步至各智能体（请重试同步）',
                style: t.sans(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: t.textPrimary,
                ),
              );
              final buttons = Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  AppButton.secondary(
                    label: dirtyCount > 0 ? '放弃修改' : '忽略未同步提示',
                    compact: true,
                    onPressed: state.isSaving ? null : ctrl.discardChanges,
                  ),
                  AppButton.primary(
                    label: '保存并立即同步',
                    icon: Icons.check,
                    compact: true,
                    isLoading: state.isSaving,
                    onPressed: () => ctrl.saveAndSync(),
                  ),
                ],
              );
              if (constraints.maxWidth >= 520) {
                return Row(
                  children: <Widget>[
                    Expanded(child: label),
                    const SizedBox(width: 12),
                    buttons,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  label,
                  const SizedBox(height: 8),
                  buttons,
                ],
              );
            },
          ),
        );

        final columnChildren = <Widget>[
          // Filter Row (`wZfk1`)
          filterRow,
          const SizedBox(height: 12),
          // Matrix Card (`WePPt`)
          if (usePinnedLayout) Expanded(child: matrixCard) else matrixCard,
          // Floating Dirty Save Bar (`ew1lk`)
          if (showDirtyBar) ...<Widget>[
            const SizedBox(height: 12),
            dirtyBar,
          ],
        ];

        if (!usePinnedLayout) {
          final col = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: columnChildren,
          );
          return tabConstraints.hasBoundedHeight
              ? SingleChildScrollView(child: col)
              : col;
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: columnChildren,
        );
      },
    );
  }
}

class _SkillsSearchField extends StatefulWidget {
  const _SkillsSearchField({
    required this.searchQuery,
    required this.onChanged,
    super.key,
  });

  final String searchQuery;
  final ValueChanged<String> onChanged;

  @override
  State<_SkillsSearchField> createState() => _SkillsSearchFieldState();
}

class _SkillsSearchFieldState extends State<_SkillsSearchField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.searchQuery);
  }

  @override
  void didUpdateWidget(covariant _SkillsSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchQuery != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.searchQuery,
        selection: TextSelection.collapsed(offset: widget.searchQuery.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return TextField(
      controller: _controller,
      onChanged: widget.onChanged,
      style: t.sans(fontSize: 12, color: t.textPrimary),
      decoration: InputDecoration(
        hintText: '搜索技能名称或排除原因...',
        hintStyle: t.sans(fontSize: 12, color: t.textMuted),
        prefixIcon: Icon(Icons.search, size: 15, color: t.textMuted),
        isDense: true,
        filled: true,
        fillColor: t.bgSurface,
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
    );
  }
}

class _MatrixHeaderCell extends StatelessWidget {
  const _MatrixHeaderCell(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SizedBox(
      width: _targetColumnWidth,
      child: Text(
        label,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: t.sans(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: t.textSecondary,
        ),
      ),
    );
  }
}

class _SkillMatrixRow extends StatefulWidget {
  const _SkillMatrixRow({
    required this.rule,
    required this.skillItem,
    required this.pendingReason,
    required this.onEditSkill,
    required this.onRemoveSkill,
    required this.onToggle,
    required this.onUpdateReason,
    super.key,
  });

  final ExclusionRule rule;
  final SkillItem? skillItem;
  final String? pendingReason;
  final VoidCallback? onEditSkill;
  final VoidCallback? onRemoveSkill;
  final ValueChanged<ExclusionTarget> onToggle;
  final ValueChanged<String> onUpdateReason;

  @override
  State<_SkillMatrixRow> createState() => _SkillMatrixRowState();
}

class _SkillMatrixRowState extends State<_SkillMatrixRow> {
  bool _editingReason = false;
  late TextEditingController _reasonCtrl;

  @override
  void initState() {
    super.initState();
    _reasonCtrl = TextEditingController(
      text: widget.rule.primaryReason ?? widget.pendingReason ?? '',
    );
  }

  @override
  void didUpdateWidget(covariant _SkillMatrixRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editingReason) {
      _reasonCtrl.text =
          widget.rule.primaryReason ?? widget.pendingReason ?? '';
    }
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  void _commitReason() {
    widget.onUpdateReason(_reasonCtrl.text);
    setState(() => _editingReason = false);
  }

  void _cancelReasonEdit() {
    _reasonCtrl.text =
        widget.rule.primaryReason ?? widget.pendingReason ?? '';
    setState(() => _editingReason = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final reasonText =
        (widget.rule.primaryReason ?? widget.pendingReason ?? '').trim();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.borderSubtle)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        widget.rule.skillName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.tabularMono(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: t.textPrimary,
                        ),
                      ),
                    ),
                    if (widget.skillItem == null) ...<Widget>[
                      const SizedBox(width: 6),
                      Text(
                        '仅规则记录',
                        style: t.sans(fontSize: 10, color: t.textMuted),
                      ),
                    ],
                    if (widget.onEditSkill != null)
                      SizedBox(
                        width: 30,
                        height: 28,
                        child: PopupMenuButton<bool>(
                          tooltip: '管理技能 ${widget.rule.skillName}',
                          padding: EdgeInsets.zero,
                          iconSize: 16,
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: true, child: Text('用智能体修改')),
                            PopupMenuItem(value: false, child: Text('删除技能')),
                          ],
                          onSelected: (edit) => edit
                              ? widget.onEditSkill?.call()
                              : widget.onRemoveSkill?.call(),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                if (_editingReason)
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: _reasonCtrl,
                          autofocus: true,
                          onSubmitted: (_) => _commitReason(),
                          style: t.sans(fontSize: 11, color: t.textPrimary),
                          decoration: InputDecoration(
                            hintText: '输入排除原因备注...',
                            isDense: true,
                            filled: true,
                            fillColor: t.bgCanvas,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(5),
                              borderSide: BorderSide(color: t.accentPrimary),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: _commitReason,
                        child: Icon(
                          Icons.check,
                          size: 14,
                          color: t.accentPrimary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: _cancelReasonEdit,
                        child: Icon(
                          Icons.close,
                          size: 14,
                          color: t.textMuted,
                        ),
                      ),
                    ],
                  )
                else
                  InkWell(
                    onTap: () => setState(() => _editingReason = true),
                    borderRadius: BorderRadius.circular(5),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: reasonText.isNotEmpty
                            ? t.bgCanvas
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(5),
                        border: reasonText.isNotEmpty
                            ? Border.all(color: t.borderSubtle)
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              reasonText.isNotEmpty
                                  ? reasonText
                                  : '添加排除原因备注...',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: t.sans(
                                fontSize: 10,
                                color: reasonText.isNotEmpty
                                    ? t.textSecondary
                                    : t.textMuted,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Icon(
                            Icons.edit_outlined,
                            size: 11,
                            color: t.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          _ExclusionCheckCell(
            excluded: widget.rule.targets.contains(ExclusionTarget.all),
            onTap: () => widget.onToggle(ExclusionTarget.all),
            tooltip: '全部排除 (## all)',
          ),
          _ExclusionCheckCell(
            excluded: widget.rule.isExcludedFor(ExclusionTarget.agy),
            onTap: () => widget.onToggle(ExclusionTarget.agy),
            tooltip: 'AGY',
          ),
          _ExclusionCheckCell(
            excluded: widget.rule.isExcludedFor(ExclusionTarget.claude),
            onTap: () => widget.onToggle(ExclusionTarget.claude),
            tooltip: 'Claude Code',
          ),
          _ExclusionCheckCell(
            excluded: widget.rule.isExcludedFor(ExclusionTarget.codex),
            onTap: () => widget.onToggle(ExclusionTarget.codex),
            tooltip: 'Codex',
          ),
          _ExclusionCheckCell(
            excluded: widget.rule.isExcludedFor(ExclusionTarget.mcode),
            onTap: () => widget.onToggle(ExclusionTarget.mcode),
            tooltip: 'MiniMax Code',
          ),
          _ExclusionCheckCell(
            excluded: widget.rule.isExcludedFor(ExclusionTarget.public),
            onTap: () => widget.onToggle(ExclusionTarget.public),
            tooltip: 'Public (~/.agents/skills)',
          ),
        ],
      ),
    );
  }
}

class _ExclusionCheckCell extends StatelessWidget {
  const _ExclusionCheckCell({
    required this.excluded,
    required this.onTap,
    required this.tooltip,
  });

  final bool excluded;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SizedBox(
      width: _targetColumnWidth,
      child: Center(
        child: Tooltip(
          message: tooltip,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(5),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 110),
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                color: excluded ? t.statusWarning : t.bgCanvas,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(
                  color: excluded ? t.statusWarning : t.borderSubtle,
                ),
              ),
              child: excluded
                  ? const Icon(Icons.close, size: 11, color: Colors.white)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? t.accentTint : t.bgSurface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? t.accentPrimary : t.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: t.sans(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: selected ? t.accentPrimary : t.textSecondary,
          ),
        ),
      ),
    );
  }
}
