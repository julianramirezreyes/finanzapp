-- pgTAP: guard for new finanzapp_* tables (T0.5).
-- Default privileges on Supabase grant anon/authenticated on every new public table.
-- Convention (no blanket ALTER DEFAULT PRIVILEGES: the project is shared with other apps):
-- every finanzapp_* table migration must ENABLE RLS and REVOKE ALL FROM anon, authenticated.
begin;
select plan(5);

-- Reusable guard: names of finanzapp_* tables that break the convention.
create function pg_temp.fz_guard_violations() returns setof text language sql as $$
  select c.relname::text
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and c.relname like 'finanzapp\_%'
     and (not c.relrowsecurity
          or exists (select 1 from information_schema.role_table_grants g
                      where g.table_schema = 'public' and g.table_name = c.relname
                        and g.grantee in ('anon', 'authenticated')))
$$;

select is((select count(*)::int from pg_temp.fz_guard_violations()), 0,
  'baseline: no finanzapp_* table violates the convention');

-- A new table created WITHOUT the convention is born open (default privileges).
create table public.finanzapp_scratch_guard (id int);

select ok(has_table_privilege('anon', 'public.finanzapp_scratch_guard', 'select'),
  'default privileges grant anon on a new table (why the convention is needed)');

select results_eq(
  $$ select * from pg_temp.fz_guard_violations() $$,
  $$ values ('finanzapp_scratch_guard'::text) $$,
  'guard catches a new finanzapp_* table without RLS/REVOKE');

-- Apply the convention.
alter table public.finanzapp_scratch_guard enable row level security;
revoke all on public.finanzapp_scratch_guard from anon, authenticated;

select is((select count(*)::int from pg_temp.fz_guard_violations()), 0,
  'guard passes once the table enables RLS and revokes anon/authenticated');

select ok(not has_table_privilege('authenticated', 'public.finanzapp_scratch_guard', 'select'),
  'authenticated cannot select the compliant table');

select * from finish();
rollback;
