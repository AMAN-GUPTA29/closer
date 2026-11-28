import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/routing/routes.dart';
import '../../../core/theme/closer_icons.dart';
import '../../../core/theme/closer_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/widgets.dart';
import '../../../core/models/group_type.dart';
import '../../photos/presentation/report_photo_sheet.dart';
import '../application/group_providers.dart';
import '../domain/group_models.dart';
import 'group_widgets.dart';

enum _MemberAction { makeOwner, remove, report, block, unblock }

class MembersScreen extends ConsumerWidget {
  const MembersScreen({super.key, required this.groupId});

  final String groupId;

  Future<void> _act(
    BuildContext context,
    WidgetRef ref,
    Group group,
    GroupMember member,
    _MemberAction action,
  ) async {
    final actions = ref.read(groupActionsProvider);
    switch (action) {
      case _MemberAction.report:
        return _report(context, actions, group, member);
      case _MemberAction.block:
        return _block(context, actions, group, member);
      case _MemberAction.unblock:
        try {
          await actions.unblock(member.userId);
        } catch (e) {
          if (context.mounted) showFailure(context, e);
        }
        return;
      case _MemberAction.makeOwner || _MemberAction.remove:
        break;
    }
    if (!context.mounted) return;
    final ok = await showConfirmationDialog(
      context,
      title: action == _MemberAction.remove
          ? 'Remove ${member.displayName}?'
          : 'Make ${member.displayName} the owner?',
      message: action == _MemberAction.remove
          ? '${member.displayName} will lose access to ${group.name} and its '
                'photos right away. Invitations they created stop working, '
                'and they can’t rejoin unless you invite them again.'
          : 'They will manage invitations and settings. You’ll stay in the '
                'group as a member.',
      confirmLabel: action == _MemberAction.remove ? 'Remove' : 'Make owner',
      destructive: action == _MemberAction.remove,
    );
    if (!ok) return;
    try {
      if (action == _MemberAction.remove) {
        await actions.removeMember(group.id, member.userId);
      } else {
        await actions.transferOwnership(group.id, member.userId);
      }
    } catch (e) {
      if (context.mounted) showFailure(context, e);
    }
  }

  Future<void> _report(
    BuildContext context,
    GroupActions actions,
    Group group,
    GroupMember member,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final reason = await showReportSheet(
      context,
      title: 'Report ${member.displayName}',
      message:
          'For their name, profile photo or how they behave. The Keeploom '
          'team will review it, and ${member.displayName} won’t be told who '
          'reported them. To report a photo or moment, open it instead.',
    );
    if (reason == null) return;
    try {
      await actions.reportMember(member.userId, group.id, reason);
      messenger.showSnackBar(
        const SnackBar(content: Text('Reported. Thanks for telling us.')),
      );
    } catch (e) {
      if (context.mounted) showFailure(context, e);
    }
  }

  /// In a couple group there is no one else to share it with, so blocking
  /// also means leaving.
  Future<void> _block(
    BuildContext context,
    GroupActions actions,
    Group group,
    GroupMember member,
  ) async {
    final couple = group.type == GroupType.couple;
    final name = member.displayName;
    final ok = await showConfirmationDialog(
      context,
      title: couple ? 'Block $name and leave?' : 'Block $name?',
      message:
          'You won’t see each other’s photos or moments in any group, or get '
          'notifications about each other. $name won’t be told.'
          '${couple ? ' You’ll also leave ${group.name}.' : ''}',
      confirmLabel: couple ? 'Block and leave' : 'Block',
      destructive: true,
    );
    if (!ok) return;
    try {
      await actions.block(member.userId);
      if (couple) {
        await actions.leaveGroup(group.id);
        if (context.mounted) context.go(Routes.home);
      }
    } catch (e) {
      if (context.mounted) showFailure(context, e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final group = ref.watch(groupProvider(groupId));
    final blocked = {
      for (final b in ref.watch(myBlocksProvider).value ?? const []) b.userId,
    };
    final members = ref.watch(groupMembersProvider(groupId));
    final myId = ref.watch(currentUserIdProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Members'),
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(CloserIcons.back),
          onPressed: () => context.canPop()
              ? context.pop()
              : context.go(Routes.group(groupId)),
        ),
      ),
      body: SafeArea(
        child: AsyncBody(
          value: group,
          onRetry: () => ref.invalidate(groupProvider(groupId)),
          builder: (g) => AsyncBody(
            value: members,
            onRetry: () => ref.invalidate(groupMembersProvider(groupId)),
            builder: (list) => ListView(
              padding: const EdgeInsets.all(CloserSpacing.gutter),
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    g.type.maxMembers == null
                        ? '${g.name} · ${list.length} '
                              '${list.length == 1 ? 'person' : 'people'}'
                        : '${g.name} · ${list.length} of '
                              '${g.type.maxMembers} people',
                    style: context.text.bodySmall?.copyWith(fontSize: 13.5),
                  ),
                ),
                const SizedBox(height: CloserSpacing.sm),
                SectionCard(
                  dividerIndent: 64,
                  children: [
                    for (final m in list)
                      _MemberTile(
                        member: m,
                        isMe: m.userId == myId,
                        canManage: g.isOwner && m.userId != myId,
                        blocked: blocked.contains(m.userId),
                        onAction: (a) => _act(context, ref, g, m, a),
                      ),
                  ],
                ),
                const SizedBox(height: CloserSpacing.md),
                if (!g.isFull)
                  CloserButton(
                    label: 'Invite people',
                    onPressed: () => context.push(Routes.invite(groupId)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({
    required this.member,
    required this.isMe,
    required this.canManage,
    required this.blocked,
    required this.onAction,
  });

  final GroupMember member;
  final bool isMe;
  final bool canManage;
  final bool blocked;
  final ValueChanged<_MemberAction> onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.closerColors;
    return ListTile(
      contentPadding: EdgeInsets.only(
        left: CloserSpacing.md,
        right: isMe ? CloserSpacing.md : CloserSpacing.xxs,
      ),
      minTileHeight: 62,
      horizontalTitleGap: 12,
      leading: MemberAvatar(name: member.displayName, size: 36),
      title: Text(
        isMe ? '${member.displayName} (you)' : member.displayName,
        style: context.text.bodyLarge?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: Text(
        blocked
            ? 'Blocked'
            : 'Joined ${formatShortDayMonth(member.joinedAt.toLocal())}',
        style: context.text.bodySmall,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (member.isOwner)
            Text(
              'Owner',
              style: context.text.labelMedium?.copyWith(
                color: c.accentStrong,
                fontWeight: FontWeight.w600,
              ),
            ),
          if (!isMe)
            PopupMenuButton<_MemberAction>(
              tooltip: 'Options for ${member.displayName}',
              icon: Icon(CloserIcons.more, color: c.textPrimary, size: 20),
              onSelected: onAction,
              itemBuilder: (_) => [
                if (canManage) ...const [
                  PopupMenuItem(
                    value: _MemberAction.makeOwner,
                    child: Text('Make owner'),
                  ),
                  PopupMenuItem(
                    value: _MemberAction.remove,
                    child: Text('Remove from group'),
                  ),
                ],
                PopupMenuItem(
                  value: _MemberAction.report,
                  child: Text('Report ${member.displayName}'),
                ),
                PopupMenuItem(
                  value: blocked ? _MemberAction.unblock : _MemberAction.block,
                  child: Text(
                    blocked
                        ? 'Unblock ${member.displayName}'
                        : 'Block ${member.displayName}',
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
