import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_desktop/app/app.dart';
import 'package:agent_sync_desktop/features/profiles/profiles_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _FakeEngine implements AgentSyncEngine {
  @override
  Future<CliRuntimeStatus> checkRuntimeAvailable() async =>
      const CliRuntimeStatus(isAvailable: true, shellPath: '/bin/bash');

  @override
  Future<EngineResult> initConfig({
    required String targetDir,
    required TemplateKind template,
    bool initGit = false,
    bool force = false,
    CancellationToken? cancelToken,
  }) async {
    Directory(p.join(targetDir, 'global')).createSync(recursive: true);
    File(p.join(targetDir, 'global', 'instructions.md'))
        .writeAsStringSync('# Instructions\nTemplate: ${template.cliValue}\n');
    return const EngineResult(
      exitCode: 0,
      stdout: 'ok',
      stderr: '',
      duration: Duration.zero,
      executable: '/bin/bash',
      arguments: <String>[],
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
  }) async =>
      const EngineResult(
        exitCode: 0,
        stdout: 'ok',
        stderr: '',
        duration: Duration.zero,
        executable: '/bin/bash',
        arguments: <String>[],
      );

  @override
  Future<DoctorReport> doctor({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async =>
      DoctorReport(
        toolDir: '/tool',
        configDir: agentsDir,
        homeDir: '/home',
        items: const <DoctorCheckItem>[],
        failureCount: 0,
        warningCount: 0,
        okCount: 1,
        exitCode: 0,
        rawOutput: 'ok',
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('ProfilesController', () {
    late Directory tempRoot;
    late String homeDir;
    late String defaultDir;
    late String stateDir;
    late EnvContext env;

    setUp(() {
      tempRoot =
          Directory.systemTemp.createTempSync('agent_sync_prof_ctrl_unit_');
      homeDir = p.join(tempRoot.path, 'home');
      defaultDir = p.join(homeDir, '.agent-config');
      stateDir = p.join(tempRoot.path, 'state');
      Directory(homeDir).createSync(recursive: true);

      env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: defaultDir,
        appDataDirOverride: stateDir,
        isIsolatedTestModeOverride: true,
      );
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('creates, clones, saves custom template, and deletes custom template/profile', () async {
      final container = ProviderContainer(
        overrides: [
          envContextProvider.overrideWithValue(env),
          agentSyncEngineProvider.overrideWithValue(_FakeEngine()),
          workspaceAutoBootstrapProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      final ws = container.read(workspaceControllerProvider.notifier);
      await ws.bootstrap();
      await ws.initializeFromTemplate(
        template: TemplateKind.minimal,
        targetDir: defaultDir,
        initGit: false,
      );

      final profCtrl = container.read(profilesControllerProvider.notifier);
      final work = await profCtrl.createFromTemplate(
        name: 'work-profile',
        templateId: 'standard',
        isBuiltIn: true,
        builtInKind: TemplateKind.standard,
        initGit: false,
        setActive: true,
      );
      expect(work, isNotNull);
      expect(
        container.read(workspaceControllerProvider).activeProfile?.id,
        work!.id,
      );

      final cloned = await profCtrl.cloneProfile(
        sourceProfileId: work.id,
        newName: 'work-clone',
        setActive: false,
      );
      expect(cloned, isNotNull);

      final customTmpl = await profCtrl.saveAsTemplate(
        profileId: work.id,
        templateName: 'my-team-preset',
        description: 'Custom preset',
      );
      expect(customTmpl, isNotNull);
      expect(
        container
            .read(workspaceControllerProvider)
            .templates
            .any((ProfileTemplate t) => t.id == 'my-team-preset'),
        isTrue,
      );

      expect(await profCtrl.deleteProfile(cloned!.id), isTrue);
      expect(await profCtrl.deleteCustomTemplate('my-team-preset'), isTrue);
    });
  });
}
