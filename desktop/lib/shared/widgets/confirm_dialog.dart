import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import 'app_button.dart';

/// Shared responsive dialog frame matching `.pen` `02b-Profiles-Modals`.
class ModalDialogShell extends StatelessWidget {
  const ModalDialogShell({
    required this.title,
    required this.body,
    required this.footer,
    this.maxWidth = 460,
    this.subtitle,
    this.onClose,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget body;
  final Widget footer;
  final double maxWidth;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final viewportHeight = MediaQuery.sizeOf(context).height;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth,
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
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          title,
                          style: t.sans(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: t.textPrimary,
                          ),
                        ),
                        if (subtitle != null &&
                            subtitle!.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 3),
                          Text(
                            subtitle!,
                            style: t.sans(
                              fontSize: 11,
                              color: t.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: onClose ?? () => Navigator.of(context).pop(),
                    borderRadius: BorderRadius.circular(AppMetrics.chipRadius),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.close,
                        size: 15,
                        color: t.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(
                  child: body,
                ),
              ),
              const SizedBox(height: 16),
              footer,
            ],
          ),
        ),
      ),
    );
  }
}

/// Standard confirmation dialog (`取消` + confirm CTA).
class ConfirmDialog extends StatelessWidget {
  const ConfirmDialog({
    required this.title,
    required this.message,
    this.confirmLabel = '确认',
    this.cancelLabel = '取消',
    this.isDestructive = false,
    this.callout,
    this.extraBody,
    super.key,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final String cancelLabel;
  final bool isDestructive;
  final String? callout;
  final Widget? extraBody;

  static Future<bool> show(
    BuildContext context, {
    required String title,
    required String message,
    String confirmLabel = '确认',
    String cancelLabel = '取消',
    bool isDestructive = false,
    String? callout,
    Widget? extraBody,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => ConfirmDialog(
        title: title,
        message: message,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        isDestructive: isDestructive,
        callout: callout,
        extraBody: extraBody,
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ModalDialogShell(
      title: title,
      maxWidth: 420,
      onClose: () => Navigator.of(context).pop(false),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            message,
            style: t.sans(
              fontSize: 12,
              color: t.textSecondary,
              height: 1.5,
            ),
          ),
          if (callout != null && callout!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: isDestructive ? t.statusErrorTint : t.statusWarningTint,
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                border: Border.all(
                  color: isDestructive ? t.statusError : t.statusWarning,
                ),
              ),
              child: Text(
                callout!,
                style: t.tabularMono(
                  fontSize: 11,
                  color: t.textPrimary,
                ),
              ),
            ),
          ],
          if (extraBody != null) ...<Widget>[
            const SizedBox(height: 10),
            extraBody!,
          ],
        ],
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          AppButton.secondary(
            label: cancelLabel,
            onPressed: () => Navigator.of(context).pop(false),
          ),
          if (isDestructive)
            AppButton.destructive(
              label: confirmLabel,
              solid: true,
              onPressed: () => Navigator.of(context).pop(true),
            )
          else
            AppButton.primary(
              label: confirmLabel,
              onPressed: () => Navigator.of(context).pop(true),
            ),
        ],
      ),
    );
  }
}

enum UnsavedChangesAction {
  saveAndSync,
  discard,
  cancel,
}

/// 3-action guard dialog shown when leaving or switching profile with dirty
/// Skills exclusion matrix edits.
class UnsavedChangesDialog extends StatelessWidget {
  const UnsavedChangesDialog({
    required this.dirtyCount,
    super.key,
  });

  final int dirtyCount;

  static Future<UnsavedChangesAction> show(
    BuildContext context, {
    required int dirtyCount,
  }) async {
    final result = await showDialog<UnsavedChangesAction>(
      context: context,
      builder: (BuildContext ctx) =>
          UnsavedChangesDialog(dirtyCount: dirtyCount),
    );
    return result ?? UnsavedChangesAction.cancel;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ModalDialogShell(
      title: '有未同步的 Skills 排除修改',
      maxWidth: 440,
      onClose: () => Navigator.of(context).pop(UnsavedChangesAction.cancel),
      body: Text(
        '当前 Skills 排除矩阵有 $dirtyCount 项修改尚未写入 skills-exclude.md 并同步到各智能体。请选择如何处理这些未保存修改：',
        style: t.sans(
          fontSize: 12,
          color: t.textSecondary,
          height: 1.5,
        ),
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          AppButton.secondary(
            label: '取消',
            onPressed: () =>
                Navigator.of(context).pop(UnsavedChangesAction.cancel),
          ),
          AppButton.destructive(
            label: '放弃修改',
            onPressed: () =>
                Navigator.of(context).pop(UnsavedChangesAction.discard),
          ),
          AppButton.primary(
            label: '保存并同步',
            icon: Icons.check,
            onPressed: () =>
                Navigator.of(context).pop(UnsavedChangesAction.saveAndSync),
          ),
        ],
      ),
    );
  }
}
