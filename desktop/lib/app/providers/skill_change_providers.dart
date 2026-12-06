import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/system/skill_system_notifications.dart';
import '../../core/watcher/skill_directory_change.dart';
import 'core_providers.dart';

final skillSystemNotificationsProvider = Provider<SkillSystemNotifications>((
  ref,
) {
  final service = SkillSystemNotifications(
    enabled:
        !ref.watch(envContextProvider).isIsolatedTestMode &&
        Platform.environment['AGENTS_NO_NOTIFY'] != '1',
    log: ref.watch(appLogServiceProvider),
  );
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});

final skillChangeInboxProvider =
    NotifierProvider<SkillChangeInbox, SkillChangeInboxState>(
      SkillChangeInbox.new,
    );

class SkillChangeInboxState {
  const SkillChangeInboxState(this.changes, {this.focusedPath});

  final List<SkillDirectoryChange> changes;
  final String? focusedPath;
}

class SkillChangeInbox extends Notifier<SkillChangeInboxState> {
  late File _file;

  @override
  SkillChangeInboxState build() {
    _file = File(
      p.join(ref.watch(envContextProvider).appDataDir, 'skill_changes.json'),
    );
    try {
      if (!_file.existsSync()) return const SkillChangeInboxState([]);
      final entries = jsonDecode(_file.readAsStringSync()) as List<dynamic>;
      return SkillChangeInboxState(
        List.unmodifiable(
          entries.map((raw) {
            final entry = raw as Map<String, dynamic>;
            return SkillDirectoryChange(
              path: entry['path'] as String,
              kind: SkillChangeKind.values.byName(entry['kind'] as String),
              hasSameName: entry['hasSameName'] as bool,
            );
          }),
        ),
      );
    } catch (error) {
      _logError(error);
      return const SkillChangeInboxState([]);
    }
  }

  void record(List<SkillDirectoryChange> changes) {
    final paths = changes.map((change) => change.path).toSet();
    _save([
      ...changes,
      ...state.changes.where((change) => !paths.contains(change.path)),
    ]);
  }

  void markHandled(String path) {
    _save(state.changes.where((change) => change.path != path).toList());
  }

  void focus(String path) {
    state = SkillChangeInboxState(state.changes, focusedPath: path);
  }

  void _save(List<SkillDirectoryChange> changes) {
    final focus = state.focusedPath;
    state = SkillChangeInboxState(
      List.unmodifiable(changes),
      focusedPath: changes.any((change) => change.path == focus) ? focus : null,
    );
    final temp = File('${_file.path}.tmp.$pid');
    try {
      _file.parent.createSync(recursive: true);
      temp.writeAsStringSync(
        jsonEncode([
          for (final change in changes)
            {
              'path': change.path,
              'kind': change.kind.name,
              'hasSameName': change.hasSameName,
            },
        ]),
        flush: true,
      );
      temp.renameSync(_file.path);
    } on FileSystemException catch (error) {
      _logError(error);
    }
  }

  void _logError(Object error) {
    ref
        .read(appLogServiceProvider)
        .log(LogLevel.warn, LogCategory.watch, '无法读取或保存技能变更记录：$error');
  }
}
