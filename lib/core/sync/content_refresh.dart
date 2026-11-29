import 'package:flutter_riverpod/misc.dart';

import '../../features/groups/application/group_providers.dart';
import '../../features/journal/application/content_providers.dart';
import '../../features/photos/application/photo_providers.dart';

/// Refetches everything about the user's groups: the list, every open group,
/// its members, photos, journal and moments, and notifications. Used when the
/// app comes back to the foreground and when the user is removed from a
/// group, because realtime events may have been missed in between.
void refreshAllContent(void Function(ProviderOrFamily) invalidate) {
  for (final p in <ProviderOrFamily>[
    myGroupsProvider,
    groupProvider,
    groupMembersProvider,
    groupPhotosProvider,
    pinnedPhotosProvider,
    journalProvider,
    milestonesProvider,
    notificationsProvider,
  ]) {
    invalidate(p);
  }
}

/// Refetches one group: its summary (name, role, counts), members, photos,
/// journal and moments, plus the group list it appears in.
void refreshGroupContent(
  void Function(ProviderOrFamily) invalidate,
  String groupId,
) {
  for (final p in <ProviderOrFamily>[
    myGroupsProvider,
    groupProvider(groupId),
    groupMembersProvider(groupId),
    groupPhotosProvider(groupId),
    pinnedPhotosProvider(groupId),
    journalProvider(groupId),
    journalProvider(null),
    milestonesProvider(groupId),
  ]) {
    invalidate(p);
  }
}
