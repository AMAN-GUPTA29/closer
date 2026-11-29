-- Indexes for foreign keys that had none. Without them, deleting a group,
-- photo, moment or account scans these tables in full, and lookups by these
-- columns get slow as the data grows. No behaviour change.

create index if not exists notifications_group_id_idx on public.notifications (group_id);
create index if not exists notifications_actor_id_idx on public.notifications (actor_id);
create index if not exists notifications_photo_id_idx on public.notifications (photo_id);
create index if not exists notifications_milestone_id_idx on public.notifications (milestone_id);
create index if not exists groups_created_by_idx on public.groups (created_by);
create index if not exists groups_cover_photo_id_idx on public.groups (cover_photo_id);
create index if not exists invitations_created_by_idx on public.invitations (created_by);
create index if not exists invitation_redemptions_user_id_idx on public.invitation_redemptions (user_id);
create index if not exists milestones_created_by_idx on public.milestones (created_by);
create index if not exists milestones_cover_photo_id_idx on public.milestones (cover_photo_id);
create index if not exists group_removals_user_id_idx on public.group_removals (user_id);
create index if not exists group_removals_removed_by_idx on public.group_removals (removed_by);
