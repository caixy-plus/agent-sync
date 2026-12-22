import 'dart:async';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/app/navigation.dart';
import 'package:agent_sync_desktop/core/system/window_tray_coordinator.dart';
import 'package:agent_sync_desktop/core/watcher/directory_watcher_service.dart';
import 'package:agent_sync_desktop/shared/services/desktop_opener.dart';
import 'package:agent_sync_desktop/shared/services/native_file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class StubNativeFilePicker implements NativeFilePicker {
  String? nextDirectory;
  String? nextZipFile;
  String? nextSaveFile;

  @override
  Future<String?> pickDirectory({
    String? initialDirectory,
    String? prompt,
  }) async =>
      nextDirectory;

  @override
  Future<String?> pickZipFile({
    String? initialDirectory,
    String? prompt,
  }) async =>
      nextZipFile;

  @override
  Future<String?> pickSaveFile({
    String? initialDirectory,
    String? defaultFileName,
    String? prompt,
    List<String> allowedExtensions = const <String>[],
  }) async =>
      nextSaveFile;
}

class StubDesktopOpener implements DesktopOpener {
  final List<String> openedDirs = <String>[];
  final List<String> openedFiles = <String>[];

  @override
  Future<EngineResult> openDirectory(String dirPath) async {
    openedDirs.add(dirPath);
    return EngineResult(
      exitCode: 0,
      stdout: '',
      stderr: '',
      duration: Duration.zero,
      executable: 'open',
      arguments: <String>[dirPath],
    );
  }

  @override
  Future<EngineResult> openFile(String filePath) async {
    openedFiles.add(filePath);
    return EngineResult(
      exitCode: 0,
      stdout: '',
      stderr: '',
      duration: Duration.zero,
      executable: 'open',
      arguments: <String>[filePath],
    );
  }
}

class RecordingProcessRunner implements ProcessRunner {
  final List<({String exe, List<String> args, String? cwd})> calls =
      <({String exe, List<String> args, String? cwd})>[];

  @override
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 60),
    CancellationToken? cancelToken,
  }) async {
    calls.add((exe: executable, args: arguments, cwd: workingDirectory));
    return EngineResult(
      exitCode: 0,
      stdout: '',
      stderr: '',
      duration: Duration.zero,
      executable: executable,
      arguments: arguments,
    );
  }
}

class StubAgentSyncEngine implements AgentSyncEngine {
  StubAgentSyncEngine({required this.env});

  final EnvContext env;
  int initCalls = 0;
  int syncCalls = 0;
  int doctorCalls = 0;
  TemplateKind? lastInitTemplate;
  bool lastInitGit = false;
  SyncScope? lastSyncScope;
  bool throwLockBusyOnSync = false;
  bool failNextSync = false;
  Completer<void>? pendingSyncCompleter;
  CliRuntimeStatus runtimeStatusOverride =
      const CliRuntimeStatus(isAvailable: true, shellPath: '/bin/bash');

  @override
  Future<CliRuntimeStatus> checkRuntimeAvailable() async =>
      runtimeStatusOverride;

  @override
  Future<EngineResult> initConfig({
    required String targetDir,
    required TemplateKind template,
    bool initGit = false,
    bool force = false,
    CancellationToken? cancelToken,
  }) async {
    initCalls++;
    lastInitTemplate = template;
    lastInitGit = initGit;
    seedCanonicalDir(targetDir, template: template);
    return EngineResult(
      exitCode: 0,
      stdout: 'initialized $targetDir\n',
      stderr: '',
      duration: Duration.zero,
      executable: '/bin/bash',
      arguments: const <String>['init'],
    );
  }

  @override
  Future<EngineResult> sync({
    required String agentsDir,
    SyncScope scope = SyncScope.all,
    bool verbose = false,
    bool quiet = false,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) async {
    syncCalls++;
    lastSyncScope = scope;
    if (pendingSyncCompleter != null) {
      await pendingSyncCompleter!.future;
    }
    if (throwLockBusyOnSync) {
      throw SyncLockBusyException(p.join(agentsDir, '.generated', 'sync.lock'));
    }
    if (failNextSync) {
      failNextSync = false;
      return const EngineResult(
        exitCode: 1,
        stdout: '',
        stderr: 'sync failed\n',
        duration: Duration.zero,
        executable: '/bin/bash',
        arguments: <String>['sync'],
      );
    }
    return EngineResult(
      exitCode: 0,
      stdout: 'synced $agentsDir\n',
      stderr: '',
      duration: Duration.zero,
      executable: '/bin/bash',
      arguments: const <String>['sync'],
    );
  }

  @override
  Future<DoctorReport> doctor({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async {
    doctorCalls++;
    return DoctorReport(
      toolDir: env.toolDir,
      configDir: agentsDir,
      homeDir: env.homeDir,
      items: const <DoctorCheckItem>[
        DoctorCheckItem(
          section: 'Environment',
          status: DoctorItemStatus.ok,
          message: 'Bash runtime available',
        ),
        DoctorCheckItem(
          section: 'Agent Links',
          status: DoctorItemStatus.ok,
          message: 'All 5 agents verified',
        ),
      ],
      failureCount: 0,
      warningCount: 0,
      okCount: 2,
      exitCode: 0,
      rawOutput: '[OK] Bash runtime available\n[OK] All 5 agents verified\n',
    );
  }

  @override
  Future<CheckReport> checkAll({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async =>
      const CheckReport(
        passed: true,
        instructionAndRuleResult: CheckPhaseResult(
          phase: 'check',
          exitCode: 0,
          passed: true,
          stdout: 'ok',
          stderr: '',
          violations: <String>[],
        ),
      );

  @override
  Future<BackupPreview> backupDryRun({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async =>
      const BackupPreview(
        status: BackupStatus.notGitRepo,
        isGitRepo: false,
        hasOriginRemote: false,
        detachedHead: false,
        uncommittedFiles: <String>[],
        unpushedCommits: <String>[],
        isClean: true,
        rawOutput: '',
      );

  @override
  Future<BackupResult> backupPush({
    required String agentsDir,
    required String message,
    bool syncBefore = true,
    bool verifyBefore = true,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) async =>
      const BackupResult(
        status: BackupStatus.notGitRepo,
        success: false,
        wasNoOp: false,
        isDiverged: false,
        aheadCount: 0,
        behindCount: 0,
        rawResult: EngineResult(
          exitCode: 1,
          stdout: '',
          stderr: 'not a git repo',
          duration: Duration.zero,
          executable: '/bin/bash',
          arguments: <String>[],
        ),
      );

  @override
  Future<WatchStatus> watchStatus({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async =>
      const WatchStatus(
        platform: 'macos',
        installed: false,
        loaded: false,
        recentErrors: <String>[],
        rawOutput: '',
      );

  @override
  Future<EngineResult> watchInstall({
    required String agentsDir,
    bool noLoad = false,
    CancellationToken? cancelToken,
  }) async =>
      const EngineResult(
        exitCode: 0,
        stdout: '',
        stderr: '',
        duration: Duration.zero,
        executable: '/bin/bash',
        arguments: <String>[],
      );

  @override
  Future<EngineResult> watchUninstall({
    required String agentsDir,
    bool noLoad = false,
    CancellationToken? cancelToken,
  }) async =>
      const EngineResult(
        exitCode: 0,
        stdout: '',
        stderr: '',
        duration: Duration.zero,
        executable: '/bin/bash',
        arguments: <String>[],
      );

  Future<EngineResult> runRaw(
    List<String> args, {
    String? agentsDir,
    Duration? timeout,
    CancellationToken? cancelToken,
  }) async =>
      const EngineResult(
        exitCode: 0,
        stdout: '',
        stderr: '',
        duration: Duration.zero,
        executable: '/bin/bash',
        arguments: <String>[],
      );
}

void seedCanonicalDir(
  String dirPath, {
  TemplateKind template = TemplateKind.standard,
}) {
  Directory(p.join(dirPath, 'global', 'claude')).createSync(recursive: true);
  Directory(p.join(dirPath, 'rules')).createSync(recursive: true);
  Directory(p.join(dirPath, 'skills', 'code-review'))
      .createSync(recursive: true);
  Directory(p.join(dirPath, 'skills', 'heavy-skill'))
      .createSync(recursive: true);
  Directory(p.join(dirPath, 'agents')).createSync(recursive: true);

  File(p.join(dirPath, 'global', 'instructions.md')).writeAsStringSync(
    '# Global Instructions\n'
    'Keep instructions concise and deterministic.\n',
  );
  File(p.join(dirPath, 'global', 'claude', 'instructions.md'))
      .writeAsStringSync(
    '# Claude Overlay\n@../instructions.md\n',
  );

  File(p.join(dirPath, 'rules', 'tool-guidance.md')).writeAsStringSync(
    '---\n'
    'trigger: always_on\n'
    'description: Classify tool failures before retrying\n'
    '---\n'
    '# Tool Guidance\nAlways classify errors.\n',
  );
  if (template == TemplateKind.standard) {
    File(p.join(dirPath, 'rules', 'frontend-ui.md')).writeAsStringSync(
      '---\n'
      'trigger: glob\n'
      'globs:\n'
      '  - "**/*.dart"\n'
      'description: Flutter UI guidelines\n'
      '---\n'
      '# Frontend UI\nUse semantic tokens.\n',
    );
  }

  File(p.join(dirPath, 'skills', 'code-review', 'SKILL.md')).writeAsStringSync(
    '---\n'
    'name: code-review\n'
    'description: Review diffs systematically\n'
    '---\n'
    '# Code Review\nCheck behavior and tests.\n',
  );
  File(p.join(dirPath, 'skills', 'heavy-skill', 'SKILL.md')).writeAsStringSync(
    '---\n'
    'name: heavy-skill\n'
    'description: Heavyweight audit skill\n'
    '---\n'
    '# Heavy Skill\nDetails.\n',
  );
  File(p.join(dirPath, 'skills', 'skills-exclude.md')).writeAsStringSync(
    '# Skill Exclusions (Per-Agent)\n'
    '# Preserved comment line\n\n'
    '## all\n'
    '- `heavy-skill` — only needed manually\n',
  );

  File(p.join(dirPath, 'agents', 'diff-auditor.md')).writeAsStringSync(
    '---\n'
    'name: diff-auditor\n'
    'description: Read-only diff reviewer\n'
    'model: sonnet\n'
    'tools:\n'
    '  - Read\n'
    '  - Grep\n'
    '---\n'
    '# Diff Auditor\nInspect changes read-only.\n',
  );
}

class IsolatedWidgetSandbox {
  IsolatedWidgetSandbox._({
    required this.tempRoot,
    required this.homeDir,
    required this.defaultAgentsDir,
    required this.stateDir,
    required this.env,
    required this.engine,
    required this.picker,
    required this.opener,
    required this.processRunner,
  });

  factory IsolatedWidgetSandbox.create({bool seedWorkspace = true}) {
    final root = Directory.systemTemp.createTempSync('agent_sync_widget_test_');
    final home = p.join(root.path, 'home');
    final agents = p.join(home, '.agent-config');
    final state = p.join(root.path, 'state');
    Directory(home).createSync(recursive: true);

    if (seedWorkspace) {
      seedCanonicalDir(agents);
    }

    final baseToolDir = EnvContext.fromEnvironment().toolDir;
    final env = EnvContext.fromEnvironment(
      homeDirOverride: home,
      defaultAgentsDirOverride: agents,
      appDataDirOverride: state,
      mcodeDataDirOverride: p.join(home, '.minimax'),
      toolDirOverride: baseToolDir,
      isIsolatedTestModeOverride: true,
    );

    return IsolatedWidgetSandbox._(
      tempRoot: root,
      homeDir: home,
      defaultAgentsDir: agents,
      stateDir: state,
      env: env,
      engine: StubAgentSyncEngine(env: env),
      picker: StubNativeFilePicker(),
      opener: StubDesktopOpener(),
      processRunner: RecordingProcessRunner(),
    );
  }

  final Directory tempRoot;
  final String homeDir;
  final String defaultAgentsDir;
  final String stateDir;
  final EnvContext env;
  final StubAgentSyncEngine engine;
  final StubNativeFilePicker picker;
  final StubDesktopOpener opener;
  final RecordingProcessRunner processRunner;

  void addUnmanagedSkillToHome(String skillName) {
    final skillDir = p.join(homeDir, '.claude', 'skills', skillName);
    Directory(skillDir).createSync(recursive: true);
    File(p.join(skillDir, 'SKILL.md')).writeAsStringSync(
      '---\nname: $skillName\ndescription: Unmanaged skill\n---\nBody\n',
    );
  }

  Widget buildApp({
    ThemeMode themeMode = ThemeMode.light,
    AppTab initialTab = AppTab.overview,
    AgentCliLauncher? cliLauncher,
    ProcessRunner? processRunnerOverride,
    AgentSyncEngine? engineOverride,
    WindowTrayCoordinator? trayCoordinatorOverride,
    DirectoryWatcherService? watcherOverride,
    List<Override> extraOverrides = const <Override>[],
  }) {
    final effectiveRunner = processRunnerOverride ?? processRunner;
    final effectiveEngine = engineOverride ?? engine;
    final launcher = cliLauncher ??
        AgentCliLauncher(
          env: env,
          processRunner: effectiveRunner,
          probeStandardLocations: false,
          standardSearchDirsOverride: const <String>[],
          hostEnvOverride: const <String, String>{},
          isExecutableOverride: (_) => false,
        );

    return ProviderScope(
      overrides: [
        envContextProvider.overrideWithValue(env),
        themeModeProvider.overrideWithValue(themeMode),
        if (trayCoordinatorOverride != null)
          windowTrayCoordinatorProvider.overrideWithValue(
            trayCoordinatorOverride,
          ),
        agentSyncEngineProvider.overrideWithValue(effectiveEngine),
        if (watcherOverride != null)
          directoryWatcherServiceProvider.overrideWithValue(watcherOverride),
        nativeFilePickerProvider.overrideWithValue(picker),
        desktopOpenerProvider.overrideWithValue(opener),
        processRunnerProvider.overrideWithValue(effectiveRunner),
        agentCliLauncherProvider.overrideWithValue(launcher),
        navigationProvider.overrideWith(() => _InitialTabNotifier(initialTab)),
        ...extraOverrides,
      ],
      child: const AgentSyncApp(),
    );
  }

  void dispose() {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  }
}

class _InitialTabNotifier extends NavigationNotifier {
  _InitialTabNotifier(this.initial);

  final AppTab initial;

  @override
  AppTab build() => initial;
}

Future<void> setViewportSize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}
