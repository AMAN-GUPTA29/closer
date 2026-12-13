import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/backend_errors.dart';
import '../domain/love_note.dart';

abstract interface class LoveNotesBackend {
  /// The latest note from each partner in [groupId] (at most two).
  Future<List<LoveNote>> notes(String groupId);

  /// Sends (or replaces) the signed-in user's note to their partner.
  Future<void> send(String groupId, String body);
}

class SupabaseLoveNotesBackend implements LoveNotesBackend {
  SupabaseLoveNotesBackend(this._db);

  final sb.SupabaseClient _db;

  @override
  Future<List<LoveNote>> notes(String groupId) => guardBackend(() async {
    final rows = await _db
        .from('love_notes')
        .select(
          'group_id, sender_id, body, created_at, '
          'sender:profiles!love_notes_sender_id_fkey(display_name)',
        )
        .eq('group_id', groupId)
        .order('created_at', ascending: false);
    return rows.map(LoveNote.fromJson).toList();
  });

  @override
  Future<void> send(String groupId, String body) => guardBackend(
    () => _db.rpc<void>(
      'send_love_note',
      params: {'p_group_id': groupId, 'p_body': body},
    ),
  );
}

/// Used in tests and the debug Preview mode. Reads the current user from the
/// in-memory groups backend, so switching users there switches them here.
class InMemoryLoveNotesBackend implements LoveNotesBackend {
  InMemoryLoveNotesBackend({
    required this.userId,
    required this.userName,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final String Function() userId;
  final String Function() userName;
  final DateTime Function() _clock;
  final _notes = <(String, String), LoveNote>{};

  /// Puts a note in as if [senderId] had sent it.
  void receive(String groupId, String senderId, String name, String body) {
    _notes[(groupId, senderId)] = LoveNote(
      groupId: groupId,
      senderId: senderId,
      body: body,
      createdAt: _clock(),
      senderName: name,
    );
  }

  @override
  Future<List<LoveNote>> notes(String groupId) async => [
    for (final n in _notes.values)
      if (n.groupId == groupId) n,
  ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  @override
  Future<void> send(String groupId, String body) async {
    final text = body.trim();
    if (text.isEmpty || text.length > LoveNote.maxLength) {
      throw BackendFailure(backendMessage('invalid_note'), key: 'invalid_note');
    }
    receive(groupId, userId(), userName(), text);
  }
}

class UnconfiguredLoveNotesBackend implements LoveNotesBackend {
  const UnconfiguredLoveNotesBackend();

  @override
  Future<List<LoveNote>> notes(String groupId) async => const [];

  @override
  Future<void> send(String groupId, String body) =>
      Future.error(const NotConfiguredFailure());
}
