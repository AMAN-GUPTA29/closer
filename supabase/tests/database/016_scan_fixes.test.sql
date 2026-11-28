-- Removal signals for realtime, housekeeping and reserved usernames.
begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

create function pg_temp.claims(p_key text)
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', current_setting('t.' || p_key), 'role', 'authenticated')::text,
    true);
end $$;

create function pg_temp.mk_user(p_key text)
returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, raw_user_meta_data, aud, role)
  values (v, p_key || '@test.local', jsonb_build_object('display_name', initcap(p_key)),
          'authenticated', 'authenticated');
  perform set_config('t.' || p_key, v::text, true);
  return v;
end $$;

create function pg_temp.events(p_kind text)
returns integer language sql as $$
  select count(*)::int from public.group_events
  where group_id = current_setting('t.g')::uuid and kind = p_kind
$$;

select pg_temp.mk_user(u) from unnest(array['alice', 'bob', 'eve']) u;
select pg_temp.claims('alice');
set local role authenticated;
do $$ begin
  perform set_config('t.g', public.create_group('Crew', 'friends')::text, true);
end $$;
reset role;
insert into public.group_members (group_id, user_id) values
  (current_setting('t.g')::uuid, current_setting('t.bob')::uuid);

-- A photo removed.
do $$
declare v uuid;
begin
  perform pg_temp.claims('alice');
  select photo_id into v from public.request_photo_upload(current_setting('t.g')::uuid, gen_random_uuid());
  insert into storage.objects (bucket_id, name)
  select 'photos', unnest(array[p.storage_path, p.thumb_path]) from public.photos p where p.id = v;
  perform public.finalize_photo(v);
  perform public.delete_photo(v);
end $$;
select is(pg_temp.events('photo_removed'), 1, 'removing a photo signals the group');

-- A moment deleted.
insert into public.milestones (group_id, created_by, title, event_date)
values (current_setting('t.g')::uuid, current_setting('t.alice')::uuid, 'Trip', current_date);
delete from public.milestones where group_id = current_setting('t.g')::uuid;
select is(pg_temp.events('moment_deleted'), 1, 'deleting a moment signals the group');

-- A member removed.
select pg_temp.claims('alice');
select public.remove_member(current_setting('t.g')::uuid, current_setting('t.bob')::uuid);
select is(pg_temp.events('member_left'), 1, 'removing a member signals the group');

-- Who can read the signals.
select pg_temp.claims('alice');
set local role authenticated;
select is((select count(*)::int from public.group_events), 3, 'members read their group''s signals');
reset role;
select pg_temp.claims('eve');
set local role authenticated;
select is((select count(*)::int from public.group_events), 0, 'outsiders read nothing');
select throws_ok($$insert into public.group_events (group_id, kind) values (gen_random_uuid(), 'member_left')$$,
  '42501', null, 'clients cannot write signals');
reset role;

-- Housekeeping removes old signals.
update public.group_events set created_at = now() - interval '2 days';
set local role service_role;
select lives_ok($$select public.housekeeping()$$, 'housekeeping runs');
reset role;
select is((select count(*)::int from public.group_events), 0, 'old signals are purged');

-- Reserved usernames.
select ok(public.username_reserved('keeploom'), 'the app name is reserved');
select ok(not public.username_reserved('keeploomfan'), 'similar names stay available');

select * from finish();
rollback;
