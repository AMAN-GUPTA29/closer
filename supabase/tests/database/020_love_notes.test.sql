-- Love notes: couples only, the partner is notified, only the latest note is
-- kept, nobody else can read them, blocking stops them, sends are limited.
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

-- p_owner creates a group of p_type; p_other joins it. Saved as t.<p_name>.
create function pg_temp.pair(p_owner text, p_other text, p_type text, p_name text)
returns void language plpgsql as $$
declare g uuid; r record;
begin
  perform pg_temp.claims(p_owner);
  g := public.create_group(p_name, p_type::public.group_type);
  perform set_config('t.' || p_name, g::text, true);
  select * into r from public.create_invitation(g, 168, null);
  perform pg_temp.claims(p_other);
  perform public.redeem_invitation(r.code);
end $$;

create function pg_temp.send(p_key text, p_group text, p_body text)
returns void language plpgsql as $$
begin
  perform pg_temp.claims(p_key);
  perform public.send_love_note(current_setting('t.' || p_group)::uuid, p_body);
end $$;

-- What p_key can read of p_group's notes.
create function pg_temp.visible(p_key text, p_group text)
returns int language plpgsql as $$
declare n int;
begin
  perform pg_temp.claims(p_key);
  set local role authenticated;
  select count(*)::int into n from public.love_notes
  where group_id = current_setting('t.' || p_group)::uuid;
  reset role;
  return n;
end $$;

-- Lets the next note through the 5-second limit inside one transaction.
create function pg_temp.later()
returns void language sql as $$
  update public.love_notes set created_at = created_at - interval '1 minute';
$$;

select pg_temp.mk_user(u) from unnest(array['alice', 'bob', 'carol', 'dan']) u;
select pg_temp.pair('alice', 'bob', 'couple', 'us');
select pg_temp.pair('carol', 'dan', 'friends', 'crew');

select pg_temp.send('alice', 'us', '  Miss you  ');
select is((select body from public.love_notes
           where group_id = current_setting('t.us')::uuid),
  'Miss you', 'the note is saved, trimmed');
select is((select count(*)::int from public.notifications
           where user_id = current_setting('t.bob')::uuid and kind = 'love_note'),
  1, 'the partner is notified');
select is(pg_temp.visible('bob', 'us'), 1, 'the partner can read it');
select is(pg_temp.visible('carol', 'us'), 0, 'nobody outside the couple can');

select pg_temp.later();
select pg_temp.send('alice', 'us', 'See you tonight');
select is((select count(*)::int from public.love_notes
           where group_id = current_setting('t.us')::uuid),
  1, 'only the latest note is kept');
select is((select count(*)::int from public.notifications
           where user_id = current_setting('t.bob')::uuid and kind = 'love_note'),
  1, 'and its alert replaces the old one');

select throws_ok($$ select pg_temp.send('alice', 'us', 'Again') $$,
  'P0001', 'closer:note_limit', 'one note every few seconds at most');
select pg_temp.later();
select throws_ok($$ select pg_temp.send('alice', 'us', repeat('x', 81)) $$,
  'P0001', 'closer:invalid_note', 'notes are short');
select throws_ok($$ select pg_temp.send('alice', 'us', '   ') $$,
  'P0001', 'closer:invalid_note', 'and not empty');
select throws_ok($$ select pg_temp.send('carol', 'crew', 'Hi') $$,
  'P0001', 'closer:notes_couples_only', 'couple groups only');
select throws_ok($$ select pg_temp.send('carol', 'us', 'Hi') $$,
  'P0001', 'closer:not_a_member', 'members only');

update public.love_notes set count_day = (now() at time zone 'utc')::date, send_count = 100;
select pg_temp.later();
select throws_ok($$ select pg_temp.send('alice', 'us', 'Hello') $$,
  'P0001', 'closer:note_limit', 'at most 100 a day');
update public.love_notes set send_count = 1;

select pg_temp.claims('bob');
select public.block_user(current_setting('t.alice')::uuid);
select is(pg_temp.visible('bob', 'us'), 0, 'blocked: the note is hidden');
select throws_ok($$ select pg_temp.send('alice', 'us', 'Hello') $$,
  'P0001', 'closer:not_allowed', 'and no new notes');

select is(has_function_privilege('anon', 'public.send_love_note(uuid, text)', 'execute'),
  false, 'signed-out callers cannot send');

select * from finish();
rollback;
