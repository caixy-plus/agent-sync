import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/core_providers.dart';
import '../../app/providers/settings_providers.dart';
import '../../app/providers/workspace_providers.dart';

export '../../shared/services/home_path_display.dart';

class DiffPageState {
  const DiffPageState({
    this.localInventory,
    this.selectedDriftId,
    this.searchQuery = '',
    this.selectedFocus = HandoffTaskFocus.reconcileDiffAndSkills,
    this.hasUserSelectedFocus = false,
    this.customNote = '',
    this.editedPrompt,
    this.isRescanning = false,
    this.launchingAgent,
    this.lastError,
  });

  final DiffOverview? localInventory;
  final String? selectedDriftId;
  final String searchQuery;
  final HandoffTaskFocus selectedFocus;
  final bool hasUserSelectedFocus;
  final String customNote;
  final String? editedPrompt;
  final bool isRescanning;
  final AgentKind? launchingAgent;
  final String? lastError;

  DiffPageState copyWith({
    DiffOverview? localInventory,
    bool clearInventory = false,
    String? selectedDriftId,
    bool clearSelectedDriftId = false,
    String? searchQuery,
    HandoffTaskFocus? selectedFocus,
    bool? hasUserSelectedFocus,
    String? customNote,
    String? editedPrompt,
    bool clearEditedPrompt = false,
    bool? isRescanning,
    AgentKind? launchingAgent,
    bool clearLaunchingAgent = false,
    String? lastError,
    bool clearLastError = false,
  }) {
    return DiffPageState(
      localInventory: clearInventory
          ? null
          : (localInventory ?? this.localInventory),
      selectedDriftId: clearSelectedDriftId
          ? null
          : (selectedDriftId ?? this.selectedDriftId),
      searchQuery: searchQuery ?? this.searchQuery,
      selectedFocus: selectedFocus ?? this.selectedFocus,
      hasUserSelectedFocus: hasUserSelectedFocus ?? this.hasUserSelectedFocus,
      customNote: customNote ?? this.customNote,
      editedPrompt: clearEditedPrompt
          ? null
          : (editedPrompt ?? this.editedPrompt),
      isRescanning: isRescanning ?? this.isRescanning,
      launchingAgent: clearLaunchingAgent
          ? null
          : (launchingAgent ?? this.launchingAgent),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Coordinates read-only diff selection, search filtering, and AI handoff
/// prompt generation/delegation. Never invokes `--adopt` or mutates SSOT.
class DiffController extends Notifier<DiffPageState> {
  bool _disposed = false;

  @override
  DiffPageState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    ref.watch(
      workspaceControllerProvider.select(
        (WorkspaceSnapshot s) => s.activeProfile?.path,
      ),
    );
    return const DiffPageState();
  }

  void toggleLocalInventory() {
    if (state.localInventory != null) {
      state = state.copyWith(clearInventory: true, clearEditedPrompt: true);
      return;
    }
    _loadLocalInventory();
  }

  void _loadLocalInventory() {
    final active = ref.read(workspaceControllerProvider).activeProfile;
    if (active == null) return;
    final inventory = ref
        .read(diffInspectionServiceProvider)
        .inspectSync(env: ref.read(envContextProvider), agentsDir: active.path);
    state = state.copyWith(localInventory: inventory, clearEditedPrompt: true);
  }

  Future<void> rescan() async {
    if (_disposed || state.isRescanning) return;
    final includeLocal = state.localInventory != null;
    final profile = ref.read(workspaceControllerProvider).activeProfile?.path;
    state = state.copyWith(isRescanning: true, clearLastError: true);
    try {
      final scheduler = ref.read(backupSchedulerProvider);
      if (scheduler.currentState != null) {
        try {
          await scheduler.refreshSchedule();
        } on BackupScheduleException {
          // Ignore invalid schedule JSON during diff rescan.
        }
      }
      await ref
          .read(workspaceControllerProvider.notifier)
          .refreshSnapshotOnly();
      if (!_disposed &&
          includeLocal &&
          state.localInventory != null &&
          profile ==
              ref.read(workspaceControllerProvider).activeProfile?.path) {
        _loadLocalInventory();
      }
    } catch (err) {
      if (_disposed) return;
      state = state.copyWith(lastError: '重新扫描差异失败：$err');
    } finally {
      if (!_disposed) {
        state = state.copyWith(isRescanning: false);
      }
    }
  }

  void selectDrift(String? driftId) {
    state = state.copyWith(selectedDriftId: driftId);
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void setFocus(HandoffTaskFocus focus) {
    if (state.hasUserSelectedFocus && state.selectedFocus == focus) return;
    state = state.copyWith(
      selectedFocus: focus,
      hasUserSelectedFocus: true,
      clearEditedPrompt: true,
    );
  }

  HandoffTaskFocus effectiveFocus(WorkspaceSnapshot snapshot) {
    if (state.hasUserSelectedFocus) return state.selectedFocus;
    final overview = state.localInventory ?? snapshot.diffOverview;
    final hasLocalIssues =
        overview != null && (overview.hasDiffs || overview.agentErrors.isNotEmpty);
    if (!hasLocalIssues && snapshot.hasGitConflictOrDivergence) {
      return HandoffTaskFocus.resolveGitConflict;
    }
    return state.selectedFocus;
  }

  void setCustomNote(String note) {
    if (state.customNote == note) return;
    state = state.copyWith(customNote: note, clearEditedPrompt: true);
  }

  void setEditedPrompt(String value) {
    state = state.copyWith(editedPrompt: value);
  }

  void resetPrompt() {
    state = state.copyWith(clearEditedPrompt: true);
  }

  void clearError() {
    state = state.copyWith(clearLastError: true);
  }

  HandoffPromptResult buildPrompt(WorkspaceSnapshot snapshot) {
    final active = snapshot.activeProfile;
    final builder = ref.read(agentHandoffPromptBuilderProvider);
    final env = ref.read(envContextProvider);
    return builder.build(
      activeProfilePath: active?.path ?? env.defaultAgentsDir,
      activeProfileName: active?.name,
      gitBranch: snapshot.activeGitStatus?.effectiveBranch,
      gitStatus: snapshot.activeGitStatus,
      backupSchedule: snapshot.backupSchedule,
      diffOverview: state.localInventory ?? snapshot.diffOverview,
      budgetMetrics: snapshot.budgetMetrics,
      doctorReport: snapshot.lastDoctorReport,
      agentStatuses: snapshot.agentStatuses,
      focus: effectiveFocus(snapshot),
      customNote: state.customNote,
    );
  }

  String effectivePrompt(WorkspaceSnapshot snapshot) {
    return state.editedPrompt ?? buildPrompt(snapshot).prompt;
  }

  List<DiffFile> filterDrifts(List<DiffFile> drifts) {
    final q = state.searchQuery.trim().toLowerCase();
    if (q.isEmpty) return drifts;
    return drifts.where((DiffFile file) {
      final hay =
          '${file.agent.displayName} ${file.targetPath} ${file.canonicalPath} ${file.summary} ${file.driftKind.name}'
              .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  DiffFile? resolveSelectedDrift(List<DiffFile> drifts) {
    if (drifts.isEmpty) return null;
    if (state.selectedDriftId != null) {
      for (final d in drifts) {
        if (d.id == state.selectedDriftId) return d;
      }
    }
    return drifts.first;
  }

  Future<EngineResult> openUnmanagedSkillDir(String path) {
    return ref.read(desktopOpenerProvider).openDirectory(path);
  }

  Future<EngineResult> openFileReadOnly(String path) {
    return ref.read(desktopOpenerProvider).openFile(path);
  }

  Future<CliLaunchResult?> launchHandoff(AgentKind agent) async {
    if (_disposed) return null;
    final snapshot = ref.read(workspaceControllerProvider);
    final active = snapshot.activeProfile;
    if (active == null) {
      state = state.copyWith(lastError: '当前没有已激活的配置套目录，无法启动智能体 CLI。');
      return null;
    }

    final prompt = effectivePrompt(snapshot);
    final settings = ref.read(settingsControllerProvider);
    if (settings.defaultTerminal == TerminalKind.warp &&
        prompt.trim().isNotEmpty) {
      try {
        await Clipboard.setData(ClipboardData(text: prompt));
      } catch (_) {
        // Ignore when ServicesBinding is uninitialized in pure unit tests.
      }
    }
    state = state.copyWith(launchingAgent: agent, clearLastError: true);
    try {
      final launcher = ref.read(agentCliLauncherProvider);
      final result = await launcher.launch(
        CliLaunchRequest(
          agent: agent,
          activeProfilePath: active.path,
          prompt: prompt,
          inTerminal: true,
        ),
      );
      if (_disposed) return result;
      if (!result.launched) {
        state = state.copyWith(
          lastError: result.errorMessage ?? '启动 ${agent.displayName} 失败。',
        );
      }
      return result;
    } catch (err) {
      if (!_disposed) {
        state = state.copyWith(lastError: '启动 ${agent.displayName} 异常：$err');
      }
      return null;
    } finally {
      if (!_disposed) {
        state = state.copyWith(clearLaunchingAgent: true);
      }
    }
  }
}

final diffControllerProvider = NotifierProvider<DiffController, DiffPageState>(
  DiffController.new,
);
