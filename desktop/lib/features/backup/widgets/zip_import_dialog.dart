import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_toggle.dart';
import '../../../shared/widgets/confirm_dialog.dart';

class ZipImportSelection {
  const ZipImportSelection({
    required this.targetDir,
    required this.profileName,
    required this.setActive,
    this.bundleProfileSlug,
  });

  final String targetDir;
  final String profileName;
  final bool setActive;
  final String? bundleProfileSlug;
}

/// Modal dialog inspecting `.zip` archive contents (including multi-profile
/// bundle slug selection) and collecting target directory + activation option.
class ZipImportDialog extends StatefulWidget {
  const ZipImportDialog({
    required this.zipPath,
    required this.inspection,
    required this.defaultParentDir,
    super.key,
  });

  final String zipPath;
  final ArchiveInspectionResult inspection;
  final String defaultParentDir;

  static Future<ZipImportSelection?> show(
    BuildContext context, {
    required String zipPath,
    required ArchiveInspectionResult inspection,
    required String defaultParentDir,
  }) {
    return showDialog<ZipImportSelection>(
      context: context,
      builder: (BuildContext ctx) => ZipImportDialog(
        zipPath: zipPath,
        inspection: inspection,
        defaultParentDir: defaultParentDir,
      ),
    );
  }

  @override
  State<ZipImportDialog> createState() => _ZipImportDialogState();
}

class _ZipImportDialogState extends State<ZipImportDialog> {
  String? _selectedSlug;
  late TextEditingController _nameController;
  late TextEditingController _dirController;
  bool _setActive = false;

  @override
  void initState() {
    super.initState();
    final profiles = widget.inspection.profiles;
    if (widget.inspection.isMultiProfile && profiles.isNotEmpty) {
      _selectedSlug = profiles.first.slug;
    }
    final suggestedName = _selectedSlug ??
        p.basenameWithoutExtension(widget.zipPath).replaceAll(' ', '-');
    _nameController = TextEditingController(text: suggestedName);
    _dirController = TextEditingController(
      text: p.join(widget.defaultParentDir, suggestedName),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _dirController.dispose();
    super.dispose();
  }

  void _onSelectSlug(String slug) {
    setState(() {
      _selectedSlug = slug;
      _nameController.text = slug;
      _dirController.text = p.join(widget.defaultParentDir, slug);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final kb = (widget.inspection.totalUncompressedBytes / 1024).toStringAsFixed(1);

    return ModalDialogShell(
      title: '从 .zip 配置包导入',
      subtitle:
          '${p.basename(widget.zipPath)} · ${widget.inspection.entryCount} 条目 · $kb KB',
      maxWidth: 480,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (widget.inspection.isMultiProfile &&
              widget.inspection.profiles.isNotEmpty) ...<Widget>[
            Text(
              '选择包内配置套',
              style: t.sans(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: t.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            for (final entry in widget.inspection.profiles) ...<Widget>[
              InkWell(
                onTap: () => _onSelectSlug(entry.slug),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: _selectedSlug == entry.slug
                        ? t.accentTint
                        : t.bgCanvas,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _selectedSlug == entry.slug
                          ? t.accentPrimary
                          : t.borderSubtle,
                    ),
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        _selectedSlug == entry.slug
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: 15,
                        color: _selectedSlug == entry.slug
                            ? t.accentPrimary
                            : t.textMuted,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${entry.name} (${entry.slug})',
                          style: t.sans(fontSize: 12, color: t.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 5),
            ],
            const SizedBox(height: 8),
          ],
          Text(
            '新配置套名称',
            style: t.sans(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: t.textSecondary,
            ),
          ),
          const SizedBox(height: 5),
          TextField(
            controller: _nameController,
            style: t.tabularMono(fontSize: 12, color: t.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: t.bgCanvas,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 9,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(7),
                borderSide: BorderSide(color: t.borderSubtle),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '目标释放目录（必须尚不存在）',
            style: t.sans(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: t.textSecondary,
            ),
          ),
          const SizedBox(height: 5),
          TextField(
            controller: _dirController,
            style: t.tabularMono(fontSize: 12, color: t.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: t.bgCanvas,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 9,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(7),
                borderSide: BorderSide(color: t.borderSubtle),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '导入后立即切换为当前生效配置套并同步',
                  style: t.sans(fontSize: 11.5, color: t.textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              AppToggle(
                value: _setActive,
                semanticLabel: '导入后立即激活并同步',
                onChanged: (bool next) => setState(() => _setActive = next),
              ),
            ],
          ),
        ],
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          AppButton.secondary(
            label: '取消',
            onPressed: () => Navigator.of(context).pop(),
          ),
          AppButton.primary(
            label: '导入配置套',
            icon: Icons.unarchive_outlined,
            onPressed: () {
              final target = _dirController.text.trim();
              final name = _nameController.text.trim();
              if (target.isEmpty || name.isEmpty) return;
              Navigator.of(context).pop(
                ZipImportSelection(
                  targetDir: target,
                  profileName: name,
                  setActive: _setActive,
                  bundleProfileSlug: _selectedSlug,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
