import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/closer_icons.dart';
import '../../../core/theme/closer_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/widgets.dart';
import '../../groups/application/group_providers.dart';
import '../../groups/domain/group_models.dart';
import '../../auth/presentation/auth_widgets.dart' show FormErrorText;
import '../../groups/presentation/group_widgets.dart';
import '../application/love_note_providers.dart';
import '../domain/love_note.dart';

/// Top of a couple's journal: the partner's latest love note and a way to
/// write one. Their note also sits on this phone's lock screen.
class LoveNoteCard extends ConsumerWidget {
  const LoveNoteCard({super.key, required this.group});

  final Group group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(currentUserIdProvider);
    final notes = ref.watch(loveNotesProvider(group.id)).value ?? const [];
    final theirs = notes.where((n) => n.senderId != me).firstOrNull;
    final mine = notes.where((n) => n.senderId == me).firstOrNull;
    final hasPartner = group.memberCount >= 2;
    final c = context.closerColors;
    final now = DateTime.now();

    return Container(
      padding: const EdgeInsets.all(CloserSpacing.md),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: CloserRadii.lgAll,
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(CloserIcons.heart, size: 18, color: c.accentStrong),
              const SizedBox(width: CloserSpacing.xs),
              Expanded(
                child: Text(
                  theirs == null
                      ? 'Love notes'
                      : '${theirs.senderFirstName} · '
                            '${relativeTime(theirs.createdAt, now)}',
                  style: context.text.labelLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: CloserSpacing.xs),
          Semantics(
            liveRegion: true,
            child: Text(
              theirs?.body ??
                  (hasPartner
                      ? 'No note yet. Leave one: it shows on your partner’s '
                            'lock screen.'
                      : 'Once your partner joins, you can leave each other '
                            'notes on the lock screen.'),
              style: theirs == null
                  ? context.text.bodyMedium
                  : context.text.headlineSmall,
            ),
          ),
          if (mine != null) ...[
            const SizedBox(height: CloserSpacing.xs),
            Text(
              'You wrote: “${mine.body}”',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall,
            ),
          ],
          if (hasPartner) ...[
            const SizedBox(height: CloserSpacing.sm),
            CloserButton.secondary(
              label: 'Write a note',
              icon: const Icon(CloserIcons.edit),
              onPressed: () => showLoveNoteSheet(context, group),
            ),
          ],
        ],
      ),
    );
  }
}

/// Lets the user write a note (up to 80 characters) to their partner.
Future<void> showLoveNoteSheet(BuildContext context, Group group) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _LoveNoteSheet(group: group),
    );

class _LoveNoteSheet extends ConsumerStatefulWidget {
  const _LoveNoteSheet({required this.group});

  final Group group;

  @override
  ConsumerState<_LoveNoteSheet> createState() => _LoveNoteSheetState();
}

class _LoveNoteSheetState extends ConsumerState<_LoveNoteSheet> {
  final _text = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty) {
      setState(() => _error = 'Write something first.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(loveNoteActionsProvider).send(widget.group.id, body);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('Note sent')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      showFailure(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            CloserSpacing.gutter,
            0,
            CloserSpacing.gutter,
            CloserSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Write a love note',
                  style: context.text.headlineSmall,
                ),
              ),
              const SizedBox(height: CloserSpacing.xs),
              Text(
                'It shows on your partner’s lock screen and replaces your '
                'last note.',
                style: context.text.bodyMedium,
              ),
              const SizedBox(height: CloserSpacing.md),
              CloserTextField(
                controller: _text,
                hint: 'Your note',
                placeholder: 'Thinking of you',
                maxLength: LoveNote.maxLength,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
              ),
              FormErrorText(_error),
              const SizedBox(height: CloserSpacing.sm),
              CloserButton(
                label: 'Send note',
                isLoading: _sending,
                onPressed: _send,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
