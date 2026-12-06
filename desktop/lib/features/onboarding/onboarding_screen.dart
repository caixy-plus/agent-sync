import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app/providers/core_providers.dart';
import '../../app/providers/workspace_providers.dart';
import '../../app/theme/app_theme.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_toggle.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/error_banner.dart';
import 'widgets/template_choice_card.dart';

/// First-run / missing-config onboarding screen matching `.pen`
/// `08b-Onboarding-Empty` (`i4Rtj`).
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  TemplateKind _selectedTemplate = TemplateKind.standard;
  bool _initGit = false;
  late TextEditingController _dirController;
  bool _dirInitialized = false;

  @override
  void initState() {
    super.initState();
    _dirController = TextEditingController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_dirInitialized) {
      final env = ref.read(envContextProvider);
      _dirController.text = env.defaultAgentsDir;
      _dirInitialized = true;
    }
  }

  @override
  void dispose() {
    _dirController.dispose();
    super.dispose();
  }

  Future<void> _pickOrEditDirectory() async {
    final picker = ref.read(nativeFilePickerProvider);
    final picked = await picker.pickDirectory(
      initialDirectory: _dirController.text.trim(),
      prompt: '选择 agent-sync 目标配置目录',
    );
    if (!mounted) return;
    if (picked != null && picked.trim().isNotEmpty) {
      setState(() => _dirController.text = picked.trim());
      return;
    }

    // Fallback inline path edit dialog if native picker is unavailable or cancelled.
    final edited = await _showPathEditDialog(
      title: '设置目标配置目录',
      label: '配置目录路径',
      initialValue: _dirController.text.trim(),
    );
    if (edited != null && edited.trim().isNotEmpty && mounted) {
      setState(() => _dirController.text = edited.trim());
    }
  }

  Future<void> _handleImportZip() async {
    final picker = ref.read(nativeFilePickerProvider);
    var zipPath = await picker.pickZipFile(
      initialDirectory: ref.read(envContextProvider).homeDir,
      prompt: '选择要导入的 .zip 配置包',
    );
    if (!mounted) return;

    zipPath ??= await _showPathEditDialog(
      title: '从已有 .zip 配置包导入',
      label: '.zip 文件路径',
      initialValue: '',
      hintText: '/path/to/agent-sync-backup.zip',
    );
    if (!mounted || zipPath == null || zipPath.trim().isEmpty) return;

    final exporter = ref.read(localArchiveExporterProvider);
    ArchiveInspectionResult inspection;
    try {
      inspection = await exporter.inspectArchive(zipPath.trim());
    } catch (err) {
      if (!mounted) return;
      await ConfirmDialog.show(
        context,
        title: '无法解析 .zip 配置包',
        message: err.toString(),
        confirmLabel: '知道了',
      );
      return;
    }
    if (!mounted) return;

    String? selectedBundleSlug;
    var suggestedName = p.basenameWithoutExtension(zipPath.trim());
    if (inspection.isMultiProfile && inspection.profiles.isNotEmpty) {
      selectedBundleSlug = await _pickBundleProfileSlug(inspection.profiles);
      if (!mounted || selectedBundleSlug == null) return;
      suggestedName = selectedBundleSlug;
    }

    final defaultTarget = _dirController.text.trim();
    final importOptions = await _showImportOptionsDialog(
      zipPath: zipPath.trim(),
      initialTargetDir: defaultTarget,
      initialProfileName: suggestedName,
    );
    if (!mounted || importOptions == null) return;

    await ref.read(workspaceControllerProvider.notifier).importFromZip(
          zipPath: zipPath.trim(),
          targetDir: importOptions.targetDir,
          profileName: importOptions.profileName,
          bundleProfileSlug: selectedBundleSlug,
        );
  }

  Future<String?> _showPathEditDialog({
    required String title,
    required String label,
    required String initialValue,
    String? hintText,
  }) {
    return showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => _PathEditDialog(
        title: title,
        label: label,
        initialValue: initialValue,
        hintText: hintText,
      ),
    );
  }

  Future<String?> _pickBundleProfileSlug(
    List<ArchiveBundleProfileEntry> profiles,
  ) async {
    var selected = profiles.first.slug;
    return showDialog<String>(
      context: context,
      builder: (BuildContext ctx) {
        final t = ctx.tokens;
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setLocalState) {
            return ModalDialogShell(
              title: '选择要导入的配置套',
              subtitle: '检测到多配置套导出包，请选择一个配置套导入为当前生效目录。',
              maxWidth: 420,
              body: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  for (final entry in profiles) ...<Widget>[
                    InkWell(
                      onTap: () => setLocalState(() => selected = entry.slug),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: selected == entry.slug
                              ? t.accentTint
                              : t.bgCanvas,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: selected == entry.slug
                                ? t.accentPrimary
                                : t.borderSubtle,
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              selected == entry.slug
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_off,
                              size: 16,
                              color: selected == entry.slug
                                  ? t.accentPrimary
                                  : t.textMuted,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${entry.name} (${entry.slug})',
                                style: t.sans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                ],
              ),
              footer: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: <Widget>[
                  AppButton.secondary(
                    label: '取消',
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                  AppButton.primary(
                    label: '下一步',
                    onPressed: () => Navigator.of(ctx).pop(selected),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<({String targetDir, String profileName})?> _showImportOptionsDialog({
    required String zipPath,
    required String initialTargetDir,
    required String initialProfileName,
  }) {
    return showDialog<({String targetDir, String profileName})>(
      context: context,
      builder: (BuildContext ctx) => _ImportOptionsDialog(
        zipPath: zipPath,
        initialTargetDir: initialTargetDir,
        initialProfileName: initialProfileName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final snapshot = ref.watch(workspaceControllerProvider);

    return Scaffold(
      backgroundColor: t.bgCanvas,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 660),
            child: Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: t.bgSurface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: t.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  // Header
                  Center(
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: t.accentPrimary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.sync,
                        size: 22,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Text(
                      'agent-sync',
                      style: t.tabularMono(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: t.accentPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '欢迎使用 agent-sync',
                    textAlign: TextAlign.center,
                    style: t.sans(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: t.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '选择初始模板，同步到六个智能体。MiniMax Code 接收技能与自定义 Agent。',
                    textAlign: TextAlign.center,
                    style: t.sans(
                      fontSize: 13,
                      color: t.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Template Choices
                  LayoutBuilder(
                    builder: (BuildContext ctx, BoxConstraints constraints) {
                      final standardCard = TemplateChoiceCard(
                        title: 'standard（标准工程模板）',
                        badgeLabel: '推荐',
                        recommended: true,
                        description:
                            '包含 14 项通用工程技能、3 条核心规则、3 个只读审计 Subagent',
                        selected: _selectedTemplate == TemplateKind.standard,
                        onTap: () => setState(
                          () => _selectedTemplate = TemplateKind.standard,
                        ),
                      );
                      final minimalCard = TemplateChoiceCard(
                        title: 'minimal（极简模板）',
                        badgeLabel: '轻量',
                        description: '仅包含全局指令骨架与基础工具熔断规则，零多余技能，适合完全自定义配置',
                        selected: _selectedTemplate == TemplateKind.minimal,
                        onTap: () => setState(
                          () => _selectedTemplate = TemplateKind.minimal,
                        ),
                      );

                      if (constraints.maxWidth >= 480) {
                        return IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Expanded(child: standardCard),
                              const SizedBox(width: 12),
                              Expanded(child: minimalCard),
                            ],
                          ),
                        );
                      }
                      return Column(
                        children: <Widget>[
                          standardCard,
                          const SizedBox(height: 12),
                          minimalCard,
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),

                  // Target Dir Row
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: t.bgCanvas,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: t.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    '目标配置目录',
                                    style: t.sans(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: t.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '默认读取 AGENTS_DIR，可自由修改或浏览选择目录',
                                    style: t.sans(
                                      fontSize: 11,
                                      color: t.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            AppButton.secondary(
                              label: '更改目录...',
                              icon: Icons.folder_open_outlined,
                              compact: true,
                              onPressed: snapshot.isSyncing
                                  ? null
                                  : _pickOrEditDirectory,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _dirController,
                          enabled: !snapshot.isSyncing,
                          style: t.tabularMono(
                            fontSize: 11,
                            color: t.textPrimary,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: true,
                            fillColor: t.bgSurface,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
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
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Optional Git Row
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: t.bgCanvas,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: t.borderSubtle),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '同时初始化本地 Git（可选）',
                                style: t.sans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: t.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '不绑定远端也能完整使用同步与本地 .zip 导出，后续可随时在「备份与导出」开启',
                                style: t.sans(
                                  fontSize: 11,
                                  color: t.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        AppToggle(
                          value: _initGit,
                          semanticLabel: '同时初始化本地 Git',
                          onChanged: snapshot.isSyncing
                              ? null
                              : (bool next) => setState(() => _initGit = next),
                        ),
                      ],
                    ),
                  ),

                  if (snapshot.errorMessage != null) ...<Widget>[
                    const SizedBox(height: 14),
                    ErrorBanner(
                      title: snapshot.errorTitle ?? '初始化失败',
                      message: snapshot.errorMessage!,
                      commandSnippet: snapshot.errorCommand,
                      onDismiss: () => ref
                          .read(workspaceControllerProvider.notifier)
                          .dismissError(),
                    ),
                  ],

                  const SizedBox(height: 18),

                  // Footer
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 10,
                    children: <Widget>[
                      InkWell(
                        onTap: snapshot.isSyncing ? null : _handleImportZip,
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.archive_outlined,
                                size: 14,
                                color: t.accentPrimary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '或从已有 .zip 配置包导入...',
                                style: t.sans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: t.accentPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      AppButton.primary(
                        label: '初始化并一键同步 ${AgentKind.values.length} 个智能体',
                        icon: Icons.rocket_launch_outlined,
                        isLoading: snapshot.isSyncing,
                        onPressed: () async {
                          await ref
                              .read(workspaceControllerProvider.notifier)
                              .initializeFromTemplate(
                                template: _selectedTemplate,
                                targetDir: _dirController.text,
                                initGit: _initGit,
                              );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PathEditDialog extends StatefulWidget {
  const _PathEditDialog({
    required this.title,
    required this.label,
    required this.initialValue,
    this.hintText,
  });

  final String title;
  final String label;
  final String initialValue;
  final String? hintText;

  @override
  State<_PathEditDialog> createState() => _PathEditDialogState();
}

class _PathEditDialogState extends State<_PathEditDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ModalDialogShell(
      title: widget.title,
      maxWidth: 440,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            widget.label,
            style: t.sans(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: t.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _ctrl,
            style: t.tabularMono(fontSize: 12, color: t.textPrimary),
            decoration: InputDecoration(
              hintText: widget.hintText,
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
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(7),
                borderSide: BorderSide(color: t.borderSubtle),
              ),
            ),
          ),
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
            label: '确认',
            onPressed: () => Navigator.of(context).pop(_ctrl.text),
          ),
        ],
      ),
    );
  }
}

class _ImportOptionsDialog extends StatefulWidget {
  const _ImportOptionsDialog({
    required this.zipPath,
    required this.initialTargetDir,
    required this.initialProfileName,
  });

  final String zipPath;
  final String initialTargetDir;
  final String initialProfileName;

  @override
  State<_ImportOptionsDialog> createState() => _ImportOptionsDialogState();
}

class _ImportOptionsDialogState extends State<_ImportOptionsDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _dirCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialProfileName);
    _dirCtrl = TextEditingController(text: widget.initialTargetDir);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _dirCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ModalDialogShell(
      title: '导入 .zip 配置包',
      subtitle: p.basename(widget.zipPath),
      maxWidth: 460,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '配置套名称',
            style: t.sans(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: t.textSecondary,
            ),
          ),
          const SizedBox(height: 5),
          TextField(
            controller: _nameCtrl,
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
          Text(
            '目标释放目录（必须尚不存在）',
            style: t.sans(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: t.textSecondary,
            ),
          ),
          const SizedBox(height: 5),
          TextField(
            controller: _dirCtrl,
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
            label: '导入并同步',
            icon: Icons.archive_outlined,
            onPressed: () => Navigator.of(context).pop((
              targetDir: _dirCtrl.text.trim(),
              profileName: _nameCtrl.text.trim(),
            )),
          ),
        ],
      ),
    );
  }
}
