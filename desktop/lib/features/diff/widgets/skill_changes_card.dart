import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../app/providers/skill_change_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/watcher/skill_directory_change.dart';
import '../../../shared/services/home_path_display.dart';

class SkillChangesCard extends StatelessWidget {
  const SkillChangesCard({
    required this.inbox,
    required this.homeDir,
    required this.onOpen,
    required this.onHandled,
    super.key,
  });

  final SkillChangeInboxState inbox;
  final String homeDir;
  final ValueChanged<String> onOpen;
  final ValueChanged<String> onHandled;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final focus = inbox.focusedPath;
    final ordered = [
      ...inbox.changes.where((change) => change.path == focus),
      ...inbox.changes.where((change) => change.path != focus),
    ];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: t.bgSurface,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(color: t.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '待处理的技能变更（${ordered.length}）',
            style: t.sans(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: t.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          for (final change in ordered)
            _row(context, change, change.path == focus),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    SkillDirectoryChange change,
    bool selected,
  ) {
    final t = context.tokens;
    final directory = Directory(change.path).existsSync()
        ? change.path
        : p.dirname(change.path);
    return ListTile(
      key: ValueKey(change.path),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      dense: true,
      selected: selected,
      title: Text(
        change.name,
        style: t.sans(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: t.textPrimary,
        ),
      ),
      subtitle: Text(
        '${change.label} · ${abbreviateHomePath(change.path, homeDir)}',
        style: t.tabularMono(
          fontSize: 11,
          color: t.textMuted,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '查看所在目录',
            icon: const Icon(Icons.folder_open_outlined, size: 16),
            onPressed: Directory(directory).existsSync()
                ? () => onOpen(directory)
                : null,
          ),
          IconButton(
            tooltip: '标为已处理',
            icon: const Icon(Icons.check_circle_outline, size: 16),
            onPressed: () => onHandled(change.path),
          ),
        ],
      ),
    );
  }
}
