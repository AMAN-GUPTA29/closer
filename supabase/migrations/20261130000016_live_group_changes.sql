-- Live updates for changes other phones missed (device test 2026-11-30, ISSUES E42):
--
--   * group_events also signals a group's name, cover or date changing and a
--     member's role changing, so open screens refresh without a pull.
--   * user_events: a private signal to one person. A member who is removed
--     can no longer read the group's events, so their phone never heard about
--     it and kept showing the group until a manual refresh.

alter table public.group_events drop constraint group_events_kind_check;
alter table public.group_events add constraint group_events_kind_check
  check (kind in ('photo_removed', 'member_left', 'moment_deleted',
                  'group_updated', 'roles_changed'));

-- No foreign keys: written while a group or an account is being deleted.
create table public.user_events (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  group_id uuid not null,
  kind text not null check (kind in ('left_group')),
  created_at timestamptz not null default now()
);

create index user_events_created_idx on public.user_events (created_at);
create index user_events_user_idx on public.user_events (user_id);

alter table public.user_events enable row level security;
revoke all on public.user_events from anon, authenticated;
grant select on public.user_events to authenticated;

create policy "user_events: own rows"
  on public.user_events for select to authenticated
  using (user_id = (select auth.uid()));

create or replace function public.signal_group_event()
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
  elsif tg_table_name = 'group_members' then
    if tg_op = 'DELETE' then
      insert into public.group_events (group_id, kind) values (old.group_id, 'member_left');
      insert into public.user_events (user_id, group_id, kind)
        values (old.user_id, old.group_id, 'left_group');
    elsif new.role is distinct from old.role then
      insert into public.group_events (group_id, kind) values (new.group_id, 'roles_changed');
    end if;
  elsif tg_table_name = 'milestones' then
    insert into public.group_events (group_id, kind) values (old.group_id, 'moment_deleted');
  elsif tg_table_name = 'groups' then
    -- Only what members see; last_activity_at changes with every photo.
    if (new.name, new.cover_photo_id, new.cover_path,
        new.relationship_start_date, new.show_relationship_counter)
       is distinct from
       (old.name, old.cover_photo_id, old.cover_path,
        old.relationship_start_date, old.show_relationship_counter) then
      insert into public.group_events (group_id, kind) values (new.id, 'group_updated');
    end if;
  end if;
  return null;
end;
$$;

create trigger group_members_signal_role
  after update of role on public.group_members
  for each row execute function public.signal_group_event();

create trigger groups_signal_updated
  after update on public.groups
  for each row execute function public.signal_group_event();

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.user_events;
  end if;
end;
$$;

create or replace function public.housekeeping()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.group_events where created_at < now() - interval '1 day';
  delete from public.user_events where created_at < now() - interval '1 day';
  -- Looked up at run time: the table only exists where pg_cron is installed.
  if to_regclass('cron.job_run_details') is not null then
    execute format('delete from %s where end_time < now() - interval ''7 days''',
                   to_regclass('cron.job_run_details'));
  end if;
end;
$$;

revoke all on function public.signal_group_event(), public.housekeeping()
  from public, anon, authenticated;
grant execute on function public.housekeeping() to service_role;
