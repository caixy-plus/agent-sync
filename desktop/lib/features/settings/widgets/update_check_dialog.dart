import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../update_check.dart';

final installedAppVersionProvider = FutureProvider<String>((ref) async {
  final package = await PackageInfo.fromPlatform();
  final version = package.version.trim();
  if (version.isEmpty) {
    throw StateError('Application package version is unavailable');
  }
  return version;
}, retry: (retryCount, error) => null);

final checkForUpdateProvider = Provider<Future<UpdateCheckResult> Function()>((
  ref,
) {
  Future<UpdateCheckResult>? inFlight;

  Future<UpdateCheckResult> check() async {
    if (ref.exists(installedAppVersionProvider) &&
        ref.read(installedAppVersionProvider).hasError) {
      ref.invalidate(installedAppVersionProvider);
    }
    final version = await ref.read(installedAppVersionProvider.future);
    return UpdateChecker().check(version);
  }

  return () => inFlight ??= check().whenComplete(() {
    inFlight = null;
  });
});

class UpdateCheckDialog extends ConsumerStatefulWidget {
  const UpdateCheckDialog({super.key});

  @override
  ConsumerState<UpdateCheckDialog> createState() => _UpdateCheckDialogState();
}

class _UpdateCheckDialogState extends ConsumerState<UpdateCheckDialog> {
  late Future<UpdateCheckResult> _check;
  bool _requestPending = false;
  bool _openingPage = false;
  bool _openFailed = false;

  @override
  void initState() {
    super.initState();
    _check = _requestUpdate();
  }

  Future<UpdateCheckResult> _requestUpdate() async {
    _requestPending = true;
    try {
      return await ref.read(checkForUpdateProvider)();
    } finally {
      _requestPending = false;
    }
  }

  void _retry() {
    if (_requestPending) return;
    setState(() {
      _check = _requestUpdate();
    });
  }

  Future<void> _openReleasePage(Uri page) async {
    if (_openingPage) return;
    setState(() => _openingPage = true);
    var opened = false;
    try {
      opened = await launchUrl(page, mode: LaunchMode.externalApplication);
    } on Exception {
      opened = false;
    }
    if (!mounted) return;
    setState(() {
      _openingPage = false;
      _openFailed = !opened;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return FutureBuilder<UpdateCheckResult>(
      future: _check,
      builder: (context, snapshot) {
        final checking = snapshot.connectionState != ConnectionState.done;
        final result = checking ? null : snapshot.data;
        final page = result?.releasePage;
        final status = switch (result) {
          _ when checking => '正在检查 GitHub 正式版…',
          null => '更新检查失败',
          _ when page != null => '发现新版本',
          _ => '当前没有可用更新',
        };
        return ModalDialogShell(
          title: '软件更新',
          maxWidth: 420,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  status,
                  style: t.sans(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: t.textPrimary,
                  ),
                ),
              ),
              if (checking) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ] else if (result == null) ...[
                const SizedBox(height: 6),
                Text(
                  '暂时无法查询正式版，请稍后重试。',
                  style: t.sans(fontSize: 12, color: t.textSecondary),
                ),
              ] else ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: t.bgCanvas,
                    border: Border.all(color: t.borderSubtle),
                    borderRadius: BorderRadius.circular(
                      AppMetrics.controlRadius,
                    ),
                  ),
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      Text(
                        '当前版本 v${result.currentVersion}',
                        style: t.sans(fontSize: 12, color: t.textSecondary),
                      ),
                      Text(
                        '最新正式版 v${result.latestVersion}',
                        style: t.sans(
                          fontSize: 12,
                          color: page == null
                              ? t.textSecondary
                              : t.accentPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_openFailed && page != null) ...[
                const SizedBox(height: 8),
                Text(
                  '无法打开浏览器，可复制以下地址。',
                  style: t.sans(fontSize: 12, color: t.textSecondary),
                ),
                SelectableText(page.toString()),
              ],
            ],
          ),
          footer: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              AppButton.secondary(
                label: '关闭',
                onPressed: () => Navigator.of(context).pop(),
              ),
              if (!checking && snapshot.hasError)
                AppButton.primary(label: '重试', onPressed: _retry),
              if (page != null)
                AppButton.primary(
                  label: '打开发布页',
                  icon: Icons.open_in_new,
                  isLoading: _openingPage,
                  onPressed: () => unawaited(_openReleasePage(page)),
                ),
            ],
          ),
        );
      },
    );
  }
}
