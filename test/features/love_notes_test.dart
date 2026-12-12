import 'package:closer/core/models/group_type.dart';
import 'package:closer/features/groups/data/in_memory_groups_repository.dart';
import 'package:closer/features/groups/presentation/group_home_screen.dart';
import 'package:closer/features/love_notes/application/love_note_providers.dart';
import 'package:closer/features/love_notes/data/love_notes_repository.dart';
import 'package:closer/features/love_notes/presentation/love_note_card.dart';
import 'package:closer/features/notifications/domain/notification_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fakes.dart';

void main() {
  late FakeAuthRepository auth;
  late InMemoryGroupsRepository groups;
  late InMemoryLoveNotesBackend notes;
  late String us;

  setUp(() async {
    auth = FakeAuthRepository(initialUser: testUser);
    groups = memoryGroups(userId: testUser.id);
    groups.currentUserId = 'emma';
    us = await groups.createGroup(
      name: 'Us',
      type: GroupType.couple,
      relationshipStartDate: DateTime(2025, 2, 14),
    );
    groups.addMember(us, testUser.id, 'Alex');
    groups.currentUserId = testUser.id;
    notes = InMemoryLoveNotesBackend(
      userId: () => groups.currentUserId,
      userName: () => 'Alex',
    );
  });
  tearDown(() => auth.dispose());

  Future<void> openUs(WidgetTester tester) async {
    await pumpCloserApp(
      tester,
      repository: auth,
      groups: groups,
      extra: [loveNotesBackendProvider.overrideWithValue(notes)],
    );
    await tester.tap(find.text('Us').first);
    await tester.pumpAndSettle();
    expect(find.byType(GroupHomeScreen), findsOneWidget);
  }

  testWidgets('a couple sees the partner’s latest note', (tester) async {
    notes.receive(us, 'emma', 'Emma Rao', 'Thinking of you');
    await openUs(tester);
    expect(find.byType(LoveNoteCard), findsOneWidget);
    expect(find.text('Thinking of you'), findsOneWidget);
    expect(find.text('Emma · just now'), findsOneWidget);
  });

  testWidgets('writing a note sends it and shows it as yours', (
    tester,
  ) async {
    await openUs(tester);
    expect(find.textContaining('No note yet'), findsOneWidget);
    await tester.tap(find.text('Write a note'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '  See you at 7  ');
    await tester.tap(find.text('Send note'));
    await tester.pumpAndSettle();

    expect(find.text('Note sent'), findsOneWidget);
    final saved = await notes.notes(us);
    expect(saved.single.body, 'See you at 7', reason: 'trimmed');
    expect(saved.single.senderId, testUser.id);
    expect(find.text('You wrote: “See you at 7”'), findsOneWidget);
  });

  testWidgets('an empty note is not sent', (tester) async {
    await openUs(tester);
    await tester.tap(find.text('Write a note'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send note'));
    await tester.pumpAndSettle();
    expect(find.text('Write something first.'), findsOneWidget);
    expect(await notes.notes(us), isEmpty);
  });

  testWidgets('friends groups have no love notes', (tester) async {
    final crew = await groups.createGroup(
      name: 'Crew',
      type: GroupType.friends,
    );
    expect(crew, isNotEmpty);
    await pumpCloserApp(
      tester,
      repository: auth,
      groups: groups,
      extra: [loveNotesBackendProvider.overrideWithValue(notes)],
    );
    await tester.tap(find.text('Crew').first);
    await tester.pumpAndSettle();
    expect(find.byType(LoveNoteCard), findsNothing);
  });

  test('the alert names who sent it but never repeats the note', () {
    final n = AppNotification(
      id: 1,
      groupId: 'g',
      kind: NotificationKind.parse('love_note'),
      createdAt: DateTime(2026),
      actorName: 'Emma',
    );
    expect(n.message('Us'), 'Emma sent you a love note');
  });
}
