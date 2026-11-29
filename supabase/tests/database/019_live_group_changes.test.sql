-- Renames and role changes reach other members live; a removed member gets a
-- private signal that nobody else can read.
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

create function pg_temp.join(p_key text)
returns void language plpgsql as $$
declare r record;
begin
  perform pg_temp.claims('alice');
  select * into r from public.create_invitation(current_setting('t.g')::uuid, 168, null);
  perform pg_temp.claims(p_key);
  perform public.redeem_invitation(r.code);
end $$;

-- Counts group_events of a kind as p_key can see them.
create function pg_temp.events(p_key text, p_kind text)
returns int language plpgsql as $$
declare n int;
begin
  perform pg_temp.claims(p_key);
  set local role authenticated;
  select count(*)::int into n from public.group_events
  where group_id = current_setting('t.g')::uuid and kind = p_kind;
  reset role;
  return n;
end $$;

create function pg_temp.my_user_events(p_key text)
returns int language plpgsql as $$
declare n int;
begin
  perform pg_temp.claims(p_key);
  set local role authenticated;
  select count(*)::int into n from public.user_events;
  reset role;
  return n;
end $$;

select pg_temp.mk_user(u) from unnest(array['alice', 'bob', 'carol']) u;
select pg_temp.claims('alice');
set local role authenticated;
do $$ begin
  perform set_config('t.g', public.create_group('Crew', 'friends')::text, true);
end $$;
reset role;
select pg_temp.join('bob');
select pg_temp.join('carol');

-- A photo's activity time changing is not a visible change.
update public.groups set last_activity_at = now() where id = current_setting('t.g')::uuid;
select is(pg_temp.events('bob', 'group_updated'), 0, 'activity time alone sends nothing');

update public.groups set name = 'Weekend crew' where id = current_setting('t.g')::uuid;
select is(pg_temp.events('bob', 'group_updated'), 1, 'a rename reaches members');

select pg_temp.claims('alice');
select public.transfer_ownership(current_setting('t.g')::uuid, current_setting('t.bob')::uuid);
select ok(pg_temp.events('carol', 'roles_changed') >= 1, 'a new owner reaches members');

select pg_temp.claims('bob');
select public.remove_member(current_setting('t.g')::uuid, current_setting('t.carol')::uuid);
select is(pg_temp.my_user_events('carol'), 1, 'the removed member hears about it');
select is(pg_temp.my_user_events('alice'), 0, 'nobody else can read that signal');
select is(pg_temp.events('alice', 'member_left'), 1, 'members still see someone left');

select * from finish();
rollback;
