import '../models/enums.dart';
import '../models/rule_models.dart';
import 'frontmatter_document.dart';
import 'sha256.dart';

/// Parsed `<!-- managed-by: ... -->` metadata extracted from a rendered target
/// document along with the marker-stripped body.
class ManagedMarkerInfo {
  const ManagedMarkerInfo({
    required this.strippedBody,
    this.renderSha256,
    this.sourceSha256,
  });

  final String? renderSha256;
  final String? sourceSha256;
  final String strippedBody;
}

/// Internal target-format renderer and SHA-256 `managed-by` marker codec
/// matching `lib/sync.sh`.
class TargetRenderer {
  const TargetRenderer();

  static final RegExp _markerLinePattern = RegExp(
    r'^<!--\s*managed-by:\s*(?:agent-sync|~/(?:\.agent-config|\.agents)/scripts/sync-agent-links\.sh);\s*source:\s*(.+?)\s*-->$',
  );

  /// Renders a canonical [RuleFile] into Cursor `.mdc` format matching
  /// `render_target_to_file("cursor", ...)` in `lib/sync.sh:920-941`.
  String renderCursorMdc(
    RuleFile rule, {
    required String canonicalRawContent,
  }) {
    final trig = rule.trigger ?? RuleTrigger.alwaysOn;
    final globsCsv = rule.globs.join(', ');
    final fmBuf = StringBuffer()..writeln('---');
    switch (trig) {
      case RuleTrigger.alwaysOn:
        fmBuf.writeln(
          'description: ${FrontmatterDocument.yamlQuote(rule.description)}',
        );
        fmBuf.writeln('alwaysApply: true');
      case RuleTrigger.glob:
        fmBuf.writeln(
          'description: ${FrontmatterDocument.yamlQuote(rule.description)}',
        );
        fmBuf.writeln('globs: ${FrontmatterDocument.yamlQuote(globsCsv)}');
        fmBuf.writeln('alwaysApply: false');
      case RuleTrigger.modelDecision:
        fmBuf.writeln(
          'description: ${FrontmatterDocument.yamlQuote(rule.description)}',
        );
        fmBuf.writeln('alwaysApply: false');
      case RuleTrigger.manual:
        fmBuf.writeln('description: ""');
        fmBuf.writeln('alwaysApply: false');
    }
    fmBuf.writeln('---');
    fmBuf.writeln();

    return _renderRuleWithMarker(
      frontmatter: fmBuf,
      rule: rule,
      canonicalRawContent: canonicalRawContent,
    );
  }

  /// Renders a canonical [RuleFile] into AGY `.gemini/config/rules/<stem>.md`
  /// format matching `render_target_to_file("agy", ...)` in `lib/sync.sh:897-941`.
  String renderAgyRule(
    RuleFile rule, {
    required String canonicalRawContent,
  }) {
    final trig = rule.trigger ?? RuleTrigger.alwaysOn;
    final globsCsv = rule.globs.join(', ');
    final fmBuf = StringBuffer()..writeln('---');
    switch (trig) {
      case RuleTrigger.alwaysOn:
        fmBuf.writeln('trigger: always_on');
      case RuleTrigger.glob:
        fmBuf.writeln('trigger: glob');
        fmBuf.writeln('globs: ${FrontmatterDocument.yamlQuote(globsCsv)}');
        fmBuf.writeln(
          'description: ${FrontmatterDocument.yamlQuote(rule.description)}',
        );
      case RuleTrigger.modelDecision:
        fmBuf.writeln('trigger: model_decision');
        fmBuf.writeln(
          'description: ${FrontmatterDocument.yamlQuote(rule.description)}',
        );
      case RuleTrigger.manual:
        fmBuf.writeln('trigger: manual');
    }
    fmBuf.writeln('---');
    fmBuf.writeln();

    return _renderRuleWithMarker(
      frontmatter: fmBuf,
      rule: rule,
      canonicalRawContent: canonicalRawContent,
    );
  }

  /// Renders a canonical [RuleFile] into Claude `.claude/rules/<stem>.md`
  /// format matching `render_target_to_file("claude", ...)` in `lib/sync.sh:905-941`.
  ///
  /// Returns `null` for `model_decision` and `manual` triggers, which are
  /// omitted from `.claude/rules/`.
  String? renderClaudeRule(
    RuleFile rule, {
    required String canonicalRawContent,
  }) {
    final trig = rule.trigger ?? RuleTrigger.alwaysOn;
    final fmBuf = StringBuffer();
    switch (trig) {
      case RuleTrigger.alwaysOn:
        break;
      case RuleTrigger.glob:
        fmBuf.writeln('---');
        fmBuf.writeln('paths:');
        for (final g in rule.globs) {
          if (g.isNotEmpty) {
            fmBuf.writeln('  - ${FrontmatterDocument.yamlQuote(g)}');
          }
        }
        fmBuf.writeln('---');
        fmBuf.writeln();
      case RuleTrigger.modelDecision:
      case RuleTrigger.manual:
        return null;
    }

    return _renderRuleWithMarker(
      frontmatter: fmBuf,
      rule: rule,
      canonicalRawContent: canonicalRawContent,
    );
  }

  String _renderRuleWithMarker({
    required StringBuffer frontmatter,
    required RuleFile rule,
    required String canonicalRawContent,
  }) {
    final fmText = frontmatter.toString();
    final bodyOut = FrontmatterDocument.trimBlankEdgeLines(rule.body);
    final nomarker = '$fmText$bodyOut';
    final renderSha = PureSha256.stringHex12(nomarker);
    final sourceSha = PureSha256.stringHex12(canonicalRawContent);

    return '$fmText'
        '<!-- managed-by: agent-sync; source: ${rule.stem}.md; '
        'render-sha256: $renderSha; source-sha256: $sourceSha -->\n\n'
        '$bodyOut';
  }

  /// Renders `.generated/AGENTS.consolidated.md` matching `run_sync_rules()` in
  /// `lib/sync.sh:1196-1231`.
  String renderConsolidatedAgentsMd({
    required String globalInstructionsRaw,
    required List<RuleFile> canonicalRules,
  }) {
    final sorted = List<RuleFile>.from(canonicalRules)
      ..sort((a, b) => a.fileName.compareTo(b.fileName));
    final alwaysRules = <RuleFile>[];
    final condRules = <RuleFile>[];
    for (final rule in sorted) {
      final trig = rule.trigger ?? RuleTrigger.alwaysOn;
      if (trig == RuleTrigger.alwaysOn) {
        alwaysRules.add(rule);
      } else {
        condRules.add(rule);
      }
    }

    final buf = StringBuffer();
    buf.write(globalInstructionsRaw);
    if (globalInstructionsRaw.isNotEmpty &&
        !globalInstructionsRaw.endsWith('\n')) {
      buf.writeln();
    }
    buf.writeln();
    buf.writeln('---');
    buf.writeln();
    buf.writeln('## Consolidated Modular Rules (Auto-Generated)');
    buf.writeln();
    buf.writeln(
      '> Managed by `agent-sync` from `~/.agent-config/rules/`. Do not edit this generated file directly.',
    );

    if (alwaysRules.isNotEmpty) {
      buf.writeln();
      buf.writeln('### Always-On Modular Rules');
      for (final rule in alwaysRules) {
        buf.writeln();
        buf.writeln('<!-- source: ~/.agent-config/rules/${rule.stem}.md -->');
        buf.writeln();
        buf.write(FrontmatterDocument.trimBlankEdgeLines(rule.body));
      }
    }

    if (condRules.isNotEmpty) {
      buf.writeln();
      buf.writeln('### Conditional Rules Index (Read On Demand)');
      buf.writeln();
      buf.writeln(
        'Read the corresponding canonical rule file under `~/.agent-config/rules/` when your task matches its trigger/scope:',
      );
      buf.writeln();
      buf.writeln('| Rule | Trigger | Scope / Description | Source |');
      buf.writeln('|---|---|---|---|');
      for (final rule in condRules) {
        final trig = (rule.trigger ?? RuleTrigger.manual).cliValue;
        final String rawScope;
        if (trig == 'glob') {
          final formattedPaths = rule.globs
              .where((g) => g.isNotEmpty)
              .map((g) => '`$g`')
              .join(', ');
          rawScope = rule.description.isNotEmpty
              ? '$formattedPaths — ${rule.description}'
              : formattedPaths;
        } else {
          rawScope = rule.description.isNotEmpty
              ? rule.description
              : '(manual `@` reference)';
        }
        final scope = rawScope.replaceAll('|', r'\|');
        buf.writeln(
          '| `${rule.stem}` | `$trig` | $scope | `~/.agent-config/rules/${rule.stem}.md` |',
        );
      }
    }

    return buf.toString();
  }

  /// Renders an AGY subagent file matching `run_sync_agents()` in
  /// `lib/sync.sh:1402-1414`.
  String renderAgySubagent(SubagentFile subagent) {
    final buf = StringBuffer()
      ..writeln('---')
      ..writeln('name: ${FrontmatterDocument.yamlQuote(subagent.name)}')
      ..writeln(
        'description: ${FrontmatterDocument.yamlQuote(subagent.description)}',
      )
      ..writeln('subagent: true')
      ..writeln('mainAgent: false')
      ..writeln('tools: [${subagent.mappedAgyTools.join(', ')}]')
      ..writeln('---')
      ..writeln()
      ..writeln(
        '<!-- managed-by: agent-sync; source: agents/${subagent.stem}.md -->',
      )
      ..writeln()
      ..write(FrontmatterDocument.trimBlankEdgeLines(subagent.body));
    return buf.toString();
  }

  /// Renders a Claude subagent file matching `run_sync_agents()` in
  /// `lib/sync.sh:1418-1428`.
  String renderClaudeSubagent(SubagentFile subagent) {
    final buf = StringBuffer()
      ..writeln('---')
      ..writeln('name: ${FrontmatterDocument.yamlQuote(subagent.name)}')
      ..writeln(
        'description: ${FrontmatterDocument.yamlQuote(subagent.description)}',
      )
      ..writeln('tools: ${subagent.mappedClaudeTools.join(', ')}')
      ..writeln('---')
      ..writeln()
      ..writeln(
        '<!-- managed-by: agent-sync; source: agents/${subagent.stem}.md -->',
      )
      ..writeln()
      ..write(FrontmatterDocument.trimBlankEdgeLines(subagent.body));
    return buf.toString();
  }

  /// Renders a canonical [SubagentFile] into MiniMax Code (MCode)
  /// `<data-dir>/agents/<name>/agent.md` format.
  ///
  /// The frontmatter shape (`name`, `description`, `tools`) mirrors MCode's
  /// own `agent_*` tools, with `tools` as a lowercase snake_case list of MCode
  /// tool names.
  ///
  /// **Create-only**: MCode owns the `agent.md` frontmatter of installed
  /// agents, so callers must never overwrite an existing agent directory with
  /// this render.
  String renderMcodeAgent(SubagentFile subagent) {
    final buf = StringBuffer()
      ..writeln('---')
      ..writeln('name: ${FrontmatterDocument.yamlScalar(subagent.name)}')
      ..writeln(
        'description: ${FrontmatterDocument.yamlQuote(subagent.description)}',
      )
      ..writeln('tools:');
    for (final tool in subagent.mappedMcodeTools) {
      buf.writeln('  - $tool');
    }
    buf
      ..writeln('---')
      ..writeln()
      ..writeln(
        '<!-- managed-by: agent-sync; source: agents/${subagent.stem}.md -->',
      )
      ..writeln()
      ..write(FrontmatterDocument.trimBlankEdgeLines(subagent.body));
    return buf.toString();
  }

  /// Strips the managed marker line (and the single immediately following blank
  /// line, if any) from a rendered target document, matching
  /// `strip_marker_to_file()` in `lib/sync.sh:743-751`.
  String stripManagedMarkerFromDocument(String content) {
    final normalized = FrontmatterDocument.normalizeLineEndings(content);
    final hadTrailingNewline = normalized.endsWith('\n');
    final lines = normalized.split('\n');
    if (hadTrailingNewline && lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }

    final out = <String>[];
    var skipNextBlank = false;
    var removedMarker = false;
    for (final line in lines) {
      if (!removedMarker && _markerLinePattern.hasMatch(line.trim())) {
        removedMarker = true;
        skipNextBlank = true;
        continue;
      }
      if (skipNextBlank) {
        skipNextBlank = false;
        if (line.trim().isEmpty) continue;
      }
      out.add(line);
    }

    if (out.isEmpty) return '';
    return hadTrailingNewline ? '${out.join('\n')}\n' : out.join('\n');
  }

  /// Extracts `render-sha256` / `source-sha256` and returns the body with the
  /// marker line stripped, or `null` if no managed marker line is present.
  ManagedMarkerInfo? extractManagedMarker(String body) {
    final lines = body.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      final match = _markerLinePattern.firstMatch(line);
      if (match != null) {
        final parts = match.group(1)!.split(';');
        String? renderSha;
        String? sourceSha;
        for (final part in parts.skip(1)) {
          final kv = part.trim();
          if (kv.startsWith('render-sha256:')) {
            renderSha = kv.substring('render-sha256:'.length).trim();
          } else if (kv.startsWith('source-sha256:')) {
            sourceSha = kv.substring('source-sha256:'.length).trim();
          }
        }
        final remaining = <String>[
          ...lines.sublist(0, i),
          ...lines.sublist(i + 1),
        ];
        while (remaining.isNotEmpty && remaining.first.isEmpty) {
          remaining.removeAt(0);
        }
        return ManagedMarkerInfo(
          renderSha256: renderSha,
          sourceSha256: sourceSha,
          strippedBody: remaining.join('\n'),
        );
      }
    }
    return null;
  }
}
