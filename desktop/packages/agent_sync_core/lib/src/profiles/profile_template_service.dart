import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../env/env_context.dart';
import '../models/enums.dart';
import '../models/profile_models.dart';
import 'canonical_file_copier.dart';
import 'profile_registry_store.dart';

/// Internal built-in & custom profile template CRUD and lookup under
/// `<appDataDir>/templates/<slug>/`.
class ProfileTemplateService {
  ProfileTemplateService({
    required this.env,
    required CanonicalFileCopier copier,
    required ProfileRegistryStore store,
    DateTime Function()? now,
  })  : _copier = copier,
        _store = store,
        _now = now ?? DateTime.now;

  final EnvContext env;
  final CanonicalFileCopier _copier;
  final ProfileRegistryStore _store;
  final DateTime Function() _now;

  p.Context get _pathCtx => p.context;

  String get _templatesRoot => _pathCtx.join(env.appDataDir, 'templates');

  Future<List<ProfileTemplate>> listTemplates() async {
    final templates = <ProfileTemplate>[
      ProfileTemplate(
        id: 'standard',
        name: 'Standard',
        isBuiltIn: true,
        builtInKind: TemplateKind.standard,
        payloadPath: _pathCtx.join(env.toolDir, 'templates', 'standard'),
        description:
            'Full starter pack with curated skills, rules, subagents, and conventions.',
      ),
      ProfileTemplate(
        id: 'minimal',
        name: 'Minimal',
        isBuiltIn: true,
        builtInKind: TemplateKind.minimal,
        payloadPath: _pathCtx.join(env.toolDir, 'templates', 'minimal'),
        description:
            'Lightweight starter pack with core instructions and directories.',
      ),
    ];

    final root = Directory(_templatesRoot);
    if (root.existsSync()) {
      final subdirs = root
          .listSync(followLinks: false)
          .whereType<Directory>()
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final dir in subdirs) {
        final metaFile = File(_pathCtx.join(dir.path, 'template.json'));
        final payloadDir = Directory(_pathCtx.join(dir.path, 'payload'));
        if (!metaFile.existsSync() || !payloadDir.existsSync()) continue;
        try {
          final decoded = jsonDecode(metaFile.readAsStringSync());
          if (decoded is Map<String, dynamic>) {
            templates.add(
              ProfileTemplate.fromCustomJson(
                decoded,
                payloadPath: payloadDir.path,
              ),
            );
          }
        } on FormatException {
          // Skip malformed template metadata rather than breaking listing.
        } on ProfileRegistryException {
          // Skip incomplete template metadata.
        } on TypeError {
          // Skip template metadata with unexpected field types.
        }
      }
    }

    return List<ProfileTemplate>.unmodifiable(templates);
  }

  Future<ProfileTemplate> saveAsTemplate({
    required AgentProfile source,
    required String templateName,
    String? description,
    bool overwrite = false,
  }) async {
    final trimmedName = _store.validateProfileName(templateName);
    final slug = ProfileRegistryStore.slugify(trimmedName);
    if (slug == 'standard' || slug == 'minimal') {
      throw ProfileConflictException(
        'Template name "$trimmedName" conflicts with built-in template "$slug".',
      );
    }
    if (!Directory(source.path).existsSync()) {
      throw ProfileValidationException(
        'Source profile directory does not exist: ${source.path}',
      );
    }

    final templateDirPath = _pathCtx.join(_templatesRoot, slug);
    final templateDir = Directory(templateDirPath);
    if (templateDir.existsSync()) {
      if (!overwrite) {
        throw ProfileConflictException(
          'Custom template "$slug" already exists.',
        );
      }
      templateDir.deleteSync(recursive: true);
    }

    final payloadDirPath = _pathCtx.join(templateDirPath, 'payload');
    _copier.copyDirectory(
      sourceDir: source.path,
      destDir: payloadDirPath,
      mode: TemplateApplyMode.overwriteCanonical,
      includeGit: false,
    );

    final template = ProfileTemplate(
      id: slug,
      name: trimmedName,
      isBuiltIn: false,
      payloadPath: payloadDirPath,
      description: _store.normalizeOptional(description),
      createdAt: _now().toUtc(),
      sourceProfileId: source.id,
      sourceProfileName: source.name,
    );
    _store.writeJsonAtomicSync(
      _pathCtx.join(templateDirPath, 'template.json'),
      template.toJson(),
    );
    return template;
  }

  Future<void> deleteCustomTemplate(String templateId) async {
    final normalizedId = templateId.trim();
    if (normalizedId == 'standard' || normalizedId == 'minimal') {
      throw const ProfileValidationException(
        'Built-in templates ("standard", "minimal") cannot be deleted.',
      );
    }
    final template = await findCustomTemplateOrThrow(normalizedId);
    final templateRoot = Directory(_pathCtx.dirname(template.payloadPath));
    if (templateRoot.existsSync()) {
      templateRoot.deleteSync(recursive: true);
    }
  }

  Future<ProfileTemplate> findCustomTemplateOrThrow(String templateId) async {
    final templates = await listTemplates();
    for (final t in templates) {
      if (!t.isBuiltIn && t.id == templateId) {
        return t;
      }
    }
    throw TemplateNotFoundException(templateId);
  }

  Future<ProfileTemplate> findAnyTemplateOrThrow(String templateId) async {
    final templates = await listTemplates();
    for (final t in templates) {
      if (t.id == templateId) {
        return t;
      }
    }
    throw TemplateNotFoundException(templateId);
  }
}
