import '../models/engine_models.dart';
import '../models/enums.dart';
import 'process_runner.dart';

/// Core engine contract between `agent_sync_core` services / UI and the
/// underlying `agent-sync` CLI scripts.
abstract interface class AgentSyncEngine {
  /// Probes runtime shell availability (`bash` on POSIX; Git Bash on Windows).
  Future<CliRuntimeStatus> checkRuntimeAvailable();

  /// Initializes a canonical agent-config directory from a starter template.
  Future<EngineResult> initConfig({
    required String targetDir,
    required TemplateKind template,
    bool initGit = false,
    bool force = false,
    CancellationToken? cancelToken,
  });

  /// Runs `agent-sync sync`.
  ///
  /// **Contract**: Never exposes or passes `--adopt`. Set [acquireLock] to
  /// `false` only when the caller (e.g. `DirectoryWatcherService`) already holds
  /// `SyncLock` for [agentsDir].
  Future<EngineResult> sync({
    required String agentsDir,
    SyncScope scope = SyncScope.all,
    bool verbose = false,
    bool quiet = false,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  });

  /// Runs `agent-sync doctor` and parses the structured report.
  Future<DoctorReport> doctor({
    required String agentsDir,
    CancellationToken? cancelToken,
  });

  /// Runs `check`, `check-skills`, and `check-links` with `AGENTS_DIR` in child
  /// environment and NO `--agents-dir` flag after the subcommand.
  Future<CheckReport> checkAll({
    required String agentsDir,
    CancellationToken? cancelToken,
  });

  /// Runs `agent-sync backup --dry-run` without mutating git state.
  Future<BackupPreview> backupDryRun({
    required String agentsDir,
    CancellationToken? cancelToken,
  });

  /// Commits and pushes backup via `agent-sync backup -y -m <message>`.
  ///
  /// Set [acquireLock] to `false` only when the caller (e.g. `BackupScheduler`)
  /// already holds `SyncLock` for [agentsDir].
  Future<BackupResult> backupPush({
    required String agentsDir,
    required String message,
    bool syncBefore = true,
    bool verifyBefore = true,
    bool acquireLock = true,
    CancellationToken? cancelToken,
  });

  /// Inspects watcher status (`agent-sync watch status`).
  Future<WatchStatus> watchStatus({
    required String agentsDir,
    CancellationToken? cancelToken,
  });

  /// Installs OS file watcher (`agent-sync watch install`), passing `--no-load`
  /// when [noLoad] or `EnvContext.isIsolatedTestMode` is true.
  Future<EngineResult> watchInstall({
    required String agentsDir,
    bool noLoad = false,
    CancellationToken? cancelToken,
  });

  /// Uninstalls OS file watcher (`agent-sync watch uninstall`).
  Future<EngineResult> watchUninstall({
    required String agentsDir,
    bool noLoad = false,
    CancellationToken? cancelToken,
  });
}
