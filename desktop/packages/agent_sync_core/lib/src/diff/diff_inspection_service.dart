import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/diff_models.dart';
import '../parser/frontmatter_parser.dart';
import 'config_diff_inspector.dart';
import 'unmanaged_skill_scanner.dart';

/// Strictly read-only inspector for unmanaged skills across all 7 target dirs
/// and cross-agent config drift (global instructions, modular rules,
/// consolidated `AGENTS.md`, and subagents).
///
/// **Invariant**: Never writes, modifies, adopts, deletes, or invokes `sync --adopt`.
class DiffInspectionService {
  const DiffInspectionService({
    this.frontmatterParser = const FrontmatterParser(),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final FrontmatterParser frontmatterParser;
  final DateTime Function() _now;

  static const UnmanagedSkillScanner _skillScanner = UnmanagedSkillScanner();
  static const ConfigDiffInspector _configInspector = ConfigDiffInspector();

  Future<DiffOverview> inspect({
    required EnvContext env,
    required String agentsDir,
    bool includeSubagents = true,
  }) async {
    return inspectSync(
      env: env,
      agentsDir: agentsDir,
      includeSubagents: includeSubagents,
    );
  }

  DiffOverview inspectSync({
    required EnvContext env,
    required String agentsDir,
    bool includeSubagents = true,
  }) {
    final errors = <DiffAgentError>[];
    final unmanagedSkills = scanUnmanagedSkills(
      env: env,
      agentsDir: agentsDir,
      errorsOut: errors,
    );
    final driftFiles = computeConfigDiffs(
      env: env,
      agentsDir: agentsDir,
      includeSubagents: includeSubagents,
      errorsOut: errors,
    );
    return DiffOverview(
      agentsDir: p.normalize(agentsDir),
      scannedAt: _now().toUtc(),
      unmanagedSkills: List<UnmanagedSkill>.unmodifiable(unmanagedSkills),
      driftFiles: List<DiffFile>.unmodifiable(driftFiles),
      agentErrors: List<DiffAgentError>.unmodifiable(errors),
    );
  }

  /// Scans all 7 target skill directories read-only for real non-symlink
  /// directories containing `SKILL.md` (`lib/sync.sh:238-248` parity).
  List<UnmanagedSkill> scanUnmanagedSkills({
    required EnvContext env,
    required String agentsDir,
    List<DiffAgentError>? errorsOut,
  }) =>
      _skillScanner.scan(
        env: env,
        agentsDir: agentsDir,
        frontmatterParser: frontmatterParser,
        errorsOut: errorsOut,
      );

  /// Computes read-only cross-agent configuration diffs against canonical SSOT.
  List<DiffFile> computeConfigDiffs({
    required EnvContext env,
    required String agentsDir,
    bool includeSubagents = true,
    List<DiffAgentError>? errorsOut,
  }) =>
      _configInspector.inspect(
        env: env,
        agentsDir: agentsDir,
        includeSubagents: includeSubagents,
        frontmatterParser: frontmatterParser,
        errorsOut: errorsOut,
      );
}
