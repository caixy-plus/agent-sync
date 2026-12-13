import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  const parser = FrontmatterParser();

  group('PureSha256', () {
    test('matches standard SHA-256 test vectors', () {
      expect(
        PureSha256.hex(<int>[]),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        PureSha256.hex('abc'.codeUnits),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });
  });

  group('FrontmatterParser - Rules', () {
    test('parses valid glob rule and renders Cursor .mdc with sha256 markers', () {
      const canonical = '''---
description: Rust module layout
trigger: glob
paths:
  - "**/*.rs"
  - "**/Cargo.toml"
---

# Rust Coding Rules
Always run clippy.
''';
      final rule = parser.parseRule(canonical, path: '/sandbox/rules/rust.md');
      expect(rule.isValid, isTrue);
      expect(rule.trigger, RuleTrigger.glob);
      expect(rule.globs, equals(<String>['**/*.rs', '**/Cargo.toml']));
      expect(rule.description, 'Rust module layout');
      expect(rule.body, contains('# Rust Coding Rules'));

      final mdc = parser.renderCursorMdc(rule, canonicalRawContent: canonical);
      expect(mdc, contains('alwaysApply: false'));
      expect(mdc, contains('globs: "**/*.rs, **/Cargo.toml"'));
      expect(mdc, contains('<!-- managed-by: agent-sync; source: rust.md;'));

      final parsedMdc = parser.parseRule(
        mdc,
        path: '/sandbox/.cursor/rules/rust.mdc',
        isCursorMdc: true,
      );
      expect(parsedMdc.trigger, RuleTrigger.glob);
      expect(parsedMdc.alwaysApply, isFalse);
      expect(parsedMdc.renderSha256, hasLength(12));
      expect(parsedMdc.sourceSha256, equals(PureSha256.stringHex12(canonical)));
    });

    test('renderCursorMdc preserves leading horizontal whitespace on body lines', () {
      const canonical = '''---
description: Indented rule body
trigger: always_on
---


    indented_line_one()
  - indented_item_two

''';
      final rule = parser.parseRule(canonical, path: '/sandbox/rules/indent.md');
      final mdc = parser.renderCursorMdc(rule, canonicalRawContent: canonical);

      expect(mdc, contains('\n    indented_line_one()\n  - indented_item_two\n'));
      expect(mdc.endsWith('  - indented_item_two\n'), isTrue);
    });

    test('flags missing frontmatter, missing glob paths, missing model_decision description, and invalid YAML without crashing', () {
      final noFm = parser.parseRule('# Plain markdown\n', path: 'rules/plain.md');
      expect(noFm.isValid, isFalse);
      expect(noFm.validationErrors.first, contains('missing YAML frontmatter'));

      final badGlob = parser.parseRule(
        '---\ntrigger: glob\n---\nBody\n',
        path: 'rules/glob.md',
      );
      expect(badGlob.isValid, isFalse);
      expect(
        badGlob.validationErrors.single,
        contains("requires non-empty 'paths'"),
      );

      final badModel = parser.parseRule(
        '---\ntrigger: model_decision\n---\nBody\n',
        path: 'rules/model.md',
      );
      expect(badModel.isValid, isFalse);
      expect(
        badModel.validationErrors.single,
        contains("requires non-empty 'description'"),
      );

      final brokenYaml = parser.parseRule(
        '---\ntrigger: [unclosed\n\tbad_indent: :\n---\nBody\n',
        path: 'rules/broken.md',
      );
      expect(brokenYaml.isValid, isFalse);
      expect(
        brokenYaml.validationErrors.any((e) => e.contains('invalid YAML')),
        isTrue,
      );
    });
  });

  group('FrontmatterParser - Skills & Subagents', () {
    test('validates SKILL.md multiline folded description and trigger phrases', () {
      const validSkill = '''---
name: my-skill
description: >-
  Guides debugging when tests fail intermittently.
---
# My Skill
''';
      final item = parser.parseSkill(
        validSkill,
        dirPath: '/sandbox/skills/my-skill',
        skillMdPath: '/sandbox/skills/my-skill/SKILL.md',
      );
      expect(item.frontmatterValid, isTrue);
      expect(item.description, 'Guides debugging when tests fail intermittently.');

      const chineseSkill = '''---
name: cn-skill
description: 当需要排查日志时使用
---
''';
      final cnItem = parser.parseSkill(
        chineseSkill,
        dirPath: '/sandbox/skills/cn-skill',
        skillMdPath: '/sandbox/skills/cn-skill/SKILL.md',
      );
      expect(cnItem.frontmatterValid, isTrue);

      const mismatchSkill = '''---
name: Bad_Name
description: Just a summary without trigger
---
''';
      final bad = parser.parseSkill(
        mismatchSkill,
        dirPath: '/sandbox/skills/other-dir',
        skillMdPath: '/sandbox/skills/other-dir/SKILL.md',
      );
      expect(bad.frontmatterValid, isFalse);
      expect(bad.validationErrors, hasLength(3));
    });

    test('parses subagent tools and maps to AGY and Claude Code tools', () {
      final repoRoot = EnvContext.fromEnvironment().toolDir;
      final subagents = parser.loadSubagentsDir(
        p.join(repoRoot, 'templates', 'standard', 'agents'),
      );
      expect(subagents, isNotEmpty);

      final diffAuditor =
          subagents.firstWhere((s) => s.name == 'diff-auditor');
      expect(
        diffAuditor.mappedAgyTools,
        equals(<String>['read_file', 'run_command', 'manage_task']),
      );
      expect(
        diffAuditor.mappedClaudeTools,
        equals(<String>['Read', 'Grep', 'Glob', 'Bash']),
      );
      expect(
        diffAuditor.targets,
        equals(const <AgentKind>[AgentKind.agy, AgentKind.claude, AgentKind.mcode]),
      );
    });

    test('loads real templates/standard rules and skills without errors', () {
      final repoRoot = EnvContext.fromEnvironment().toolDir;
      final stdDir = p.join(repoRoot, 'templates', 'standard');
      final rules = parser.loadRulesDir(p.join(stdDir, 'rules'));
      expect(rules, isNotEmpty);
      expect(rules.every((r) => r.isValid), isTrue);

      final skills = parser.loadSkillsDir(p.join(stdDir, 'skills'));
      expect(skills, isNotEmpty);
      // Verify frontmatter validity across standard template skills.
      for (final s in skills) {
        expect(
          s.validationErrors.where((e) => !e.contains('not executable')),
          isEmpty,
          reason: 'Unexpected frontmatter errors in ${s.name}: ${s.validationErrors}',
        );
      }
    });
  });

  group('FrontmatterParser - Target Rendering & Recovery', () {
    test('renderAgyRule, renderClaudeRule, and stripManagedMarkerFromDocument handle all triggers and markers', () {
      const alwaysRaw = '''---
trigger: always_on
description: Always active
---

Always do this.
''';
      const globRaw = '''---
trigger: glob
paths:
  - "src/**/*.ts"
  - "*.tsx"
description: TS style
---

Use strict types.
''';
      const modelRaw = '''---
trigger: model_decision
description: Use when optimizing SQL
---

Check query plans.
''';
      const manualRaw = '''---
trigger: manual
---

Manual checklist.
''';

      final alwaysRule = parser.parseRule(alwaysRaw, path: 'rules/always.md');
      final globRule = parser.parseRule(globRaw, path: 'rules/ts.md');
      final modelRule = parser.parseRule(modelRaw, path: 'rules/sql.md');
      final manualRule = parser.parseRule(manualRaw, path: 'rules/manual.md');

      final agyAlways =
          parser.renderAgyRule(alwaysRule, canonicalRawContent: alwaysRaw);
      expect(agyAlways, contains('trigger: always_on'));
      expect(
        agyAlways,
        contains('<!-- managed-by: agent-sync; source: always.md; render-sha256:'),
      );
      expect(
        parser.parseRule(agyAlways, path: 'agy/always.md').sourceSha256,
        PureSha256.stringHex12(alwaysRaw),
      );

      final claudeAlways =
          parser.renderClaudeRule(alwaysRule, canonicalRawContent: alwaysRaw);
      expect(claudeAlways, isNotNull);
      expect(claudeAlways, isNot(contains('---')));
      expect(claudeAlways, contains('Always do this.'));

      final claudeGlob =
          parser.renderClaudeRule(globRule, canonicalRawContent: globRaw);
      expect(claudeGlob, isNotNull);
      expect(claudeGlob, contains('paths:\n  - "src/**/*.ts"\n  - "*.tsx"'));
      expect(
        parser.stripManagedMarkerFromDocument(claudeGlob!),
        isNot(contains('managed-by: agent-sync')),
      );
      expect(
        PureSha256.stringHex12(
          parser.stripManagedMarkerFromDocument(claudeGlob),
        ),
        parser.parseRule(claudeGlob, path: 'claude/ts.md').renderSha256,
      );

      expect(
        parser.renderClaudeRule(modelRule, canonicalRawContent: modelRaw),
        isNull,
      );
      expect(
        parser.renderClaudeRule(manualRule, canonicalRawContent: manualRaw),
        isNull,
      );
    });

    test('renderConsolidatedAgentsMd renders always_on bodies and conditional table with pipe escaping', () {
      const alwaysRaw =
          '---\ntrigger: always_on\n---\n\nAlways enforce tests.\n';
      const globPipeRaw =
          '---\ntrigger: glob\npaths: ["*.dart"]\ndescription: Format | lint rules\n---\n\nRun dart format.\n';
      const manualRaw = '---\ntrigger: manual\n---\n\nManual notes.\n';

      final rules = <RuleFile>[
        parser.parseRule(alwaysRaw, path: 'rules/01-always.md'),
        parser.parseRule(globPipeRaw, path: 'rules/02-dart.md'),
        parser.parseRule(manualRaw, path: 'rules/03-manual.md'),
      ];

      final consolidated = parser.renderConsolidatedAgentsMd(
        globalInstructionsRaw: '# Global Instructions\nStay focused.',
        canonicalRules: rules,
      );
      expect(consolidated, contains('# Global Instructions'));
      expect(consolidated, contains('### Always-On Modular Rules'));
      expect(consolidated, contains('Always enforce tests.'));
      expect(consolidated, contains('### Conditional Rules Index (Read On Demand)'));
      expect(consolidated, contains(r'`*.dart` — Format \| lint rules'));
      expect(consolidated, contains('(manual `@` reference)'));
    });

    test('conditional index fits long glob lists without losing scope', () {
      final paths = List.generate(9, (i) => '**/schema-${i + 1}/**/*.sql');
      final rule = parser.parseRule(
        '---\ntrigger: glob\ndescription: Check migration safety\npaths:\n'
        '${paths.map((path) => '  - "$path"').join('\n')}\n---\nInspect migrations.\n',
        path: 'rules/schema-migrations.md',
      );
      final result = parser.renderConsolidatedAgentsMd(
        globalInstructionsRaw: '# Instructions\n',
        canonicalRules: [rule],
      );
      expect(result, contains('schema-migrations.md'));
      expect(result, contains('Check migration safety'));
      for (final path in paths) {
        expect(result, contains(path));
      }
      expect(
        const BudgetCalculator().measureMaxLineChars(result),
        lessThanOrEqualTo(BudgetCalculator.defaultMaxLineChars),
      );
    });

    test('renderAgySubagent and renderClaudeSubagent emit expected frontmatter and markers', () {
      const rawSubagent = '''---
name: reviewer
description: Reviews code diffs
tools:
  - read
  - shell
---

Inspect every hunk carefully.
''';
      final subagent = parser.parseSubagent(
        rawSubagent,
        path: 'agents/reviewer.md',
      );
      final agyRendered = parser.renderAgySubagent(subagent);
      expect(agyRendered, contains('subagent: true'));
      expect(agyRendered, contains('mainAgent: false'));
      expect(
        agyRendered,
        contains('tools: [read_file, run_command, manage_task]'),
      );
      expect(
        agyRendered,
        contains('<!-- managed-by: agent-sync; source: agents/reviewer.md -->'),
      );

      final claudeRendered = parser.renderClaudeSubagent(subagent);
      expect(claudeRendered, contains('tools: Read, Grep, Glob, Bash'));
      expect(claudeRendered, contains('Inspect every hunk carefully.'));
    });

    test('recovers unquoted CSV glob wildcards on paths line', () {
      const unquotedGlob = '''---
trigger: glob
paths: *.ts, src/**/*.tsx
description: Unquoted TS globs
---

Use TypeScript strict mode.
''';
      final rule = parser.parseRule(unquotedGlob, path: 'rules/unquoted.md');
      expect(rule.isValid, isTrue, reason: rule.validationErrors.join('; '));
      expect(rule.trigger, RuleTrigger.glob);
      expect(rule.globs, equals(<String>['*.ts', 'src/**/*.tsx']));
    });

    test('parses unquoted bracketed glob sequences and character-class globs matching CLI add_csv_paths', () {
      const bracketedList = '''---
trigger: glob
paths: [*.ts, src/**/*.tsx]
description: Bracketed unquoted TS globs
---

Use strict types.
''';
      final flowRule = parser.parseRule(
        bracketedList,
        path: 'rules/flow.md',
      );
      expect(
        flowRule.isValid,
        isTrue,
        reason: flowRule.validationErrors.join('; '),
      );
      expect(flowRule.trigger, RuleTrigger.glob);
      expect(flowRule.globs, equals(<String>['*.ts', 'src/**/*.tsx']));

      const charClassGlob = '''---
trigger: glob
paths: [a-z]/*.tsx
description: Character class glob
---

Use charclass glob.
''';
      final charRule = parser.parseRule(
        charClassGlob,
        path: 'rules/charclass.md',
      );
      expect(
        charRule.isValid,
        isTrue,
        reason: charRule.validationErrors.join('; '),
      );
      expect(charRule.trigger, RuleTrigger.glob);
      expect(charRule.globs, equals(<String>['[a-z]/*.tsx']));

      const charClassNoStar = '''---
trigger: glob
paths: [a-z]/index.ts
description: Character class without wildcard
---

Use charclass without star.
''';
      final noStarRule = parser.parseRule(
        charClassNoStar,
        path: 'rules/charclass-nostar.md',
      );
      expect(
        noStarRule.isValid,
        isTrue,
        reason: noStarRule.validationErrors.join('; '),
      );
      expect(noStarRule.trigger, RuleTrigger.glob);
      expect(noStarRule.globs, equals(<String>['[a-z]/index.ts']));

      const validFlowSeq = '''---
trigger: glob
paths: ["*.ts", "src/**/*.tsx"]
description: Valid quoted flow sequence
---

Use valid quoted flow sequence.
''';
      final quotedRule = parser.parseRule(
        validFlowSeq,
        path: 'rules/quoted-flow.md',
      );
      expect(quotedRule.isValid, isTrue);
      expect(quotedRule.trigger, RuleTrigger.glob);
      expect(quotedRule.globs, equals(<String>['*.ts', 'src/**/*.tsx']));
    });

    test('loadRulesDir, loadSubagentsDir, and loadSkillsDir handle non-UTF-8 files without throwing', () {
      final tempRoot = Directory.systemTemp.createTempSync('agent_sync_fm_badutf8_');
      addTearDown(() => tempRoot.deleteSync(recursive: true));

      final rulesDir = Directory(p.join(tempRoot.path, 'rules'))..createSync();
      File(p.join(rulesDir.path, 'bad-rule.md'))
          .writeAsBytesSync(<int>[0xff, 0xfe, 0x80]);

      final agentsDir = Directory(p.join(tempRoot.path, 'agents'))..createSync();
      File(p.join(agentsDir.path, 'bad-agent.md'))
          .writeAsBytesSync(<int>[0xff, 0xfe, 0x81]);

      final skillsDir = Directory(p.join(tempRoot.path, 'skills'))..createSync();
      final badSkillDir = Directory(p.join(skillsDir.path, 'bad-skill'))
        ..createSync();
      File(p.join(badSkillDir.path, 'SKILL.md'))
          .writeAsBytesSync(<int>[0xff, 0xfe, 0x82]);
      final scriptsDir = Directory(p.join(badSkillDir.path, 'scripts'))
        ..createSync();
      final badScript = File(p.join(scriptsDir.path, 'run.sh'))
        ..writeAsBytesSync(<int>[0xff, 0xfe, 0x83]);
      if (!Platform.isWindows) {
        Process.runSync('chmod', <String>['755', badScript.path]);
      }

      final rules = parser.loadRulesDir(rulesDir.path);
      expect(rules, hasLength(1));
      expect(rules.single.isValid, isFalse);
      expect(rules.single.validationErrors, isNotEmpty);

      final subagents = parser.loadSubagentsDir(agentsDir.path);
      expect(subagents, hasLength(1));
      expect(subagents.single.isValid, isFalse);
      expect(subagents.single.validationErrors, isNotEmpty);

      final skills = parser.loadSkillsDir(skillsDir.path);
      expect(skills, hasLength(1));
      expect(skills.single.frontmatterValid, isFalse);
      expect(skills.single.validationErrors, isNotEmpty);
    });
  });
}
