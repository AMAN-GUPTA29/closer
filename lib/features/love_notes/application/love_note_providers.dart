import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../auth/application/auth_providers.dart';
import '../../groups/application/group_providers.dart';
import '../../groups/data/in_memory_groups_repository.dart';
import '../data/love_notes_repository.dart';
import '../domain/love_note.dart';

/// Love notes backend for the session; shares the in-memory groups backend
/// in tests and Preview mode.
final loveNotesBackendProvider = Provider<LoveNotesBackend>((ref) {
  final groups = ref.watch(groupsBackendProvider);
  if (groups is InMemoryGroupsRepository) {
    return InMemoryLoveNotesBackend(
      userId: () => groups.currentUserId,
      userName: () => groups.currentUserName,
    );
  }
  if (!ref.watch(authRepositoryProvider).isConfigured) {
    return const UnconfiguredLoveNotesBackend();
  }
  return SupabaseLoveNotesBackend(sb.Supabase.instance.client);
});

/// The latest note from each partner in a couple group.
final loveNotesProvider = FutureProvider.autoDispose
    .family<List<LoveNote>, String>(
      (ref, groupId) => ref.watch(loveNotesBackendProvider).notes(groupId),
    );

final loveNoteActionsProvider = Provider<LoveNoteActions>(LoveNoteActions.new);

class LoveNoteActions {
  LoveNoteActions(this._ref);

  final Ref _ref;

  Future<void> send(String groupId, String body) async {
    await _ref.read(loveNotesBackendProvider).send(groupId, body.trim());
    _ref.invalidate(loveNotesProvider(groupId));
  }
}
