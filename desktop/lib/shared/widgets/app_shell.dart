import 'dart:async';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/navigation.dart';
import '../../app/providers/core_providers.dart';
import '../../app/providers/skill_change_providers.dart';
import '../../app/providers/workspace_providers.dart';
import '../../app/theme/app_theme.dart';
import '../../features/settings/widgets/update_check_dialog.dart';
import '../services/home_path_display.dart';
import 'app_button.dart';
import 'desktop_popup_menu.dart';
import 'error_banner.dart';

const _railWidth = 72.0;
const _sidebarInset = 12.0;
const _railContentWidth = _railWidth - 2 * _sidebarInset - 1; // Right divider.
const _footerControlSize = Size(48, 37);
const _footerIconSize = 16.0;

/// Main application frame matching `.pen` `m2oay` (`216px` left sidebar +
/// `24px` padded canvas) with `840x560` overflow safeguards.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const _labelsMinWidth = 168.0;
  static const _tabKeys = <LogicalKeyboardKey>[
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
  ];
  bool _sidebarExpanded = true;

  void _toggleSidebar() => setState(() => _sidebarExpanded = !_sidebarExpanded);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final isMacOS = Theme.of(context).platform == TargetPlatform.macOS;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    final activeTab = ref.watch(navigationProvider);
    final snapshot = ref.watch(workspaceControllerProvider);
    final tabShowsWorkspaceError =
        activeTab == AppTab.overview || activeTab == AppTab.profiles;
    final showRecovery =
        snapshot.needsOnboarding &&
        !(tabShowsWorkspaceError && snapshot.errorMessage != null);
    ref.listen(workspaceControllerProvider, (previous, next) {
      if (previous?.switchingProfileId == null ||
          next.switchingProfileId != null ||
          next.errorMessage == null) {
        return;
      }
      final tab = ref.read(navigationProvider);
      if (tab == AppTab.overview || tab == AppTab.profiles) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '${next.errorTitle}\n${next.errorMessage}',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            action: SnackBarAction(
              label: '查看详情',
              onPressed: () => navigateWithGuard(context, ref, AppTab.profiles),
            ),
          ),
        );
    });

    final shell = Scaffold(
      backgroundColor: t.bgCanvas,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                width: _sidebarExpanded ? AppMetrics.sidebarWidth : _railWidth,
                child: LayoutBuilder(
                  builder: (context, constraints) => _AppSidebar(
                    activeTab: activeTab,
                    snapshot: snapshot,
                    compact: constraints.maxWidth < _labelsMinWidth,
                  ),
                ),
              ),
              Expanded(
                child: AnimatedPadding(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.all(
                    AppMetrics.outerPadding,
                  ).copyWith(top: _sidebarExpanded ? null : 40),
                  child: showRecovery
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ErrorBanner(
                              title: '当前配置目录不可用',
                              message: snapshot.activeProfile == null
                                  ? '请选择一个配置套并同步。'
                                  : '无法读取 ${snapshot.activeProfile!.path} 的 '
                                        'global/instructions.md。请选择可用的配置套。',
                              retryLabel: '管理配置目录',
                              onRetry: activeTab == AppTab.profiles
                                  ? null
                                  : () => navigateWithGuard(
                                      context,
                                      ref,
                                      AppTab.profiles,
                                    ),
                            ),
                            const SizedBox(height: 12),
                            Expanded(child: widget.child),
                          ],
                        )
                      : widget.child,
                ),
              ),
            ],
          ),
          Positioned(
            top: 2,
            // On macOS the full-size content view starts behind the window buttons.
            left: isMacOS ? 82 : 10,
            child: IconButton(
              tooltip: _sidebarExpanded ? '收起侧栏' : '展开侧栏',
              icon: const Icon(CupertinoIcons.sidebar_left),
              isSelected: !_sidebarExpanded,
              iconSize: 18,
              style: IconButton.styleFrom(
                foregroundColor: _sidebarExpanded ? t.textSecondary : t.accentPrimary,
                backgroundColor: _sidebarExpanded ? null : t.accentTint,
                fixedSize: const Size(32, 28),
                minimumSize: Size.zero,
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
                ),
              ),
              onPressed: _toggleSidebar,
            ),
          ),
        ],
      ),
    );
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        for (var i = 0; i < AppTab.values.length && i < _tabKeys.length; i++)
          SingleActivator(_tabKeys[i], meta: isMacOS, control: !isMacOS): () =>
              unawaited(navigateWithGuard(context, ref, AppTab.values[i])),
        SingleActivator(
          LogicalKeyboardKey.backslash,
          meta: isMacOS,
          control: !isMacOS,
        ): _toggleSidebar,
      },
      child: Focus(autofocus: true, child: shell),
    );
  }
}

class _AppSidebar extends ConsumerWidget {
  const _AppSidebar({
    required this.activeTab,
    required this.snapshot,
    required this.compact,
  });

  final AppTab activeTab;
  final WorkspaceSnapshot snapshot;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final pendingSkills = ref.watch(
      skillChangeInboxProvider.select((inbox) => inbox.changes.length),
    );

    return Container(
      decoration: BoxDecoration(
        color: t.bgSidebar,
        border: Border(right: BorderSide(color: t.borderSubtle)),
      ),
      // Keep the brand below the window controls and sidebar toggle.
      padding: const EdgeInsets.fromLTRB(_sidebarInset, 36, _sidebarInset, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: compact ? _railContentWidth : double.infinity,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: (_railContentWidth - 24) / 2,
                  vertical: 2,
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: t.accentPrimary,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(
                        Icons.sync,
                        size: 13,
                        color: Colors.white,
                      ),
                    ),
                    if (!compact) ...<Widget>[
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'agent-sync',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.sans(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: t.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // 2. Active Profile + Branch Switcher Pill
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: compact ? _railContentWidth : double.infinity,
              child: Semantics(
                label: compact ? '切换配置套或管理分支' : null,
                child: _ProfileSwitcherPill(
                  snapshot: snapshot,
                  compact: compact,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // 3. Scrollable Nav List
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (final tab in AppTab.values) ...<Widget>[
                    _SidebarNavItem(
                      tab: tab,
                      isActive: tab == activeTab,
                      compact: compact,
                      badgeCount: tab == AppTab.diff
                          ? snapshot.totalDiffCenterBadgeCount + pendingSkills
                          : 0,
                      statusDot: switch (tab) {
                        AppTab.backup when snapshot.hasBackupAttention =>
                          snapshot.hasScheduledBackupFailure &&
                                  (snapshot.backupSchedule?.lastStatus ==
                                          BackupStatus.error ||
                                      snapshot.backupSchedule?.lastStatus ==
                                          BackupStatus.syncFailed)
                              ? HealthSeverity.error
                              : HealthSeverity.warning,
                        AppTab.skills
                            when snapshot.budgetMetrics?.overallStatus ==
                                BudgetStatus.error =>
                          HealthSeverity.error,
                        _ => null,
                      },
                      onTap: () =>
                          unawaited(navigateWithGuard(context, ref, tab)),
                    ),
                    const SizedBox(height: 4),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          _SidebarFooter(snapshot: snapshot, compact: compact),
        ],
      ),
    );
  }
}

class _ProfileSwitcherPill extends ConsumerWidget {
  const _ProfileSwitcherPill({required this.snapshot, required this.compact});

  final WorkspaceSnapshot snapshot;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final env = ref.watch(envContextProvider);
    final active = snapshot.activeProfile;
    final git = snapshot.gitStatusByProfileId[active?.id];
    final isSwitching = snapshot.switchingProfileId != null;
    final dotColor = switch (snapshot.overallHealth) {
      HealthSeverity.healthy => t.statusHealthy,
      HealthSeverity.syncing => t.statusSyncing,
      HealthSeverity.warning => t.statusWarning,
      HealthSeverity.error => t.statusError,
    };

    final branchLabel = git == null || !git.isGitRepo
        ? '无 Git'
        : git.detachedHead
        ? 'detached'
        : 'branch: ${git.currentBranch ?? 'main'}';

    return DesktopPopupMenuButton<String>(
      tooltip: '切换配置套或管理分支',
      enabled: !snapshot.isSyncing && !snapshot.isMutatingProfile,
      constraints: const BoxConstraints.tightFor(
        width: AppMetrics.sidebarWidth - 2 * _sidebarInset - 1,
      ),
      onSelected: (String value) async {
        if (value == '__manage__') {
          await navigateWithGuard(context, ref, AppTab.profiles);
          return;
        }
        if (value == active?.id) return;
        final canProceed = await confirmUnsavedChangesIfNeeded(context, ref);
        if (!canProceed || !context.mounted) return;
        await ref
            .read(workspaceControllerProvider.notifier)
            .switchProfile(value);
      },
      itemBuilder: (BuildContext ctx) {
        return <PopupMenuEntry<String>>[
          for (final profile in snapshot.registry.profiles)
            PopupMenuItem<String>(
              value: profile.id,
              enabled: profile.id != active?.id,
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Semantics(
                selected: profile.id == active?.id,
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.folder_outlined,
                      size: 14,
                      color: t.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Tooltip(
                        message: profile.path,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              profile.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.sans(
                                fontSize: 12,
                                fontWeight: profile.id == active?.id
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: t.textPrimary,
                              ),
                            ),
                            Text(
                              abbreviateHomePath(profile.path, env.homeDir),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.tabularMono(
                                fontSize: 10,
                                color: t.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (profile.id == active?.id)
                      Icon(
                        Icons.check_rounded,
                        size: 15,
                        color: t.accentPrimary,
                      ),
                  ],
                ),
              ),
            ),
          PopupMenuDivider(
            height: 7,
            thickness: 1,
            indent: 6,
            endIndent: 6,
            color: t.borderSubtle,
          ),
          PopupMenuItem<String>(
            value: '__manage__',
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Row(
              children: <Widget>[
                Icon(Icons.tune, size: 14, color: t.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '管理配置与分支…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.sans(fontSize: 12, color: t.textPrimary),
                  ),
                ),
              ],
            ),
          ),
        ];
      },
      child: Ink(
        height: 18 + MediaQuery.textScalerOf(context).scale(22) * 1.5,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: t.bgSurface,
          borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
          border: Border.all(color: t.borderSubtle),
        ),
        child: Row(
          children: <Widget>[
            _SidebarStatusIcon(
              id: 'profile',
              icon: Icons.folder_outlined,
              dot: dotColor,
            ),
            if (!compact) ...[
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      active?.name ?? '未选择配置套',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.sans(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: t.textPrimary,
                      ),
                    ),
                    Text(
                      isSwitching ? '正在切换…' : branchLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.tabularMono(fontSize: 10, color: t.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 15,
                color: t.textSecondary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SidebarNavItem extends StatefulWidget {
  const _SidebarNavItem({
    required this.tab,
    required this.isActive,
    required this.compact,
    required this.badgeCount,
    required this.onTap,
    this.statusDot,
  });

  final AppTab tab;
  final bool isActive;
  final bool compact;
  final int badgeCount;
  final HealthSeverity? statusDot;
  final VoidCallback onTap;

  @override
  State<_SidebarNavItem> createState() => _SidebarNavItemState();
}

class _SidebarNavItemState extends State<_SidebarNavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bg = widget.isActive
        ? t.bgSurface
        : (_hovered
              ? Color.alphaBlend(
                  t.textPrimary.withValues(alpha: 0.04),
                  t.bgSidebar,
                )
              : t.bgSidebar);

    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);
    final icon = Icon(
      widget.tab.icon,
      size: 18,
      color: widget.isActive ? t.accentPrimary : t.textSecondary,
    );

    final item = AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
        border: Border.all(color: widget.isActive ? t.borderSubtle : bg),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
          mouseCursor: SystemMouseCursors.click,
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          onHover: (hovered) => setState(() => _hovered = hovered),
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: _railContentWidth - 22,
                  height: MediaQuery.textScalerOf(context).scale(14) * 1.6,
                  child: Center(
                    child: Badge(
                      isLabelVisible: widget.compact && widget.badgeCount > 0,
                      smallSize: 7,
                      backgroundColor: t.statusWarning,
                      child: icon,
                    ),
                  ),
                ),
                if (!widget.compact) ...<Widget>[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.tab.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.sans(
                        fontSize: 13,
                        fontWeight: widget.isActive
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: widget.isActive
                            ? t.textPrimary
                            : t.textSecondary,
                      ),
                    ),
                  ),
                  if (widget.badgeCount > 0) ...<Widget>[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: t.statusWarningTint,
                        borderRadius: BorderRadius.circular(
                          AppMetrics.pillRadius,
                        ),
                      ),
                      child: Text(
                        widget.badgeCount.toString(),
                        style: t.tabularMono(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: t.statusWarning,
                        ),
                      ),
                    ),
                  ] else if (widget.statusDot != null) ...<Widget>[
                    const SizedBox(width: 6),
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: widget.statusDot == HealthSeverity.error
                            ? t.statusError
                            : t.statusWarning,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );

    return Semantics(
      selected: widget.isActive,
      button: true,
      label: widget.compact ? widget.tab.label : null,
      child: widget.compact
          ? Tooltip(
              message: widget.tab.label,
              excludeFromSemantics: true,
              child: item,
            )
          : item,
    );
  }
}

class _SidebarStatusIcon extends StatelessWidget {
  const _SidebarStatusIcon({
    required this.id,
    required this.icon,
    required this.dot,
    this.size = 18,
  });
  final String id;
  final IconData icon;
  final Color dot;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _railContentWidth - 22,
      height: 24,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(
            icon,
            key: ValueKey('$id-icon'),
            size: size,
            color: context.tokens.textSecondary,
          ),
          Positioned(
            right: 1,
            top: 1,
            child: DecoratedBox(
              key: ValueKey('$id-dot'),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: dot,
                border: Border.all(color: context.tokens.bgSurface),
              ),
              child: const SizedBox.square(dimension: 8),
            ),
          ),
        ],
      ),
    );
  }
}

class _CompactFooterControl extends StatelessWidget {
  const _CompactFooterControl({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SizedBox(
      width: _railContentWidth,
      height: _footerControlSize.height,
      child: OverflowBox(
        // Center the 48 px frame across the rail's 47 px inner width.
        minWidth: _footerControlSize.width,
        maxWidth: _footerControlSize.width,
        child: Material(
          color: t.bgSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
            side: BorderSide(color: t.borderSubtle),
          ),
          child: Center(child: child),
        ),
      ),
    );
  }
}

class _CompactUpdateButton extends StatefulWidget {
  const _CompactUpdateButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<_CompactUpdateButton> createState() => _CompactUpdateButtonState();
}

class _CompactUpdateButtonState extends State<_CompactUpdateButton> {
  final _focusNode = FocusNode();
  final _tooltip = GlobalKey<TooltipState>();

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_showFocusHint);
  }

  void _showFocusHint() {
    if (_focusNode.hasFocus) {
      _tooltip.currentState?.ensureTooltipVisible();
    } else {
      Tooltip.dismissAllToolTips();
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    key: _tooltip,
    message: '检查更新',
    child: IconButton(
      focusNode: _focusNode,
      onPressed: widget.onPressed,
      style: IconButton.styleFrom(
        fixedSize: _footerControlSize,
        minimumSize: Size.zero,
        padding: EdgeInsets.zero,
        foregroundColor: context.tokens.textSecondary,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
        ),
      ),
      icon: const Icon(Icons.refresh, size: _footerIconSize),
    ),
  );
}

class _SidebarFooter extends ConsumerWidget {
  const _SidebarFooter({required this.snapshot, required this.compact});

  final bool compact;

  final WorkspaceSnapshot snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tokens;
    final watchDotColor = snapshot.isSyncing
        ? t.statusSyncing
        : (snapshot.isWatcherRunning ? t.statusHealthy : t.textMuted);
    final watchText = snapshot.isSyncing
        ? '正在同步配置...'
        : (snapshot.isWatcherRunning ? '实时监听已开启' : '实时监听已暂停');

    final lastSyncText = _formatLastSync(snapshot.lastSyncedAt);
    final nextBackupText = _formatNextBackup(snapshot);

    final scaler = MediaQuery.textScalerOf(context);
    final statusHeight = 30 + scaler.scale(33) * 1.5;
    final statusIcon = _SidebarStatusIcon(
      id: 'watch',
      icon: Icons.sensors,
      dot: watchDotColor,
      size: _footerIconSize,
    );
    final statusCard = compact
        ? SizedBox(
            height: statusHeight,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: '$watchText\n$lastSyncText\n$nextBackupText',
                child: _CompactFooterControl(child: statusIcon),
              ),
            ),
          )
        : Container(
            height: statusHeight,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: t.bgSurface,
              borderRadius: BorderRadius.circular(AppMetrics.controlRadius),
              border: Border.all(color: t.borderSubtle),
            ),
            child: Row(
              children: [
                statusIcon,
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        watchText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.sans(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: t.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      for (final line in [lastSyncText, nextBackupText])
                        Text(
                          line,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.tabularMono(
                            fontSize: 10,
                            color: t.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
    final installed = ref.watch(installedAppVersionProvider).value;
    final version = installed == null || installed.isEmpty
        ? '—'
        : 'v$installed';
    final versionText = Tooltip(
      message: '当前版本 $version',
      child: Text(
        version,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: t.tabularMono(
          fontSize: compact ? 9 : 11,
          fontWeight: compact ? FontWeight.w400 : FontWeight.w600,
          color: t.textPrimary,
        ),
      ),
    );
    void checkForUpdate() => unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const UpdateCheckDialog(),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        statusCard,
        const SizedBox(height: 8),
        // Reserve the same footer height so the status icon stays anchored
        // throughout the sidebar width animation.
        SizedBox(
          height: _footerControlSize.height + 4 + scaler.scale(14),
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _CompactFooterControl(
                      child: _CompactUpdateButton(onPressed: checkForUpdate),
                    ),
                    const SizedBox(height: 4),
                    Expanded(
                      child: SizedBox(
                        width: _railContentWidth,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: versionText,
                        ),
                      ),
                    ),
                  ],
                )
              : Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '当前版本',
                              maxLines: 1,
                              style: t.sans(
                                fontSize: 10,
                                color: t.textSecondary,
                              ),
                            ),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: versionText,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    AppButton.secondary(
                      label: '检查更新',
                      icon: Icons.refresh,
                      compact: true,
                      tooltip: '检查更新',
                      onPressed: checkForUpdate,
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  static String _formatLastSync(DateTime? lastSyncedAt) {
    if (lastSyncedAt == null) return '上次同步: 尚未同步';
    final diff = DateTime.now().difference(lastSyncedAt);
    if (diff.inSeconds < 60) return '上次同步: 刚刚';
    if (diff.inMinutes < 60) return '上次同步: ${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '上次同步: ${diff.inHours} 小时前';
    return '上次同步: ${diff.inDays} 天前';
  }

  static String _formatNextBackup(WorkspaceSnapshot snapshot) {
    if (snapshot.hasGitConflictOrDivergence) {
      return '定时备份: 远端已分叉 (待合并)';
    }
    final schedule = snapshot.backupSchedule;
    if (schedule == null || !schedule.isActive || schedule.nextRunAt == null) {
      return '定时备份: 未启用';
    }
    final local = schedule.nextRunAt!.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final now = DateTime.now();
    final isToday =
        local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    final prefix = isToday ? '今日' : '${local.month}/${local.day}';
    if (snapshot.hasScheduledBackupFailure) {
      return '定时备份: 上次失败 · $prefix $hh:$mm';
    }
    return '下次定时备份: $prefix $hh:$mm';
  }
}
