import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/app_toggle.dart';
import '../../../shared/widgets/confirm_dialog.dart';

class AddExistingProfileDialog extends StatefulWidget {
  const AddExistingProfileDialog({
    required this.initialPath,
    required this.homeDir,
    required this.onPickDirectory,
    required this.onRegister,
    super.key,
  });

  final String initialPath;
  final String homeDir;
  final Future<String?> Function(String path) onPickDirectory;
  final Future<void> Function(String name, String path) onRegister;

  @override
  State<AddExistingProfileDialog> createState() =>
      _AddExistingProfileDialogState();
}

class _AddExistingProfileDialogState extends State<AddExistingProfileDialog> {
  late final _path = TextEditingController(text: widget.initialPath);
  final _name = TextEditingController();
  bool _isAdding = false;
  String? _error;

  String get _enteredPath {
    final value = _path.text.trim();
    return value.startsWith('~/') || value.startsWith('~\\')
        ? p.join(widget.homeDir, value.substring(2))
        : value;
  }

  @override
  void dispose() {
    _path.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _register() async {
    if (_isAdding) return;
    final path = _enteredPath;
    if (!p.isAbsolute(path)) {
      setState(() => _error = '请输入绝对路径或浏览选择目录。');
      return;
    }
    final name = _name.text.trim();
    final normalizedPath = p.normalize(path);
    setState(() {
      _isAdding = true;
      _error = null;
    });
    try {
      await widget.onRegister(
        name.isEmpty ? p.basename(normalizedPath) : name,
        normalizedPath,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isAdding = false;
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return PopScope(
      canPop: !_isAdding,
      child: ModalDialogShell(
        title: '添加现有配置目录',
        subtitle: '选择包含 global/instructions.md 的目录。添加后可在列表中切换并同步。',
        onClose: () {
          if (!_isAdding) Navigator.of(context).pop();
        },
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: _ModalField(
                    label: '配置目录',
                    controller: _path,
                    hintText: '输入目录路径',
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                AppButton.secondary(
                  label: '浏览…',
                  onPressed: _isAdding
                      ? null
                      : () async {
                          final path = _enteredPath;
                          final picked = await widget.onPickDirectory(
                            p.isAbsolute(path) ? path : widget.homeDir,
                          );
                          if (mounted && picked != null) _path.text = picked;
                        },
                ),
              ],
            ),
            const SizedBox(height: AppMetrics.spaceMd),
            _ModalField(
              label: '配置套名称（可选）',
              controller: _name,
              hintText: '留空则使用目录名',
            ),
            if (_error != null) ...[
              const SizedBox(height: AppMetrics.spaceMd),
              Text(
                _error!,
                style: t.sans(
                  fontSize: AppMetrics.fontBody,
                  color: t.statusError,
                ),
              ),
            ],
          ],
        ),
        footer: Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          children: [
            AppButton.secondary(
              label: '取消',
              onPressed: _isAdding ? null : () => Navigator.of(context).pop(),
            ),
            AppButton.primary(
              label: '添加目录',
              isLoading: _isAdding,
              onPressed: _register,
            ),
          ],
        ),
      ),
    );
  }
}

enum NewProfileSourceMode { fromTemplate, cloneExisting }

class NewProfileModalResult {
  const NewProfileModalResult({
    required this.mode,
    required this.name,
    required this.initGit,
    required this.setActive,
    this.template,
    this.sourceProfileId,
    this.targetPath,
    this.notes,
  });

  final NewProfileSourceMode mode;
  final String name;
  final String? targetPath;
  final bool initGit;
  final bool setActive;
  final ProfileTemplate? template;
  final String? sourceProfileId;
  final String? notes;
}

/// Modal 1 & 2 (`DK4RJ`): New Profile from Template OR Clone Existing Profile.
class NewOrCloneProfileDialog extends StatefulWidget {
  const NewOrCloneProfileDialog({
    required this.initialMode,
    required this.templates,
    required this.profiles,
    required this.onPickDirectory,
    this.initialTemplateId,
    this.initialSourceProfileId,
    super.key,
  });

  final NewProfileSourceMode initialMode;
  final List<ProfileTemplate> templates;
  final List<AgentProfile> profiles;
  final Future<String?> Function(String? current) onPickDirectory;
  final String? initialTemplateId;
  final String? initialSourceProfileId;

  static Future<NewProfileModalResult?> show(
    BuildContext context, {
    NewProfileSourceMode initialMode = NewProfileSourceMode.fromTemplate,
    required List<ProfileTemplate> templates,
    required List<AgentProfile> profiles,
    required Future<String?> Function(String? current) onPickDirectory,
    String? initialTemplateId,
    String? initialSourceProfileId,
  }) {
    return showDialog<NewProfileModalResult>(
      context: context,
      builder: (BuildContext ctx) => NewOrCloneProfileDialog(
        initialMode: initialMode,
        templates: templates,
        profiles: profiles,
        onPickDirectory: onPickDirectory,
        initialTemplateId: initialTemplateId,
        initialSourceProfileId: initialSourceProfileId,
      ),
    );
  }

  @override
  State<NewOrCloneProfileDialog> createState() =>
      _NewOrCloneProfileDialogState();
}

class _NewOrCloneProfileDialogState extends State<NewOrCloneProfileDialog> {
  late NewProfileSourceMode _mode;
  late String _selectedTemplateId;
  late String _selectedSourceId;
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _pathController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  bool _initGit = true;
  bool _setActive = true;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _selectedTemplateId =
        widget.initialTemplateId ??
        (widget.templates.isNotEmpty ? widget.templates.first.id : 'standard');
    _selectedSourceId =
        widget.initialSourceProfileId ??
        (widget.profiles.isNotEmpty ? widget.profiles.first.id : '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _pathController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final selectedTemplate = widget.templates
        .cast<ProfileTemplate?>()
        .firstWhere(
          (ProfileTemplate? tmpl) => tmpl?.id == _selectedTemplateId,
          orElse: () =>
              widget.templates.isNotEmpty ? widget.templates.first : null,
        );

    return ModalDialogShell(
      title: '新建 / 克隆配置套',
      maxWidth: 460,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // Source Switcher (`v4xpHi`)
          Row(
            children: <Widget>[
              Expanded(
                child: _SourceChip(
                  label: '基于模板 (standard / minimal)',
                  selected: _mode == NewProfileSourceMode.fromTemplate,
                  onTap: () =>
                      setState(() => _mode = NewProfileSourceMode.fromTemplate),
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: _SourceChip(
                  label: '克隆现有配置套',
                  selected: _mode == NewProfileSourceMode.cloneExisting,
                  onTap: widget.profiles.isEmpty
                      ? null
                      : () => setState(
                          () => _mode = NewProfileSourceMode.cloneExisting,
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),

          if (_mode == NewProfileSourceMode.fromTemplate) ...<Widget>[
            Text(
              '选择模板',
              style: t.sans(
                fontSize: AppMetrics.fontCaption,
                fontWeight: FontWeight.w500,
                color: t.textSecondary,
              ),
            ),
            const SizedBox(height: 5),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final tmpl in widget.templates)
                  _SelectableOptionChip(
                    label: tmpl.name,
                    selected: tmpl.id == selectedTemplate?.id,
                    onTap: () => setState(() => _selectedTemplateId = tmpl.id),
                  ),
              ],
            ),
          ] else ...<Widget>[
            Text(
              '选择源配置套',
              style: t.sans(
                fontSize: AppMetrics.fontCaption,
                fontWeight: FontWeight.w500,
                color: t.textSecondary,
              ),
            ),
            const SizedBox(height: 5),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final p in widget.profiles)
                  _SelectableOptionChip(
                    label: p.name,
                    selected: p.id == _selectedSourceId,
                    onTap: () => setState(() => _selectedSourceId = p.id),
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppMetrics.spaceMd),

          _ModalField(
            label: '配置套名称',
            controller: _nameController,
            hintText: '例如：work-project',
          ),
          const SizedBox(height: AppMetrics.spaceMd),

          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: _ModalField(
                  label: '目录路径（留空则自动存入应用托管目录）',
                  controller: _pathController,
                  hintText: '可选自定义目录路径...',
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              AppButton.secondary(
                label: '浏览...',
                compact: true,
                onPressed: () async {
                  final picked = await widget.onPickDirectory(
                    _pathController.text.trim().isEmpty
                        ? null
                        : _pathController.text.trim(),
                  );
                  if (picked != null && picked.isNotEmpty && mounted) {
                    setState(() => _pathController.text = picked);
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),

          _ModalField(
            label: '备注说明（可选）',
            controller: _notesController,
            hintText: '记录适用仓库或场景...',
          ),
          const SizedBox(height: AppMetrics.spaceMd),

          if (_mode == NewProfileSourceMode.fromTemplate) ...<Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '同时初始化本地 Git 仓库',
                    style: t.sans(
                      fontSize: AppMetrics.fontBody,
                      color: t.textPrimary,
                    ),
                  ),
                ),
                AppToggle(
                  value: _initGit,
                  onChanged: (bool v) => setState(() => _initGit = v),
                ),
              ],
            ),
            const SizedBox(height: AppMetrics.spaceSm),
          ],

          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '创建后立即设为当前生效并同步',
                  style: t.sans(
                    fontSize: AppMetrics.fontBody,
                    color: t.textPrimary,
                  ),
                ),
              ),
              AppToggle(
                value: _setActive,
                onChanged: (bool v) => setState(() => _setActive = v),
              ),
            ],
          ),

          if (_validationError != null) ...<Widget>[
            const SizedBox(height: AppMetrics.spaceMd),
            Text(
              _validationError!,
              style: t.sans(
                fontSize: AppMetrics.fontCaption,
                color: t.statusError,
              ),
            ),
          ],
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
            label: _setActive ? '创建并立即同步' : '创建配置套',
            icon: Icons.add,
            onPressed: () {
              final name = _nameController.text.trim();
              if (name.isEmpty) {
                setState(() => _validationError = '请输入配置套名称');
                return;
              }
              Navigator.of(context).pop(
                NewProfileModalResult(
                  mode: _mode,
                  name: name,
                  targetPath: _pathController.text.trim().isEmpty
                      ? null
                      : _pathController.text.trim(),
                  initGit: _initGit,
                  setActive: _setActive,
                  template: selectedTemplate,
                  sourceProfileId: _selectedSourceId,
                  notes: _notesController.text.trim(),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Modal 3 (`oypgZ`): Edit Profile name & notes.
class EditProfileDialog extends StatefulWidget {
  const EditProfileDialog({
    required this.profile,
    required this.onOpenFolder,
    super.key,
  });

  final AgentProfile profile;
  final VoidCallback onOpenFolder;

  static Future<({String name, String notes})?> show(
    BuildContext context, {
    required AgentProfile profile,
    required VoidCallback onOpenFolder,
  }) {
    return showDialog<({String name, String notes})>(
      context: context,
      builder: (BuildContext ctx) =>
          EditProfileDialog(profile: profile, onOpenFolder: onOpenFolder),
    );
  }

  @override
  State<EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<EditProfileDialog> {
  late TextEditingController _nameController;
  late TextEditingController _notesController;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.profile.name);
    _notesController = TextEditingController(text: widget.profile.notes ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ModalDialogShell(
      title: '编辑配置套',
      maxWidth: 440,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _ModalField(label: '显示名称', controller: _nameController),
          const SizedBox(height: AppMetrics.spaceMd),
          Text(
            '配置目录路径',
            style: t.sans(
              fontSize: AppMetrics.fontCaption,
              fontWeight: FontWeight.w500,
              color: t.textSecondary,
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: t.bgCanvas,
                    borderRadius: BorderRadius.circular(
                      AppMetrics.controlRadius,
                    ),
                    border: Border.all(color: t.borderSubtle),
                  ),
                  child: Text(
                    widget.profile.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.tabularMono(
                      fontSize: AppMetrics.fontCaption,
                      color: t.textMuted,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              AppButton.secondary(
                label: '打开目录',
                compact: true,
                onPressed: widget.onOpenFolder,
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          _ModalField(
            label: '备注说明',
            controller: _notesController,
            hintText: '可选备注...',
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              _error!,
              style: t.sans(
                fontSize: AppMetrics.fontCaption,
                color: t.statusError,
              ),
            ),
          ],
        ],
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        children: <Widget>[
          AppButton.secondary(
            label: '取消',
            onPressed: () => Navigator.of(context).pop(),
          ),
          AppButton.primary(
            label: '保存更改',
            icon: Icons.check,
            onPressed: () {
              final name = _nameController.text.trim();
              if (name.isEmpty) {
                setState(() => _error = '显示名称不能为空');
                return;
              }
              Navigator.of(
                context,
              ).pop((name: name, notes: _notesController.text.trim()));
            },
          ),
        ],
      ),
    );
  }
}

/// Modal 5 (`N1kYP`): Save active profile as a custom reusable template.
class SaveAsTemplateDialog extends StatefulWidget {
  const SaveAsTemplateDialog({required this.sourceProfileName, super.key});

  final String sourceProfileName;

  static Future<({String name, String description, bool overwrite})?> show(
    BuildContext context, {
    required String sourceProfileName,
  }) {
    return showDialog<({String name, String description, bool overwrite})>(
      context: context,
      builder: (BuildContext ctx) =>
          SaveAsTemplateDialog(sourceProfileName: sourceProfileName),
    );
  }

  @override
  State<SaveAsTemplateDialog> createState() => _SaveAsTemplateDialogState();
}

class _SaveAsTemplateDialogState extends State<SaveAsTemplateDialog> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _descController = TextEditingController();
  bool _overwrite = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ModalDialogShell(
      title: '保存当前为自定义模板',
      subtitle: '源配置套: ${widget.sourceProfileName}',
      maxWidth: 440,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _ModalField(
            label: '模板名称',
            controller: _nameController,
            hintText: '例如：team-flutter-preset',
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          _ModalField(
            label: '模板描述',
            controller: _descController,
            hintText: '描述包含的规则、技能与适用项目...',
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '若同名模板已存在则覆盖',
                  style: t.sans(
                    fontSize: AppMetrics.fontBody,
                    color: t.textPrimary,
                  ),
                ),
              ),
              AppToggle(
                value: _overwrite,
                onChanged: (bool v) => setState(() => _overwrite = v),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: t.accentTint,
              borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
            ),
            child: Row(
              children: <Widget>[
                Icon(Icons.info_outline, size: 13, color: t.accentPrimary),
                const SizedBox(width: AppMetrics.spaceSm),
                Expanded(
                  child: Text(
                    '自动排除 .generated/、.git/ 与 sync.lock',
                    style: t.sans(
                      fontSize: AppMetrics.fontCaption,
                      color: t.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              _error!,
              style: t.sans(
                fontSize: AppMetrics.fontCaption,
                color: t.statusError,
              ),
            ),
          ],
        ],
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        children: <Widget>[
          AppButton.secondary(
            label: '取消',
            onPressed: () => Navigator.of(context).pop(),
          ),
          AppButton.primary(
            label: '保存模板',
            icon: Icons.bookmark_add_outlined,
            onPressed: () {
              final name = _nameController.text.trim();
              if (name.isEmpty) {
                setState(() => _error = '请输入模板名称');
                return;
              }
              Navigator.of(context).pop((
                name: name,
                description: _descController.text.trim(),
                overwrite: _overwrite,
              ));
            },
          ),
        ],
      ),
    );
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? t.accentTint : t.bgCanvas,
          borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
          border: Border.all(
            color: selected ? t.accentPrimary : t.borderSubtle,
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.sans(
            fontSize: AppMetrics.fontCaption,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: onTap == null
                ? t.textMuted
                : (selected ? t.accentPrimary : t.textSecondary),
          ),
        ),
      ),
    );
  }
}

class _SelectableOptionChip extends StatelessWidget {
  const _SelectableOptionChip({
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
      borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? t.accentTint : t.bgCanvas,
          borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
          border: Border.all(
            color: selected ? t.accentPrimary : t.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: t.sans(
            fontSize: AppMetrics.fontCaption,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? t.accentPrimary : t.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _ModalField extends StatelessWidget {
  const _ModalField({
    required this.label,
    required this.controller,
    this.hintText,
  });

  final String label;
  final TextEditingController controller;
  final String? hintText;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: t.sans(
            fontSize: AppMetrics.fontCaption,
            fontWeight: FontWeight.w500,
            color: t.textSecondary,
          ),
        ),
        const SizedBox(height: 5),
        AppTextField(controller: controller, hintText: hintText, mono: true),
      ],
    );
  }
}
