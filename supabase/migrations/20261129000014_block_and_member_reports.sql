-- Block a person, and report a person or a moment (ISSUES E16, E38).
--
-- Block (either side of a pair, enforced on the server):
--   * neither sees the other's photos or moments, in any shared group;
--   * neither gets notifications about the other;
--   * neither can join a group with an invitation the other created;
--   * the blocked person is never told. Unblocking undoes all of it.
-- Reports of a person (name, profile photo, behaviour) or of a moment go to
-- the app owner like photo reports (docs/moderation.md).

create table public.user_blocks (
  blocker_id uuid not null references public.profiles (id) on delete cascade,
  blocked_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  constraint user_blocks_not_self check (blocker_id <> blocked_id)
);

create index user_blocks_blocked_idx on public.user_blocks (blocked_id);

alter table public.user_blocks enable row level security;
revoke all on public.user_blocks from anon, authenticated;

-- Whether the caller and p_other have blocked each other, either way.
create function public.is_blocked_between(p_other uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_other is not null and exists (
    select 1 from public.user_blocks b
    where (b.blocker_id = (select auth.uid()) and b.blocked_id = p_other)
       or (b.blocker_id = p_other and b.blocked_id = (select auth.uid()))
  );
$$;

create function public.block_user(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := public.require_user();
begin
  if p_user_id is null or p_user_id = v_uid
     or not exists (select 1 from public.profiles p where p.id = p_user_id) then
    raise exception 'closer:invalid_block' using errcode = 'P0001';
  end if;
  insert into public.user_blocks (blocker_id, blocked_id)
  values (v_uid, p_user_id)
  on conflict do nothing;
  -- Notifications about each other that already exist go too.
  delete from public.notifications n
  where (n.user_id = v_uid and n.actor_id = p_user_id)
     or (n.user_id = p_user_id and n.actor_id = v_uid);
end;
$$;

create function public.unblock_user(p_user_id uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  delete from public.user_blocks b
  where b.blocker_id = (select auth.uid()) and b.blocked_id = p_user_id;
$$;

-- The caller's blocks. Names are shown even after leaving every shared group.
create function public.my_blocks()
returns table (user_id uuid, display_name text, blocked_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select b.blocked_id, p.display_name::text, b.created_at
  from public.user_blocks b
  join public.profiles p on p.id = b.blocked_id
  where b.blocker_id = (select auth.uid())
  order by b.created_at desc;
$$;

-- Photos: hidden between a blocked pair (also covers journal, pins, covers,
-- notification thumbnails and realtime).
alter policy "photos: members read active photos" on public.photos
  using (status = 'active' and public.is_group_member(group_id)
         and not public.has_reported(id)
         and not public.is_blocked_between(uploader_id));

create or replace function public.can_read_photo_object(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.photos p
    where (p.storage_path = p_name or p.thumb_path = p_name)
      and p.status = 'active'
      and public.is_group_member(p.group_id)
      and not public.has_reported(p.id)
      and not public.is_blocked_between(p.uploader_id)
  );
$$;

alter policy "milestones: members read" on public.milestones
  using (public.is_group_member(group_id) and not public.is_blocked_between(created_by));

-- Notifications never go between a blocked pair.
create or replace function public.notify_group(
  p_group_id uuid,
  p_actor_id uuid,
  p_kind public.notification_kind,
  p_photo_id uuid default null,
  p_milestone_id uuid default null
)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.notifications (user_id, group_id, actor_id, kind, photo_id, milestone_id)
  select m.user_id, p_group_id, p_actor_id, p_kind, p_photo_id, p_milestone_id
  from public.group_members m
  left join public.notification_preferences np on np.user_id = m.user_id
  where m.group_id = p_group_id
    and m.user_id is distinct from p_actor_id
    and not exists (
      select 1 from public.user_blocks b
      where (b.blocker_id = m.user_id and b.blocked_id = p_actor_id)
         or (b.blocker_id = p_actor_id and b.blocked_id = m.user_id))
    and case p_kind
          when 'photo_added' then coalesce(np.photos, true)
          when 'member_joined' then coalesce(np.members, true)
          when 'milestone_added' then coalesce(np.milestones, true)
        end
  on conflict do nothing;
$$;

create or replace function public.preview_invitation(p_secret text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := public.require_user();
  v_inv public.invitations;
  v_status text;
  v_group public.groups%rowtype;
  v_members integer;
  v_cap integer;
begin
  if not public.invite_attempts_allowed(v_uid) then
    return jsonb_build_object('status', 'rate_limited');
  end if;

  v_inv := public.find_invitation(p_secret, false);
  v_status := public.invitation_status(v_inv);
  if v_status = 'invalid' then
    insert into public.invitation_attempts (user_id) values (v_uid);
    return jsonb_build_object('status', 'invalid');
  end if;
  if v_status <> 'valid' then
    return jsonb_build_object('status', v_status);
  end if;
  if public.blocked_by_removal(v_inv, v_uid) then
    return jsonb_build_object('status', 'removed');
  end if;
  -- An invitation from someone in a block with the caller simply doesn't
  -- work, without saying who blocked whom.
  if public.is_blocked_between(v_inv.created_by) then
    return jsonb_build_object('status', 'invalid');
  end if;

  select * into v_group from public.groups g where g.id = v_inv.group_id;
  select count(*) into v_members from public.group_members m where m.group_id = v_group.id;
  v_cap := public.group_capacity(v_group.type);

  if exists (select 1 from public.group_members m
             where m.group_id = v_group.id and m.user_id = v_uid) then
    v_status := 'already_member';
  elsif v_cap is not null and v_members >= v_cap then
    v_status := 'full';
  elsif v_group.type = 'couple' and exists (
    select 1 from public.group_members m join public.groups g on g.id = m.group_id
    where m.user_id = v_uid and g.type = 'couple'
  ) then
    v_status := 'already_in_couple';
  end if;

  return jsonb_build_object(
    'status', v_status,
    'group_id', case when v_status = 'already_member' then v_group.id end,
    'group_name', v_group.name,
    'group_type', v_group.type,
    'member_count', v_members,
    'relationship_start_date', v_group.relationship_start_date,
    'expires_at', v_inv.expires_at
  );
end;
$$;

create or replace function public.redeem_invitation(p_secret text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := public.require_user();
  v_inv public.invitations;
  v_status text;
begin
  if not public.invite_attempts_allowed(v_uid) then
    return jsonb_build_object('status', 'rate_limited');
  end if;

  v_inv := public.find_invitation(p_secret, true);
  v_status := public.invitation_status(v_inv);
  if v_status = 'invalid' then
    insert into public.invitation_attempts (user_id) values (v_uid);
    return jsonb_build_object('status', 'invalid');
  end if;

  if exists (select 1 from public.group_members m
             where m.group_id = v_inv.group_id and m.user_id = v_uid) then
    return jsonb_build_object('status', 'already_member', 'group_id', v_inv.group_id);
  end if;

  if v_status <> 'valid' then
    return jsonb_build_object('status', v_status);
  end if;
  if public.blocked_by_removal(v_inv, v_uid) then
    return jsonb_build_object('status', 'removed');
  end if;
  -- An invitation from someone in a block with the caller simply doesn't
  -- work, without saying who blocked whom.
  if public.is_blocked_between(v_inv.created_by) then
    return jsonb_build_object('status', 'invalid');
  end if;

  begin
    insert into public.group_members (group_id, user_id, role)
    values (v_inv.group_id, v_uid, 'member');
  exception when raise_exception then
    if sqlerrm = 'closer:group_full' then
      return jsonb_build_object('status', 'full');
    elsif sqlerrm = 'closer:already_in_couple' then
      return jsonb_build_object('status', 'already_in_couple');
    end if;
    raise;
  end;

  -- Someone who left and comes back with the same invitation is recorded once
  -- (this failed before migration 12).
  insert into public.invitation_redemptions (invitation_id, group_id, user_id)
  values (v_inv.id, v_inv.group_id, v_uid)
  on conflict (invitation_id, user_id) do update set redeemed_at = now();

  -- Let back in by the owner: the bar is lifted.
  delete from public.group_removals r
  where r.group_id = v_inv.group_id and r.user_id = v_uid;

  update public.invitations i
    set redemption_count = i.redemption_count + 1
    where i.id = v_inv.id;

  update public.groups g set last_activity_at = now() where g.id = v_inv.group_id;

  return jsonb_build_object('status', 'joined', 'group_id', v_inv.group_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- Reports of a person or a moment
-- ---------------------------------------------------------------------------

create table public.member_reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid references public.profiles (id) on delete set null,
  -- No foreign keys: a report outlives the account, group and moment.
  reported_id uuid not null,
  group_id uuid not null,
  milestone_id uuid,
  kind text not null check (kind in ('person', 'moment')),
  reason text not null check (reason in ('harassment', 'sexual', 'child', 'other')),
  -- What was reported, as it was then: name and profile photo path, or the
  -- moment's title and description. Cleared when the report is closed.
  snapshot jsonb not null,
  status text not null default 'open' check (status in ('open', 'resolved', 'dismissed')),
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);

create index member_reports_reporter_idx on public.member_reports (reporter_id, created_at);

alter table public.member_reports enable row level security;
revoke all on public.member_reports from anon, authenticated;

-- p_milestone_id set: report that moment; otherwise report the person.
create function public.report_member(
  p_user_id uuid,
  p_group_id uuid,
  p_reason text,
  p_milestone_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := public.require_user();
  v_profile public.profiles;
  v_moment public.milestones;
begin
  if p_reason is null or p_reason not in ('harassment', 'sexual', 'child', 'other') then
    raise exception 'closer:invalid_report' using errcode = 'P0001';
  end if;
  if p_user_id = v_uid then
    raise exception 'closer:report_self' using errcode = 'P0001';
  end if;
  if not public.is_group_member(p_group_id) then
    raise exception 'closer:not_a_member' using errcode = 'P0001';
  end if;
  if (select count(*) from public.member_reports r
      where r.reporter_id = v_uid and r.created_at > now() - interval '1 day')
   + (select count(*) from public.photo_reports r
      where r.reporter_id = v_uid and r.created_at > now() - interval '1 day') >= 50 then
    raise exception 'closer:report_limit' using errcode = 'P0001';
  end if;

  if p_milestone_id is not null then
    select * into v_moment from public.milestones m
    where m.id = p_milestone_id and m.group_id = p_group_id;
    if not found or v_moment.created_by is distinct from p_user_id then
      raise exception 'closer:invalid_report' using errcode = 'P0001';
    end if;
    insert into public.member_reports
      (reporter_id, reported_id, group_id, milestone_id, kind, reason, snapshot)
    values (v_uid, p_user_id, p_group_id, p_milestone_id, 'moment', p_reason,
            jsonb_build_object('title', v_moment.title, 'description', v_moment.description));
  else
    select * into v_profile from public.profiles p where p.id = p_user_id;
    if not found or not exists (select 1 from public.group_members m
                                where m.group_id = p_group_id and m.user_id = p_user_id) then
      raise exception 'closer:invalid_report' using errcode = 'P0001';
    end if;
    insert into public.member_reports
      (reporter_id, reported_id, group_id, kind, reason, snapshot)
    values (v_uid, p_user_id, p_group_id, 'person', p_reason,
            jsonb_build_object('display_name', v_profile.display_name,
                               'username', v_profile.username,
                               'avatar_path', v_profile.avatar_path));
  end if;
end;
$$;

-- For the app owner (service role / SQL editor only).
create function public.member_report_queue()
returns table (
  report_id uuid,
  reported_at timestamptz,
  kind text,
  reason text,
  snapshot jsonb,
  reported_id uuid,
  reported_name text,
  reporter_id uuid,
  reporter_name text,
  milestone_id uuid,
  moment_still_exists boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select r.id, r.created_at, r.kind, r.reason, r.snapshot,
         r.reported_id, rp.display_name::text, r.reporter_id, rr.display_name::text,
         r.milestone_id,
         exists (select 1 from public.milestones m where m.id = r.milestone_id)
  from public.member_reports r
  left join public.profiles rp on rp.id = r.reported_id
  left join public.profiles rr on rr.id = r.reporter_id
  where r.status = 'open'
  order by (r.reason = 'child') desc, r.created_at;
$$;

-- 'dismiss': nothing wrong. 'remove_moment': delete the reported moment.
-- 'clear_avatar': remove the person's profile photo. 'resolved': handled
-- elsewhere (e.g. the account was banned in the dashboard).
create function public.resolve_member_report(p_report_id uuid, p_action text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report public.member_reports;
  v_avatar text;
begin
  select * into v_report from public.member_reports r where r.id = p_report_id for update;
  if not found then
    raise exception 'closer:report_not_found' using errcode = 'P0001';
  end if;
  if v_report.status <> 'open' then
    raise exception 'closer:report_closed' using errcode = 'P0001';
  end if;
  if p_action = 'remove_moment' then
    delete from public.milestones m where m.id = v_report.milestone_id;
  elsif p_action = 'clear_avatar' then
    select avatar_path into v_avatar from public.profiles
    where id = v_report.reported_id for update;
    if v_avatar is not null then
      update public.profiles set avatar_path = null where id = v_report.reported_id;
      insert into public.storage_cleanup_jobs (bucket_id, object_path, reason)
      values ('avatars', v_avatar, 'reported')
      on conflict (bucket_id, object_path) do nothing;
    end if;
  elsif p_action not in ('dismiss', 'resolved') then
    raise exception 'closer:invalid_action' using errcode = 'P0001';
  end if;
  update public.member_reports
    set status = case when p_action = 'dismiss' then 'dismissed' else 'resolved' end,
        resolved_at = now(), snapshot = '{}'::jsonb
    where id = p_report_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- Privileges (`create or replace` keeps those of the replaced functions)
-- ---------------------------------------------------------------------------

revoke all on function
  public.is_blocked_between(uuid), public.block_user(uuid), public.unblock_user(uuid),
  public.my_blocks(), public.report_member(uuid, uuid, text, uuid),
  public.member_report_queue(), public.resolve_member_report(uuid, text)
from public, anon, authenticated;

grant execute on function
  public.is_blocked_between(uuid), public.block_user(uuid), public.unblock_user(uuid),
  public.my_blocks(), public.report_member(uuid, uuid, text, uuid)
to authenticated;

grant execute on function
  public.member_report_queue(), public.resolve_member_report(uuid, text)
to service_role;
