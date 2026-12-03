import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/status_pill.dart';
import '../diff_controller.dart';

/// Read-only card displaying unmanaged skill directories discovered across the
/// 7 target agent skill directories. Never exposes `--adopt` or mutation CTAs.
class UnmanagedSkillsCard extends StatelessWidget {
  const UnmanagedSkillsCard({
    required this.skills,
    required this.homeDir,
    required this.onOpenDirectory,
    super.key,
  });

  final List<UnmanagedSkill> skills;
  final String homeDir;
  final ValueChanged<String> onOpenDirectory;

  static const List<String> _scannedTargets = <String>[
    '~/.agents/skills',
    '~/.claude/skills',
    '~/.gemini/config/skills',
    '~/.codex/skills',
    '~/.cursor/skills',
    '~/.config/opencode/skills',
    '~/.gemini/antigravity-cli/skills',
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    skills.isEmpty
                        ? Icons.verified_outlined
                        : Icons.travel_explore,
                    size: 15,
                    color: skills.isEmpty ? t.statusHealthy : t.statusWarning,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      skills.isEmpty
                          ? '未探测到未纳管新技能（已扫描 7 个目标目录）'
                          : '自动探测到 ${skills.length} 个未纳管新技能（只读检查）',
                      style: t.sans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: t.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              StatusPill(
                severity: skills.isEmpty
                    ? HealthSeverity.healthy
                    : HealthSeverity.warning,
                label: skills.isEmpty ? '全部已纳管' : '仅探测 · 转交 AI 处理',
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (skills.isEmpty)
            Text(
              '已扫描目录：${_scannedTargets.join(' · ')}',
              style: t.tabularMono(
                fontSize: 11,
                color: t.textMuted,
                height: 1.4,
              ),
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: skills.length > 2 ? 220 : 400,
              ),
              child: ListView.separated(
                shrinkWrap: true,
                physics: skills.length > 2
                    ? const AlwaysScrollableScrollPhysics()
                    : const NeverScrollableScrollPhysics(),
                itemCount: skills.length,
                separatorBuilder: (BuildContext _, int _) =>
                    const SizedBox(height: 8),
                itemBuilder: (BuildContext ctx, int index) {
                  final skill = skills[index];
                  return _UnmanagedSkillRow(
                    skill: skill,
                    homeDir: homeDir,
                    onOpenDirectory: () => onOpenDirectory(skill.path),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _UnmanagedSkillRow extends StatelessWidget {
  const _UnmanagedSkillRow({
    required this.skill,
    required this.homeDir,
    required this.onOpenDirectory,
  });

  final UnmanagedSkill skill;
  final String homeDir;
  final VoidCallback onOpenDirectory;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final kb = (skill.totalBytes / 1024).toStringAsFixed(1);
    final displayPath = abbreviateHomePath(skill.path, homeDir);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: t.bgCanvas,
        borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: LayoutBuilder(
        builder: (BuildContext ctx, BoxConstraints constraints) {
          final infoCol = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    skill.name,
                    style: t.tabularMono(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: t.textPrimary,
                    ),
                  ),
                  _TagChip(
                    label: skill.agentLabel,
                    bg: t.bgMuted,
                    fg: t.textSecondary,
                  ),
                  if (skill.conflictsWithCanonical)
                    const StatusPill(
                      severity: HealthSeverity.error,
                      label: 'SSOT 同名冲突',
                      compact: true,
                    ),
                  if (!skill.frontmatterValid)
                    const StatusPill(
                      severity: HealthSeverity.warning,
                      label: 'Frontmatter 异常',
                      compact: true,
                    ),
                  if (skill.hasScripts)
                    _TagChip(
                      label: '含脚本',
                      bg: t.accentTint,
                      fg: t.accentPrimary,
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Tooltip(
                message: skill.path,
                child: Text(
                  '来源: $displayPath · ${skill.fileCount} 文件 · $kb KB',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.tabularMono(
                    fontSize: 10.5,
                    color: t.textSecondary,
                  ),
                ),
              ),
              if (skill.description.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 3),
                Text(
                  skill.description.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.sans(
                    fontSize: 11,
                    color: t.textMuted,
                  ),
                ),
              ],
            ],
          );

          final openBtn = AppButton.secondary(
            label: '打开目录',
            icon: Icons.folder_open_outlined,
            compact: true,
            onPressed: onOpenDirectory,
          );

          if (constraints.maxWidth >= 460) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(child: infoCol),
                const SizedBox(width: 10),
                openBtn,
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              infoCol,
              const SizedBox(height: 8),
              openBtn,
            ],
          );
        },
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({
    required this.label,
    required this.bg,
    required this.fg,
  });

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: t.sans(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}
