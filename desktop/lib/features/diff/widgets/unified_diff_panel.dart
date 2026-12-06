import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/empty_state_view.dart';
import '../diff_controller.dart';

/// Read-only cross-agent configuration diff panel (`04` split / `04b` empty).
/// Displays drift file list and line-numbered unified diff viewer with
/// horizontal scrolling and full-path clipboard copy.
class UnifiedDiffPanel extends StatelessWidget {
  const UnifiedDiffPanel({
    required this.allDrifts,
    required this.filteredDrifts,
    required this.selectedDrift,
    required this.searchQuery,
    required this.homeDir,
    required this.hasAgentErrors,
    required this.onSelectDrift,
    required this.onSearchChanged,
    this.activeProfilePath,
    super.key,
  });

  final List<DiffFile> allDrifts;
  final List<DiffFile> filteredDrifts;
  final DiffFile? selectedDrift;
  final String searchQuery;
  final String homeDir;
  final bool hasAgentErrors;
  final String? activeProfilePath;
  final ValueChanged<String> onSelectDrift;
  final ValueChanged<String> onSearchChanged;

  @override
  Widget build(BuildContext context) {
    if (allDrifts.isEmpty && !hasAgentErrors) {
      return EmptyStateView(
        icon: Icons.check_circle_outline,
        iconColor: context.tokens.statusHealthy,
        title: '${AgentKind.values.length} 个智能体配置完全一致',
        subtitle: '已纳管的全局指令、Rules (.mdc)、Skills 与 Subagents 均与当前配置套一致',
      );
    }

    if (allDrifts.isEmpty) {
      return EmptyStateView(
        icon: Icons.rule_folder_outlined,
        iconColor: context.tokens.textMuted,
        title: '未检测到文件内容漂移',
        subtitle: '请优先排查上方的目录或文件读取错误。',
      );
    }

    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        final isWide = constraints.maxWidth >= 660;
        final listPanel = _DriftFileList(
          totalCount: allDrifts.length,
          drifts: filteredDrifts,
          selectedId: selectedDrift?.id,
          searchQuery: searchQuery,
          activeProfilePath: activeProfilePath,
          onSelect: onSelectDrift,
          onSearchChanged: onSearchChanged,
          maxHeight: isWide ? 320 : 160,
        );
        final viewerPanel = _DiffPreviewBox(
          drift: selectedDrift,
          homeDir: homeDir,
        );

        if (isWide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(width: 224, child: listPanel),
              const SizedBox(width: 10),
              Expanded(child: viewerPanel),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            listPanel,
            const SizedBox(height: 10),
            viewerPanel,
          ],
        );
      },
    );
  }
}

class _DriftFileList extends StatelessWidget {
  const _DriftFileList({
    required this.totalCount,
    required this.drifts,
    required this.selectedId,
    required this.searchQuery,
    required this.activeProfilePath,
    required this.onSelect,
    required this.onSearchChanged,
    required this.maxHeight,
  });

  final int totalCount;
  final List<DiffFile> drifts;
  final String? selectedId;
  final String searchQuery;
  final String? activeProfilePath;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onSearchChanged;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '配置漂移文件 ($totalCount)',
            style: t.sans(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: t.textPrimary,
            ),
          ),
          if (totalCount > 2 || searchQuery.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey<String>('diff-search-${activeProfilePath ?? ''}'),
              initialValue: searchQuery,
              onChanged: onSearchChanged,
              style: t.sans(fontSize: 11, color: t.textPrimary),
              decoration: InputDecoration(
                hintText: '筛选 Agent 或文件...',
                hintStyle: t.sans(fontSize: 11, color: t.textMuted),
                prefixIcon: Icon(Icons.search, size: 14, color: t.textMuted),
                isDense: true,
                filled: true,
                fillColor: t.bgCanvas,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 7,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(7),
                  borderSide: BorderSide(color: t.borderSubtle),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(7),
                  borderSide: BorderSide(color: t.borderSubtle),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: drifts.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      '无匹配的漂移项',
                      textAlign: TextAlign.center,
                      style: t.sans(fontSize: 11, color: t.textMuted),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: drifts.length,
                    separatorBuilder: (BuildContext _, int _) =>
                        const SizedBox(height: 6),
                    itemBuilder: (BuildContext ctx, int idx) {
                      final item = drifts[idx];
                      final active = item.id == selectedId;
                      final fileName = p.basename(item.targetPath);
                      return InkWell(
                        onTap: () => onSelect(item.id),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: active ? t.accentTint : t.bgCanvas,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: active ? t.accentPrimary : t.borderSubtle,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${item.agent.displayName} · $fileName',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.tabularMono(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: active
                                      ? t.accentPrimary
                                      : t.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                item.summary,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: t.sans(
                                  fontSize: 10.5,
                                  color: t.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                children: <Widget>[
                                  _MiniBadge(
                                    label: _driftKindLabel(item.driftKind),
                                    bg: t.bgMuted,
                                    fg: t.textSecondary,
                                  ),
                                  if (item.isLocallyEdited)
                                    _MiniBadge(
                                      label: '本地有修改',
                                      bg: t.statusWarningTint,
                                      fg: t.statusWarning,
                                    ),
                                  if (item.isCanonicalNewer)
                                    _MiniBadge(
                                      label: 'SSOT 更新',
                                      bg: t.accentTint,
                                      fg: t.accentPrimary,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _DiffPreviewBox extends StatelessWidget {
  const _DiffPreviewBox({required this.drift, required this.homeDir});

  final DiffFile? drift;
  final String homeDir;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (drift == null) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: t.bgSurface,
          borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
          border: Border.all(color: t.borderSubtle),
        ),
        child: Center(
          child: Text(
            '请在左侧选择一个漂移文件查看对比详情',
            style: t.sans(fontSize: 12, color: t.textMuted),
          ),
        ),
      );
    }

    final item = drift!;
    final targetDisp = abbreviateHomePath(item.targetPath, homeDir);
    final canonDisp = item.canonicalPath.isEmpty
        ? '(无对应 SSOT 规范文件)'
        : abbreviateHomePath(item.canonicalPath, homeDir);

    return Container(
      padding: const EdgeInsets.all(10),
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
              Tooltip(
                message: '${item.targetPath} ↔ ${item.canonicalPath}',
                child: Text(
                  '$targetDisp ↔ $canonDisp',
                  style: t.tabularMono(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: t.textPrimary,
                  ),
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  AppButton.secondary(
                    label: '复制路径',
                    icon: Icons.copy,
                    compact: true,
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: item.targetPath));
                      ScaffoldMessenger.maybeOf(context)
                        ?..clearSnackBars()
                        ..showSnackBar(
                          const SnackBar(
                            content: Text('已复制目标文件路径到剪贴板'),
                            duration: Duration(seconds: 2),
                          ),
                        );
                    },
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: t.bgMuted,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '只读对比 · 不自动修改',
                      style: t.sans(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                        color: t.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            constraints: const BoxConstraints(minHeight: 160, maxHeight: 280),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: t.bgCanvas,
              borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
              border: Border.all(color: t.borderSubtle),
            ),
            child: _DiffLinesView(drift: item),
          ),
        ],
      ),
    );
  }
}

class _DiffLinesView extends StatelessWidget {
  const _DiffLinesView({required this.drift});

  final DiffFile drift;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (drift.hunks.isEmpty) {
      final raw = drift.unifiedDiff.trim().isNotEmpty
          ? drift.unifiedDiff
          : drift.summary;
      return SingleChildScrollView(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SelectableText(
            raw,
            style: t.tabularMono(fontSize: 10.5, color: t.textSecondary),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (final hunk in drift.hunks) ...<Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  color: t.accentTint,
                  child: Text(
                    hunk.header,
                    style: t.tabularMono(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: t.accentPrimary,
                    ),
                  ),
                ),
                for (final line in hunk.lines) _DiffLineRow(line: line),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DiffLineRow extends StatelessWidget {
  const _DiffLineRow({required this.line});

  final DiffLine line;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final (Color bg, Color fg, String prefix) = switch (line.kind) {
      DiffLineKind.added => (t.statusHealthyTint, t.statusHealthy, '+'),
      DiffLineKind.removed => (t.statusErrorTint, t.statusError, '-'),
      DiffLineKind.context => (Colors.transparent, t.textSecondary, ' '),
    };
    final oldStr = line.oldLineNumber?.toString() ?? '';
    final newStr = line.newLineNumber?.toString() ?? '';

    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: 28,
            child: Text(
              oldStr,
              textAlign: TextAlign.right,
              style: t.tabularMono(fontSize: 10, color: t.textMuted),
            ),
          ),
          const SizedBox(width: 4),
          SizedBox(
            width: 28,
            child: Text(
              newStr,
              textAlign: TextAlign.right,
              style: t.tabularMono(fontSize: 10, color: t.textMuted),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$prefix ${line.content}',
            style: t.tabularMono(fontSize: 10.5, color: fg),
          ),
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: t.sans(fontSize: 9.5, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}

String _driftKindLabel(DiffDriftKind kind) => switch (kind) {
  DiffDriftKind.missingTarget => '目标缺失',
  DiffDriftKind.brokenSymlink => '软链损坏',
  DiffDriftKind.symlinkMismatch => '软链偏移',
  DiffDriftKind.contentDrifted => '内容漂移',
  DiffDriftKind.staleConsolidated => '合并指令过期',
  DiffDriftKind.unmanagedExtraTarget => '目标多余文件',
};
