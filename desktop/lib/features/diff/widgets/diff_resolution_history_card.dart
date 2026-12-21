import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/status_pill.dart';

/// Displays persisted diff/conflict resolution history ("改了啥 & 为什么这样改")
/// and lazily loaded recent Git commit diffs for the active profile.
class DiffResolutionHistoryCard extends StatefulWidget {
  const DiffResolutionHistoryCard({
    required this.records,
    required this.showRecentGitHistory,
    required this.isLoadingGitHistory,
    required this.recentGitCommits,
    required this.onRefreshGitHistory,
    required this.onRemoveRecord,
    required this.onClearRecords,
    super.key,
  });

  final List<DiffResolutionRecord> records;
  final bool showRecentGitHistory;
  final bool isLoadingGitHistory;
  final List<ProfileGitCommitRecord> recentGitCommits;
  final VoidCallback onRefreshGitHistory;
  final ValueChanged<String> onRemoveRecord;
  final VoidCallback onClearRecords;

  @override
  State<DiffResolutionHistoryCard> createState() =>
      _DiffResolutionHistoryCardState();
}

class _DiffResolutionHistoryCardState extends State<DiffResolutionHistoryCard> {
  final Set<String> _expandedRecordIds = <String>{};
  final Set<String> _expandedDiffKeys = <String>{};
  final Set<String> _expandedCommitShas = <String>{};
  String? _autoExpandedRecordId;

  @override
  void initState() {
    super.initState();
    _syncDefaultExpansion();
  }

  @override
  void didUpdateWidget(covariant DiffResolutionHistoryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncDefaultExpansion();
  }

  void _syncDefaultExpansion() {
    if (widget.records.isEmpty) {
      _autoExpandedRecordId = null;
      return;
    }
    final newestId = widget.records.first.id;
    if (_autoExpandedRecordId != newestId) {
      _autoExpandedRecordId = newestId;
      _expandedRecordIds.add(newestId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasRecords = widget.records.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Icon(
                    Icons.history_edu_outlined,
                    size: 16,
                    color: t.accentPrimary,
                  ),
                  Text(
                    '差异修复记录与原因说明',
                    style: t.sans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: t.textPrimary,
                    ),
                  ),
                  if (hasRecords)
                    _metaChip(context, '${widget.records.length} 条记录'),
                ],
              ),
              if (hasRecords)
                AppButton.secondary(
                  label: '清空记录',
                  icon: Icons.delete_outline,
                  compact: true,
                  onPressed: widget.onClearRecords,
                ),
            ],
          ),
          if (hasRecords) ...<Widget>[
            const SizedBox(height: 10),
            for (var i = 0; i < widget.records.length; i++) ...<Widget>[
              _buildRecordItem(context, widget.records[i]),
              if (i != widget.records.length - 1) const SizedBox(height: 8),
            ],
          ] else if (widget.showRecentGitHistory) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              '当前配置套尚无差异修复记录。通过差异中心转交智能体修复，或手动同步/解决冲突后，这里会自动保留改动文件与原因说明。',
              style: t.sans(fontSize: 11.5, color: t.textSecondary),
            ),
          ],
          if (widget.showRecentGitHistory) ...<Widget>[
            const SizedBox(height: 12),
            Divider(height: 1, color: t.borderSubtle),
            const SizedBox(height: 10),
            _buildRecentGitSection(context),
          ],
        ],
      ),
    );
  }

  Widget _buildRecordItem(
    BuildContext context,
    DiffResolutionRecord record,
  ) {
    final t = context.tokens;
    final expanded = _expandedRecordIds.contains(record.id);
    final isResolved = record.status == DiffResolutionStatus.resolved;
    final timestamp = _formatLocalTime(record.resolvedAt ?? record.createdAt);

    return Container(
      decoration: BoxDecoration(
        color: t.bgCanvas,
        borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
        border: Border.all(
          color: isResolved ? t.borderSubtle : t.accentPrimary.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
            onTap: () {
              setState(() {
                if (expanded) {
                  _expandedRecordIds.remove(record.id);
                } else {
                  _expandedRecordIds.add(record.id);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 16,
                    color: t.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            StatusPill(
                              severity: isResolved
                                  ? HealthSeverity.healthy
                                  : HealthSeverity.warning,
                              label: isResolved ? '已修复' : '等待修复完成',
                              compact: true,
                            ),
                            _metaChip(context, _focusLabel(record.focus)),
                            _metaChip(context, _sourceLabel(record)),
                            Text(
                              timestamp,
                              style: t.tabularMono(
                                fontSize: 10.5,
                                color: t.textMuted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          record.summary.isNotEmpty
                              ? record.summary
                              : (isResolved
                                  ? '已完成修复校验'
                                  : '已记录修复前基线，等待智能体或手动完成修复后点击「重新扫描」'),
                          style: t.sans(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '删除此记录',
                    icon: Icon(
                      Icons.delete_outline,
                      size: 16,
                      color: t.textMuted,
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => widget.onRemoveRecord(record.id),
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...<Widget>[
            Divider(height: 1, color: t.borderSubtle),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _buildWhyBox(context, record, isResolved),
                  const SizedBox(height: 10),
                  _buildWhatChangedSection(context, record, isResolved),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWhyBox(
    BuildContext context,
    DiffResolutionRecord record,
    bool isResolved,
  ) {
    final t = context.tokens;
    final tagLabel = !isResolved
        ? '基线已保存'
        : (record.hasAiRationale ? '智能体修复说明' : '自动归因说明');
    final whyText = record.why.isNotEmpty
        ? record.why
        : (isResolved
            ? '问题已消除，未附带额外说明。'
            : '若智能体按提示词写入修复报告 JSON，刷新后将在此展示其决策原因与取舍依据；即使未写入报告，也会自动对比基线给出客观变更。');

    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '为什么这样改',
                style: t.sans(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: t.textPrimary,
                ),
              ),
              _metaChip(context, tagLabel),
            ],
          ),
          const SizedBox(height: 4),
          SelectableText(
            whyText,
            style: t.sans(
              fontSize: 11.5,
              color: t.textSecondary,
              height: 1.45,
            ),
          ),
          if (record.userNote.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '附加说明：${record.userNote}',
              style: t.sans(fontSize: 11, color: t.textMuted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWhatChangedSection(
    BuildContext context,
    DiffResolutionRecord record,
    bool isResolved,
  ) {
    final t = context.tokens;
    final hasAnyDetails = record.resolvedFindings.isNotEmpty ||
        record.changeNotes.isNotEmpty ||
        record.fileChanges.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '改了啥',
          style: t.sans(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: t.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        if (!hasAnyDetails)
          Text(
            isResolved
                ? '未检测到配置套文本文件内容变更（可能仅执行了同步或分支对齐）。'
                : _pendingScopeHint(record),
            style: t.sans(fontSize: 11, color: t.textMuted),
          ),
        for (final finding in record.resolvedFindings)
          _bulletLine(context, finding, icon: Icons.check_circle_outline),
        for (final note in record.changeNotes)
          _bulletLine(context, note, icon: Icons.notes_outlined),
        if (record.fileChanges.isNotEmpty) ...<Widget>[
          const SizedBox(height: 6),
          for (var i = 0; i < record.fileChanges.length; i++) ...<Widget>[
            _buildFileChangeRow(
              context,
              keyId: 'rec:${record.id}:${record.fileChanges[i].relativePath}',
              change: record.fileChanges[i],
            ),
            if (i != record.fileChanges.length - 1) const SizedBox(height: 5),
          ],
        ],
      ],
    );
  }

  Widget _buildRecentGitSection(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Icon(Icons.commit_outlined, size: 15, color: t.textSecondary),
                Text(
                  '配置套最近 Git 提交变更',
                  style: t.sans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: t.textPrimary,
                  ),
                ),
              ],
            ),
            AppButton.secondary(
              label: '刷新提交',
              icon: Icons.refresh,
              compact: true,
              isLoading: widget.isLoadingGitHistory,
              onPressed: widget.onRefreshGitHistory,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (widget.isLoadingGitHistory && widget.recentGitCommits.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '正在读取最近 Git 提交变更...',
              style: t.sans(fontSize: 11.5, color: t.textMuted),
            ),
          )
        else if (widget.recentGitCommits.isEmpty)
          Text(
            '当前配置套未检测到可读取的 Git 提交记录。',
            style: t.sans(fontSize: 11.5, color: t.textMuted),
          )
        else
          for (var i = 0; i < widget.recentGitCommits.length; i++) ...<Widget>[
            _buildCommitItem(context, widget.recentGitCommits[i]),
            if (i != widget.recentGitCommits.length - 1)
              const SizedBox(height: 6),
          ],
      ],
    );
  }

  Widget _buildCommitItem(
    BuildContext context,
    ProfileGitCommitRecord commit,
  ) {
    final t = context.tokens;
    final expanded = _expandedCommitShas.contains(commit.sha);
    final totalAdded =
        commit.fileChanges.fold<int>(0, (int s, DiffResolvedFileChange f) => s + f.addedLines);
    final totalRemoved =
        commit.fileChanges.fold<int>(0, (int s, DiffResolvedFileChange f) => s + f.removedLines);

    return Container(
      decoration: BoxDecoration(
        color: t.bgCanvas,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: () {
              setState(() {
                if (expanded) {
                  _expandedCommitShas.remove(commit.sha);
                } else {
                  _expandedCommitShas.add(commit.sha);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 15,
                    color: t.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Wrap(
                          spacing: 6,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Text(
                              commit.sha,
                              style: t.tabularMono(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: t.accentPrimary,
                              ),
                            ),
                            if (commit.committedAt != null)
                              Text(
                                _formatLocalTime(commit.committedAt!),
                                style: t.tabularMono(
                                  fontSize: 10.5,
                                  color: t.textMuted,
                                ),
                              ),
                            Text(
                              '${commit.fileChanges.length} 文件',
                              style: t.sans(fontSize: 10.5, color: t.textMuted),
                            ),
                            Text(
                              '+$totalAdded',
                              style: t.tabularMono(
                                fontSize: 10.5,
                                color: t.statusHealthy,
                              ),
                            ),
                            Text(
                              '-$totalRemoved',
                              style: t.tabularMono(
                                fontSize: 10.5,
                                color: t.statusError,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          commit.subject,
                          style: t.sans(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...<Widget>[
            Divider(height: 1, color: t.borderSubtle),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (commit.body.isNotEmpty) ...<Widget>[
                    SelectableText(
                      commit.body,
                      style: t.sans(fontSize: 11, color: t.textSecondary),
                    ),
                    const SizedBox(height: 6),
                  ],
                  for (var i = 0; i < commit.fileChanges.length; i++) ...<Widget>[
                    _buildFileChangeRow(
                      context,
                      keyId: 'git:${commit.sha}:${commit.fileChanges[i].relativePath}',
                      change: commit.fileChanges[i],
                    ),
                    if (i != commit.fileChanges.length - 1)
                      const SizedBox(height: 5),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFileChangeRow(
    BuildContext context, {
    required String keyId,
    required DiffResolvedFileChange change,
  }) {
    final t = context.tokens;
    final expanded = _expandedDiffKeys.contains(keyId);
    final kindLabel = switch (change.changeKind) {
      'added' => '新增',
      'deleted' => '删除',
      _ => '修改',
    };

    return Container(
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () {
              setState(() {
                if (expanded) {
                  _expandedDiffKeys.remove(keyId);
                } else {
                  _expandedDiffKeys.add(keyId);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Wrap(
                    spacing: 6,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Icon(
                        expanded ? Icons.expand_less : Icons.expand_more,
                        size: 14,
                        color: t.textMuted,
                      ),
                      _metaChip(context, kindLabel),
                      Text(
                        change.relativePath,
                        style: t.tabularMono(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: t.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    children: <Widget>[
                      Text(
                        '+${change.addedLines}',
                        style: t.tabularMono(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: t.statusHealthy,
                        ),
                      ),
                      Text(
                        '-${change.removedLines}',
                        style: t.tabularMono(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: t.statusError,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (expanded && change.unifiedDiff.isNotEmpty) ...<Widget>[
            Divider(height: 1, color: t.borderSubtle),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: _buildColoredDiff(context, change.unifiedDiff),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildColoredDiff(BuildContext context, String unifiedDiff) {
    final t = context.tokens;
    final lines = unifiedDiff.replaceAll('\r', '').split('\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final line in lines)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            color: line.startsWith('+') && !line.startsWith('+++')
                ? t.statusHealthy.withValues(alpha: 0.12)
                : (line.startsWith('-') && !line.startsWith('---')
                    ? t.statusError.withValues(alpha: 0.12)
                    : null),
            child: Text(
              line.isEmpty ? ' ' : line,
              style: t.tabularMono(
                fontSize: 10.5,
                height: 1.35,
                color: line.startsWith('@@')
                    ? t.accentPrimary
                    : (line.startsWith('+') && !line.startsWith('+++')
                        ? t.statusHealthy
                        : (line.startsWith('-') && !line.startsWith('---')
                            ? t.statusError
                            : t.textSecondary)),
              ),
            ),
          ),
      ],
    );
  }

  Widget _bulletLine(
    BuildContext context,
    String text, {
    required IconData icon,
  }) {
    final t = context.tokens;
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 13, color: t.statusHealthy),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: SelectableText(
              text,
              style: t.sans(
                fontSize: 11.5,
                color: t.textSecondary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _metaChip(BuildContext context, String label) {
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Text(
        label,
        style: t.sans(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: t.textSecondary,
        ),
      ),
    );
  }

  static String _pendingScopeHint(DiffResolutionRecord record) {
    final parts = <String>[];
    if (record.beforeBehindCount > 0 ||
        record.beforeConflictedFiles.isNotEmpty) {
      parts.add(
        'Git 分叉（领先 ${record.beforeAheadCount} / 落后 ${record.beforeBehindCount}）',
      );
    }
    if (record.beforeDriftIds.isNotEmpty) {
      parts.add('${record.beforeDriftIds.length} 项配置漂移');
    }
    if (record.beforeBudgetViolations.isNotEmpty) {
      parts.add('${record.beforeBudgetViolations.length} 项 3D 预算超限');
    }
    if (parts.isEmpty) return '正在追踪本次任务的文件变更。';
    return '待追踪范围：${parts.join(' · ')}';
  }

  static String _focusLabel(HandoffTaskFocus focus) => switch (focus) {
        HandoffTaskFocus.reconcileDiffAndSkills => '归并新技能与 Diff',
        HandoffTaskFocus.resolveGitConflict => '解决 Git 分叉与冲突',
        HandoffTaskFocus.trim3DBudget => '精简 3D 预算',
        HandoffTaskFocus.troubleshootSync => '排查同步异常',
        HandoffTaskFocus.createSkillOrRule => '新增 Skill / Rule',
      };

  static String _sourceLabel(DiffResolutionRecord record) {
    return switch (record.source) {
      DiffResolutionSource.aiHandoff =>
        record.agent == null ? '智能体转交' : '转交 ${record.agent!.displayName}',
      DiffResolutionSource.copiedPrompt => '复制提示词转交',
      DiffResolutionSource.autoDetected => '自动探测修复',
    };
  }

  static String _formatLocalTime(DateTime dt) {
    final local = dt.toLocal();
    final mm = local.month.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '$mm-$dd $hh:$min';
  }
}
