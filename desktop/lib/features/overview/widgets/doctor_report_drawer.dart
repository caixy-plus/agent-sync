import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/status_pill.dart';

/// Modal/drawer displaying structured [DoctorReport] sections and raw output.
class DoctorReportDrawer extends StatelessWidget {
  const DoctorReportDrawer({
    required this.report,
    this.onRerun,
    super.key,
  });

  final DoctorReport report;
  final VoidCallback? onRerun;

  static Future<void> show(
    BuildContext context,
    DoctorReport report, {
    VoidCallback? onRerun,
  }) {
    return showDialog<void>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 180),
              reverseDuration: Duration(milliseconds: 120),
              curve: Curves.easeOutCubic,
            ),
      builder: (BuildContext dialogContext) => DoctorReportDrawer(
        report: report,
        onRerun: onRerun,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final viewportHeight = MediaQuery.sizeOf(context).height;

    final grouped = <String, List<DoctorCheckItem>>{};
    for (final item in report.items) {
      grouped.putIfAbsent(item.section, () => <DoctorCheckItem>[]).add(item);
    }

    final severity = report.failureCount > 0
        ? HealthSeverity.error
        : (report.warningCount > 0
            ? HealthSeverity.warning
            : HealthSeverity.healthy);
    final summaryLabel = report.isHealthy
        ? (report.warningCount > 0
            ? '${report.okCount} 正常 · ${report.warningCount} 警告'
            : '${report.okCount} 项全部正常')
        : '${report.failureCount} 项失败 · ${report.warningCount} 警告';

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 620,
          maxHeight: viewportHeight * 0.88,
        ),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: t.bgSurface,
            borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
            border: Border.all(color: t.borderSubtle),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x14000000),
                blurRadius: 18,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.health_and_safety_outlined,
                    size: 18,
                    color: t.accentPrimary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Doctor 环境健康检查报告',
                      style: t.sans(
                        fontSize: AppMetrics.fontTitle,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  StatusPill(severity: severity, label: summaryLabel),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: Icon(Icons.close, size: 15, color: t.textMuted),
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints(minWidth: 24, minHeight: 24),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: t.bgCanvas,
                  borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                  border: Border.all(color: t.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'AGENTS_DIR: ${report.configDir}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.tabularMono(
                        fontSize: AppMetrics.fontMicro,
                        color: t.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'TOOL_DIR: ${report.toolDir}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.tabularMono(
                        fontSize: AppMetrics.fontMicro,
                        color: t.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: grouped.isEmpty
                      ? Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: t.bgCanvas,
                            borderRadius: BorderRadius.circular(
                              AppMetrics.controlRadius,
                            ),
                            border: Border.all(color: t.borderSubtle),
                          ),
                          child: SelectableText(
                            report.rawOutput.trim().isEmpty
                                ? 'Doctor 未返回检查项 (exit=${report.exitCode})'
                                : report.rawOutput,
                            style: t.tabularMono(fontSize: AppMetrics.fontCaption),
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            for (final entry in grouped.entries) ...<Widget>[
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Text(
                                  entry.key,
                                  style: t.sans(
                                    fontSize: AppMetrics.fontBody,
                                    fontWeight: FontWeight.w600,
                                    color: t.textSecondary,
                                  ),
                                ),
                              ),
                              Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                decoration: BoxDecoration(
                                  color: t.bgCanvas,
                                  borderRadius: BorderRadius.circular(
                                    AppMetrics.controlRadius,
                                  ),
                                  border: Border.all(color: t.borderSubtle),
                                ),
                                child: Column(
                                  children: <Widget>[
                                    for (var i = 0;
                                        i < entry.value.length;
                                        i++) ...<Widget>[
                                      _DoctorRow(item: entry.value[i]),
                                      if (i < entry.value.length - 1)
                                        Divider(
                                          height: 1,
                                          color: t.borderSubtle,
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  AppButton.secondary(
                    label: '复制完整报告',
                    icon: Icons.copy_outlined,
                    compact: true,
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: report.rawOutput));
                    },
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (onRerun != null) ...<Widget>[
                        AppButton.secondary(
                          label: '重新检查',
                          icon: Icons.refresh,
                          compact: true,
                          onPressed: () {
                            Navigator.of(context).pop();
                            onRerun!();
                          },
                        ),
                        const SizedBox(width: 8),
                      ],
                      AppButton.primary(
                        label: '关闭',
                        compact: true,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DoctorRow extends StatelessWidget {
  const _DoctorRow({required this.item});

  final DoctorCheckItem item;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final (IconData icon, Color color) = switch (item.status) {
      DoctorItemStatus.ok => (Icons.check_circle_outline, t.statusHealthy),
      DoctorItemStatus.warn => (Icons.warning_amber_rounded, t.statusWarning),
      DoctorItemStatus.fail => (Icons.cancel_outlined, t.statusError),
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 14, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.message,
                  style: t.sans(
                    fontSize: AppMetrics.fontCaption,
                    color: t.textPrimary,
                  ),
                ),
                if (item.path != null && item.path!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      item.path!,
                      style: t.tabularMono(
                        fontSize: AppMetrics.fontMicro,
                        color: t.textMuted,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
