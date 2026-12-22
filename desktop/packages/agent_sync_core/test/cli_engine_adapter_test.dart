import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _RecordedCall {
  const _RecordedCall({
    required this.executable,
    required this.arguments,
    required this.environment,
  });

  final String executable;
  final List<String> arguments;
  final Map<String, String>? environment;
}

class _FakeProcessRunner implements ProcessRunner {
  _FakeProcessRunner({this.responder});

  final EngineResult Function(
    String executable,
    List<String> arguments,
    Map<String, String>? environment,
  )? responder;

  final List<_RecordedCall> calls = <_RecordedCall>[];

  @override
  Future<EngineResult> run({
    required String executable,
    required List<String> arguments,
    Map<String, String>? environment,
    String? workingDirectory,
    Duration timeout = const Duration(seconds: 60),
    CancellationToken? cancelToken,
  }) async {
    calls.add(
      _RecordedCall(
        executable: executable,
        arguments: List<String>.from(arguments),
        environment: environment == null
            ? null
            : Map<String, String>.from(environment),
      ),
    );
    if (responder != null) {
      return responder!(executable, arguments, environment);
    }
    return EngineResult(
      exitCode: 0,
      stdout: 'OK\n',
      stderr: '',
      duration: const Duration(milliseconds: 5),
      executable: executable,
      arguments: arguments,
    );
  }
}

void main() {
  group('CliEngineAdapter (mocked ProcessRunner)', () {
    late Directory tempRoot;
    late String homeDir;
    late String agentsDir;
    late EnvContext posixEnv;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_cli_mock_');
      // The mocked shell uses POSIX separators, even on a Windows test host.
      final root = tempRoot.path.replaceAll(Platform.pathSeparator, '/');
      homeDir = p.posix.join(root, 'home');
      agentsDir = p.posix.join(root, 'agents');
      Directory(p.join(agentsDir, 'skills')).createSync(recursive: true);
      Directory(p.join(agentsDir, 'global')).createSync(recursive: true);
      File(p.join(agentsDir, 'global', 'instructions.md'))
          .writeAsStringSync('# Global\n');

      posixEnv = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: agentsDir,
        toolDirOverride: '/sandbox/tool',
        appDataDirOverride: p.join(tempRoot.path, 'state'),
        isIsolatedTestModeOverride: true,
        isWindowsOverride: false,
      );
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('sync passes --only/--agents-dir/--home, acquires SyncLock, and never passes --adopt', () async {
      final runner = _FakeProcessRunner();
      final adapter = CliEngineAdapter(
        env: posixEnv,
        processRunner: runner,
        isWindowsOverride: false,
      );

      final res = await adapter.sync(
        agentsDir: agentsDir,
        scope: SyncScope.rules,
        verbose: true,
      );
      expect(res.isSuccess, isTrue);
      expect(runner.calls, hasLength(1));

      final call = runner.calls.single;
      expect(call.executable, '/bin/bash');
      expect(call.arguments.first, '/sandbox/tool/bin/agent-sync');
      expect(call.arguments, containsAllInOrder(<String>['sync', '--only', 'rules']));
      expect(call.arguments, contains('--agents-dir'));
      expect(call.arguments, contains('--home'));
      expect(call.arguments, isNot(contains('--adopt')));
      expect(call.environment?['AGENTS_NO_SCHEDULE_LOAD'], '1');
      expect(
        Directory(p.join(agentsDir, '.generated', 'sync.lock')).existsSync(),
        isFalse,
      );
    });

    test('checkAll uses AGENTS_DIR env and NEVER passes --agents-dir flag', () async {
      final runner = _FakeProcessRunner();
      final adapter = CliEngineAdapter(
        env: posixEnv,
        processRunner: runner,
        isWindowsOverride: false,
      );

      final report = await adapter.checkAll(agentsDir: agentsDir);
      expect(report.passed, isTrue);
      expect(runner.calls, hasLength(3));

      expect(runner.calls[0].arguments, <String>[
        '/sandbox/tool/bin/agent-sync',
        'check',
        agentsDir,
      ]);
      expect(runner.calls[1].arguments, <String>[
        '/sandbox/tool/bin/agent-sync',
        'check-skills',
        p.posix.join(agentsDir, 'skills'),
      ]);
      expect(runner.calls[2].arguments[1], 'check-links');
      for (final call in runner.calls) {
        expect(call.arguments, isNot(contains('--agents-dir')));
        expect(call.environment?['AGENTS_DIR'], agentsDir);
      }
    });

    test('backupPush always passes -y and watchInstall passes --no-load in isolated mode', () async {
      final runner = _FakeProcessRunner(
        responder: (exe, args, env) {
          if (args.contains('backup')) {
            return EngineResult(
              exitCode: 0,
              stdout: 'OK — backed up abc1234 to origin/main.\n',
              stderr: '',
              duration: Duration.zero,
              executable: exe,
              arguments: args,
            );
          }
          return EngineResult(
            exitCode: 0,
            stdout: 'OK\n',
            stderr: '',
            duration: Duration.zero,
            executable: exe,
            arguments: args,
          );
        },
      );
      final adapter = CliEngineAdapter(
        env: posixEnv,
        processRunner: runner,
        isWindowsOverride: false,
      );

      final pushRes = await adapter.backupPush(
        agentsDir: agentsDir,
        message: 'chore: save snapshot',
      );
      expect(pushRes.success, isTrue);
      expect(pushRes.commitSha, 'abc1234');
      expect(runner.calls.first.arguments, contains('-y'));
      expect(
        runner.calls.first.arguments,
        containsAllInOrder(<String>['-m', 'chore: save snapshot']),
      );

      await adapter.watchInstall(agentsDir: agentsDir);
      expect(runner.calls.last.arguments, contains('--no-load'));
    });

    test('Windows builds powershell.exe invocation and probes Git Bash excluding System32', () async {
      final winEnv = EnvContext.fromEnvironment(
        environment: const <String, String>{
          'USERPROFILE': r'C:\Sandbox\User',
        },
        toolDirOverride: r'C:\Sandbox\Tool',
        appDataDirOverride: r'C:\Sandbox\State',
        isIsolatedTestModeOverride: true,
        isWindowsOverride: true,
      );

      final runner = _FakeProcessRunner();
      final missingAdapter = CliEngineAdapter(
        env: winEnv,
        processRunner: runner,
        isWindowsOverride: true,
        hostEnvOverride: const <String, String>{
          'ProgramFiles': r'C:\Program Files',
        },
        fileExistsOverride: (path) =>
            path.toLowerCase().contains(r'system32\bash.exe'),
        findExecutableOverride: (_) => null,
      );

      final missingStatus = await missingAdapter.checkRuntimeAvailable();
      expect(missingStatus.isAvailable, isFalse);
      expect(
        missingStatus.remediationCommand,
        'winget install --id Git.Git -e',
      );

      final foundAdapter = CliEngineAdapter(
        env: winEnv,
        processRunner: runner,
        isWindowsOverride: true,
        hostEnvOverride: const <String, String>{
          'ProgramFiles': r'C:\Program Files',
        },
        fileExistsOverride: (path) => path == r'C:\Program Files\Git\bin\bash.exe',
        findExecutableOverride: (_) => null,
      );
      final foundStatus = await foundAdapter.checkRuntimeAvailable();
      expect(foundStatus.isAvailable, isTrue);
      expect(foundStatus.shellPath, r'C:\Program Files\Git\bin\bash.exe');

      await foundAdapter.initConfig(
        targetDir: r'C:\Sandbox\User\.agent-config',
        template: TemplateKind.minimal,
        initGit: true,
      );
      final psCall = runner.calls.single;
      expect(psCall.executable, 'powershell.exe');
      expect(psCall.arguments, <String>[
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        r'C:\Sandbox\Tool\bin\agent-sync.ps1',
        'init',
        '--template',
        'minimal',
        '--agents-dir',
        r'C:\Sandbox\User\.agent-config',
        '--home',
        r'C:\Sandbox\User',
        '--git',
      ]);
    });
  });

  group('DartIoProcessRunner timeout & cancellation', () {
    const runner = DartIoProcessRunner();
    final sleeper = Platform.isWindows ? 'powershell.exe' : '/bin/sleep';
    final sleepArgs = Platform.isWindows
        ? <String>['-NoProfile', '-Command', 'Start-Sleep -Seconds 5']
        : <String>['5'];

    test('kills subprocess on timeout cleanly', () async {
      final res = await runner.run(
        executable: sleeper,
        arguments: sleepArgs,
        timeout: const Duration(milliseconds: 100),
      );
      expect(res.timedOut, isTrue);
      expect(res.isSuccess, isFalse);
    });

    test('kills subprocess on CancellationToken cancel', () async {
      final token = CancellationToken();
      Future<void>.delayed(
        const Duration(milliseconds: 80),
        token.cancel,
      );
      final res = await runner.run(
        executable: sleeper,
        arguments: sleepArgs,
        cancelToken: token,
      );
      expect(res.cancelled, isTrue);
      expect(res.isSuccess, isFalse);
    });
  });

  group('CliEngineAdapter real isolated CLI integration', () {
    late Directory tempRoot;
    late String homeDir;
    late String agentsDir;
    late String bareRemoteDir;
    late CliEngineAdapter adapter;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_real_cli_');
      homeDir = p.join(tempRoot.path, 'home');
      agentsDir = p.join(tempRoot.path, 'agents');
      bareRemoteDir = p.join(tempRoot.path, 'remote.git');
      Directory(homeDir).createSync(recursive: true);

      final env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: agentsDir,
        appDataDirOverride: p.join(tempRoot.path, 'state'),
        mcodeDataDirOverride: p.join(homeDir, '.minimax'),
        isIsolatedTestModeOverride: true,
      );
      adapter = CliEngineAdapter(env: env);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('runs init -> sync -> doctor -> checkAll -> backupDryRun -> backupPush -> watchStatus in isolated temp HOME', () async {
      final runtime = await adapter.checkRuntimeAvailable();
      expect(runtime.isAvailable, isTrue);

      final initRes = await adapter.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.standard,
        initGit: true,
      );
      expect(initRes.isSuccess, isTrue, reason: initRes.combinedOutput);

      final syncRes = await adapter.sync(agentsDir: agentsDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);

      final doctorReport = await adapter.doctor(agentsDir: agentsDir);
      expect(doctorReport.isHealthy, isTrue, reason: doctorReport.rawOutput);
      expect(doctorReport.failureCount, 0);

      final checkReport = await adapter.checkAll(agentsDir: agentsDir);
      expect(
        checkReport.passed,
        isTrue,
        reason: checkReport.allViolations.join('\n'),
      );

      // Backup dry-run before remote configured.
      final noRemotePreview = await adapter.backupDryRun(agentsDir: agentsDir);
      expect(noRemotePreview.status, BackupStatus.noRemote,
          reason: noRemotePreview.rawOutput);

      // Configure local bare remote & git identity strictly inside temp agentsDir.
      await Process.run('git', <String>['init', '--bare', bareRemoteDir]);
      await Process.run('git', <String>[
        '-C',
        agentsDir,
        'config',
        'user.email',
        'test@example.com',
      ]);
      await Process.run('git', <String>[
        '-C',
        agentsDir,
        'config',
        'user.name',
        'Agent Sync Test',
      ]);
      await Process.run('git', <String>[
        '-C',
        agentsDir,
        'remote',
        'add',
        'origin',
        bareRemoteDir,
      ]);

      final pendingPreview = await adapter.backupDryRun(agentsDir: agentsDir);
      expect(pendingPreview.status, BackupStatus.pendingChanges);
      expect(pendingPreview.canBackup, isTrue);

      final pushRes = await adapter.backupPush(
        agentsDir: agentsDir,
        message: 'chore: initial isolated backup',
      );
      expect(pushRes.success, isTrue, reason: pushRes.errorMessage);
      expect(pushRes.status, BackupStatus.pushed);
      expect(pushRes.commitSha, isNotNull);

      final cleanPreview = await adapter.backupDryRun(agentsDir: agentsDir);
      expect(cleanPreview.status, BackupStatus.clean);

      final watchRes = await adapter.watchInstall(agentsDir: agentsDir);
      expect(watchRes.isSuccess, isTrue, reason: watchRes.combinedOutput);

      final watchStatus = await adapter.watchStatus(agentsDir: agentsDir);
      expect(watchStatus.installed, !Platform.isWindows);
      if (Platform.isWindows) {
        // Windows uses the desktop listener instead of an OS watcher.
        expect(watchStatus.rawOutput, contains('desktop file listener'));
        expect(watchStatus.loaded, isFalse);
        expect(watchStatus.configPath, isNull);
      } else {
        expect(watchStatus.loaded, isFalse);
      }
    }, timeout: Platform.isWindows ? const Timeout(Duration(minutes: 3)) : null);

    test('backup reports consolidated budget failures before any push', () async {
      final init = await adapter.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
        initGit: true,
      );
      expect(init.isSuccess, isTrue, reason: init.combinedOutput);
      final remote = await Process.run(
        'git',
        ['-C', agentsDir, 'remote', 'add', 'origin', bareRemoteDir],
      );
      expect(remote.exitCode, 0, reason: remote.stderr.toString());
      final body = '${'0123456789' * 8}\n' * 160;
      File(p.join(agentsDir, 'rules', 'large.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('---\ntrigger: always_on\n---\n$body');
      final sync = await adapter.sync(agentsDir: agentsDir);
      expect(sync.isSuccess, isTrue, reason: sync.combinedOutput);
      final preview = await adapter.backupDryRun(agentsDir: agentsDir);
      expect(preview.status, BackupStatus.checkFailed);
      expect(preview.errorMessage, contains('AGENTS.consolidated.md'));
      final push = await adapter.backupPush(
        agentsDir: agentsDir,
        message: 'Blocked by budget validation',
      );
      expect(push.status, BackupStatus.checkFailed);
      expect(push.errorMessage, contains('AGENTS.consolidated.md'));
    });

    test('checkAll validates rules/*.md in custom-named profile directories', () async {
      final customProfileDir = p.join(tempRoot.path, 'custom-profile');
      final initRes = await adapter.initConfig(
        targetDir: customProfileDir,
        template: TemplateKind.minimal,
      );
      expect(initRes.isSuccess, isTrue, reason: initRes.combinedOutput);

      // Valid baseline custom profile passes checkAll.
      final validReport = await adapter.checkAll(agentsDir: customProfileDir);
      expect(
        validReport.passed,
        isTrue,
        reason: validReport.allViolations.join('\n'),
      );

      // Invalid rule (trigger: glob without paths) must fail checkAll even
      // though lib/validate.sh skips rules/*.md outside .agent-config.
      final badGlobFile = File(p.join(customProfileDir, 'rules', 'bad-glob.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          '---\ndescription: Bad glob\ntrigger: glob\n---\nBody\n',
        );

      final badGlobReport = await adapter.checkAll(agentsDir: customProfileDir);
      expect(badGlobReport.passed, isFalse);
      expect(badGlobReport.instructionAndRuleResult.passed, isFalse);
      expect(badGlobReport.instructionAndRuleResult.exitCode, isNonZero);
      expect(
        badGlobReport.allViolations.any(
          (v) => v.contains("trigger 'glob' requires non-empty 'paths'"),
        ),
        isTrue,
        reason: badGlobReport.allViolations.join('\n'),
      );

      // Remove bad-glob and test >24000 byte rule cap.
      badGlobFile.deleteSync();
      final oversizedRule = File(
        p.join(customProfileDir, 'rules', 'too-big.md'),
      )..writeAsStringSync(
          '---\ntrigger: always_on\n---\n${'a' * 24001}\n',
        );
      addTearDown(() {
        if (oversizedRule.existsSync()) oversizedRule.deleteSync();
      });

      final oversizedReport = await adapter.checkAll(
        agentsDir: customProfileDir,
      );
      expect(oversizedReport.passed, isFalse);
      expect(oversizedReport.instructionAndRuleResult.passed, isFalse);
      expect(
        oversizedReport.allViolations.any(
          (v) => v.contains('exceeds 24000-byte per-file rule cap'),
        ),
        isTrue,
        reason: oversizedReport.allViolations.join('\n'),
      );
      oversizedRule.deleteSync();

      // Non-UTF-8 rule file must fail checkAll cleanly without throwing FileSystemException.
      final badUtf8Rule = File(p.join(customProfileDir, 'rules', 'bad-utf8.md'))
        ..writeAsBytesSync(<int>[0xff, 0xfe, 0x80]);
      addTearDown(() {
        if (badUtf8Rule.existsSync()) badUtf8Rule.deleteSync();
      });
      final badUtf8Report = await adapter.checkAll(agentsDir: customProfileDir);
      expect(badUtf8Report.passed, isFalse);
      expect(
        badUtf8Report.allViolations.any((v) => v.contains('bad-utf8.md')),
        isTrue,
        reason: badUtf8Report.allViolations.join('\n'),
      );
      expect(
        badUtf8Report.allViolations.any((v) => v.contains('exceeds 24000-byte')),
        isFalse,
        reason: badUtf8Report.allViolations.join('\n'),
      );
    });
  });
}
