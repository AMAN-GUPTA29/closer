-- Fixes from the 2026-11-23 code scan (ISSUES E33, E36, E39).
--
--   * group_events: a tiny realtime signal when something disappears from a
--     group (a photo is removed, a member leaves or is removed, a moment is
--     deleted). Realtime can't deliver those rows themselves, because RLS
--     hides them once they are gone, so other open phones stayed stale.
--   * daily housekeeping: pg_cron's run log grew by about 1 MB a day and was
--     never purged; group_events are kept for a day.
--   * the app's own name can't be taken as a username.

-- ---------------------------------------------------------------------------
-- Realtime removal signals
-- ---------------------------------------------------------------------------

-- No foreign key: events are written while a group is being deleted.
create table public.group_events (
  id bigint generated always as identity primary key,
  group_id uuid not null,
  kind text not null check (kind in ('photo_removed', 'member_left', 'moment_deleted')),
  created_at timestamptz not null default now()
);

create index group_events_created_idx on public.group_events (created_at);

alter table public.group_events enable row level security;
revoke all on public.group_events from anon, authenticated;
grant select on public.group_events to authenticated;

create policy "group_events: members read"
  on public.group_events for select to authenticated
  using (public.is_group_member(group_id));

create function public.signal_group_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'photos' then
    if new.status = 'removed' and old.status = 'active' then
      insert into public.group_events (group_id, kind) values (new.group_id, 'photo_removed');
    end if;
    return null;
  elsif tg_table_name = 'group_members' then
    insert into public.group_events (group_id, kind) values (old.group_id, 'member_left');
  elsif tg_table_name = 'milestones' then
    insert into public.group_events (group_id, kind) values (old.group_id, 'moment_deleted');
  end if;
  return null;
end;
$$;

create trigger photos_signal_removed
  after update of status on public.photos
  for each row execute function public.signal_group_event();

create trigger group_members_signal_left
  after delete on public.group_members
  for each row execute function public.signal_group_event();

create trigger milestones_signal_deleted
  after delete on public.milestones
  for each row execute function public.signal_group_event();

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.group_events;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Housekeeping
-- ---------------------------------------------------------------------------

create function public.housekeeping()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.group_events where created_at < now() - interval '1 day';
  -- Looked up at run time: the table only exists where pg_cron is installed.
  if to_regclass('cron.job_run_details') is not null then
    execute format('delete from %s where end_time < now() - interval ''7 days''',
                   to_regclass('cron.job_run_details'));
  end if;
end;
$$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('closer-housekeeping', '15 4 * * *', 'select public.housekeeping();');
    perform public.housekeeping();
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Reserved usernames
-- ---------------------------------------------------------------------------

create or replace function public.username_reserved(p text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p = any (array[
    'admin', 'administrator', 'closer', 'closerapp', 'support', 'help',
    'root', 'system', 'moderator', 'official', 'team', 'staff', 'security',
    'null', 'undefined', 'me', 'you', 'everyone',
    'keeploom', 'keeploomapp', 'keeploom.app', 'keeploom_app', 'keeploomteam'
  ]);
$$;

revoke all on function public.signal_group_event(), public.housekeeping()
  from public, anon, authenticated;
grant execute on function public.housekeeping() to service_role;
