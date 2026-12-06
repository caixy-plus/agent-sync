import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_choice_chip.dart';
import '../../../shared/widgets/app_toggle.dart';

/// System residency, login auto-start, theme, default terminal, and watcher
/// debounce card (`06` `CxliA`).
class ResidencySettingsCard extends StatelessWidget {
  const ResidencySettingsCard({
    required this.settings,
    required this.isIsolatedTestMode,
    required this.onToggleLaunchAtStartup,
    required this.onToggleStartHidden,
    required this.onToggleMinimizeToTray,
    required this.onSelectTheme,
    required this.onSelectTerminal,
    required this.onSelectDebounceMs,
    super.key,
  });

  final DesktopSettings settings;
  final bool isIsolatedTestMode;
  final ValueChanged<bool> onToggleLaunchAtStartup;
  final ValueChanged<bool> onToggleStartHidden;
  final ValueChanged<bool> onToggleMinimizeToTray;
  final ValueChanged<AppThemePreference> onSelectTheme;
  final ValueChanged<TerminalKind> onSelectTerminal;
  final ValueChanged<int> onSelectDebounceMs;

  static const List<int> _debounceOptions = <int>[300, 500, 1000, 2000];

  List<TerminalKind> _availableTerminals() {
    final base = Platform.isWindows
        ? <TerminalKind>[
            TerminalKind.system,
            TerminalKind.windowsTerminal,
            TerminalKind.powershell,
            TerminalKind.cmd,
          ]
        : Platform.isMacOS
        ? <TerminalKind>[
            TerminalKind.system,
            TerminalKind.terminalApp,
            TerminalKind.iterm2,
            TerminalKind.warp,
            TerminalKind.ghostty,
          ]
        : <TerminalKind>[TerminalKind.system];
    if (base.contains(settings.defaultTerminal)) return base;
    return <TerminalKind>[...base, settings.defaultTerminal];
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final terminals = _availableTerminals();

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '常驻与启动行为',
            style: t.sans(
              fontSize: AppMetrics.fontLabel,
              fontWeight: FontWeight.w600,
              color: t.textPrimary,
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          _ToggleSettingRow(
            title: '开机自动启动 (Login Item)',
            subtitle: isIsolatedTestMode
                ? '隔离测试模式已禁用真实系统自启写入'
                : '登录桌面环境后自动拉起 Agent Sync',
            value: settings.launchAtStartup,
            enabled: !isIsolatedTestMode,
            semanticLabel: '开机自动启动',
            onChanged: onToggleLaunchAtStartup,
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          _ToggleSettingRow(
            title: '开机时静默驻留状态栏 (--hidden)',
            subtitle: '启动时隐藏主窗口，仅在菜单栏/托盘保持运行',
            value: settings.startHiddenInTray,
            semanticLabel: '开机静默驻留状态栏',
            onChanged: onToggleStartHidden,
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          _ToggleSettingRow(
            title: '关闭主窗口时最小化到托盘',
            subtitle: '拦截关闭按钮以保持文件监听与定时备份生效',
            value: settings.minimizeToTrayOnClose,
            semanticLabel: '关闭窗口最小化到托盘',
            onChanged: onToggleMinimizeToTray,
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Divider(height: 1, color: t.borderSubtle),
          const SizedBox(height: AppMetrics.spaceMd),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceXs,
            children: <Widget>[
              Text(
                '界面主题',
                style: t.sans(
                  fontSize: AppMetrics.fontBody,
                  fontWeight: FontWeight.w500,
                  color: t.textPrimary,
                ),
              ),
              Wrap(
                spacing: AppMetrics.spaceXs,
                runSpacing: AppMetrics.spaceXs,
                children: <Widget>[
                  AppChoiceChip(
                    label: '浅色',
                    selected:
                        settings.themePreference == AppThemePreference.light,
                    onTap: () => onSelectTheme(AppThemePreference.light),
                  ),
                  AppChoiceChip(
                    label: '深色',
                    selected:
                        settings.themePreference == AppThemePreference.dark,
                    onTap: () => onSelectTheme(AppThemePreference.dark),
                  ),
                  AppChoiceChip(
                    label: '跟随系统',
                    selected:
                        settings.themePreference == AppThemePreference.system,
                    onTap: () => onSelectTheme(AppThemePreference.system),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceXs,
            children: <Widget>[
              Text(
                '默认终端',
                style: t.sans(
                  fontSize: AppMetrics.fontBody,
                  fontWeight: FontWeight.w500,
                  color: t.textPrimary,
                ),
              ),
              DropdownButtonHideUnderline(
                child: AppCard(
                  color: t.bgCanvas,
                  radius: AppMetrics.controlRadius,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 2,
                  ),
                  child: DropdownButton<TerminalKind>(
                    value: settings.defaultTerminal,
                    isDense: true,
                    dropdownColor: t.bgSurface,
                    style: t.sans(
                      fontSize: AppMetrics.fontBody,
                      color: t.textPrimary,
                    ),
                    items: <DropdownMenuItem<TerminalKind>>[
                      for (final kind in terminals)
                        DropdownMenuItem<TerminalKind>(
                          value: kind,
                          child: Text(_terminalLabel(kind)),
                        ),
                    ],
                    onChanged: (TerminalKind? next) {
                      if (next != null) onSelectTerminal(next);
                    },
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceXs,
            children: <Widget>[
              Text(
                '监听防抖间隔',
                style: t.sans(
                  fontSize: AppMetrics.fontBody,
                  fontWeight: FontWeight.w500,
                  color: t.textPrimary,
                ),
              ),
              Wrap(
                spacing: AppMetrics.spaceXs,
                runSpacing: AppMetrics.spaceXs,
                children: <Widget>[
                  for (final ms in _debounceOptions)
                    AppChoiceChip(
                      label: '${ms}ms',
                      selected: settings.watcherDebounceMs == ms,
                      compact: true,
                      onTap: () => onSelectDebounceMs(ms),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _terminalLabel(TerminalKind kind) => switch (kind) {
    TerminalKind.system => '系统默认终端',
    TerminalKind.terminalApp => 'Terminal.app',
    TerminalKind.iterm2 => 'iTerm2',
    TerminalKind.warp => 'Warp',
    TerminalKind.ghostty => 'Ghostty',
    TerminalKind.windowsTerminal => 'Windows Terminal',
    TerminalKind.powershell => 'PowerShell',
    TerminalKind.cmd => 'Command Prompt',
  };
}

class _ToggleSettingRow extends StatelessWidget {
  const _ToggleSettingRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.semanticLabel,
    required this.onChanged,
    this.enabled = true,
  });

  final String title;
  final String subtitle;
  final bool value;
  final String semanticLabel;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                softWrap: true,
                style: t.sans(
                  fontSize: AppMetrics.fontBody,
                  fontWeight: FontWeight.w500,
                  color: t.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                softWrap: true,
                style: t.sans(
                  fontSize: AppMetrics.fontCaption,
                  color: t.textMuted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppMetrics.spaceMd),
        AppToggle(
          value: value,
          semanticLabel: semanticLabel,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}
