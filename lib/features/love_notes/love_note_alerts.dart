import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' show Color;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:home_widget/home_widget.dart';

import '../widgets/widget_sync.dart' show iosAppGroupId;
import 'domain/love_note.dart';

/// Puts a partner's love note on the lock screen:
///   * Android: a pinned notification that stays until the next note
///     replaces it (Android has no lock-screen widgets on phones).
///   * iPhone: the "Love note" lock-screen widget (the push itself shows the
///     notification).
/// Works in the background isolate too, when a push arrives with the app
/// closed.
abstract final class LoveNoteAlerts {
  static const _channelId = 'love_notes';
  static const _channelName = 'Love notes';

  /// Shared with the iPhone widget extension through the App Group.
  static const widgetKey = 'closer.lovenote';
  static const iosWidgetKind = 'LoveNoteWidget';

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialised = false;

  /// Sets up the plugin. [onOpen] runs with the group id when a pinned note
  /// is tapped while the app runs.
  static Future<void> init({void Function(String groupId)? onOpen}) async {
    if (!Platform.isAndroid || _initialised) return;
    _initialised = true;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_keeploom'),
      ),
      onDidReceiveNotificationResponse: (r) {
        final id = r.payload;
        if (id != null && id.isNotEmpty) onOpen?.call(id);
      },
    );
  }

  /// The group of the pinned note that launched the app, if any.
  static Future<String?> launchedFromGroup() async {
    if (!Platform.isAndroid) return null;
    await init();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp != true) return null;
    final id = details?.notificationResponse?.payload;
    return id == null || id.isEmpty ? null : id;
  }

  /// Shows [note] from the partner on the lock screen.
  static Future<void> present(LoveNote note) async {
    if (Platform.isAndroid) {
      await init();
      await _plugin.show(
        id: _idFor(note.groupId),
        title: '💗 ${note.senderFirstName}',
        body: note.body,
        payload: note.groupId,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            _channelName,
            channelDescription:
                'Your partner’s latest note, pinned to the lock screen.',
            importance: Importance.high,
            priority: Priority.high,
            // Pinned: stays until the next note replaces it.
            ongoing: true,
            autoCancel: false,
            visibility: NotificationVisibility.public,
            category: AndroidNotificationCategory.message,
            styleInformation: BigTextStyleInformation(note.body),
            color: const Color(0xFFE84F6D),
          ),
        ),
      );
    } else if (Platform.isIOS) {
      await HomeWidget.setAppGroupId(iosAppGroupId);
      await HomeWidget.saveWidgetData<String>(
        widgetKey,
        jsonEncode({
          'groupId': note.groupId,
          'from': note.senderFirstName,
          'text': note.body,
          'at': note.createdAt.toUtc().toIso8601String(),
        }),
      );
      await HomeWidget.updateWidget(iOSName: iosWidgetKind);
    }
  }

  /// Removes every love note from this phone (sign-out, removed partner).
  static Future<void> clear() async {
    if (Platform.isAndroid) {
      await init();
      final active = await _plugin.getActiveNotifications();
      for (final n in active) {
        if (n.channelId == _channelId && n.id != null) {
          await _plugin.cancel(id: n.id!);
        }
      }
    } else if (Platform.isIOS) {
      await HomeWidget.setAppGroupId(iosAppGroupId);
      await HomeWidget.saveWidgetData<String>(widgetKey, null);
      await HomeWidget.updateWidget(iOSName: iosWidgetKind);
    }
  }

  /// One pinned note per couple group: a new note replaces the old one.
  /// A stable id (FNV-1a), the same in the app and the background isolate.
  static int _idFor(String groupId) {
    var h = 0x811c9dc5;
    for (final c in groupId.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return 0x4c000000 | (h & 0x00ffffff);
  }
}
