import 'dart:io';

import 'package:agent_sync_desktop/core/logs/app_log_service.dart';
import 'package:agent_sync_desktop/core/system/skill_system_notifications.dart';
import 'package:agent_sync_desktop/core/watcher/skill_directory_change.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'posts a grouped macOS alert after permissions change and forwards its path on click',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      MacOSFlutterLocalNotificationsPlugin.registerWith();
      const channel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final posted = <Map<dynamic, dynamic>>[];
      var allowed = false;
      var permissionRequests = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'initialize':
            return false; // The native plugin returns false when the prompt is deferred.
          case 'getNotificationAppLaunchDetails':
            return {'notificationLaunchedApp': false};
          case 'checkPermissions':
            return {'isEnabled': allowed};
          case 'requestPermissions':
            permissionRequests++;
            return allowed;
          case 'show':
            posted.add(call.arguments as Map<dynamic, dynamic>);
            return null;
          default:
            fail('Unexpected platform call: ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final log = AppLogService();
      addTearDown(log.dispose);
      final service = SkillSystemNotifications(enabled: true, log: log);
      addTearDown(service.dispose);
      final home = Directory.systemTemp.path;
      final first = p.join(home, '.agents', 'skills', 'alpha');
      final changes = [
        SkillDirectoryChange(
          path: first,
          kind: SkillChangeKind.added,
          hasSameName: true,
        ),
        SkillDirectoryChange(
          path: p.join(home, '.claude', 'skills', 'beta'),
          kind: SkillChangeKind.removed,
          hasSameName: false,
        ),
      ];

      expect(await service.initialize(), isTrue);
      await service.show(changes, home);
      expect(posted, isEmpty);
      expect(permissionRequests, 1);

      allowed = true;
      await service.show(changes, home);
      expect(posted.single['body'], contains('同名待核对 · ~/.agents/skills/alpha'));
      expect(posted.single['body'], contains('移除 · ~/.claude/skills/beta'));
      expect(posted.single['payload'], first);
      expect(permissionRequests, 1);

      final opened = service.openedPaths.first;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('didReceiveNotificationResponse', {
            'notificationId': posted.single['id'],
            'notificationResponseType': 0,
            'payload': first,
          }),
        ),
        (_) {},
      );
      expect(await opened, first);
    },
  );
}
