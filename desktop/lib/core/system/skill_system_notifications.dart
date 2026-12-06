import 'dart:async';

import 'package:agent_sync_core/agent_sync_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../shared/services/home_path_display.dart';
import '../logs/app_log_service.dart';
import '../watcher/skill_directory_change.dart';

class SkillSystemNotifications {
  SkillSystemNotifications({required bool enabled, required this.log})
    : _enabled = enabled;

  final AppLogService log;
  final bool _enabled;
  final _plugin = FlutterLocalNotificationsPlugin();
  final _openedPaths = StreamController<String>.broadcast();
  Future<bool>? _initializing;
  Future<bool?>? _macPermission;
  int _nextId = DateTime.now().millisecondsSinceEpoch & 0x7fffffff;

  Stream<String> get openedPaths => _openedPaths.stream;

  Future<bool> initialize() async {
    if (!_enabled || _openedPaths.isClosed) return false;
    final pending = _initializing ??= _initialize();
    final initialized = await pending;
    if (!initialized && identical(_initializing, pending)) _initializing = null;
    return initialized;
  }

  Future<bool> _initialize() async {
    try {
      final initialized = await _plugin.initialize(
        settings: const InitializationSettings(
          macOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
          linux: LinuxInitializationSettings(defaultActionName: '查看技能变更'),
          windows: WindowsInitializationSettings(
            appName: 'Agent Sync',
            appUserModelId: 'com.agentsync.app',
            guid: '6eb0e67b-523d-433f-a8de-558d36f45dad',
          ),
        ),
        onDidReceiveNotificationResponse: (response) => _open(response.payload),
      );
      // On macOS this result reports requested permission. Initialization
      // registers the callback even when permission is deferred until show().
      if (initialized == false &&
          defaultTargetPlatform != TargetPlatform.macOS) {
        return false;
      }
    } catch (error) {
      _logError(error);
      return false;
    }

    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        _open(launch?.notificationResponse?.payload);
      }
    } catch (error) {
      _logError(error);
    }
    return true;
  }

  Future<void> show(List<SkillDirectoryChange> changes, String homeDir) async {
    if (changes.isEmpty || !await initialize()) return;
    try {
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        final mac = _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >()!;
        final permissions = await mac.checkPermissions();
        if (permissions?.isEnabled != true &&
            permissions?.isProvisionalEnabled != true) {
          _macPermission ??= mac.requestPermissions(alert: true, sound: true);
          if (await _macPermission != true) return;
        }
      }
      final first = changes.first;
      final summary = changes
          .take(3)
          .map(
            (change) =>
                '${change.label} · ${abbreviateHomePath(change.path, homeDir)}',
          )
          .join('\n');
      await _plugin.show(
        id: _nextId++,
        title: changes.length == 1
            ? '技能变更 · ${first.name}'
            : '${changes.length} 项技能有变更',
        body: changes.length > 3
            ? '$summary\n还有 ${changes.length - 3} 项'
            : summary,
        payload: first.path,
      );
    } catch (error) {
      _macPermission = null;
      _logError(error);
    }
  }

  Future<void> dispose() => _openedPaths.close();

  void _open(String? path) {
    if (path != null && !_openedPaths.isClosed) _openedPaths.add(path);
  }

  void _logError(Object error) {
    log.log(LogLevel.warn, LogCategory.watch, '系统通知不可用：$error');
  }
}
