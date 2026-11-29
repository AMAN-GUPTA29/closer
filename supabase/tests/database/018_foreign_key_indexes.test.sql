-- Every foreign key in public has an index that starts with its columns.
begin;
create extension if not exists pgtap with schema extensions;
select plan(1);

select is_empty(
  $$
  select co.conrelid::regclass::text || '(' || co.conname || ')'
  from pg_constraint co
  where co.contype = 'f'
    and co.connamespace = 'public'::regnamespace
    and not exists (
      select 1 from pg_index i
      where i.indrelid = co.conrelid
        and (i.indkey::int2[])[0:array_length(co.conkey, 1) - 1] @> co.conkey
    )
  $$,
  'every foreign key has an index'
);

select * from finish();
rollback;
