import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/routing/routes.dart';
import '../../../core/theme/closer_icons.dart';
import '../../../core/theme/closer_theme.dart';
import '../../../core/widgets/widgets.dart';
import '../../groups/application/group_providers.dart';
import '../../groups/presentation/group_widgets.dart';

/// Settings → Blocked people: everyone the user blocked, with Unblock.
class BlockedPeopleScreen extends ConsumerWidget {
  const BlockedPeopleScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocks = ref.watch(myBlocksProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Blocked people'),
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(CloserIcons.back),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go(Routes.settings),
        ),
      ),
      body: SafeArea(
        child: AsyncBody(
          value: blocks,
          onRetry: () => ref.invalidate(myBlocksProvider),
          builder: (list) => list.isEmpty
              ? const EmptyState(
                  icon: CloserIcons.block,
                  title: 'No one is blocked',
                  message:
                      'Block someone from a group’s Members list. You won’t '
                      'see each other’s photos or moments, and they aren’t '
                      'told.',
                )
              : ListView(
                  padding: const EdgeInsets.all(CloserSpacing.gutter),
                  children: [
                    SectionCard(
                      dividerIndent: 64,
                      children: [
                        for (final b in list)
                          ListTile(
                            contentPadding: const EdgeInsets.only(
                              left: CloserSpacing.md,
                              right: CloserSpacing.xs,
                            ),
                            minTileHeight: 62,
                            horizontalTitleGap: 12,
                            leading: MemberAvatar(
                              name: b.displayName,
                              size: 36,
                            ),
                            title: Text(
                              b.displayName,
                              style: context.text.bodyLarge?.copyWith(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            trailing: TextButton(
                              onPressed: () async {
                                try {
                                  await ref
                                      .read(groupActionsProvider)
                                      .unblock(b.userId);
                                } catch (e) {
                                  if (context.mounted) showFailure(context, e);
                                }
                              },
                              child: const Text('Unblock'),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
