import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:agent_sync_core/src/parser/target_renderer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('AgentKind.mcode', () {
    test('exposes MiniMax Code as the sixth coding agent target', () {
      expect(AgentKind.values, hasLength(6));
      expect(AgentKind.mcode.displayName, 'MiniMax Code');
      expect(AgentKind.mcode.cliCommand, 'mcode');
      expect(AgentKind.mcode.supportsModularRules, isFalse);
      expect(AgentKind.mcode.supportsSubagents, isTrue);
    });
  });

  group('ExclusionTarget mcode aliases', () {
    test('parses mcode, minimax, minimax-code, and mavis', () {
      for (final alias in <String>[
        'mcode',
        'minimax',
        'minimax-code',
        'mavis',
      ]) {
        expect(ExclusionTarget.tryParse(alias), ExclusionTarget.mcode);
      }
      expect(ExclusionTarget.tryParse('  MCode '), ExclusionTarget.mcode);
      expect(ExclusionTarget.tryParse('unknown-agent'), isNull);
      expect(ExclusionTarget.mcode.headingName, 'mcode');
    });
  });

  group('EnvContext MCode data directory', () {
    final testHome = p.join(Directory.systemTemp.path, 'mcode-home');

    EnvContext build({
      Map<String, String>? environment,
      String? mcodeDataDirOverride,
    }) {
      return EnvContext.fromEnvironment(
        environment: environment ?? <String, String>{'HOME': testHome},
        mcodeDataDirOverride: mcodeDataDirOverride,
        toolDirOverride: '/tmp/mcode-tool',
      );
    }

    test('defaults to <home>/.minimax and keeps child env untouched', () {
      final ctx = build();
      expect(ctx.mcodeDataDir, p.join(testHome, '.minimax'));
      expect(ctx.mcodeDataDirOverride, isNull);
      expect(
        ctx.childEnv(agentsDir: '/tmp/mcode-agents'),
        isNot(contains('MINIMAX_DATA_DIR')),
      );
    });

    test('MINIMAX_DATA_DIR wins over MAVIS_DATA_DIR', () {
      final ctx = build(
        environment: <String, String>{
          'HOME': '/tmp/mcode-home',
          'MINIMAX_DATA_DIR': '/tmp/minimax-data',
          'MAVIS_DATA_DIR': '/tmp/mavis-data',
        },
      );
      expect(ctx.mcodeDataDir, p.normalize('/tmp/minimax-data'));
      expect(
        ctx.childEnv(agentsDir: '/tmp/mcode-agents')['MINIMAX_DATA_DIR'],
        p.normalize('/tmp/minimax-data'),
      );
    });

    test('MAVIS_DATA_DIR is the compatibility fallback', () {
      final ctx = build(
        environment: <String, String>{
          'HOME': '/tmp/mcode-home',
          'MAVIS_DATA_DIR': '/tmp/mavis-data',
        },
      );
      expect(ctx.mcodeDataDir, p.normalize('/tmp/mavis-data'));
    });
  });

  group('TargetRenderer.renderMcodeAgent', () {
    test('renders MCode agent.md frontmatter with mapped tools and body', () {
      final subagent = const FrontmatterParser().parseSubagent(
        '---\n'
        'name: demo\n'
        'description: Use when demoing.\n'
        'tools: [read, shell, web]\n'
        '---\n'
        '\n'
        '# Demo\n'
        '\n'
        'Body line.\n',
        path: '/tmp/mcode-agents/demo.md',
      );

      final rendered = const TargetRenderer().renderMcodeAgent(subagent);

      expect(
        rendered,
        '---\n'
        'name: demo\n'
        'description: "Use when demoing."\n'
        'tools:\n'
        '  - read\n'
        '  - grep\n'
        '  - glob\n'
        '  - bash\n'
        '  - web_fetch\n'
        '  - web_search\n'
        '---\n'
        '\n'
        '<!-- managed-by: agent-sync; source: agents/demo.md -->\n'
        '\n'
        '# Demo\n'
        '\n'
        'Body line.\n',
      );
    });

    test('maps an empty tool list onto the MCode read defaults', () {
      final subagent = const FrontmatterParser().parseSubagent(
        '---\nname: bare\ndescription: Use when bare.\n---\n\nBody.\n',
        path: '/tmp/mcode-agents/bare.md',
      );
      expect(
        subagent.mappedMcodeTools,
        <String>['read', 'grep', 'glob'],
      );
      expect(
        const TargetRenderer().renderMcodeAgent(subagent),
        contains('  - read\n  - grep\n  - glob\n'),
      );
    });
  });

  group('MCode diff probes', () {
    late Directory tempRoot;
    late String homeDir;
    late String agentsDir;
    late EnvContext env;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_mcode_test_');
      homeDir = p.join(tempRoot.path, 'home');
      agentsDir = p.join(tempRoot.path, 'agents');
      Directory(homeDir).createSync(recursive: true);
      Directory(agentsDir).createSync(recursive: true);

      env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: agentsDir,
        appDataDirOverride: p.join(tempRoot.path, 'state'),
        mcodeDataDirOverride: p.join(homeDir, '.minimax'),
        toolDirOverride: tempRoot.path,
        isIsolatedTestModeOverride: true,
      );
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    void writeCanonicalSkill(String name) {
      final dir = Directory(p.join(agentsDir, 'skills', name))
        ..createSync(recursive: true);
      File(p.join(dir.path, 'SKILL.md')).writeAsStringSync(
        '---\nname: $name\ndescription: Use when testing.\n---\n\n# $name\n',
      );
    }

    void writeCanonicalAgent(String name) {
      final dir = Directory(p.join(agentsDir, 'agents'))
        ..createSync(recursive: true);
      File(p.join(dir.path, '$name.md')).writeAsStringSync(
        '---\nname: $name\ndescription: Use when $name.\ntools: [read]\n---\n\n# $name\n',
      );
    }

    test('reports missing/extra skill links and agent dirs not created by agent-sync', () {
      writeCanonicalSkill('demo-skill');
      writeCanonicalAgent('demo');

      final mcodeRoot = Directory(p.join(homeDir, '.minimax'))
        ..createSync(recursive: true);
      final mcodeSkills = Directory(p.join(mcodeRoot.path, 'skills'))
        ..createSync(recursive: true);
      final mcodeAgents = Directory(p.join(mcodeRoot.path, 'agents'))
        ..createSync(recursive: true);

      // Extra real skill directory in the MCode shared skills dir.
      final extraSkill = Directory(p.join(mcodeSkills.path, 'extra-skill'))
        ..createSync(recursive: true);
      File(p.join(extraSkill.path, 'SKILL.md')).writeAsStringSync(
        '---\nname: extra-skill\ndescription: Use when extra.\n---\n\n# Extra\n',
      );

      // Agent directory that agent-sync did not create (no managed marker).
      final manualAgent = Directory(p.join(mcodeAgents.path, 'demo'))
        ..createSync(recursive: true);
      File(p.join(manualAgent.path, 'agent.md')).writeAsStringSync(
        '---\nname: demo\n---\n\nHand written.\n',
      );

      // Agent directory that is not part of the canonical agent set.
      final unknownAgent = Directory(p.join(mcodeAgents.path, 'other'))
        ..createSync(recursive: true);
      File(p.join(unknownAgent.path, 'agent.md')).writeAsStringSync(
        '---\nname: other\n---\n\nOther.\n',
      );

      final overview = const DiffInspectionService().inspectSync(
        env: env,
        agentsDir: agentsDir,
      );
      final mcodeDiffs = overview.driftFiles
          .where((d) => d.id.startsWith('mcode:'))
          .toList();
      final byId = <String, DiffFile>{for (final d in mcodeDiffs) d.id: d};

      expect(byId['mcode:skill:demo-skill']?.driftKind,
          DiffDriftKind.missingTarget);
      expect(byId['mcode:skill-extra:extra-skill']?.driftKind,
          DiffDriftKind.unmanagedExtraTarget);
      expect(byId['mcode:subagent-extra:demo']?.driftKind,
          DiffDriftKind.unmanagedExtraTarget);
      expect(byId['mcode:subagent-extra:other']?.driftKind,
          DiffDriftKind.unmanagedExtraTarget);

      final managed = const DiffInspectionService().inspectSync(
        env: env,
        agentsDir: agentsDir,
        managedOnly: true,
      );
      expect(managed.driftFiles.where((d) => d.id.startsWith('mcode:subagent-extra:')), isEmpty);

      // The canonical agent target exists, so it is not reported as missing.
      expect(byId.containsKey('mcode:subagent:demo'), isFalse);

      // The unmanaged skill scanner also covers the MCode skills dir.
      expect(
        overview.unmanagedSkills.map((s) => s.agentLabel),
        contains('mcode'),
      );
    });

    test('reports missing and conflicting global instructions in a custom MCode data directory', () {
      final source = File(p.join(agentsDir, 'global', 'instructions.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('# Canonical instructions\n');
      final custom = p.join(tempRoot.path, 'MCode profile');
      final customEnv = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        mcodeDataDirOverride: custom,
      );
      final target = File(p.join(custom, 'AGENTS.md'));

      DiffFile? instructionDiff() {
        final diffs = const DiffInspectionService().inspectSync(
          env: customEnv,
          agentsDir: agentsDir,
        ).driftFiles;
        return diffs.where((d) => d.agent == AgentKind.mcode &&
            d.category == DiffCategory.instruction).firstOrNull;
      }

      final missing = instructionDiff();
      expect(missing?.driftKind, DiffDriftKind.missingTarget);
      expect(missing?.targetPath, target.path);
      expect(missing?.canonicalPath, source.path);

      target.parent.createSync(recursive: true);
      target.writeAsStringSync('# Local instructions\n');
      expect(instructionDiff(), isNotNull);
      expect(target.readAsStringSync(), '# Local instructions\n');
      target.writeAsStringSync(source.readAsStringSync());
      expect(instructionDiff(), isNull);
    });

    test('reports no drift when the MCode targets match the canonical set', () {
      writeCanonicalSkill('demo-skill');
      writeCanonicalAgent('demo');

      final mcodeRoot = Directory(p.join(homeDir, '.minimax'))
        ..createSync(recursive: true);
      final mcodeSkills = Directory(p.join(mcodeRoot.path, 'skills'))
        ..createSync(recursive: true);
      final mcodeAgents = Directory(p.join(mcodeRoot.path, 'agents'))
        ..createSync(recursive: true);

      Link(p.join(mcodeSkills.path, 'demo-skill'))
          .createSync(p.join(agentsDir, 'skills', 'demo-skill'));

      final agentDir = Directory(p.join(mcodeAgents.path, 'demo'))
        ..createSync(recursive: true);
      final subagent = const FrontmatterParser().parseSubagent(
        File(p.join(agentsDir, 'agents', 'demo.md')).readAsStringSync(),
        path: p.join(agentsDir, 'agents', 'demo.md'),
      );
      File(p.join(agentDir.path, 'agent.md')).writeAsStringSync(
        const TargetRenderer().renderMcodeAgent(subagent),
      );

      final overview = const DiffInspectionService().inspectSync(
        env: env,
        agentsDir: agentsDir,
      );
      final mcodeDiffs = overview.driftFiles
          .where((d) => d.id.startsWith('mcode:'))
          .map((d) => d.id)
          .toList();
      expect(mcodeDiffs, isEmpty);
    });
  });
}
