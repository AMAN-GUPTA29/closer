import 'package:closer/core/errors/app_failure.dart';
import 'package:closer/core/models/group_type.dart';
import 'package:closer/features/groups/data/in_memory_groups_repository.dart';
import 'package:closer/features/invitations/domain/invitation_models.dart';
import 'package:closer/features/photos/domain/photo_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/photo_fakes.dart';

void main() {
  late InMemoryGroupsRepository repo;
  late String groupId;

  setUp(() async {
    repo = InMemoryGroupsRepository(currentUserId: 'alice');
    groupId = await repo.createGroup(name: 'Crew', type: GroupType.friends);
    repo.addMember(groupId, 'bob', 'Bob');
    repo.currentUserId = 'bob';
    await seedPhotos(repo, groupId, 2, caption: 'Bob');
    repo.currentUserId = 'alice';
    await seedPhotos(repo, groupId, 1, caption: 'Alice');
  });

  test('blocking hides photos both ways and unblocking restores', () async {
    expect((await repo.photos(groupId)).photos, hasLength(3));
    await repo.block('bob');
    expect((await repo.photos(groupId)).photos, hasLength(1));
    expect((await repo.myBlocks()).single.displayName, 'Bob');

    repo.currentUserId = 'bob';
    expect(
      (await repo.photos(groupId)).photos,
      hasLength(2),
      reason: 'Bob no longer sees Alice’s photo',
    );
    expect(await repo.myBlocks(), isEmpty, reason: 'Bob is not told');

    repo.currentUserId = 'alice';
    await repo.unblock('bob');
    expect((await repo.photos(groupId)).photos, hasLength(3));
  });

  test('an invitation from a blocked person does not work', () async {
    repo.currentUserId = 'bob';
    final invite = await repo.create(groupId);
    repo.currentUserId = 'alice';
    await repo.block('bob');
    await repo.leaveGroup(groupId);
    expect((await repo.preview(invite.code)).status, InviteStatus.invalid);
    expect((await repo.redeem(invite.code)).status, InviteStatus.invalid);
  });

  test('nobody blocks or reports themselves; reports are recorded', () async {
    await expectLater(repo.block('alice'), throwsA(isA<AppFailure>()));
    await expectLater(
      repo.reportMember('alice', groupId, ReportReason.other),
      throwsA(isA<AppFailure>()),
    );
    await repo.reportMember('bob', groupId, ReportReason.harassment);
    expect(repo.memberReports.single, ('alice', 'bob', null));
  });
}
