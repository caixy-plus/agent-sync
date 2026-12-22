import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:archive/archive_io.dart';
import 'package:agent_sync_core/src/archive/archive_directory_validation.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('LocalArchiveExporter', () {
    late Directory tempRoot;
    late String homeDir;
    late String agentsDir;
    late String appDataDir;
    late EnvContext env;
    late CliEngineAdapter engine;
    late LocalArchiveExporter exporter;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('agent_sync_arch_test_');
      homeDir = p.join(tempRoot.path, 'home');
      agentsDir = p.join(homeDir, '.agent-config');
      appDataDir = p.join(tempRoot.path, 'app_data');
      Directory(homeDir).createSync(recursive: true);
      Directory(appDataDir).createSync(recursive: true);

      env = EnvContext.fromEnvironment(
        homeDirOverride: homeDir,
        defaultAgentsDirOverride: agentsDir,
        appDataDirOverride: appDataDir,
        toolDirOverride: _findRepoToolDir(),
        isIsolatedTestModeOverride: true,
      );
      engine = CliEngineAdapter(env: env);
      exporter = LocalArchiveExporter(env: env);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('validates original directory names and counts before name coalescing', () {
      const names = ['notes.md', 'notes.md'];
      expect(() => validateArchiveDirectory(names, maxEntries: 10),
          throwsA(isA<ArchiveValidationException>()));
      expect(() => validateArchiveDirectory(names, maxEntries: 1),
          throwsA(isA<ArchiveSecurityException>()));
    });

    test('exports standard profile excluding transient artifacts, toggles .git, preserves +x and passes checkAll/doctor on import', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.standard,
        initGit: true,
      );

      // Populate transient artifacts that MUST be excluded.
      Directory(p.join(agentsDir, '.generated', 'sync.lock')).createSync(recursive: true);
      File(p.join(agentsDir, '.generated', 'sync.log')).writeAsStringSync('log\n');
      File(p.join(agentsDir, '.git', 'index.lock')).writeAsStringSync('lock');
      File(p.join(agentsDir, 'global', 'instructions.md.bak-111')).writeAsStringSync('bak');
      File(p.join(agentsDir, 'global', 'instructions.md.conflict-222')).writeAsStringSync('conf');
      File(p.join(agentsDir, '.DS_Store')).writeAsStringSync('ds');

      final profile = AgentProfile(
        id: 'default',
        name: 'Default Profile',
        path: agentsDir,
        createdAt: DateTime.utc(2026, 12, 3),
        isDefault: true,
      );

      // 1. Export with includeGit: true (default)
      final zipWithGit = p.join(tempRoot.path, 'with_git.zip');
      final resWithGit = await exporter.exportProfile(
        profile: profile,
        outputZipPath: zipWithGit,
      );
      expect(resWithGit.includedGit, isTrue);

      final namesWithGit = _readZipEntryNames(zipWithGit);
      expect(namesWithGit.any((n) => n.contains('.generated')), isFalse);
      expect(namesWithGit.any((n) => n.contains('sync.lock')), isFalse);
      expect(namesWithGit.any((n) => n.contains('.git/index.lock')), isFalse);
      expect(namesWithGit.any((n) => n.contains('.bak-')), isFalse);
      expect(namesWithGit.any((n) => n.contains('.conflict-')), isFalse);
      expect(namesWithGit.any((n) => n.contains('.DS_Store')), isFalse);
      expect(namesWithGit.any((n) => n.startsWith('.git/')), isTrue);

      // 2. Export with includeGit: false
      final zipNoGit = p.join(tempRoot.path, 'no_git.zip');
      final resNoGit = await exporter.exportProfile(
        profile: profile,
        outputZipPath: zipNoGit,
        options: const ArchiveExportOptions(includeGit: false),
      );
      expect(resNoGit.includedGit, isFalse);
      final namesNoGit = _readZipEntryNames(zipNoGit);
      expect(namesNoGit.any((n) => n == '.git' || n.startsWith('.git/')), isFalse);

      // 3. Import into a fresh directory and verify POSIX +x restoration + doctor + checkAll
      final importedDir = p.join(tempRoot.path, 'imported_profile');
      final importRes = await exporter.importProfile(
        zipPath: zipNoGit,
        targetDir: importedDir,
      );
      expect(importRes.extractedFiles, greaterThan(0));
      if (!Platform.isWindows) {
        expect(importRes.restoredExecutableCount, greaterThan(0));
        final extless = File(
          p.join(importedDir, 'skills', 'executing-plans', 'scripts', 'task-start'),
        );
        final shScript = File(
          p.join(importedDir, 'skills', 'code-review', 'scripts', 'diff-triage.sh'),
        );
        expect(extless.statSync().mode & 0x49, isNonZero);
        expect(shScript.statSync().mode & 0x49, isNonZero);
      }

      final check = await engine.checkAll(agentsDir: importedDir);
      expect(check.passed, isTrue, reason: check.allViolations.join('\n'));
      final syncRes = await engine.sync(agentsDir: importedDir);
      expect(syncRes.isSuccess, isTrue, reason: syncRes.combinedOutput);
      final doctor = await engine.doctor(agentsDir: importedDir);
      expect(doctor.isHealthy, isTrue, reason: doctor.rawOutput);
    }, timeout: Platform.isWindows ? const Timeout(Duration(minutes: 3)) : null);

    test('exportAllProfiles writes agent-sync-bundle.json and profiles/<slug>/ entries', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.minimal,
      );
      final secondDir = p.join(tempRoot.path, 'second_profile');
      await engine.initConfig(
        targetDir: secondDir,
        template: TemplateKind.minimal,
      );

      final profiles = <AgentProfile>[
        AgentProfile(
          id: 'default',
          name: 'Default',
          path: agentsDir,
          createdAt: DateTime.utc(2026, 12, 3),
          isDefault: true,
        ),
        AgentProfile(
          id: 'work',
          name: 'Work',
          path: secondDir,
          createdAt: DateTime.utc(2026, 12, 3),
        ),
      ];

      final bundleZip = p.join(tempRoot.path, 'bundle.zip');
      final expRes = await exporter.exportAllProfiles(
        profiles: profiles,
        outputZipPath: bundleZip,
        activeProfileId: 'default',
      );
      expect(expRes.profileCount, 2);

      final inspection = await exporter.inspectArchive(bundleZip);
      expect(inspection.isMultiProfile, isTrue);
      expect(inspection.activeProfileId, 'default');
      expect(inspection.profiles.map((e) => e.slug), <String>['default', 'work']);

      final entryNames = _readZipEntryNames(bundleZip);
      expect(entryNames, contains('agent-sync-bundle.json'));
      expect(entryNames, contains('profiles/default/global/instructions.md'));
      expect(entryNames, contains('profiles/work/global/instructions.md'));
    });

    test('rejects zip-slip, absolute paths, drive letters, symlinks, corrupt archives, missing global/instructions.md, and existing target collisions with zero leftover staging dirs', () async {
      final importParent = Directory(p.join(tempRoot.path, 'imports'))
        ..createSync(recursive: true);

      Future<void> expectRejectedZip(
        String label,
        List<int> zipBytes,
        Matcher exceptionMatcher,
      ) async {
        final badZip = p.join(tempRoot.path, '$label.zip');
        File(badZip).writeAsBytesSync(zipBytes);
        final target = p.join(importParent.path, 'target_$label');

        await expectLater(
          exporter.importProfile(zipPath: badZip, targetDir: target),
          throwsA(exceptionMatcher),
          reason: 'Expected $label to be rejected',
        );
        expect(Directory(target).existsSync(), isFalse);
        expect(
          importParent
              .listSync(followLinks: false)
              .where((e) => p.basename(e.path).startsWith('.importing-')),
          isEmpty,
          reason: 'Staging dir left behind for $label',
        );
      }

      // 1. ../escape.txt
      await expectRejectedZip(
        'dotdot_root',
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# ok\n')),
          ArchiveFile.bytes('../escape.txt', utf8.encode('evil')),
        ]),
        isA<ArchiveSecurityException>(),
      );

      // 2. sub/../../escape.txt
      await expectRejectedZip(
        'dotdot_nested',
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# ok\n')),
          ArchiveFile.bytes('sub/../../escape.txt', utf8.encode('evil')),
        ]),
        isA<ArchiveSecurityException>(),
      );

      // 3. ..\win_escape.txt
      await expectRejectedZip(
        'win_backslash_escape',
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# ok\n')),
          ArchiveFile.bytes(r'..\win_escape.txt', utf8.encode('evil')),
        ]),
        isA<ArchiveSecurityException>(),
      );

      // 4. /etc/passwd (leading /)
      await expectRejectedZip(
        'leading_slash',
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# ok\n')),
          ArchiveFile.bytes('/etc/passwd', utf8.encode('evil')),
        ]),
        isA<ArchiveSecurityException>(),
      );

      // 5. C:\Windows\system32\evil (Windows drive letter)
      await expectRejectedZip(
        'drive_letter',
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# ok\n')),
          ArchiveFile.bytes(r'C:\Windows\system32\evil', utf8.encode('evil')),
        ]),
        isA<ArchiveSecurityException>(),
      );

      // 6a. ArchiveFile.symlink
      await expectRejectedZip(
        'symlink_entry',
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# ok\n')),
          ArchiveFile.symlink('skills/evil', '../../outside'),
        ]),
        isA<ArchiveSecurityException>(),
      );

      // 6b. Crafted POSIX S_IFLNK mode (0xa1ff) without versionMadeBy == 3
      final craftedSymlink = ArchiveFile.bytes('skills/crafted', utf8.encode('../../outside'))
        ..mode = 0xa1ff;
      await expectRejectedZip(
        'crafted_siflnk',
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# ok\n')),
          craftedSymlink,
        ]),
        isA<ArchiveSecurityException>(),
      );

      // 7. Missing global/instructions.md
      await expectRejectedZip(
        'missing_schema',
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('README.md', utf8.encode('# Not a profile\n')),
        ]),
        isA<ArchiveValidationException>(),
      );

      // 8. Corrupt/truncated zip bytes
      await expectRejectedZip(
        'corrupt_zip',
        utf8.encode('PK\x03\x04corrupted_not_a_real_zip'),
        isA<ArchiveImportException>(),
      );

      // 9. Existing non-empty target directory collision
      final existingTarget = Directory(p.join(importParent.path, 'existing'))
        ..createSync(recursive: true);
      File(p.join(existingTarget.path, 'keep.txt')).writeAsStringSync('keep');
      final validZip = p.join(tempRoot.path, 'valid.zip');
      File(validZip).writeAsBytesSync(
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# Valid\n')),
        ]),
      );
      await expectLater(
        exporter.importProfile(zipPath: validZip, targetDir: existingTarget.path),
        throwsA(isA<ArchiveValidationException>()),
      );
      expect(File(p.join(existingTarget.path, 'keep.txt')).readAsStringSync(), 'keep');
    });

    test('imports single profile from multi-profile bundle, unwraps top-level folder, enforces zip-bomb limits, and sets +x bits on Windows export', () async {
      await engine.initConfig(
        targetDir: agentsDir,
        template: TemplateKind.standard,
      );
      final secondDir = p.join(tempRoot.path, 'second_profile');
      await engine.initConfig(
        targetDir: secondDir,
        template: TemplateKind.minimal,
      );
      File(p.join(secondDir, 'global', 'instructions.md'))
          .writeAsStringSync('# Work Profile Instructions\n');

      final bundleZip = p.join(tempRoot.path, 'multi_bundle.zip');
      await exporter.exportAllProfiles(
        profiles: <AgentProfile>[
          AgentProfile(
            id: 'default',
            name: 'Default',
            path: agentsDir,
            createdAt: DateTime.utc(2026, 12, 3),
            isDefault: true,
          ),
          AgentProfile(
            id: 'work',
            name: 'Work',
            path: secondDir,
            createdAt: DateTime.utc(2026, 12, 3),
          ),
        ],
        outputZipPath: bundleZip,
      );

      final importedWork = p.join(tempRoot.path, 'imported_work');
      final bundleImport = await exporter.importProfile(
        zipPath: bundleZip,
        targetDir: importedWork,
        bundleProfileSlug: 'work',
      );
      expect(bundleImport.extractedFiles, greaterThan(0));
      expect(
        File(p.join(importedWork, 'global', 'instructions.md')).readAsStringSync(),
        '# Work Profile Instructions\n',
      );

      // Single top-level wrapper folder unwrap
      final wrappedZip = p.join(tempRoot.path, 'wrapped.zip');
      File(wrappedZip).writeAsBytesSync(
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes(
            'my-backup/global/instructions.md',
            utf8.encode('# Wrapped Instructions\n'),
          ),
        ]),
      );
      final wrappedInspection = await exporter.inspectArchive(wrappedZip);
      expect(wrappedInspection.hasGlobalInstructions, isTrue);
      final unwrappedTarget = p.join(tempRoot.path, 'unwrapped_target');
      await exporter.importProfile(zipPath: wrappedZip, targetDir: unwrappedTarget);
      expect(
        File(p.join(unwrappedTarget, 'global', 'instructions.md')).readAsStringSync(),
        '# Wrapped Instructions\n',
      );

      // Zip-bomb entry count & byte limits
      final bombZip = p.join(tempRoot.path, 'bomb.zip');
      File(bombZip).writeAsBytesSync(
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# Bomb test\n')),
          ArchiveFile.bytes('notes/big.txt', List<int>.filled(4096, 65)),
        ]),
      );
      final limitedExporter = LocalArchiveExporter(
        env: env,
        maxEntries: 1,
      );
      await expectLater(
        limitedExporter.importProfile(
          zipPath: bombZip,
          targetDir: p.join(tempRoot.path, 'bomb_out_1'),
        ),
        throwsA(isA<ArchiveSecurityException>()),
      );
      final byteLimitedExporter = LocalArchiveExporter(
        env: env,
        maxUncompressedBytes: 512,
      );
      await expectLater(
        byteLimitedExporter.importProfile(
          zipPath: bombZip,
          targetDir: p.join(tempRoot.path, 'bomb_out_2'),
        ),
        throwsA(isA<ArchiveSecurityException>()),
      );

      // Windows export heuristic sets 0x81ed (+x) on skills/*/scripts/* and *.sh
      final winExporter = LocalArchiveExporter(
        env: env,
        isWindowsOverride: true,
      );
      final winZip = p.join(tempRoot.path, 'win_export.zip');
      await winExporter.exportProfile(
        profile: AgentProfile(
          id: 'default',
          name: 'Default',
          path: agentsDir,
          createdAt: DateTime.utc(2026, 12, 3),
        ),
        outputZipPath: winZip,
        options: const ArchiveExportOptions(includeGit: false),
      );
      final winInput = InputFileStream(winZip);
      try {
        final decodedWin = ZipDecoder().decodeStream(winInput, verify: true);
        final taskStart = decodedWin.files.firstWhere(
          (e) => e.name == 'skills/executing-plans/scripts/task-start',
        );
        expect(taskStart.mode & 0x49, isNonZero);
      } finally {
        winInput.closeSync();
      }
    });

    test('rejects file-over-dir collisions and duplicate entries with ArchiveValidationException and zero leftover staging dirs, and blocks symlink output inside source', () async {
      final importParent = Directory(p.join(tempRoot.path, 'col_imports'))
        ..createSync(recursive: true);

      // 1. File-over-dir collision (`rules` file + `rules/a.md`)
      final collisionZip = p.join(tempRoot.path, 'collision.zip');
      File(collisionZip).writeAsBytesSync(
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# Ok\n')),
          ArchiveFile.bytes('rules', utf8.encode('not-a-dir')),
          ArchiveFile.bytes('rules/a.md', utf8.encode('# Rule\n')),
        ]),
      );
      final colTarget = p.join(importParent.path, 'col_target');
      await expectLater(
        exporter.importProfile(zipPath: collisionZip, targetDir: colTarget),
        throwsA(isA<ArchiveValidationException>()),
      );
      expect(Directory(colTarget).existsSync(), isFalse);
      expect(
        importParent
            .listSync()
            .where((e) => p.basename(e.path).startsWith('.importing-')),
        isEmpty,
      );

      // 2. Duplicate normalized file entry (case-collision on macOS/Windows)
      final dupZip = p.join(tempRoot.path, 'dup.zip');
      File(dupZip).writeAsBytesSync(
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# One\n')),
          ArchiveFile.bytes('Global/instructions.md', utf8.encode('# Two\n')),
        ]),
      );
      await expectLater(
        exporter.importProfile(
          zipPath: dupZip,
          targetDir: p.join(importParent.path, 'dup_target'),
        ),
        throwsA(isA<ArchiveValidationException>()),
      );

      // 3. Symlinked profile.path export targeting real_prof/leaked.zip
      if (!Platform.isWindows) {
        final realProf = Directory(p.join(tempRoot.path, 'real_prof'))
          ..createSync(recursive: true);
        File(p.join(realProf.path, 'global', 'instructions.md'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('# Real\n');
        final symProf = p.join(tempRoot.path, 'sym_prof');
        Link(symProf).createSync(realProf.path);

        final leakedZip = p.join(realProf.path, 'leaked.zip');
        await expectLater(
          exporter.exportProfile(
            profile: AgentProfile(
              id: 'sym',
              name: 'Sym',
              path: symProf,
              createdAt: DateTime.utc(2026, 12, 3),
            ),
            outputZipPath: leakedZip,
          ),
          throwsA(isA<ArchiveExportException>()),
        );
        expect(File(leakedZip).existsSync(), isFalse);
      }
    });

    test('pre-decode central directory guard rejects Unix symlinks, regular-file .git, and Windows unsafe segments', () async {
      // Unix S_IFLNK entry must throw ArchiveSecurityException before decodeStream.
      final symlinkEntry = ArchiveFile.bytes(
        'global/link.md',
        utf8.encode('/etc/passwd'),
      )
        ..mode = 0xa1ff;
      final symlinkArchive = Archive()..addFile(symlinkEntry);
      final symlinkZip = p.join(tempRoot.path, 'symlink.zip');
      File(symlinkZip).writeAsBytesSync(ZipEncoder().encodeBytes(symlinkArchive));
      await expectLater(
        exporter.inspectArchive(symlinkZip),
        throwsA(isA<ArchiveSecurityException>()),
      );

      // Regular-file .git pointer.
      final gitPtrZip = p.join(tempRoot.path, 'gitptr.zip');
      File(gitPtrZip).writeAsBytesSync(
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes('global/instructions.md', utf8.encode('# Hi\n')),
          ArchiveFile.bytes('.git', utf8.encode('gitdir: /tmp/victim/.git\n')),
        ]),
      );
      await expectLater(
        exporter.inspectArchive(gitPtrZip),
        throwsA(isA<ArchiveSecurityException>()),
      );

      // Windows ADS & reserved device names.
      for (final badName in <String>[
        'global/instructions.md:stream',
        'rules/CON.md',
        'rules/trailing./a.md',
      ]) {
        final badZip = p.join(tempRoot.path, 'bad_${badName.hashCode}.zip');
        File(badZip).writeAsBytesSync(
          _encodeEntries(<ArchiveFile>[
            ArchiveFile.bytes('global/instructions.md', utf8.encode('# Hi\n')),
            ArchiveFile.bytes(badName, utf8.encode('x')),
          ]),
        );
        await expectLater(
          exporter.inspectArchive(badZip),
          throwsA(isA<ArchiveSecurityException>()),
        );
      }
    });

    test('rejects regular-file .git pointer in wrapped and multi-profile bundle archives', () async {
      final wrappedZip = p.join(tempRoot.path, 'wrapped_git_ptr.zip');
      File(wrappedZip).writeAsBytesSync(
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes(
            'wrapper/global/instructions.md',
            utf8.encode('# Wrapper\n'),
          ),
          ArchiveFile.bytes(
            'wrapper/.git',
            utf8.encode('gitdir: /outside/repo\n'),
          ),
        ]),
      );
      await expectLater(
        exporter.inspectArchive(wrappedZip),
        throwsA(isA<ArchiveSecurityException>()),
      );

      final bundleZip = p.join(tempRoot.path, 'bundle_git_ptr.zip');
      File(bundleZip).writeAsBytesSync(
        _encodeEntries(<ArchiveFile>[
          ArchiveFile.bytes(
            'agent-sync-bundle.json',
            utf8.encode('{"profiles":[{"slug":"evil","name":"Evil"}]}'),
          ),
          ArchiveFile.bytes(
            'profiles/evil/global/instructions.md',
            utf8.encode('# Evil\n'),
          ),
          ArchiveFile.bytes(
            'profiles/evil/.git',
            utf8.encode('gitdir: /outside/repo\n'),
          ),
        ]),
      );
      await expectLater(
        exporter.inspectArchive(bundleZip),
        throwsA(isA<ArchiveSecurityException>()),
      );
    });
  });
}

List<int> _encodeEntries(List<ArchiveFile> files) {
  final archive = Archive();
  for (final f in files) {
    archive.addFile(f);
  }
  return ZipEncoder().encodeBytes(archive);
}

List<String> _readZipEntryNames(String zipPath) {
  final input = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(input, verify: true);
    return archive.files.map((e) => e.name).toList();
  } finally {
    input.closeSync();
  }
}

String _findRepoToolDir() {
  var dir = Directory.current;
  for (var i = 0; i < 8; i++) {
    if (File(p.join(dir.path, 'bin', 'agent-sync')).existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root with bin/agent-sync');
}
