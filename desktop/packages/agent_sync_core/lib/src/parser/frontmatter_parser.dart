import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/enums.dart';
import '../models/rule_models.dart';
import '../models/skill_models.dart';
import 'budget_calculator.dart';
import 'frontmatter_document.dart';
import 'target_renderer.dart';

/// Parses canonical & target frontmatter for `rules/*.md`, `rules/*.mdc`,
/// `skills/*/SKILL.md`, and `agents/*.md` matching `lib/sync.sh` and
/// `lib/validate.sh`.
class FrontmatterParser {
  const FrontmatterParser({this.budgetCalculator = const BudgetCalculator()});

  final BudgetCalculator budgetCalculator;

  static const TargetRenderer _renderer = TargetRenderer();

  static final RegExp _skillNameRegex = RegExp(r'^[a-z0-9-]+$');
  static final RegExp _skillTriggerPhrase = RegExp(
    r'(use when|use to|use if|use for|when |triggers?\s+(on|when)|当|用于)',
    caseSensitive: false,
  );
  static final RegExp _shebangShell = RegExp(
    r'^#!.*(/| )(ba)?sh(\s|$)',
  );

  /// Parses a canonical `rules/*.md` or Cursor `.mdc` file content.
  RuleFile parseRule(
    String content, {
    required String path,
    bool isCursorMdc = false,
  }) {
    final normalized = FrontmatterDocument.normalizeLineEndings(content);
    final fileName = p.basename(path);
    final stem = fileName.endsWith('.mdc')
        ? fileName.substring(0, fileName.length - 4)
        : (fileName.endsWith('.md')
            ? fileName.substring(0, fileName.length - 3)
            : fileName);

    final bytes = utf8.encode(content).length;
    final lineCount = budgetCalculator.countCliLines(content);
    final maxLineChars = budgetCalculator.measureMaxLineChars(content);

    final errors = <String>[];
    final split = FrontmatterDocument.split(normalized);
    if (!split.hasFrontmatter && !isCursorMdc) {
      errors.add(
        '$path: missing YAML frontmatter (--- ... ---) required for modular rules',
      );
    }

    String? yamlError;
    Map<String, dynamic> yamlMap = const <String, dynamic>{};
    if (split.hasFrontmatter) {
      final yamlRes = FrontmatterDocument.tryParseYamlMap(split.frontmatter);
      yamlMap = yamlRes.map;
      yamlError = yamlRes.error;
      if (yamlError != null) {
        errors.add('$path: invalid YAML frontmatter ($yamlError)');
      }
    }

    final lineMeta =
        FrontmatterDocument.parseFrontmatterLines(split.frontmatterLines);
    final rawTrigger =
        FrontmatterDocument.readScalar(yamlMap, 'trigger') ??
        lineMeta['trigger'];
    final description = FrontmatterDocument.readScalar(yamlMap, 'description') ??
        lineMeta['description'] ??
        '';
    final alwaysApplyRaw =
        FrontmatterDocument.readScalar(yamlMap, 'alwaysApply') ??
            lineMeta['alwaysApply'];
    final bool? alwaysApply = switch (alwaysApplyRaw?.toLowerCase()) {
      'true' => true,
      'false' => false,
      _ => null,
    };

    final globs = FrontmatterDocument.readStringList(
          yamlMap['paths'] ?? yamlMap['globs'] ?? yamlMap['glob'],
        ) ??
        FrontmatterDocument.extractLineList(
          split.frontmatterLines,
          const <String>['paths', 'globs', 'glob'],
        );

    RuleTrigger? trigger;
    if (isCursorMdc) {
      if (alwaysApply == true) {
        trigger = RuleTrigger.alwaysOn;
      } else if (globs.isNotEmpty) {
        trigger = RuleTrigger.glob;
      } else if (description.isNotEmpty) {
        trigger = RuleTrigger.modelDecision;
      } else if (!split.hasFrontmatter) {
        trigger = RuleTrigger.alwaysOn;
      } else {
        trigger = RuleTrigger.manual;
      }
    } else if (split.hasFrontmatter && yamlError == null) {
      if (rawTrigger == null || rawTrigger.isEmpty) {
        errors.add(
          "$path: missing required frontmatter key 'trigger' (always_on|glob|model_decision|manual)",
        );
      } else {
        trigger = RuleTrigger.tryParse(rawTrigger);
        if (trigger == null) {
          errors.add(
            "$path: invalid frontmatter trigger '$rawTrigger' (expected always_on|glob|model_decision|manual)",
          );
        } else {
          if (trigger == RuleTrigger.glob && globs.isEmpty) {
            errors.add(
              "$path: trigger 'glob' requires non-empty 'paths' or 'globs'",
            );
          }
          if (trigger == RuleTrigger.modelDecision && description.isEmpty) {
            errors.add(
              "$path: trigger 'model_decision' requires non-empty 'description'",
            );
          }
        }
      }
    }

    if (bytes > BudgetCalculator.defaultMaxRuleBytes) {
      errors.add(
        '$path: $bytes bytes exceeds ${BudgetCalculator.defaultMaxRuleBytes}-byte per-file rule cap',
      );
    }

    String? renderSha256;
    String? sourceSha256;
    var body = split.body;
    final markerInfo = _renderer.extractManagedMarker(split.body);
    if (markerInfo != null) {
      renderSha256 = markerInfo.renderSha256;
      sourceSha256 = markerInfo.sourceSha256;
      body = markerInfo.strippedBody;
    }

    return RuleFile(
      fileName: fileName,
      stem: stem,
      path: path,
      trigger: trigger,
      description: description,
      globs: List<String>.unmodifiable(globs),
      alwaysApply: alwaysApply,
      rawFrontmatter: split.frontmatter,
      body: body,
      bytes: bytes,
      lineCount: lineCount,
      maxLineChars: maxLineChars,
      validationErrors: List<String>.unmodifiable(errors),
      renderSha256: renderSha256,
      sourceSha256: sourceSha256,
    );
  }

  /// Renders a canonical [RuleFile] into Cursor `.mdc` format matching
  /// `render_target_to_file("cursor", ...)` in `lib/sync.sh:920-941`.
  String renderCursorMdc(
    RuleFile rule, {
    required String canonicalRawContent,
  }) =>
      _renderer.renderCursorMdc(
        rule,
        canonicalRawContent: canonicalRawContent,
      );

  /// Renders a canonical [RuleFile] into AGY `.gemini/config/rules/<stem>.md`
  /// format matching `render_target_to_file("agy", ...)` in `lib/sync.sh:897-941`.
  String renderAgyRule(
    RuleFile rule, {
    required String canonicalRawContent,
  }) =>
      _renderer.renderAgyRule(
        rule,
        canonicalRawContent: canonicalRawContent,
      );

  /// Renders a canonical [RuleFile] into Claude `.claude/rules/<stem>.md`
  /// format matching `render_target_to_file("claude", ...)` in `lib/sync.sh:905-941`.
  ///
  /// Returns `null` for `model_decision` and `manual` triggers, which are
  /// omitted from `.claude/rules/`.
  String? renderClaudeRule(
    RuleFile rule, {
    required String canonicalRawContent,
  }) =>
      _renderer.renderClaudeRule(
        rule,
        canonicalRawContent: canonicalRawContent,
      );

  /// Renders `.generated/AGENTS.consolidated.md` matching `run_sync_rules()` in
  /// `lib/sync.sh:1196-1231`.
  String renderConsolidatedAgentsMd({
    required String globalInstructionsRaw,
    required List<RuleFile> canonicalRules,
  }) =>
      _renderer.renderConsolidatedAgentsMd(
        globalInstructionsRaw: globalInstructionsRaw,
        canonicalRules: canonicalRules,
      );

  /// Renders an AGY subagent file matching `run_sync_agents()` in
  /// `lib/sync.sh:1402-1414`.
  String renderAgySubagent(SubagentFile subagent) =>
      _renderer.renderAgySubagent(subagent);

  /// Renders a Claude subagent file matching `run_sync_agents()` in
  /// `lib/sync.sh:1418-1428`.
  String renderClaudeSubagent(SubagentFile subagent) =>
      _renderer.renderClaudeSubagent(subagent);

  /// Strips the managed marker line (and the single immediately following blank
  /// line, if any) from a rendered target document, matching
  /// `strip_marker_to_file()` in `lib/sync.sh:743-751`.
  String stripManagedMarkerFromDocument(String content) =>
      _renderer.stripManagedMarkerFromDocument(content);

  /// Parses `skills/<name>/SKILL.md` matching `audit_skill_dir()` in
  /// `lib/validate.sh`.
  SkillItem parseSkill(
    String content, {
    required String dirPath,
    required String skillMdPath,
    List<String> scriptFiles = const <String>[],
  }) {
    final normalized = FrontmatterDocument.normalizeLineEndings(content);
    final dirName = p.basename(dirPath);
    final errors = <String>[];
    final split = FrontmatterDocument.split(normalized);

    if (!split.hasFrontmatter) {
      errors.add('$skillMdPath: missing YAML frontmatter (--- ... ---)');
    }

    String? yamlError;
    Map<String, dynamic> yamlMap = const <String, dynamic>{};
    if (split.hasFrontmatter) {
      final yamlRes = FrontmatterDocument.tryParseYamlMap(split.frontmatter);
      yamlMap = yamlRes.map;
      yamlError = yamlRes.error;
      if (yamlError != null) {
        errors.add('$skillMdPath: invalid YAML frontmatter ($yamlError)');
      }
    }

    final lineMeta = FrontmatterDocument.parseFrontmatterLines(
      split.frontmatterLines,
      foldMultilineKeys: const <String>{'description'},
    );

    final parsedName =
        (FrontmatterDocument.readScalar(yamlMap, 'name') ??
                lineMeta['name'] ??
                '')
            .trim();
    final rawDesc = FrontmatterDocument.readScalar(yamlMap, 'description') ??
        lineMeta['description'] ??
        '';
    final desc = FrontmatterDocument.collapseWhitespace(rawDesc);

    if (split.hasFrontmatter) {
      if (parsedName.isEmpty) {
        errors.add("$skillMdPath: missing required frontmatter 'name'");
      } else {
        if (!_skillNameRegex.hasMatch(parsedName)) {
          errors.add(
            "$skillMdPath: invalid skill name '$parsedName' (expected ^[a-z0-9-]+\$)",
          );
        }
        if (parsedName != dirName) {
          errors.add(
            "$skillMdPath: skill name '$parsedName' must match directory name '$dirName'",
          );
        }
      }

      if (desc.isEmpty) {
        errors.add("$skillMdPath: missing required frontmatter 'description'");
      } else if (!_skillTriggerPhrase.hasMatch(desc)) {
        errors.add(
          '$skillMdPath: frontmatter \'description\' should state explicit trigger condition (e.g. "Use when...")',
        );
      }
    }

    return SkillItem(
      name: parsedName.isNotEmpty ? parsedName : dirName,
      dirPath: dirPath,
      skillMdPath: skillMdPath,
      description: desc,
      hasScripts: scriptFiles.isNotEmpty,
      scriptFiles: List<String>.unmodifiable(scriptFiles),
      frontmatterValid: errors.isEmpty,
      validationErrors: List<String>.unmodifiable(errors),
    );
  }

  /// Parses `agents/*.md` matching `parse_canonical_agent()` and
  /// `map_agent_tools()` in `lib/sync.sh:1257-1367`.
  SubagentFile parseSubagent(
    String content, {
    required String path,
  }) {
    final normalized = FrontmatterDocument.normalizeLineEndings(content);
    final fileName = p.basename(path);
    final stem = fileName.endsWith('.md')
        ? fileName.substring(0, fileName.length - 3)
        : fileName;

    final errors = <String>[];
    final split = FrontmatterDocument.split(normalized);

    Map<String, dynamic> yamlMap = const <String, dynamic>{};
    if (split.hasFrontmatter) {
      final yamlRes = FrontmatterDocument.tryParseYamlMap(split.frontmatter);
      yamlMap = yamlRes.map;
      if (yamlRes.error != null) {
        errors.add('$path: invalid YAML frontmatter (${yamlRes.error})');
      }
    }

    final lineMeta = FrontmatterDocument.parseFrontmatterLines(
      split.frontmatterLines,
      foldMultilineKeys: const <String>{'description'},
    );

    final rawName =
        (FrontmatterDocument.readScalar(yamlMap, 'name') ??
                lineMeta['name'] ??
                '')
            .trim();
    final name = rawName.isEmpty ? stem : rawName;
    final description = FrontmatterDocument.collapseWhitespace(
      FrontmatterDocument.readScalar(yamlMap, 'description') ??
          lineMeta['description'] ??
          '',
    );
    final rawModel =
        (FrontmatterDocument.readScalar(yamlMap, 'model') ??
                lineMeta['model'] ??
                '')
            .trim();
    final model = rawModel.isEmpty ? null : rawModel;

    final rawTools = FrontmatterDocument.readStringList(yamlMap['tools']) ??
        FrontmatterDocument.extractLineList(
          split.frontmatterLines,
          const <String>['tools'],
        );
    final tools = rawTools
        .map((t) => t.trim().toLowerCase())
        .where((t) => t.isNotEmpty)
        .toList();

    final mappedAgy = _mapToolsForAgy(tools);
    final mappedClaude = _mapToolsForClaude(tools);
    final mappedMcode = _mapToolsForMcode(tools);

    return SubagentFile(
      fileName: fileName,
      stem: stem,
      path: path,
      name: name,
      description: description,
      model: model,
      tools: List<String>.unmodifiable(tools),
      mappedAgyTools: List<String>.unmodifiable(mappedAgy),
      mappedClaudeTools: List<String>.unmodifiable(mappedClaude),
      mappedMcodeTools: List<String>.unmodifiable(mappedMcode),
      targets: const <AgentKind>[AgentKind.agy, AgentKind.claude, AgentKind.mcode],
      body: split.body,
      validationErrors: List<String>.unmodifiable(errors),
    );
  }

  List<RuleFile> loadRulesDir(String rulesDir) {
    final dir = Directory(rulesDir);
    if (!dir.existsSync()) return const <RuleFile>[];
    final List<File> files;
    try {
      files = dir
          .listSync(followLinks: false)
          .whereType<File>()
          .where(
            (f) => !FrontmatterDocument.isIgnoredMarkdownName(
              p.basename(f.path),
              '.md',
            ),
          )
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException {
      return const <RuleFile>[];
    }
    return files.map((f) {
      try {
        return parseRule(f.readAsStringSync(), path: f.path);
      } on FileSystemException catch (e) {
        final fileName = p.basename(f.path);
        final stem = fileName.endsWith('.md')
            ? fileName.substring(0, fileName.length - 3)
            : fileName;
        return RuleFile(
          fileName: fileName,
          stem: stem,
          path: f.path,
          trigger: null,
          description: '',
          globs: const <String>[],
          rawFrontmatter: '',
          body: '',
          bytes: _safeFileLength(f),
          lineCount: 0,
          maxLineChars: 0,
          validationErrors: List<String>.unmodifiable(<String>[
            '${f.path}: unreadable or invalid UTF-8 rule file (${e.message})',
          ]),
        );
      }
    }).toList();
  }

  List<SubagentFile> loadSubagentsDir(String agentsSubdir) {
    final dir = Directory(agentsSubdir);
    if (!dir.existsSync()) return const <SubagentFile>[];
    final List<File> files;
    try {
      files = dir
          .listSync(followLinks: false)
          .whereType<File>()
          .where(
            (f) => !FrontmatterDocument.isIgnoredMarkdownName(
              p.basename(f.path),
              '.md',
            ),
          )
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException {
      return const <SubagentFile>[];
    }
    return files.map((f) {
      try {
        return parseSubagent(f.readAsStringSync(), path: f.path);
      } on FileSystemException catch (e) {
        final fileName = p.basename(f.path);
        final stem = fileName.endsWith('.md')
            ? fileName.substring(0, fileName.length - 3)
            : fileName;
        return SubagentFile(
          fileName: fileName,
          stem: stem,
          path: f.path,
          name: stem,
          description: '',
          tools: const <String>[],
          mappedAgyTools: const <String>[],
          mappedClaudeTools: const <String>[],
          mappedMcodeTools: const <String>[],
          targets: const <AgentKind>[AgentKind.agy, AgentKind.claude, AgentKind.mcode],
          body: '',
          validationErrors: List<String>.unmodifiable(<String>[
            '${f.path}: unreadable or invalid UTF-8 subagent file (${e.message})',
          ]),
        );
      }
    }).toList();
  }

  List<SkillItem> loadSkillsDir(String skillsDir) {
    final dir = Directory(skillsDir);
    if (!dir.existsSync()) return const <SkillItem>[];

    final List<Directory> subdirs;
    try {
      subdirs = dir.listSync(followLinks: false).whereType<Directory>().where(
        (d) {
          final name = p.basename(d.path);
          return !name.startsWith('.') &&
              !name.contains('.bak-') &&
              !name.contains('.conflict-');
        },
      ).toList()
        ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException {
      return const <SkillItem>[];
    }

    final items = <SkillItem>[];
    for (final sdir in subdirs) {
      final skillMd = File(p.join(sdir.path, 'SKILL.md'));
      if (!skillMd.existsSync()) continue;

      final scriptsDir = Directory(p.join(sdir.path, 'scripts'));
      final scriptFiles = <String>[];
      final scriptErrors = <String>[];
      if (scriptsDir.existsSync()) {
        List<File> entries;
        try {
          entries = scriptsDir
              .listSync(followLinks: false)
              .whereType<File>()
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
        } on FileSystemException catch (e) {
          scriptErrors.add(
            '${scriptsDir.path}: unreadable scripts directory (${e.message})',
          );
          entries = const <File>[];
        }
        for (final sf in entries) {
          final base = p.basename(sf.path);
          if (base.startsWith('.') ||
              base.contains('.bak-') ||
              base.contains('.conflict-')) {
            continue;
          }
          scriptFiles.add(sf.path);
          if (!Platform.isWindows) {
            try {
              final mode = sf.statSync().mode;
              if ((mode & 0x49) == 0) {
                scriptErrors.add(
                  '${sf.path}: skill script is not executable (run chmod +x)',
                );
              }
            } on FileSystemException catch (e) {
              scriptErrors.add(
                '${sf.path}: unable to stat skill script (${e.message})',
              );
            }
          }
          if (_isShellScript(sf, base)) {
            // Structural non-empty check; full `bash -n` is executed via `checkAll`.
            try {
              if (sf.readAsStringSync().trim().isEmpty) {
                scriptErrors.add('${sf.path}: empty shell script');
              }
            } on FileSystemException catch (e) {
              scriptErrors.add(
                '${sf.path}: unreadable or invalid UTF-8 script (${e.message})',
              );
            }
          }
        }
      }

      SkillItem parsed;
      try {
        parsed = parseSkill(
          skillMd.readAsStringSync(),
          dirPath: sdir.path,
          skillMdPath: skillMd.path,
          scriptFiles: scriptFiles,
        );
      } on FileSystemException catch (e) {
        parsed = SkillItem(
          name: p.basename(sdir.path),
          dirPath: sdir.path,
          skillMdPath: skillMd.path,
          description: '',
          hasScripts: scriptFiles.isNotEmpty,
          scriptFiles: List<String>.unmodifiable(scriptFiles),
          frontmatterValid: false,
          validationErrors: List<String>.unmodifiable(<String>[
            '${skillMd.path}: unreadable or invalid UTF-8 SKILL.md (${e.message})',
          ]),
        );
      }
      if (scriptErrors.isEmpty) {
        items.add(parsed);
      } else {
        final allErrors = <String>[...parsed.validationErrors, ...scriptErrors];
        items.add(
          SkillItem(
            name: parsed.name,
            dirPath: parsed.dirPath,
            skillMdPath: parsed.skillMdPath,
            description: parsed.description,
            hasScripts: parsed.hasScripts,
            scriptFiles: parsed.scriptFiles,
            frontmatterValid: false,
            validationErrors: List<String>.unmodifiable(allErrors),
          ),
        );
      }
    }
    return items;
  }

  static int _safeFileLength(File file) {
    try {
      return file.lengthSync();
    } on FileSystemException {
      return 0;
    }
  }

  static bool _isShellScript(File sf, String baseName) {
    if (baseName.endsWith('.sh')) return true;
    try {
      final firstLine = sf.readAsStringSync().split('\n').first;
      return _shebangShell.hasMatch(firstLine);
    } on FileSystemException {
      return false;
    }
  }

  static List<String> _mapToolsForAgy(List<String> tools) {
    if (tools.isEmpty) return const <String>['read_file'];
    final out = <String>[];
    void push(String t) {
      if (!out.contains(t)) out.add(t);
    }

    for (final c in tools) {
      if (c == 'read' || c == 'read_file') {
        push('read_file');
      } else if (c == 'shell' || c == 'bash' || c == 'run_command') {
        push('run_command');
        push('manage_task');
      } else if (c == 'web' || c == 'search_web') {
        push('search_web');
      } else if (c == 'edit' || c == 'write') {
        push('edit_file');
        push('write_file');
      } else {
        push(c);
      }
    }
    return out.isEmpty ? const <String>['read_file'] : out;
  }

  /// Maps canonical tool names onto MiniMax Code (MCode) tool names.
  ///
  /// MCode tool names are lowercase snake_case (e.g. `read`, `grep`,
  /// `glob`, `bash`, `web_fetch`, `web_search`, `edit`, `write`),
  /// matching `<data-dir>/agents/<name>/agent.md` frontmatter.
  ///
  /// Mirrors `map_agent_tools("mcode", ...)` in `lib/sync.sh`.
  static List<String> _mapToolsForMcode(List<String> tools) {
    if (tools.isEmpty) return const <String>['read', 'grep', 'glob'];
    final out = <String>[];
    void push(String t) {
      if (!out.contains(t)) out.add(t);
    }

    for (final c in tools) {
      if (c == 'read' || c == 'read_file') {
        push('read');
        push('grep');
        push('glob');
      } else if (c == 'shell' || c == 'bash' || c == 'run_command') {
        push('bash');
      } else if (c == 'web' || c == 'search_web') {
        push('web_fetch');
        push('web_search');
      } else if (c == 'edit' || c == 'write') {
        push('edit');
        push('write');
      } else {
        push(c);
      }
    }
    return out.isEmpty ? const <String>['read', 'grep', 'glob'] : out;
  }

  static List<String> _mapToolsForClaude(List<String> tools) {
    if (tools.isEmpty) return const <String>['Read', 'Grep', 'Glob'];
    final out = <String>[];
    void push(String t) {
      if (!out.contains(t)) out.add(t);
    }

    for (final c in tools) {
      if (c == 'read' || c == 'read_file') {
        push('Read');
        push('Grep');
        push('Glob');
      } else if (c == 'shell' || c == 'bash' || c == 'run_command') {
        push('Bash');
      } else if (c == 'web' || c == 'search_web') {
        push('WebSearch');
        push('WebFetch');
      } else if (c == 'edit' || c == 'write') {
        push('Edit');
        push('Write');
        push('MultiEdit');
      } else {
        push(c);
      }
    }
    return out.isEmpty ? const <String>['Read', 'Grep', 'Glob'] : out;
  }
}
