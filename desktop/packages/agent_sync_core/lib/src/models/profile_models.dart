import 'engine_models.dart';
import 'enums.dart';

/// A registered canonical agent-config profile managed by `ProfileManager`.
class AgentProfile {
  const AgentProfile({
    required this.id,
    required this.name,
    required this.path,
    required this.createdAt,
    this.isDefault = false,
    this.templateSource,
    this.notes,
  });

  final String id;
  final String name;
  final String path;
  final DateTime createdAt;
  final bool isDefault;
  final String? templateSource;
  final String? notes;

  AgentProfile copyWith({
    String? id,
    String? name,
    String? path,
    DateTime? createdAt,
    bool? isDefault,
    String? templateSource,
    bool clearTemplateSource = false,
    String? notes,
    bool clearNotes = false,
  }) {
    return AgentProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      path: path ?? this.path,
      createdAt: createdAt ?? this.createdAt,
      isDefault: isDefault ?? this.isDefault,
      templateSource:
          clearTemplateSource ? null : (templateSource ?? this.templateSource),
      notes: clearNotes ? null : (notes ?? this.notes),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'path': path,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'isDefault': isDefault,
        'templateSource': templateSource,
        'notes': notes,
      };

  static AgentProfile fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final path = json['path'];
    final createdAtRaw = json['createdAt'];
    if (id is! String || id.trim().isEmpty) {
      throw const ProfileRegistryException('Profile entry missing valid "id".');
    }
    if (name is! String || name.trim().isEmpty) {
      throw const ProfileRegistryException(
        'Profile entry missing valid "name".',
      );
    }
    if (path is! String || path.trim().isEmpty) {
      throw const ProfileRegistryException(
        'Profile entry missing valid "path".',
      );
    }
    final parsedDate = createdAtRaw is String
        ? DateTime.tryParse(createdAtRaw)?.toUtc()
        : null;
    if (parsedDate == null) {
      throw const ProfileRegistryException(
        'Profile entry missing valid ISO-8601 "createdAt".',
      );
    }
    final isDefault = json['isDefault'];
    if (isDefault != null && isDefault is! bool) {
      throw const ProfileRegistryException(
        'Profile entry has non-boolean "isDefault".',
      );
    }
    final templateSource = json['templateSource'];
    if (templateSource != null && templateSource is! String) {
      throw const ProfileRegistryException(
        'Profile entry has non-string "templateSource".',
      );
    }
    final notes = json['notes'];
    if (notes != null && notes is! String) {
      throw const ProfileRegistryException(
        'Profile entry has non-string "notes".',
      );
    }
    return AgentProfile(
      id: id,
      name: name,
      path: path,
      createdAt: parsedDate,
      isDefault: isDefault is bool ? isDefault : false,
      templateSource: templateSource is String ? templateSource : null,
      notes: notes is String ? notes : null,
    );
  }
}

/// Persisted registry stored in `<appDataDir>/profiles.json`.
class ProfileRegistry {
  const ProfileRegistry({
    this.schemaVersion = 1,
    this.activeProfileId,
    this.profiles = const <AgentProfile>[],
  });

  final int schemaVersion;
  final String? activeProfileId;
  final List<AgentProfile> profiles;

  AgentProfile? get activeProfile {
    if (activeProfileId == null) return null;
    return findById(activeProfileId!);
  }

  AgentProfile? findById(String id) {
    for (final profile in profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  ProfileRegistry copyWith({
    int? schemaVersion,
    String? activeProfileId,
    bool clearActiveProfileId = false,
    List<AgentProfile>? profiles,
  }) {
    return ProfileRegistry(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      activeProfileId: clearActiveProfileId
          ? null
          : (activeProfileId ?? this.activeProfileId),
      profiles: profiles ?? this.profiles,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': schemaVersion,
        'activeProfileId': activeProfileId,
        'profiles': profiles.map((p) => p.toJson()).toList(),
      };

  static ProfileRegistry fromJson(Map<String, dynamic> json) {
    final schemaVersionRaw = json['schemaVersion'];
    final schemaVersion = schemaVersionRaw is int ? schemaVersionRaw : 1;
    if (schemaVersionRaw != null && schemaVersionRaw is! int) {
      throw const ProfileRegistryException(
        'Invalid "schemaVersion" in profiles.json.',
      );
    }
    final activeRaw = json['activeProfileId'];
    if (activeRaw != null && activeRaw is! String) {
      throw const ProfileRegistryException(
        'Invalid "activeProfileId" in profiles.json.',
      );
    }
    final rawProfiles = json['profiles'];
    if (rawProfiles is! List<dynamic>) {
      throw const ProfileRegistryException(
        'Missing or invalid "profiles" array in profiles.json.',
      );
    }
    final parsedProfiles = <AgentProfile>[];
    for (final item in rawProfiles) {
      if (item is! Map<String, dynamic>) {
        throw const ProfileRegistryException(
          'Profile item in profiles.json must be a JSON object.',
        );
      }
      parsedProfiles.add(AgentProfile.fromJson(item));
    }
    return ProfileRegistry(
      schemaVersion: schemaVersion,
      activeProfileId: activeRaw is String ? activeRaw : null,
      profiles: List<AgentProfile>.unmodifiable(parsedProfiles),
    );
  }
}

/// Built-in or user-saved canonical profile template.
class ProfileTemplate {
  const ProfileTemplate({
    required this.id,
    required this.name,
    required this.isBuiltIn,
    required this.payloadPath,
    this.builtInKind,
    this.description,
    this.createdAt,
    this.sourceProfileId,
    this.sourceProfileName,
  });

  final String id;
  final String name;
  final bool isBuiltIn;
  final TemplateKind? builtInKind;
  final String payloadPath;
  final String? description;
  final DateTime? createdAt;
  final String? sourceProfileId;
  final String? sourceProfileName;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': 1,
        'id': id,
        'name': name,
        'description': description,
        'createdAt': createdAt?.toUtc().toIso8601String(),
        'sourceProfileId': sourceProfileId,
        'sourceProfileName': sourceProfileName,
      };

  static ProfileTemplate fromCustomJson(
    Map<String, dynamic> json, {
    required String payloadPath,
  }) {
    final id = json['id'];
    final name = json['name'];
    if (id is! String || id.trim().isEmpty || name is! String || name.trim().isEmpty) {
      throw const ProfileRegistryException(
        'Custom template metadata missing valid "id" or "name".',
      );
    }
    final descriptionRaw = json['description'];
    final createdRaw = json['createdAt'];
    final sourceProfileIdRaw = json['sourceProfileId'];
    final sourceProfileNameRaw = json['sourceProfileName'];
    final createdAt =
        createdRaw is String ? DateTime.tryParse(createdRaw)?.toUtc() : null;
    return ProfileTemplate(
      id: id,
      name: name,
      isBuiltIn: false,
      payloadPath: payloadPath,
      description: descriptionRaw is String ? descriptionRaw : null,
      createdAt: createdAt,
      sourceProfileId:
          sourceProfileIdRaw is String ? sourceProfileIdRaw : null,
      sourceProfileName:
          sourceProfileNameRaw is String ? sourceProfileNameRaw : null,
    );
  }
}

/// Git repository and branch status inside a single profile directory.
class ProfileGitStatus {
  const ProfileGitStatus({
    required this.isGitRepo,
    required this.hasOriginRemote,
    required this.detachedHead,
    required this.unbornHead,
    required this.localBranches,
    required this.isDirty,
    required this.dirtyFiles,
    this.originUrl,
    this.currentBranch,
    this.rebaseBranch,
    this.headSha,
    this.conflictedFiles = const <String>[],
    this.rebaseInProgress = false,
    this.mergeInProgress = false,
    this.aheadCount = 0,
    this.behindCount = 0,
    this.aheadCommits = const <String>[],
    this.behindCommits = const <String>[],
    this.pullRebaseCommand,
  });

  final bool isGitRepo;
  final bool hasOriginRemote;
  final String? originUrl;
  final String? currentBranch;
  final String? rebaseBranch;
  final bool detachedHead;
  final bool unbornHead;
  final String? headSha;
  final List<String> localBranches;
  final bool isDirty;
  final List<String> dirtyFiles;
  final List<String> conflictedFiles;
  final bool rebaseInProgress;
  final bool mergeInProgress;
  final int aheadCount;
  final int behindCount;
  final List<String> aheadCommits;
  final List<String> behindCommits;
  final String? pullRebaseCommand;

  String? get effectiveBranch => currentBranch ?? rebaseBranch;

  bool get hasUnmergedConflicts =>
      conflictedFiles.isNotEmpty || rebaseInProgress || mergeInProgress;

  bool get isBehindRemote => behindCount > 0;

  bool get isDiverged => aheadCount > 0 && behindCount > 0;

  bool get hasGitConflictOrDivergence => hasUnmergedConflicts || behindCount > 0;
}

/// Outcome of `ProfileManager.switchProfile`.
class ProfileSwitchResult {
  const ProfileSwitchResult({
    required this.success,
    required this.lockBusy,
    this.previousProfileId,
    this.activeProfile,
    this.syncResult,
    this.errorMessage,
  });

  final bool success;
  final String? previousProfileId;
  final AgentProfile? activeProfile;
  final EngineResult? syncResult;
  final bool lockBusy;
  final String? errorMessage;
}

/// Outcome of `ProfileManager.checkoutBranch`.
class GitBranchSwitchResult {
  const GitBranchSwitchResult({
    required this.success,
    required this.conflictDetected,
    required this.dirtyFiles,
    this.previousBranch,
    this.currentBranch,
    this.checkReport,
    this.syncResult,
    this.errorMessage,
  });

  final bool success;
  final String? previousBranch;
  final String? currentBranch;
  final bool conflictDetected;
  final List<String> dirtyFiles;
  final CheckReport? checkReport;
  final EngineResult? syncResult;
  final String? errorMessage;
}

/// Outcome of `ProfileManager.applyTemplate`.
class TemplateApplyResult {
  const TemplateApplyResult({
    required this.createdCount,
    required this.overwrittenCount,
    required this.skippedCount,
    this.syncResult,
  });

  final int createdCount;
  final int overwrittenCount;
  final int skippedCount;
  final EngineResult? syncResult;
}

class ProfileNotFoundException implements Exception {
  const ProfileNotFoundException(this.profileId);

  final String profileId;

  @override
  String toString() => 'ProfileNotFoundException: profile not found "$profileId"';
}

class ProfileValidationException implements Exception {
  const ProfileValidationException(this.message);

  final String message;

  @override
  String toString() => 'ProfileValidationException: $message';
}

class ProfileConflictException implements Exception {
  const ProfileConflictException(this.message);

  final String message;

  @override
  String toString() => 'ProfileConflictException: $message';
}

class ProfileRegistryException implements Exception {
  const ProfileRegistryException(this.message);

  final String message;

  @override
  String toString() => 'ProfileRegistryException: $message';
}

class TemplateNotFoundException implements Exception {
  const TemplateNotFoundException(this.templateId);

  final String templateId;

  @override
  String toString() =>
      'TemplateNotFoundException: template not found "$templateId"';
}
