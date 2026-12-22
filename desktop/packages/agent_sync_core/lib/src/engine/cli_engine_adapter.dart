import 'dart:io';

import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../lock/sync_lock.dart';
import '../models/budget_models.dart';
import '../models/engine_models.dart';
import '../models/enums.dart';
import '../parser/budget_calculator.dart';
import '../parser/frontmatter_parser.dart';
import 'agent_sync_engine.dart';
import 'backup_output_parser.dart';
import 'doctor_report_parser.dart';
import 'process_runner.dart';

/// Concrete [AgentSyncEngine] delegating to `bin/agent-sync` (POSIX) or
/// `bin/agent-sync.ps1` (Windows).
class CliEngineAdapter implements AgentSyncEngine {
  CliEngineAdapter({
    required this.env,
    ProcessRunner? processRunner,
    DoctorReportParser? doctorReportParser,
    BackupOutputParser? backupOutputParser,
    FrontmatterParser? frontmatterParser,
    BudgetCalculator? budgetCalculator,
    SyncLock Function(String agentsDir)? lockFactory,
    bool? isWindowsOverride,
    bool? isMacOSOverride,
    Map<String, String>? hostEnvOverride,
    bool Function(String path)? fileExistsOverride,
    String? Function(String executable)? findExecutableOverride,
    Duration defaultTimeout = const Duration(seconds: 60),
  })  : _runner = processRunner ?? const DartIoProcessRunner(),
        _doctorParser = doctorReportParser ?? const DoctorReportParser(),
        _backupParser = backupOutputParser ?? const BackupOutputParser(),
        _frontmatterParser = frontmatterParser ?? const FrontmatterParser(),
        _budgetCalculator = budgetCalculator ?? const BudgetCalculator(),
        _lockFactory =
            lockFactory ?? ((String dir) => SyncLock(agentsDir: dir)),
        _isWindows = isWindowsOverride ?? Platform.isWindows,
        _isMacOS = isMacOSOverride ?? Platform.isMacOS,
        _hostEnv = hostEnvOverride ?? Platform.environment,
        _fileExists =
            fileExistsOverride ?? ((String path) => File(path).existsSync()),
        _findExecutable = findExecutableOverride,
        _defaultTimeout = defaultTimeout;

  static const String gitBashInstallRemediation =
      'winget install --id Git.Git -e';

  final EnvContext env;
  final ProcessRunner _runner;
  final DoctorReportParser _doctorParser;
  final BackupOutputParser _backupParser;
  final FrontmatterParser _frontmatterParser;
  final BudgetCalculator _budgetCalculator;
  final SyncLock Function(String agentsDir) _lockFactory;
  final bool _isWindows;
  final bool _isMacOS;
  final Map<String, String> _hostEnv;
  final bool Function(String path) _fileExists;
  final String? Function(String executable)? _findExecutable;
  final Duration _defaultTimeout;

  @override
  Future<CliRuntimeStatus> checkRuntimeAvailable() async {
    if (!_isWindows) {
      const bashPath = '/bin/bash';
      final exists = _fileExists(bashPath);
      return CliRuntimeStatus(
        isAvailable: exists,
        shellPath: exists ? bashPath : null,
        missingReason: exists ? null : 'POSIX shell not found at $bashPath',
      );
    }

    final gitBashPath = await findGitBashPath();
    if (gitBashPath != null) {
      return CliRuntimeStatus(
        isAvailable: true,
        shellPath: gitBashPath,
      );
    }

    return const CliRuntimeStatus(
      isAvailable: false,
      missingReason:
          "Git Bash (bash.exe from Git for Windows) was not found. Install via '$gitBashInstallRemediation'",
      remediationCommand: gitBashInstallRemediation,
    );
  }

  /// Mirrors `Find-GitBash` in `bin/agent-sync.ps1:5-32` without ever picking
  /// `System32\bash.exe` (WSL launcher).
  Future<String?> findGitBashPath() async {
    if (!_isWindows) {
      return _fileExists('/bin/bash') ? '/bin/bash' : null;
    }

    final win = p.windows;
    final roots = <String>[];
    void addRoot(String? raw) {
      if (raw == null || raw.trim().isEmpty) return;
      final normalized = win.normalize(raw.trim());
      if (!roots.contains(normalized)) {
        roots.add(normalized);
      }
    }

    // 1. Probe git.exe --exec-path (3 parent levels) and git.exe path (2 parents).
    final gitExe = await _locateWindowsExecutable('git.exe');
    if (gitExe != null && gitExe.isNotEmpty) {
      final execPathRes = await _runner.run(
        executable: gitExe,
        arguments: const <String>['--exec-path'],
        environment: _hostEnv,
        timeout: const Duration(seconds: 5),
      );
      if (execPathRes.isSuccess) {
        final execOut = execPathRes.stdout.trim().split('\n').first.trim();
        if (execOut.isNotEmpty) {
          addRoot(
            win.dirname(win.dirname(win.dirname(execOut))),
          );
        }
      }
      addRoot(win.dirname(win.dirname(gitExe)));
    }

    // 2. Standard Git for Windows install roots.
    final programFiles = _hostEnv['ProgramFiles'];
    final programFilesX86 = _hostEnv['ProgramFiles(x86)'];
    final localAppData = _hostEnv['LOCALAPPDATA'];
    final userProfile = _hostEnv['USERPROFILE'];

    if (programFiles != null && programFiles.isNotEmpty) {
      addRoot(win.join(programFiles, 'Git'));
    }
    if (programFilesX86 != null && programFilesX86.isNotEmpty) {
      addRoot(win.join(programFilesX86, 'Git'));
    }
    if (localAppData != null && localAppData.isNotEmpty) {
      addRoot(win.join(localAppData, 'Programs', 'Git'));
    }
    if (userProfile != null && userProfile.isNotEmpty) {
      addRoot(win.join(userProfile, 'scoop', 'apps', 'git', 'current'));
    }

    // Pass 1: `<root>\bin\bash.exe`
    for (final root in roots) {
      final candidate = win.join(root, 'bin', 'bash.exe');
      if (!_isSystem32Bash(candidate) && _fileExists(candidate)) {
        return candidate;
      }
    }

    // Pass 2: `<root>\usr\bin\bash.exe`
    for (final root in roots) {
      final candidate = win.join(root, 'usr', 'bin', 'bash.exe');
      if (!_isSystem32Bash(candidate) && _fileExists(candidate)) {
        return candidate;
      }
    }

    return null;
  }

  Future<bool> isGitBashAvailable() async {
    return (await findGitBashPath()) != null;
  }

  @override
  Future<EngineResult> initConfig({
    required String targetDir,
    required TemplateKind template,
    bool initGit = false,
    bool force = false,
    CancellationToken? cancelToken,
  }) {
    final normalizedTarget = _pathCtx.normalize(targetDir);
    final args = <String>[
      'init',
      '--template',
      template.cliValue,
      '--agents-dir',
      normalizedTarget,
      '--home',
      env.homeDir,
      if (initGit) '--git',
      if (force) '--force',
    ];
    return _invokeCli(
      args,
      agentsDir: normalizedTarget,
      cancelToken: cancelToken,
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
    final normalizedAgentsDir = _pathCtx.normalize(agentsDir);
    final args = <String>[
      'sync',
      '--only',
      scope.cliValue,
      '--agents-dir',
      normalizedAgentsDir,
      '--home',
      env.homeDir,
      if (verbose) '-v',
      if (quiet) '-q',
    ];

    if (!acquireLock) {
      return _invokeCli(
        args,
        agentsDir: normalizedAgentsDir,
        extraEnvironment: const <String, String>{'AGENT_SYNC_LOCK_HELD': '1'},
        cancelToken: cancelToken,
      );
    }

    final lock = _lockFactory(normalizedAgentsDir);
    return lock.runWithLock(
      () => _invokeCli(
        args,
        agentsDir: normalizedAgentsDir,
        extraEnvironment: const <String, String>{'AGENT_SYNC_LOCK_HELD': '1'},
        cancelToken: cancelToken,
      ),
    );
  }

  @override
  Future<DoctorReport> doctor({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async {
    final normalizedAgentsDir = _pathCtx.normalize(agentsDir);
    final result = await _invokeCli(
      <String>[
        'doctor',
        '--agents-dir',
        normalizedAgentsDir,
        '--home',
        env.homeDir,
      ],
      agentsDir: normalizedAgentsDir,
      cancelToken: cancelToken,
    );
    return _doctorParser.parse(result);
  }

  @override
  Future<CheckReport> checkAll({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async {
    final normalizedAgentsDir = _pathCtx.normalize(agentsDir);
    final ctx = _pathCtx;

    // IMPORTANT: `bin/agent-sync` forwards `check*` directly to
    // `lib/validate.sh <subcmd> "$@"`. Passing `--agents-dir` after
    // the subcommand would treat it as a path! We rely on `AGENTS_DIR` in env.
    final checkRes = await _invokeCli(
      <String>['check', normalizedAgentsDir],
      agentsDir: normalizedAgentsDir,
      cancelToken: cancelToken,
    );
    var checkPhase = _toCheckPhase('check', checkRes);
    checkPhase = _mergeCustomProfileRuleChecks(
      checkPhase,
      normalizedAgentsDir,
    );

    CheckPhaseResult? skillsPhase;
    final skillsDir = ctx.join(normalizedAgentsDir, 'skills');
    if (Directory(skillsDir).existsSync()) {
      final skillsRes = await _invokeCli(
        <String>['check-skills', skillsDir],
        agentsDir: normalizedAgentsDir,
        cancelToken: cancelToken,
      );
      skillsPhase = _toCheckPhase('check-skills', skillsRes);
    }

    CheckPhaseResult? linksPhase;
    final linkCandidates = <String>[
      ctx.join(normalizedAgentsDir, 'global', 'instructions.md'),
      ctx.join(normalizedAgentsDir, 'global', 'claude', 'instructions.md'),
      ctx.join(normalizedAgentsDir, 'README.md'),
      ctx.join(normalizedAgentsDir, 'rules'),
      ctx.join(normalizedAgentsDir, 'skills'),
      ctx.join(normalizedAgentsDir, 'experience'),
      ctx.join(normalizedAgentsDir, 'agents'),
    ];
    final existingTargets = linkCandidates
        .where(
          (candidate) =>
              File(candidate).existsSync() ||
              Directory(candidate).existsSync(),
        )
        .toList();
    if (existingTargets.isNotEmpty) {
      final linksRes = await _invokeCli(
        <String>['check-links', ...existingTargets],
        agentsDir: normalizedAgentsDir,
        cancelToken: cancelToken,
      );
      linksPhase = _toCheckPhase('check-links', linksRes);
    }

    final passed = checkPhase.passed &&
        (skillsPhase?.passed ?? true) &&
        (linksPhase?.passed ?? true);

    return CheckReport(
      passed: passed,
      instructionAndRuleResult: checkPhase,
      skillsResult: skillsPhase,
      linksResult: linksPhase,
    );
  }

  @override
  Future<BackupPreview> backupDryRun({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async {
    final normalizedAgentsDir = _pathCtx.normalize(agentsDir);
    final originUrl = await _readOriginRemoteUrl(
      normalizedAgentsDir,
      cancelToken: cancelToken,
    );
    final result = await _invokeCli(
      <String>[
        'backup',
        '--dry-run',
        '--agents-dir',
        normalizedAgentsDir,
        '--home',
        env.homeDir,
      ],
      agentsDir: normalizedAgentsDir,
      cancelToken: cancelToken,
    );
    return _backupParser.parseDryRun(result, originUrl: originUrl);
  }

  @override
  Future<BackupResult> backupPush({
    required String agentsDir,
    required String message,
    bool syncBefore = true,
    bool verifyBefore = true,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  }) async {
    final normalizedAgentsDir = _pathCtx.normalize(agentsDir);
    final args = <String>[
      'backup',
      '-y',
      if (message.trim().isNotEmpty) ...<String>['-m', message.trim()],
      if (!syncBefore) '--no-sync',
      if (!verifyBefore) '--no-verify',
      '--agents-dir',
      normalizedAgentsDir,
      '--home',
      env.homeDir,
    ];
    final EngineResult result;
    if (!acquireLock) {
      result = await _invokeCli(
        args,
        agentsDir: normalizedAgentsDir,
        extraEnvironment: const <String, String>{'AGENT_SYNC_LOCK_HELD': '1'},
        cancelToken: cancelToken,
      );
    } else {
      final lock = _lockFactory(normalizedAgentsDir);
      result = await lock.runWithLock(
        () => _invokeCli(
          args,
          agentsDir: normalizedAgentsDir,
          extraEnvironment: const <String, String>{'AGENT_SYNC_LOCK_HELD': '1'},
          cancelToken: cancelToken,
        ),
      );
    }
    return _backupParser.parsePush(result);
  }

  @override
  Future<WatchStatus> watchStatus({
    required String agentsDir,
    CancellationToken? cancelToken,
  }) async {
    final normalizedAgentsDir = _pathCtx.normalize(agentsDir);
    final result = await _invokeCli(
      <String>[
        'watch',
        'status',
        '--agents-dir',
        normalizedAgentsDir,
        '--home',
        env.homeDir,
        if (env.isIsolatedTestMode) '--no-load',
      ],
      agentsDir: normalizedAgentsDir,
      cancelToken: cancelToken,
    );
    return _parseWatchStatus(result, normalizedAgentsDir);
  }

  @override
  Future<EngineResult> watchInstall({
    required String agentsDir,
    bool noLoad = false,
    CancellationToken? cancelToken,
  }) {
    final normalizedAgentsDir = _pathCtx.normalize(agentsDir);
    final effectiveNoLoad = noLoad || env.isIsolatedTestMode;
    return _invokeCli(
      <String>[
        'watch',
        'install',
        '--agents-dir',
        normalizedAgentsDir,
        '--home',
        env.homeDir,
        if (effectiveNoLoad) '--no-load',
      ],
      agentsDir: normalizedAgentsDir,
      cancelToken: cancelToken,
    );
  }

  @override
  Future<EngineResult> watchUninstall({
    required String agentsDir,
    bool noLoad = false,
    CancellationToken? cancelToken,
  }) {
    final normalizedAgentsDir = _pathCtx.normalize(agentsDir);
    final effectiveNoLoad = noLoad || env.isIsolatedTestMode;
    return _invokeCli(
      <String>[
        'watch',
        'uninstall',
        '--agents-dir',
        normalizedAgentsDir,
        '--home',
        env.homeDir,
        if (effectiveNoLoad) '--no-load',
      ],
      agentsDir: normalizedAgentsDir,
      cancelToken: cancelToken,
    );
  }

  p.Context get _pathCtx => _isWindows ? p.windows : p.posix;

  Future<EngineResult> removeSkill({
    required String agentsDir,
    required String name,
  }) {
    final profile = _pathCtx.normalize(agentsDir);
    return _invokeCli(
      <String>[
        'skill',
        'remove',
        '--agents-dir',
        profile,
        '--home',
        env.homeDir,
        '--',
        name,
      ],
      agentsDir: profile,
    );
  }

  Future<EngineResult> _invokeCli(
    List<String> subcommandArgs, {
    required String agentsDir,
    Map<String, String>? extraEnvironment,
    CancellationToken? cancelToken,
  }) {
    final childEnv = <String, String>{
      ...env.childEnv(
        agentsDir: agentsDir,
        isWindowsOverride: _isWindows,
      ),
      if (extraEnvironment != null) ...extraEnvironment,
    };
    if (_isWindows) {
      final ps1 = p.windows.join(env.toolDir, 'bin', 'agent-sync.ps1');
      return _runner.run(
        executable: 'powershell.exe',
        arguments: <String>[
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          ps1,
          ...subcommandArgs,
        ],
        environment: childEnv,
        timeout: _defaultTimeout,
        cancelToken: cancelToken,
      );
    }

    final bashEntry = p.posix.join(env.toolDir, 'bin', 'agent-sync');
    return _runner.run(
      executable: '/bin/bash',
      arguments: <String>[bashEntry, ...subcommandArgs],
      environment: childEnv,
      timeout: _defaultTimeout,
      cancelToken: cancelToken,
    );
  }

  Future<String?> _locateWindowsExecutable(String executable) async {
    if (_findExecutable != null) {
      return _findExecutable(executable);
    }
    final res = await _runner.run(
      executable: 'where.exe',
      arguments: <String>[executable],
      environment: _hostEnv,
      timeout: const Duration(seconds: 5),
    );
    if (!res.isSuccess) return null;
    for (final line in res.stdout.replaceAll('\r', '').split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }

  Future<String?> _readOriginRemoteUrl(
    String agentsDir, {
    CancellationToken? cancelToken,
  }) async {
    final gitDir = Directory(_pathCtx.join(agentsDir, '.git'));
    if (!gitDir.existsSync()) return null;
    final res = await _runner.run(
      executable: 'git',
      arguments: <String>['-C', agentsDir, 'remote', 'get-url', 'origin'],
      environment: env.childEnv(
        agentsDir: agentsDir,
        isWindowsOverride: _isWindows,
      ),
      timeout: const Duration(seconds: 5),
      cancelToken: cancelToken,
    );
    if (!res.isSuccess) return null;
    final url = res.stdout.trim();
    return url.isEmpty ? null : url;
  }

  static bool _isSystem32Bash(String path) {
    final normalized = path.replaceAll('/', '\\').toLowerCase();
    return normalized.endsWith('\\system32\\bash.exe');
  }

  CheckPhaseResult _mergeCustomProfileRuleChecks(
    CheckPhaseResult checkPhase,
    String normalizedAgentsDir,
  ) {
    final rulesDir = _pathCtx.join(normalizedAgentsDir, 'rules');
    if (!Directory(rulesDir).existsSync()) {
      return checkPhase;
    }

    final existingViolations = checkPhase.violations;
    String normalizeViolationForDedup(String v) {
      final colonIdx = v.indexOf(': ');
      if (colonIdx <= 0) return v;
      final rawPath = v.substring(0, colonIdx);
      final msg = v.substring(colonIdx);
      try {
        final f = File(rawPath);
        if (f.existsSync()) {
          return '${f.resolveSymbolicLinksSync()}$msg';
        }
      } on FileSystemException {
        // Keep rawPath on FS error.
      }
      return v;
    }

    final seenNormalized = existingViolations
        .map(normalizeViolationForDedup)
        .toSet();
    final extraViolations = <String>[];

    void addIfNew(String violation) {
      final norm = normalizeViolationForDedup(violation);
      if (seenNormalized.add(norm)) {
        extraViolations.add(violation);
      }
    }

    final rules = _frontmatterParser.loadRulesDir(rulesDir);
    for (final rule in rules) {
      for (final err in rule.validationErrors) {
        addIfNew(err);
      }
    }

    final BudgetMetrics budget = _budgetCalculator.evaluateWorkspace(
      normalizedAgentsDir,
      includeConsolidatedIfPresent: false,
    );
    for (final ruleItem in budget.ruleFiles) {
      if (ruleItem.status == BudgetStatus.error &&
          ruleItem.bytes > ruleItem.maxBytes) {
        addIfNew(
          '${ruleItem.path}: ${ruleItem.bytes} bytes exceeds ${ruleItem.maxBytes}-byte per-file rule cap',
        );
      }
    }
    for (final violation in budget.violations) {
      if (violation.startsWith(rulesDir)) {
        addIfNew(violation);
      }
    }

    if (extraViolations.isEmpty) {
      return checkPhase;
    }

    final mergedViolations = <String>[
      ...existingViolations,
      ...extraViolations,
    ];
    final extraText = extraViolations.join('\n');
    final updatedStdout = checkPhase.stdout.trim().isEmpty
        ? '$extraText\n'
        : '${checkPhase.stdout.trimRight()}\n$extraText\n';

    return CheckPhaseResult(
      phase: checkPhase.phase,
      exitCode: checkPhase.exitCode == 0 ? 1 : checkPhase.exitCode,
      passed: false,
      stdout: updatedStdout,
      stderr: checkPhase.stderr,
      violations: List<String>.unmodifiable(mergedViolations),
    );
  }

  static CheckPhaseResult _toCheckPhase(String phase, EngineResult result) {
    final violations = <String>[];
    for (final rawLine in result.stdout.replaceAll('\r', '').split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('OK ') || line.startsWith('OK—')) {
        continue;
      }
      violations.add(line);
    }
    if (!result.isSuccess && violations.isEmpty && result.stderr.trim().isNotEmpty) {
      violations.add(result.stderr.trim());
    }
    return CheckPhaseResult(
      phase: phase,
      exitCode: result.exitCode,
      passed: result.isSuccess,
      stdout: result.stdout,
      stderr: result.stderr,
      violations: List<String>.unmodifiable(violations),
    );
  }

  WatchStatus _parseWatchStatus(EngineResult result, String agentsDir) {
    final raw = result.combinedOutput;
    final lines = raw.replaceAll('\r', '').split('\n');

    if (_isWindows || raw.contains('desktop file listener for automatic sync on Windows')) {
      return WatchStatus(
        platform: 'windows',
        installed: false,
        loaded: false,
        statusMessage: raw.trim(),
        recentErrors: const <String>[],
        rawOutput: raw,
      );
    }

    final platform = _isMacOS || raw.contains('macOS launchd')
        ? 'macos'
        : 'linux';
    var installed = false;
    var loaded = false;
    String? configPath;
    String? logFilePath = _pathCtx.join(agentsDir, '.generated', 'sync.log');
    final recentErrors = <String>[];
    var inErrors = false;

    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      final trimmed = line.trim();
      if (trimmed.startsWith('Plist:')) {
        final rest = trimmed.substring('Plist:'.length).trim();
        installed = rest.contains('(present)');
        configPath = rest
            .replaceAll('(present)', '')
            .replaceAll('(missing)', '')
            .trim();
        inErrors = false;
        continue;
      }
      if (trimmed.startsWith('Unit:')) {
        final rest = trimmed.substring('Unit:'.length).trim();
        installed = rest.contains('(present)');
        if (installed) {
          configPath = rest.replaceAll('(present)', '').trim();
        }
        inErrors = false;
        continue;
      }
      if (trimmed.startsWith('Loaded:')) {
        final rest = trimmed.substring('Loaded:'.length).trim();
        loaded = rest.startsWith('yes');
        inErrors = false;
        continue;
      }
      if (trimmed.startsWith('Log file:')) {
        logFilePath = trimmed.substring('Log file:'.length).trim();
        inErrors = false;
        continue;
      }
      if (trimmed.startsWith('Recent warnings/errors:')) {
        final rest = trimmed.substring('Recent warnings/errors:'.length).trim();
        inErrors = rest != '(none)';
        continue;
      }
      if (inErrors && trimmed.isNotEmpty) {
        recentErrors.add(trimmed);
      }
    }

    return WatchStatus(
      platform: platform,
      installed: installed,
      loaded: loaded,
      configPath: configPath,
      logFilePath: logFilePath,
      recentErrors: List<String>.unmodifiable(recentErrors),
      rawOutput: raw,
    );
  }
}
