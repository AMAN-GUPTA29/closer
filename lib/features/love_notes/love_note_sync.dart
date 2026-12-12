import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../core/config/app_config.dart';
import '../notifications/push/push_service.dart';
import 'data/love_notes_repository.dart';
import 'domain/love_note.dart';
import 'love_note_alerts.dart';

/// The partner's latest note in [groupId], or null when there is none (or
/// the user isn't in the group any more).
Future<LoveNote?> partnerNote(
  LoveNotesBackend backend,
  String groupId,
  String? myId,
) async {
  final notes = await backend.notes(groupId);
  return notes.where((n) => n.senderId != myId).firstOrNull;
}

/// Fetches the partner's note and puts it on the lock screen. Used when the
/// push arrives with the app open.
Future<void> showPartnerNote(
  LoveNotesBackend backend,
  String groupId,
  String? myId,
) async {
  final note = await partnerNote(backend, groupId, myId);
  if (note != null) await LoveNoteAlerts.present(note);
}

/// A love-note push arrived while the app was closed or in the background
/// (from the background isolate). The push carries no text: the note is
/// fetched with the session supabase_flutter saved on this phone, then put
/// on the lock screen. Best effort; never throws.
Future<void> loveNoteBackgroundMessage(RemoteMessage message) async {
  final event = PushEvent.fromData(message.data);
  final groupId = event.groupId;
  if (event.type != 'love_note' || groupId == null) return;
  try {
    WidgetsFlutterBinding.ensureInitialized();
    final config = AppConfig.fromEnvironment();
    if (!config.isSupabaseConfigured) return;
    try {
      await sb.Supabase.initialize(
        url: config.supabaseUrl,
        publishableKey: config.supabaseAnonKey,
      );
    } catch (_) {
      // Already initialised in this isolate.
    }
    final db = sb.Supabase.instance.client;
    final me = db.auth.currentUser?.id;
    if (db.auth.currentSession == null || me == null) return;
    await showPartnerNote(SupabaseLoveNotesBackend(db), groupId, me);
  } catch (_) {
    // Never crash a background isolate.
  }
}
