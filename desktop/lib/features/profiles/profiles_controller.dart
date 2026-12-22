import 'dart:async';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/core_providers.dart';
import '../../app/providers/workspace_providers.dart';

class ProfilesPageState {
  const ProfilesPageState({
    this.gitStatusByProfileId = const <String, ProfileGitStatus>{},
    this.isBusy = false,
    this.busyMessage,
    this.errorMessage,
  });

  final Map<String, ProfileGitStatus> gitStatusByProfileId;
  final bool isBusy;
  final String? busyMessage;
  final String? errorMessage;

  ProfilesPageState copyWith({
    Map<String, ProfileGitStatus>? gitStatusByProfileId,
    bool? isBusy,
    String? busyMessage,
    bool clearBusyMessage = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return ProfilesPageState(
      gitStatusByProfileId: gitStatusByProfileId ?? this.gitStatusByProfileId,
      isBusy: isBusy ?? this.isBusy,
      busyMessage:
          clearBusyMessage ? null : (busyMessage ?? this.busyMessage),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class ProfilesController extends Notifier<ProfilesPageState> {
  bool _disposed = false;
  int _buildGen = 0;

  @override
  ProfilesPageState build() {
    _disposed = false;
    _buildGen++;
    ref.onDispose(() {
      _disposed = true;
    });

    final registry = ref.watch(
      workspaceControllerProvider.select((WorkspaceSnapshot s) => s.registry),
    );
    Future<void>.microtask(() => refreshGitStatuses(registry.profiles));
    return const ProfilesPageState();
  }

  Future<void> refreshGitStatuses(List<AgentProfile> profiles) async {
    if (_disposed || profiles.isEmpty) return;
    final gen = _buildGen;
    final profileManager = ref.read(profileManagerProvider);
    final next = <String, ProfileGitStatus>{};
    for (final profile in profiles) {
      try {
        next[profile.id] = await profileManager.inspectGit(profile.id);
      } catch (_) {
        // Profile directory may not exist yet; omit rather than throwing.
      }
      if (_disposed || gen != _buildGen) return;
    }
    if (_disposed || gen != _buildGen) return;
    state = state.copyWith(gitStatusByProfileId: next);
  }

  Future<AgentProfile?> createFromTemplate({
    required String name,
    required String templateId,
    required bool isBuiltIn,
    TemplateKind? builtInKind,
    String? targetPath,
    required bool initGit,
    required bool setActive,
    String? notes,
  }) async {
    final profileManager = ref.read(profileManagerProvider);
    final workspace = ref.read(workspaceControllerProvider.notifier);
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final AgentProfile created;
      if (isBuiltIn) {
        created = await profileManager.createFromBuiltInTemplate(
          name: name,
          template: builtInKind ?? TemplateKind.standard,
          targetPath: _emptyToNull(targetPath),
          initGit: initGit,
          setActive: false,
          notes: notes,
        );
      } else {
        created = await profileManager.createFromCustomTemplate(
          name: name,
          templateId: templateId,
          targetPath: _emptyToNull(targetPath),
          initGit: initGit,
          setActive: false,
          notes: notes,
        );
      }

      if (setActive) {
        await workspace.switchProfile(created.id);
      } else {
        await workspace.refreshSnapshotOnly();
      }
      if (!_disposed) {
        state = state.copyWith(isBusy: false);
      }
      return created;
    } catch (err) {
      if (!_disposed) {
        state = state.copyWith(isBusy: false, errorMessage: err.toString());
      }
      return null;
    }
  }

  Future<AgentProfile?> cloneProfile({
    required String sourceProfileId,
    required String newName,
    String? targetPath,
    required bool setActive,
    String? notes,
  }) async {
    final profileManager = ref.read(profileManagerProvider);
    final workspace = ref.read(workspaceControllerProvider.notifier);
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final cloned = await profileManager.cloneProfile(
        sourceProfileId: sourceProfileId,
        newName: newName,
        targetPath: _emptyToNull(targetPath),
        setActive: false,
        notes: notes,
      );
      if (setActive) {
        await workspace.switchProfile(cloned.id);
      } else {
        await workspace.refreshSnapshotOnly();
      }
      if (!_disposed) {
        state = state.copyWith(isBusy: false);
      }
      return cloned;
    } catch (err) {
      if (!_disposed) {
        state = state.copyWith(isBusy: false, errorMessage: err.toString());
      }
      return null;
    }
  }

  Future<bool> updateProfile({
    required String profileId,
    required String name,
    String? notes,
  }) async {
    final profileManager = ref.read(profileManagerProvider);
    final workspace = ref.read(workspaceControllerProvider.notifier);
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await profileManager.updateProfile(
        profileId: profileId,
        name: name,
        notes: notes ?? '',
      );
      await workspace.refreshSnapshotOnly();
      if (!_disposed) {
        state = state.copyWith(isBusy: false);
      }
      return true;
    } catch (err) {
      if (!_disposed) {
        state = state.copyWith(isBusy: false, errorMessage: err.toString());
      }
      return false;
    }
  }

  Future<bool> deleteProfile(
    String profileId, {
    bool deleteDirectory = false,
  }) async {
    final profileManager = ref.read(profileManagerProvider);
    final workspace = ref.read(workspaceControllerProvider.notifier);
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await profileManager.deleteProfile(
        profileId,
        deleteDirectory: deleteDirectory,
      );
      await workspace.refreshSnapshotOnly();
      if (!_disposed) {
        state = state.copyWith(isBusy: false);
      }
      return true;
    } catch (err) {
      if (!_disposed) {
        state = state.copyWith(isBusy: false, errorMessage: err.toString());
      }
      return false;
    }
  }

  Future<void> openFolder(String profileId) async {
    final profileManager = ref.read(profileManagerProvider);
    try {
      final res = await profileManager.openProfileFolder(profileId);
      if (!res.isSuccess && !_disposed) {
        state = state.copyWith(
          errorMessage: res.combinedOutput.isEmpty
              ? '无法打开配置目录'
              : res.combinedOutput,
        );
      }
    } catch (err) {
      if (!_disposed) {
        state = state.copyWith(errorMessage: err.toString());
      }
    }
  }

  Future<ProfileTemplate?> saveAsTemplate({
    required String profileId,
    required String templateName,
    String? description,
    bool overwrite = false,
  }) async {
    final profileManager = ref.read(profileManagerProvider);
    final workspace = ref.read(workspaceControllerProvider.notifier);
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final created = await profileManager.saveAsTemplate(
        profileId: profileId,
        templateName: templateName,
        description: description,
        overwrite: overwrite,
      );
      await workspace.refreshSnapshotOnly();
      if (!_disposed) {
        state = state.copyWith(isBusy: false);
      }
      return created;
    } catch (err) {
      if (!_disposed) {
        state = state.copyWith(isBusy: false, errorMessage: err.toString());
      }
      return null;
    }
  }

  Future<bool> deleteCustomTemplate(String templateId) async {
    final profileManager = ref.read(profileManagerProvider);
    final workspace = ref.read(workspaceControllerProvider.notifier);
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await profileManager.deleteCustomTemplate(templateId);
      await workspace.refreshSnapshotOnly();
      if (!_disposed) {
        state = state.copyWith(isBusy: false);
      }
      return true;
    } catch (err) {
      if (!_disposed) {
        state = state.copyWith(isBusy: false, errorMessage: err.toString());
      }
      return false;
    }
  }

  void clearError() {
    state = state.copyWith(clearError: true);
  }

  static String? _emptyToNull(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}

final profilesControllerProvider =
    NotifierProvider<ProfilesController, ProfilesPageState>(
  ProfilesController.new,
);
