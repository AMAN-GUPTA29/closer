import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../core/models/group_type.dart';
import '../../auth/application/auth_providers.dart';
import '../../auth/domain/auth_models.dart';
import '../../invitations/domain/invitation_models.dart';
import '../../journal/application/content_providers.dart';
import '../../photos/application/photo_providers.dart';
import '../../photos/domain/photo_models.dart';
import '../data/groups_repository.dart';
import '../data/in_memory_groups_repository.dart';
import '../domain/group_models.dart';

/// The groups/invitations backend for the current session:
/// Supabase when configured, an in-memory sample in debug Preview mode,
/// otherwise a "not configured" implementation.
final groupsBackendProvider = Provider<GroupsBackend>((ref) {
  final status = ref.watch(authControllerProvider);
  if (status is PreviewSession) {
    return InMemoryGroupsRepository(
        currentUserId: PreviewSession.user.id,
        currentUserName: PreviewSession.user.displayName ?? 'Preview',
      )
      ..seedPreview()
      ..latency = const Duration(milliseconds: 250);
  }
  if (!ref.watch(authRepositoryProvider).isConfigured) {
    return const UnconfiguredGroupsRepository();
  }
  return SupabaseGroupsRepository(sb.Supabase.instance.client);
});

final currentUserIdProvider = Provider<String?>((ref) {
  return switch (ref.watch(authControllerProvider)) {
    SignedIn(:final user) || PasswordRecovery(:final user) => user.id,
    PreviewSession() => PreviewSession.user.id,
    SignedOut() => null,
  };
});

final myGroupsProvider = FutureProvider<List<Group>>(
  (ref) => ref.watch(groupsBackendProvider).myGroups(),
);

final groupProvider = FutureProvider.autoDispose.family<Group, String>(
  (ref, id) => ref.watch(groupsBackendProvider).group(id),
);

final groupMembersProvider = FutureProvider.autoDispose
    .family<List<GroupMember>, String>(
      (ref, id) => ref.watch(groupsBackendProvider).members(id),
    );

final invitationsProvider = FutureProvider.autoDispose
    .family<List<Invitation>, String>(
      (ref, id) => ref.watch(groupsBackendProvider).invitations(id),
    );

final myBlocksProvider = FutureProvider.autoDispose<List<BlockedPerson>>(
  (ref) => ref.watch(groupsBackendProvider).myBlocks(),
);

/// Mutations. Each refreshes the providers whose data it changed.
final groupActionsProvider = Provider<GroupActions>(GroupActions.new);

class GroupActions {
  GroupActions(this._ref);

  final Ref _ref;

  GroupsBackend get _backend => _ref.read(groupsBackendProvider);

  void _refreshGroup(String groupId) {
    _ref
      ..invalidate(myGroupsProvider)
      ..invalidate(groupProvider(groupId))
      ..invalidate(groupMembersProvider(groupId));
  }

  Future<String> createGroup({
    required String name,
    required GroupType type,
    DateTime? relationshipStartDate,
  }) async {
    final id = await _backend.createGroup(
      name: name,
      type: type,
      relationshipStartDate: relationshipStartDate,
    );
    _ref.invalidate(myGroupsProvider);
    return id;
  }

  Future<void> updateGroup(
    String groupId, {
    String? name,
    DateTime? relationshipStartDate,
    bool clearRelationshipStartDate = false,
    bool? showRelationshipCounter,
  }) async {
    await _backend.updateGroup(
      groupId,
      name: name,
      relationshipStartDate: relationshipStartDate,
      clearRelationshipStartDate: clearRelationshipStartDate,
      showRelationshipCounter: showRelationshipCounter,
    );
    _refreshGroup(groupId);
  }

  Future<void> leaveGroup(String groupId) async {
    await _backend.leaveGroup(groupId);
    _ref.invalidate(myGroupsProvider);
  }

  Future<void> deleteGroup(String groupId) async {
    await _backend.deleteGroup(groupId);
    _ref.invalidate(myGroupsProvider);
  }

  Future<void> setCover(String groupId, String? photoId) async {
    await _backend.setCover(groupId, photoId);
    _refreshGroup(groupId);
  }

  Future<void> transferOwnership(String groupId, String userId) async {
    await _backend.transferOwnership(groupId, userId);
    _refreshGroup(groupId);
  }

  Future<void> removeMember(String groupId, String userId) async {
    await _backend.removeMember(groupId, userId);
    _refreshGroup(groupId);
  }

  Future<CreatedInvitation> createInvitation(
    String groupId, {
    Duration? expiresIn,
    int? maxRedemptions,
  }) async {
    final created = await _backend.create(
      groupId,
      expiresIn: expiresIn,
      maxRedemptions: maxRedemptions,
    );
    _ref.invalidate(invitationsProvider(groupId));
    return created;
  }

  Future<void> revokeInvitation(String groupId, String invitationId) async {
    await _backend.revoke(invitationId);
    _ref.invalidate(invitationsProvider(groupId));
  }

  /// Blocking changes what is visible in every shared group.
  void _refreshAll() {
    _ref
      ..invalidate(myBlocksProvider)
      ..invalidate(myGroupsProvider)
      ..invalidate(groupPhotosProvider)
      ..invalidate(pinnedPhotosProvider)
      ..invalidate(journalProvider)
      ..invalidate(milestonesProvider)
      ..invalidate(notificationsProvider);
  }

  Future<void> block(String userId) async {
    await _backend.block(userId);
    _refreshAll();
  }

  Future<void> unblock(String userId) async {
    await _backend.unblock(userId);
    _refreshAll();
  }

  Future<void> reportMember(
    String userId,
    String groupId,
    ReportReason reason, {
    String? milestoneId,
  }) =>
      _backend.reportMember(userId, groupId, reason, milestoneId: milestoneId);

  Future<InvitePreview> previewInvitation(String secret) =>
      _backend.preview(secret);

  Future<RedeemResult> redeemInvitation(String secret) async {
    final result = await _backend.redeem(secret);
    if (result.isMember) _ref.invalidate(myGroupsProvider);
    return result;
  }
}

/// Where a pending invitation is kept on the device, so it survives the app
/// restarting during sign-up and email confirmation.
abstract interface class PendingInviteStore {
  String? read();
  Future<void> write(String? secret);
}

/// Device preferences (the real app; set up in `main.dart`). An invitation
/// older than 7 days is dropped: the server would refuse most of them anyway.
class PrefsPendingInviteStore implements PendingInviteStore {
  PrefsPendingInviteStore(this._prefs, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const key = 'keeploom.pendingInvite';
  static const _savedAtKey = 'keeploom.pendingInviteSavedAt';
  static const maxAge = Duration(days: 7);

  final SharedPreferences _prefs;
  final DateTime Function() _clock;

  @override
  String? read() {
    final secret = _prefs.getString(key);
    final savedAt = _prefs.getInt(_savedAtKey);
    if (secret == null || savedAt == null) return null;
    final age = _clock().difference(
      DateTime.fromMillisecondsSinceEpoch(savedAt),
    );
    return age > maxAge || age.isNegative ? null : secret;
  }

  @override
  Future<void> write(String? secret) async {
    if (secret == null) {
      await _prefs.remove(key);
      await _prefs.remove(_savedAtKey);
    } else {
      await _prefs.setString(key, secret);
      await _prefs.setInt(_savedAtKey, _clock().millisecondsSinceEpoch);
    }
  }
}

/// Tests and Preview mode.
class MemoryPendingInviteStore implements PendingInviteStore {
  MemoryPendingInviteStore([this.value]);

  String? value;

  @override
  String? read() => value;

  @override
  Future<void> write(String? secret) async => value = secret;
}

final pendingInviteStoreProvider = Provider<PendingInviteStore>(
  (ref) => MemoryPendingInviteStore(),
);

/// An invitation secret received through a deep link, kept until the user
/// is signed in and the Join screen consumes it.
final pendingInviteProvider = NotifierProvider<PendingInvite, String?>(
  PendingInvite.new,
);

class PendingInvite extends Notifier<String?> {
  @override
  String? build() => ref.read(pendingInviteStoreProvider).read();

  void set(String secret) {
    state = secret;
    ref.read(pendingInviteStoreProvider).write(secret);
  }

  void clear() {
    state = null;
    ref.read(pendingInviteStoreProvider).write(null);
  }
}
