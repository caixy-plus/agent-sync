import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core_providers.dart';
import 'workspace_snapshot.dart';

/// Holds persisted diff/conflict resolution records strictly under `appDataDir`.
class DiffResolutionController extends Notifier<List<DiffResolutionRecord>> {
  @override
  List<DiffResolutionRecord> build() {
    final store = ref.watch(diffResolutionStoreProvider);
    return store.loadAllSync();
  }

  DiffResolutionRecord startHandoff({
    required WorkspaceSnapshot snapshot,
    required DiffResolutionSource source,
    required HandoffTaskFocus focus,
    AgentKind? agent,
    String userNote = '',
    DiffOverview? diffOverviewOverride,
  }) {
    final active = snapshot.activeProfile!;
    final store = ref.read(diffResolutionStoreProvider);
    final record = store.startHandoff(
      profilePath: active.path,
      profileName: active.name,
      source: source,
      focus: focus,
      agent: agent,
      userNote: userNote,
      gitStatus: snapshot.activeGitStatus,
      diffOverview: diffOverviewOverride ?? snapshot.diffOverview,
      budgetMetrics: snapshot.budgetMetrics,
    );
    state = store.loadAllSync();
    return record;
  }

  void discardRecord(String id) {
    state = ref.read(diffResolutionStoreProvider).discardRecord(id);
  }

  void removeRecord(String id) {
    state = ref.read(diffResolutionStoreProvider).removeRecord(id);
  }

  void clearForProfile(String profilePath) {
    state = ref.read(diffResolutionStoreProvider).clearForProfile(profilePath);
  }

  void ingestPendingReportsSync(String? activeProfilePath) {
    state = ref
        .read(diffResolutionStoreProvider)
        .ingestPendingReportsSync(activeProfilePath);
  }

  void reconcile(WorkspaceSnapshot snapshot) {
    final active = snapshot.activeProfile;
    if (snapshot.needsOnboarding || active == null) return;
    state = ref.read(diffResolutionStoreProvider).reconcileWorkspace(
          profilePath: active.path,
          profileName: active.name,
          gitStatus: snapshot.activeGitStatus,
          backupSchedule: snapshot.backupSchedule,
          diffOverview: snapshot.diffOverview,
          budgetMetrics: snapshot.budgetMetrics,
        );
  }
}

final diffResolutionControllerProvider =
    NotifierProvider<DiffResolutionController, List<DiffResolutionRecord>>(
  DiffResolutionController.new,
);
