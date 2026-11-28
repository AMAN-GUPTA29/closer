-- Blocking hides a pair from each other everywhere; reports of people and
-- moments reach only the app owner.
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

create function pg_temp.id(p_key text)
returns uuid language sql as $$ select current_setting('t.' || p_key)::uuid $$;

create function pg_temp.upload(p_key text, p_name text)
returns void language plpgsql as $$
declare v uuid;
begin
  perform pg_temp.claims(p_key);
  select photo_id into v from public.request_photo_upload(pg_temp.id('g'), gen_random_uuid());
  insert into storage.objects (bucket_id, name)
  select 'photos', unnest(array[p.storage_path, p.thumb_path]) from public.photos p where p.id = v;
  perform public.finalize_photo(v);
  perform set_config('t.' || p_name, v::text, true);
end $$;

-- What p_key can see, counted.
create function pg_temp.sees(p_key text, p_what text)
returns integer language plpgsql as $$
declare n integer;
begin
  perform pg_temp.claims(p_key);
  set local role authenticated;
  execute format('select count(*)::int from %s', p_what) into n;
  reset role;
  return n;
end $$;

select pg_temp.mk_user(u) from unnest(array['riya', 'rahul', 'dev']) u;
select pg_temp.claims('riya');
set local role authenticated;
do $$ begin
  perform set_config('t.g', public.create_group('Friends', 'friends')::text, true);
end $$;
reset role;
insert into public.group_members (group_id, user_id) values
  (pg_temp.id('g'), pg_temp.id('rahul')), (pg_temp.id('g'), pg_temp.id('dev'));

select pg_temp.upload('rahul', 'rahul_photo');
select pg_temp.upload('riya', 'riya_photo');
insert into public.milestones (group_id, created_by, title, event_date)
values (pg_temp.id('g'), pg_temp.id('rahul'), 'Rahul''s trip', current_date);

select is(pg_temp.sees('riya', 'public.photos'), 2, 'before blocking Riya sees both photos');

-- Riya blocks Rahul.
select pg_temp.claims('riya');
set local role authenticated;
select lives_ok(format('select public.block_user(%L)', current_setting('t.rahul')), 'Riya blocks Rahul');
select throws_ok(format('select public.block_user(%L)', current_setting('t.riya')),
  'P0001', 'closer:invalid_block', 'nobody blocks themselves');
reset role;

select is(pg_temp.sees('riya', 'public.photos'), 1, 'Riya no longer sees Rahul''s photo');
select is(pg_temp.sees('rahul', 'public.photos'), 1, 'and Rahul no longer sees Riya''s');
select is(pg_temp.sees('dev', 'public.photos'), 2, 'everyone else sees both');
select is(pg_temp.sees('riya', 'public.milestones'), 0, 'Riya no longer sees Rahul''s moments');
select is(pg_temp.sees('riya', format('storage.objects where name like %L', pg_temp.id('g') || '/' || current_setting('t.rahul_photo') || '/%')),
  0, 'nor can she open its files');
select is(pg_temp.sees('rahul', 'public.my_blocks()'), 0, 'Rahul cannot tell he was blocked');
select is(pg_temp.sees('riya', 'public.my_blocks()'), 1, 'Riya sees her block list');

-- Notifications stop both ways.
delete from public.notifications;
select pg_temp.upload('rahul', 'rahul_photo2');
select is((select count(*)::int from public.notifications where user_id = pg_temp.id('riya')),
  0, 'Riya gets no notification about Rahul');
select is((select count(*)::int from public.notifications where user_id = pg_temp.id('dev')),
  1, 'Dev still does');
select pg_temp.upload('riya', 'riya_photo2');
select is((select count(*)::int from public.notifications where user_id = pg_temp.id('rahul')),
  0, 'Rahul gets no notification about Riya');

-- Invitations between them don't work.
select pg_temp.claims('rahul');
do $$
declare r record;
begin
  select * into r from public.create_invitation(current_setting('t.g')::uuid, 168, null);
  perform set_config('t.rahul_code', r.code, true);
end $$;
select pg_temp.claims('riya');
select public.leave_group(pg_temp.id('g'));
select is(public.preview_invitation(current_setting('t.rahul_code')) ->> 'status', 'invalid',
  'an invitation from Rahul does not work for Riya');
select is(public.redeem_invitation(current_setting('t.rahul_code')) ->> 'status', 'invalid',
  'and cannot be used to join');

-- Unblocking undoes it.
select pg_temp.claims('riya');
set local role authenticated;
select lives_ok(format('select public.unblock_user(%L)', current_setting('t.rahul')), 'Riya unblocks');
reset role;
select is(public.redeem_invitation(current_setting('t.rahul_code')) ->> 'status', 'joined',
  'then the invitation works');
select is(pg_temp.sees('riya', 'public.photos'), 4, 'and every photo is visible again');

-- Reporting a person or a moment.
select pg_temp.claims('dev');
set local role authenticated;
select lives_ok(format('select public.report_member(%L, %L, %L)',
  current_setting('t.rahul'), current_setting('t.g'), 'harassment'), 'Dev reports Rahul');
select lives_ok(format('select public.report_member(%L, %L, %L, %L)',
  current_setting('t.rahul'), current_setting('t.g'), 'other',
  (select id from public.milestones limit 1)), 'and reports his moment');
select throws_ok(format('select public.report_member(%L, %L, %L)',
  current_setting('t.dev'), current_setting('t.g'), 'other'),
  'P0001', 'closer:report_self', 'nobody reports themselves');
select throws_ok($$select * from public.member_reports$$, '42501', null, 'members cannot read reports');
select throws_ok($$select * from public.member_report_queue()$$, '42501', null, 'nor the queue');
reset role;

set local role service_role;
select is((select count(*)::int from public.member_report_queue()), 2, 'the owner sees both reports');
select is((select snapshot ->> 'display_name' from public.member_report_queue() where kind = 'person'),
  'Rahul', 'with what was reported');
select lives_ok(format('select public.resolve_member_report(%L, %L)',
  (select report_id from public.member_report_queue() where kind = 'moment'), 'remove_moment'),
  'the owner removes the moment');
reset role;
select is((select count(*)::int from public.milestones), 0, 'the moment is gone');
select is((select count(*)::int from public.member_reports where status = 'open'), 1, 'one report left open');

select * from finish();
rollback;
