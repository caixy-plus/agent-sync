import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  const parser = SkillsExcludeParser();

  group('SkillsExcludeParser', () {
    test('parses real template skills-exclude.md accurately', () {
      final repoRoot = EnvContext.fromEnvironment().toolDir;
      final templateFile = File(
        p.join(repoRoot, 'templates', 'standard', 'skills', 'skills-exclude.md'),
      );
      expect(templateFile.existsSync(), isTrue);

      final doc = parser.parseFile(templateFile.path);
      expect(
        doc.excludedSkillsFor(ExclusionTarget.agy),
        equals(<String>{'writing-plans', 'executing-plans'}),
      );
      expect(doc.excludedSkillsFor(ExclusionTarget.claude), isEmpty);
      expect(doc.excludedSkillsFor(ExclusionTarget.codex), isEmpty);
      expect(doc.excludedSkillsFor(ExclusionTarget.public), isEmpty);
    });

    test('handles multi-target headings, aliases, comments, hyphenated names, and CRLF', () {
      final cr = String.fromCharCode(13);
      final raw = [
        '# Exclusions',
        '> Note: kept verbatim',
        '## antigravity, claude-code (native planners)',
        '- `code-review` — noisy here # inline comment',
        'bare-skill # trailing note',
        '## shared',
        '- `draft-tool` -- shared skip',
        '## codex-cli: optional note',
        '- `codex-only` : legacy colon reason',
        '## *',
        '- `disabled-everywhere`',
        '## unknown-custom-heading',
        '- `should-be-ignored-for-sync`',
      ].join('$cr\n');

      expect(
        parser.loadExcludedSkills(raw, target: ExclusionTarget.agy),
        equals(<String>{'code-review', 'bare-skill', 'disabled-everywhere'}),
      );
      expect(
        parser.loadExcludedSkills(raw, target: ExclusionTarget.claude),
        equals(<String>{'code-review', 'bare-skill', 'disabled-everywhere'}),
      );
      expect(
        parser.loadExcludedSkills(raw, target: ExclusionTarget.public),
        equals(<String>{'draft-tool', 'disabled-everywhere'}),
      );
      expect(
        parser.loadExcludedSkills(raw, target: ExclusionTarget.codex),
        equals(<String>{'codex-only', 'disabled-everywhere'}),
      );
    });

    test('lossless round-trip preserves comments, placeholders, and LF endings', () {
      const original = '# Skill Exclusions (Per-Agent)\n'
          '\n'
          '> Guide line\n'
          '\n'
          '## agy\n'
          '\n'
          '- `writing-plans` — AGY uses native /plan\n'
          '\n'
          '## claude\n'
          '\n'
          '<!-- - `some-skill-name` — optional reason -->\n'
          '\n'
          '## custom-notes\n'
          '\n'
          'Freeform prose that must survive edits.\n';

      final doc = parser.parse(original);
      expect(parser.format(doc), equals(original));

      final updated = parser.setSkillExclusion(
        doc,
        skillName: 'diagnosing-bugs',
        target: ExclusionTarget.claude,
        excluded: true,
        reason: 'skip in claude',
      );
      final serialized = parser.format(updated);
      expect(serialized.contains('\r'), isFalse);
      expect(
        serialized,
        contains('<!-- - `some-skill-name` — optional reason -->'),
      );
      expect(
        serialized,
        contains('- `diagnosing-bugs` — skip in claude'),
      );
      expect(
        serialized,
        contains('Freeform prose that must survive edits.'),
      );
    });

    test('unexcluding one target in multi-target header preserves remaining targets', () {
      const raw = '## agy, claude\n\n- `code-review` — keep reason\n';
      final doc = parser.parse(raw);

      final updated = parser.setSkillExclusion(
        doc,
        skillName: 'code-review',
        target: ExclusionTarget.agy,
        excluded: false,
      );

      expect(updated.excludedSkillsFor(ExclusionTarget.agy), isEmpty);
      expect(
        updated.excludedSkillsFor(ExclusionTarget.claude),
        equals(<String>{'code-review'}),
      );
      final rules = updated.toRules();
      expect(rules.single.reasonsByTarget[ExclusionTarget.claude], 'keep reason');
    });

    test('setAllExclusionsForSkill applies explicit reason when splitting multi-target heading', () {
      const raw = '## agy, claude\n\n- `code-review` — old reason\n';
      final doc = parser.parse(raw);

      final splitWithNewReason = parser.setAllExclusionsForSkill(
        doc,
        skillName: 'code-review',
        targets: const <ExclusionTarget>{ExclusionTarget.agy},
        reason: 'updated',
      );
      expect(
        splitWithNewReason.excludedSkillsFor(ExclusionTarget.agy),
        equals(<String>{'code-review'}),
      );
      expect(
        splitWithNewReason.excludedSkillsFor(ExclusionTarget.claude),
        isEmpty,
      );
      expect(
        splitWithNewReason
            .toRules()
            .single
            .reasonsByTarget[ExclusionTarget.agy],
        'updated',
      );

      // Updating reason while keeping all targets in a multi-target heading.
      final updatedInPlace = parser.setAllExclusionsForSkill(
        doc,
        skillName: 'code-review',
        targets: const <ExclusionTarget>{
          ExclusionTarget.agy,
          ExclusionTarget.claude,
        },
        reason: 'both updated',
      );
      final inPlaceRule = updatedInPlace.toRules().single;
      expect(inPlaceRule.reasonsByTarget[ExclusionTarget.agy], 'both updated');
      expect(
        inPlaceRule.reasonsByTarget[ExclusionTarget.claude],
        'both updated',
      );

      // Splitting with null reason preserves the prior reason.
      final splitPreservingReason = parser.setAllExclusionsForSkill(
        doc,
        skillName: 'code-review',
        targets: const <ExclusionTarget>{ExclusionTarget.agy},
      );
      expect(
        splitPreservingReason
            .toRules()
            .single
            .reasonsByTarget[ExclusionTarget.agy],
        'old reason',
      );
    });

    test('preserves # inside explicit exclusion reason and recovers parseFile on non-UTF-8 bytes', () {
      const raw = '# Exclusions\n## claude\n\n';
      final initial = parser.parse(raw);
      final updated = parser.setSkillExclusion(
        initial,
        skillName: 'my-skill',
        target: ExclusionTarget.claude,
        excluded: true,
        reason: 'disabled for issue #123',
      );
      final formatted = parser.format(updated);
      expect(formatted, contains('- `my-skill` — disabled for issue #123'));

      final reparsed = parser.parse(formatted);
      expect(reparsed.excludedSkillsFor(ExclusionTarget.claude), equals(<String>{'my-skill'}));
      expect(
        reparsed.toRules().single.reasonsByTarget[ExclusionTarget.claude],
        'disabled for issue #123',
      );

      final tempRoot = Directory.systemTemp.createTempSync('agent_sync_excl_badutf8_');
      addTearDown(() => tempRoot.deleteSync(recursive: true));
      final badFile = File(p.join(tempRoot.path, 'skills-exclude.md'))
        ..writeAsBytesSync(<int>[
          ...'## agy\n- `alpha`\n# bad '.codeUnits,
          0xff,
          0xfe,
          ...'\n'.codeUnits,
        ]);
      final recovered = parser.parseFile(badFile.path);
      expect(recovered.excludedSkillsFor(ExclusionTarget.agy), equals(<String>{'alpha'}));
    });

    test('splits ## all into remaining concrete targets when unexcluding one agent', () {
      final doc = parser.parse('## all\n- `shared-skill` — global hold\n');
      final updated = parser.setSkillExclusion(
        doc,
        skillName: 'shared-skill',
        target: ExclusionTarget.agy,
        excluded: false,
      );
      expect(updated.excludedSkillsFor(ExclusionTarget.agy), isEmpty);
      expect(updated.excludedSkillsFor(ExclusionTarget.claude), contains('shared-skill'));
      expect(updated.excludedSkillsFor(ExclusionTarget.codex), contains('shared-skill'));
      expect(updated.excludedSkillsFor(ExclusionTarget.mcode), contains('shared-skill'));
      expect(updated.excludedSkillsFor(ExclusionTarget.public), contains('shared-skill'));
    });
  });
}
