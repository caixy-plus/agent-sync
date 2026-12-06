import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';

/// Template card matching `.pen` `02-Profiles-Templates` (`cWhGM` / `D5EC9`).
class TemplateCard extends StatelessWidget {
  const TemplateCard({
    required this.template,
    required this.onApply,
    required this.onCreateProfile,
    this.onDelete,
    super.key,
  });

  final ProfileTemplate template;
  final VoidCallback onApply;
  final VoidCallback onCreateProfile;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;

    final tagText = template.isBuiltIn
        ? (template.builtInKind == TemplateKind.standard
              ? '推荐 · 官方内置'
              : '轻量 · 官方内置')
        : '自定义 · ${_formatDate(template.createdAt)}';

    final titleText = template.isBuiltIn
        ? (template.builtInKind == TemplateKind.standard
              ? 'standard（标准工程模板）'
              : 'minimal（极简模板）')
        : template.name;

    final descText =
        (template.description != null &&
            template.description!.trim().isNotEmpty)
        ? template.description!.trim()
        : (template.builtInKind == TemplateKind.standard
              ? '14 项技能 + 3 条核心 Rules + 3 个 Subagent'
              : '仅全局指令与工具熔断规则骨架，零冗余技能');

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      tagText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.sans(
                        fontSize: AppMetrics.fontMicro,
                        fontWeight: FontWeight.w600,
                        color: template.isBuiltIn
                            ? t.accentPrimary
                            : t.textSecondary,
                      ),
                    ),
                  ),
                  if (!template.isBuiltIn && onDelete != null)
                    InkWell(
                      onTap: onDelete,
                      borderRadius: BorderRadius.circular(
                        AppMetrics.chipRadius,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          '删除',
                          style: t.sans(
                            fontSize: AppMetrics.fontMicro,
                            fontWeight: FontWeight.w500,
                            color: t.statusError,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                titleText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.sans(
                  fontSize: AppMetrics.fontLabel,
                  fontWeight: FontWeight.w600,
                  color: t.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                descText,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: t.sans(
                  fontSize: AppMetrics.fontCaption,
                  color: t.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Wrap(
            spacing: AppMetrics.spaceXs,
            runSpacing: AppMetrics.spaceXs,
            children: <Widget>[
              AppButton.accentSoft(
                label: '套用并一键同步',
                compact: true,
                onPressed: onApply,
              ),
              AppButton.secondary(
                label: '以此新建配置套',
                compact: true,
                onPressed: onCreateProfile,
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _formatDate(DateTime? dt) {
    if (dt == null) return '本地模板';
    final local = dt.toLocal();
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '${local.year}-$m-$d';
  }
}
