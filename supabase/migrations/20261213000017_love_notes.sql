-- Love notes: in a couple group, each partner can leave one short note for the
-- other. The partner sees it on their lock screen (a pinned notification on
-- Android, a lock-screen widget on iPhone) and in the group.
--
--   * Only the latest note per person is kept.
--   * Pushes carry no text: the phone fetches the note itself, so Google and
--     Apple never see what was written.
--   * Couple groups only, never between people who blocked each other, and
--     with a send limit.

alter type public.notification_kind add value if not exists 'love_note';

create table public.love_notes (
  group_id uuid not null references public.groups (id) on delete cascade,
  sender_id uuid not null references public.profiles (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 80),
  created_at timestamptz not null default now(),
  -- Send limit: notes sent on count_day (UTC).
  count_day date not null default (now() at time zone 'utc')::date,
  send_count integer not null default 1,
  primary key (group_id, sender_id)
);

create index love_notes_sender_idx on public.love_notes (sender_id);

alter table public.love_notes enable row level security;
revoke all on public.love_notes from anon, authenticated;
grant select on public.love_notes to authenticated;

create policy "love_notes: group members read"
  on public.love_notes for select to authenticated
  using (public.is_group_member(group_id)
         and not public.is_blocked_between(sender_id));

-- Sends (or replaces) the caller's note and notifies their partner.
create function public.send_love_note(p_group_id uuid, p_body text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me uuid := auth.uid();
  v_body text := btrim(coalesce(p_body, ''));
  v_partner uuid;
begin
  if v_me is null then
    raise exception 'closer:not_authenticated' using errcode = 'P0001';
  end if;
  if char_length(v_body) not between 1 and 80 then
    raise exception 'closer:invalid_note' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.group_members
                 where group_id = p_group_id and user_id = v_me) then
    raise exception 'closer:not_a_member' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.groups
                 where id = p_group_id and type = 'couple') then
    raise exception 'closer:notes_couples_only' using errcode = 'P0001';
  end if;

  select m.user_id into v_partner
  from public.group_members m
  where m.group_id = p_group_id and m.user_id <> v_me
  limit 1;
  if v_partner is null then
    raise exception 'closer:no_partner' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.user_blocks b
             where (b.blocker_id = v_me and b.blocked_id = v_partner)
                or (b.blocker_id = v_partner and b.blocked_id = v_me)) then
    raise exception 'closer:not_allowed' using errcode = 'P0001';
  end if;

  -- At most one note every 5 seconds and 100 a day.
  if exists (select 1 from public.love_notes
             where group_id = p_group_id and sender_id = v_me
               and (created_at > now() - interval '5 seconds'
                    or (count_day = (now() at time zone 'utc')::date
                        and send_count >= 100))) then
    raise exception 'closer:note_limit' using errcode = 'P0001';
  end if;

  insert into public.love_notes (group_id, sender_id, body)
  values (p_group_id, v_me, v_body)
  on conflict (group_id, sender_id)
  do update set body = excluded.body,
                created_at = now(),
                send_count = case
                  when public.love_notes.count_day = (now() at time zone 'utc')::date
                  then public.love_notes.send_count + 1 else 1 end,
                count_day = (now() at time zone 'utc')::date;

  -- Only the latest note is kept, so its alert replaces the previous one.
  delete from public.notifications
  where user_id = v_partner and group_id = p_group_id
    and actor_id = v_me and kind = 'love_note';
  insert into public.notifications (user_id, group_id, actor_id, kind)
  values (v_partner, p_group_id, v_me, 'love_note');
end;
$$;

revoke all on function public.send_love_note(uuid, text) from public, anon;
grant execute on function public.send_love_note(uuid, text) to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.love_notes;
  end if;
end;
$$;
