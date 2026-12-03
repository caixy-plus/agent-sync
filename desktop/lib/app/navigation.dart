import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/widgets/confirm_dialog.dart';

/// Top-level navigation routes matching `.pen` sidebar items (D1).
enum AppTab {
  overview('总览', Icons.grid_view_rounded),
  profiles('配置与模板', Icons.folder_copy_outlined),
  skills('Skills 与规则', Icons.tune),
  diff('差异中心', Icons.compare_arrows),
  backup('备份与导出', Icons.archive_outlined),
  settings('设置与日志', Icons.settings_outlined);

  const AppTab(this.label, this.icon);

  final String label;
  final IconData icon;
}

class NavigationNotifier extends Notifier<AppTab> {
  @override
  AppTab build() => AppTab.overview;

  void goTo(AppTab tab) {
    state = tab;
  }
}

final navigationProvider = NotifierProvider<NavigationNotifier, AppTab>(
  NavigationNotifier.new,
);

/// Sub-tab index within `SkillsScreen` (`0..3`).
class SkillsSubTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) {
    state = index.clamp(0, 3);
  }
}

final skillsSubTabProvider = NotifierProvider<SkillsSubTabNotifier, int>(
  SkillsSubTabNotifier.new,
);

/// Coordinates unsaved-changes confirmation when leaving Skills matrix or
/// switching active profiles.
class UnsavedChangesState {
  const UnsavedChangesState({
    this.dirtyCount = 0,
    this.onSaveAndSync,
    this.onDiscard,
  });

  final int dirtyCount;
  final Future<bool> Function()? onSaveAndSync;
  final VoidCallback? onDiscard;

  bool get isDirty => dirtyCount > 0;
}

class UnsavedChangesGuardNotifier extends Notifier<UnsavedChangesState> {
  @override
  UnsavedChangesState build() => const UnsavedChangesState();

  void update({
    required int dirtyCount,
    Future<bool> Function()? onSaveAndSync,
    VoidCallback? onDiscard,
  }) {
    if (dirtyCount <= 0) {
      clear();
      return;
    }
    state = UnsavedChangesState(
      dirtyCount: dirtyCount,
      onSaveAndSync: onSaveAndSync,
      onDiscard: onDiscard,
    );
  }

  void clear() {
    if (state.dirtyCount == 0 &&
        state.onSaveAndSync == null &&
        state.onDiscard == null) {
      return;
    }
    state = const UnsavedChangesState();
  }
}

final unsavedChangesGuardProvider =
    NotifierProvider<UnsavedChangesGuardNotifier, UnsavedChangesState>(
  UnsavedChangesGuardNotifier.new,
);

/// Prompts the user if there are unsaved Skills exclusion matrix changes.
/// Returns `true` if navigation / profile switch may proceed.
Future<bool> confirmUnsavedChangesIfNeeded(
  BuildContext context,
  WidgetRef ref,
) async {
  final guard = ref.read(unsavedChangesGuardProvider);
  if (!guard.isDirty) return true;

  final action = await UnsavedChangesDialog.show(
    context,
    dirtyCount: guard.dirtyCount,
  );
  switch (action) {
    case UnsavedChangesAction.cancel:
      return false;
    case UnsavedChangesAction.discard:
      guard.onDiscard?.call();
      ref.read(unsavedChangesGuardProvider.notifier).clear();
      return true;
    case UnsavedChangesAction.saveAndSync:
      final saver = guard.onSaveAndSync;
      if (saver == null) return true;
      final saved = await saver();
      if (saved) {
        ref.read(unsavedChangesGuardProvider.notifier).clear();
      }
      return saved;
  }
}

/// Switches sidebar tab while respecting the unsaved Skills matrix guard.
Future<void> navigateWithGuard(
  BuildContext context,
  WidgetRef ref,
  AppTab target, {
  int? skillsSubTabIndex,
}) async {
  final current = ref.read(navigationProvider);
  if (current != target && current == AppTab.skills) {
    final canProceed = await confirmUnsavedChangesIfNeeded(context, ref);
    if (!canProceed) return;
  }
  if (target == AppTab.skills && skillsSubTabIndex != null) {
    ref.read(skillsSubTabProvider.notifier).select(skillsSubTabIndex);
  }
  ref.read(navigationProvider.notifier).goTo(target);
}
