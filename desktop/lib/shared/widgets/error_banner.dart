import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme/app_theme.dart';
import 'app_button.dart';

/// Actionable error/warning callout matching `.pen` `05b` `cbdTg`.
class ErrorBanner extends StatelessWidget {
  const ErrorBanner({
    required this.title,
    required this.message,
    this.isWarning = false,
    this.commandSnippet,
    this.primaryActionLabel,
    this.primaryActionIcon,
    this.onPrimaryAction,
    this.retryLabel,
    this.retryIcon = Icons.refresh,
    this.onRetry,
    this.onDismiss,
    super.key,
  });

  final String title;
  final String message;
  final bool isWarning;
  final String? commandSnippet;
  final String? primaryActionLabel;
  final IconData? primaryActionIcon;
  final VoidCallback? onPrimaryAction;
  final String? retryLabel;
  final IconData retryIcon;
  final VoidCallback? onRetry;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = isWarning ? t.statusWarning : t.statusError;
    final bg = isWarning ? t.statusWarningTint : t.statusErrorTint;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppMetrics.cardRadius),
        border: Border.all(color: accent),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                isWarning ? Icons.warning_amber_rounded : Icons.error_outline,
                size: 16,
                color: accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: t.sans(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                ),
              ),
              if (onDismiss != null)
                InkWell(
                  onTap: onDismiss,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(Icons.close, size: 14, color: t.textSecondary),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            message,
            style: t.sans(fontSize: 12, color: t.textPrimary, height: 1.45),
          ),
          if (commandSnippet != null &&
              commandSnippet!.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: t.bgCanvas,
                borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                border: Border.all(color: t.borderSubtle),
              ),
              child: SelectableText(
                commandSnippet!,
                style: t.tabularMono(fontSize: 11, color: t.textPrimary),
              ),
            ),
          ],
          if ((commandSnippet != null && commandSnippet!.trim().isNotEmpty) ||
              (onPrimaryAction != null && primaryActionLabel != null) ||
              onRetry != null) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                if (onPrimaryAction != null && primaryActionLabel != null)
                  AppButton.primary(
                    label: primaryActionLabel!,
                    icon: primaryActionIcon,
                    compact: true,
                    onPressed: onPrimaryAction,
                  ),
                if (commandSnippet != null && commandSnippet!.trim().isNotEmpty)
                  AppButton.secondary(
                    label: '复制命令',
                    icon: Icons.copy,
                    compact: true,
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: commandSnippet!));
                      ScaffoldMessenger.maybeOf(context)
                        ?..clearSnackBars()
                        ..showSnackBar(
                          const SnackBar(
                            content: Text('已复制命令到剪贴板'),
                            duration: Duration(seconds: 2),
                          ),
                        );
                    },
                  ),
                if (onRetry != null)
                  AppButton.secondary(
                    label: retryLabel ?? '重试',
                    icon: retryIcon,
                    compact: true,
                    onPressed: onRetry,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
