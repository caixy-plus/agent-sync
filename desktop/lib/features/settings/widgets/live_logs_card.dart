import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_choice_chip.dart';

/// Live `.generated/sync.log` and structured in-app event log stream card (`06`
/// `IZsCj`), supporting search, all 8 `LogCategory` chips, severity pills,
/// clear, and file export.
class LiveLogsCard extends StatelessWidget {
  const LiveLogsCard({
    required this.entries,
    required this.levelFilter,
    required this.categoryFilter,
    required this.searchQuery,
    required this.boundedStreamHeight,
    required this.onLevelSelected,
    required this.onCategorySelected,
    required this.onQueryChanged,
    required this.onClear,
    required this.onExport,
    super.key,
  });

  final List<LogEntry> entries;
  final LogLevel? levelFilter;
  final LogCategory? categoryFilter;
  final String searchQuery;
  final double? boundedStreamHeight;
  final ValueChanged<LogLevel?> onLevelSelected;
  final ValueChanged<LogCategory?> onCategorySelected;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onClear;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;

    final streamWidget = Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.bgCanvas,
        borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: entries.isEmpty
          ? Align(
              alignment: Alignment.topLeft,
              child: Text(
                '当前筛选条件下暂无日志记录',
                style: t.sans(fontSize: 11.5, color: t.textMuted),
              ),
            )
          : ListView.separated(
              itemCount: entries.length,
              separatorBuilder: (BuildContext _, int _) =>
                  const SizedBox(height: 4),
              itemBuilder: (BuildContext ctx, int idx) {
                // Show newest entries first or chronological; chronological tail.
                final entry = entries[idx];
                return _LogEntryRow(entry: entry);
              },
            ),
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize:
            boundedStreamHeight == null ? MainAxisSize.max : MainAxisSize.min,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '实时事件与同步日志 (.generated/sync.log)',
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
                    label: '清空',
                    icon: Icons.delete_outline,
                    compact: true,
                    onPressed: onClear,
                  ),
                  AppButton.secondary(
                    label: '导出日志',
                    icon: Icons.download_outlined,
                    compact: true,
                    onPressed: onExport,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              SizedBox(
                width: 170,
                child: TextFormField(
                  initialValue: searchQuery,
                  onChanged: onQueryChanged,
                  style: t.sans(fontSize: 11, color: t.textPrimary),
                  decoration: InputDecoration(
                    hintText: '搜索日志...',
                    hintStyle: t.sans(fontSize: 11, color: t.textMuted),
                    prefixIcon:
                        Icon(Icons.search, size: 14, color: t.textMuted),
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
              ),
              AppChoiceChip(
                label: '全部',
                selected: categoryFilter == null,
                compact: true,
                onTap: () => onCategorySelected(null),
              ),
              for (final cat in LogCategory.values)
                AppChoiceChip(
                  label: _categoryLabel(cat),
                  selected: categoryFilter == cat,
                  compact: true,
                  onTap: () => onCategorySelected(cat),
                ),
              Container(width: 1, height: 18, color: t.borderSubtle),
              AppChoiceChip(
                label: 'ERR',
                selected: levelFilter == LogLevel.error,
                compact: true,
                selectedBackground: t.statusErrorTint,
                selectedBorderColor: t.statusError,
                selectedTextColor: t.statusError,
                onTap: () => onLevelSelected(LogLevel.error),
              ),
              AppChoiceChip(
                label: 'WARN',
                selected: levelFilter == LogLevel.warn,
                compact: true,
                selectedBackground: t.statusWarningTint,
                selectedBorderColor: t.statusWarning,
                selectedTextColor: t.statusWarning,
                onTap: () => onLevelSelected(LogLevel.warn),
              ),
              AppChoiceChip(
                label: 'INFO',
                selected: levelFilter == LogLevel.info,
                compact: true,
                onTap: () => onLevelSelected(LogLevel.info),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (boundedStreamHeight != null)
            SizedBox(height: boundedStreamHeight, child: streamWidget)
          else
            Expanded(child: streamWidget),
        ],
      ),
    );
  }

  static String _categoryLabel(LogCategory cat) => switch (cat) {
        LogCategory.sync => '同步',
        LogCategory.watch => '监听',
        LogCategory.check => '校验',
        LogCategory.backup => '备份',
        LogCategory.schedule => '定时',
        LogCategory.doctor => '诊断',
        LogCategory.lock => '锁',
        LogCategory.system => '系统',
      };
}

class _LogEntryRow extends StatelessWidget {
  const _LogEntryRow({required this.entry});

  final LogEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final local = entry.timestamp.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');

    final levelColor = switch (entry.level) {
      LogLevel.error => t.statusError,
      LogLevel.warn => t.statusWarning,
      LogLevel.info => t.statusHealthy,
    };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '$hh:$mm:$ss',
          style: t.tabularMono(fontSize: 10.5, color: t.textMuted),
        ),
        const SizedBox(width: 6),
        Text(
          '[${entry.category.name.toUpperCase()}]',
          style: t.tabularMono(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: levelColor,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            entry.message,
            softWrap: true,
            style: t.tabularMono(fontSize: 10.5, color: t.textPrimary),
          ),
        ),
      ],
    );
  }
}
