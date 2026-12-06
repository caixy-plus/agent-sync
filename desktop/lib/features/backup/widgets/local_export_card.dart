import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_toggle.dart';

/// Local `.zip` export & import card matching `.pen` `05` `r0oKl` (with R3
/// `includeGit` toggle and last export feedback replacing static meta notes).
class LocalExportCard extends StatelessWidget {
  const LocalExportCard({
    required this.includeGit,
    required this.isExporting,
    required this.isImporting,
    required this.lastExportResult,
    required this.profileCount,
    required this.onToggleIncludeGit,
    required this.onExportCurrent,
    required this.onExportAll,
    required this.onImportZip,
    required this.onOpenExportFolder,
    super.key,
  });

  final bool includeGit;
  final bool isExporting;
  final bool isImporting;
  final ArchiveExportResult? lastExportResult;
  final int profileCount;
  final ValueChanged<bool> onToggleIncludeGit;
  final VoidCallback onExportCurrent;
  final VoidCallback onExportAll;
  final VoidCallback onImportZip;
  final ValueChanged<String> onOpenExportFolder;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;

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
          Text(
            '本地配置打包与迁移 (.zip)',
            style: t.sans(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: t.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '自动排除 .generated/ 与 sync.lock，支持跨电脑迁移、离线归档与多配置套整包备份',
            style: t.sans(
              fontSize: 11,
              color: t.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: t.bgCanvas,
              borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
              border: Border.all(color: t.borderSubtle),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '包含 .git 提交历史',
                    style: t.sans(fontSize: 11.5, color: t.textPrimary),
                  ),
                ),
                AppToggle(
                  value: includeGit,
                  semanticLabel: '导出时包含 .git 历史',
                  onChanged: isExporting ? null : onToggleIncludeGit,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          AppButton.accentSoft(
            label: '导出当前配置套 (.zip)',
            icon: Icons.archive_outlined,
            isLoading: isExporting,
            onPressed: isImporting ? null : onExportCurrent,
          ),
          const SizedBox(height: 8),
          AppButton.secondary(
            label: '导出全部配置套 ($profileCount)',
            icon: Icons.folder_zip_outlined,
            onPressed: (isExporting || isImporting || profileCount == 0)
                ? null
                : onExportAll,
          ),
          const SizedBox(height: 8),
          AppButton.secondary(
            label: '从配置包导入为新配置套',
            icon: Icons.unarchive_outlined,
            isLoading: isImporting,
            onPressed: isExporting ? null : onImportZip,
          ),
          if (lastExportResult != null) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: t.statusHealthyTint,
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                border: Border.all(color: t.statusHealthy.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '导出完成：${p.basename(lastExportResult!.outputZipPath)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.tabularMono(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: t.statusHealthy,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${lastExportResult!.profileCount} 个配置套 · ${lastExportResult!.fileCount} 文件 · ${(lastExportResult!.totalBytes / 1024).toStringAsFixed(1)} KB',
                    style: t.tabularMono(
                      fontSize: 10.5,
                      color: t.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  AppButton.secondary(
                    label: '打开所在目录',
                    icon: Icons.folder_open_outlined,
                    compact: true,
                    onPressed: () =>
                        onOpenExportFolder(lastExportResult!.outputZipPath),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
