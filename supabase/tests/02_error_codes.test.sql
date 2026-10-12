-- pgTAP: custom SQLSTATE codes raised by the guard triggers (T7.1).
-- FZ423 = period closed (settled/locked), FZ409 = conflict (second active household).
begin;
select plan(8);

-- Fixtures (postgres/superuser; triggers still fire).
insert into public.finanzapp_users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'fz-err-a@example.test'),
  ('00000000-0000-0000-0000-0000000000b1', 'fz-err-b@example.test'),
  ('00000000-0000-0000-0000-0000000000c1', 'fz-err-c@example.test');
insert into public.finanzapp_accounts (id, user_id, name, type) values
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000a1', 'A cash', 'cash');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000a1',
   '00000000-0000-0000-0000-0000000000b1', 'active');
insert into public.finanzapp_periods (id, household_id, year, month, start_date, end_date, status) values
  ('00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000000d1', 2030, 1, '2030-01-01', '2030-01-31', 'open'),
  ('00000000-0000-0000-0000-0000000000e2', '00000000-0000-0000-0000-0000000000d1', 2030, 2, '2030-02-01', '2030-02-28', 'settled'),
  ('00000000-0000-0000-0000-0000000000e3', '00000000-0000-0000-0000-0000000000d1', 2030, 3, '2030-03-01', '2030-03-31', 'locked');

-- Helper to build a household tx in a given period.
create function pg_temp.ins_tx(p_id uuid, p_period uuid) returns void language sql as $$
  insert into public.finanzapp_transactions
    (id, account_id, amount, type, category, description, date, context, household_id, period_id)
  values (p_id, '00000000-0000-0000-0000-0000000000a2', 10, 'expense', 'x', 'x', now(),
          'household', '00000000-0000-0000-0000-0000000000d1', p_period);
$$;

-- FZ423 on insert into settled / locked periods.
select throws_ok($$ select pg_temp.ins_tx('00000000-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000000e2') $$,
  'FZ423', 'Cannot modify transactions in a settled or locked period.',
  'insert into a settled period raises FZ423 (message unchanged)');
select throws_ok($$ select pg_temp.ins_tx('00000000-0000-0000-0000-0000000000f3', '00000000-0000-0000-0000-0000000000e3') $$,
  'FZ423', null, 'insert into a locked period raises FZ423');

-- Open period still works (no regression).
select lives_ok($$ select pg_temp.ins_tx('00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000e1') $$,
  'insert into an open period still succeeds');

-- FZ423 on update moving into a settled period, and on delete from one.
select throws_ok($$ update public.finanzapp_transactions set period_id = '00000000-0000-0000-0000-0000000000e2'
                    where id = '00000000-0000-0000-0000-0000000000f1' $$,
  'FZ423', null, 'moving a transaction into a settled period raises FZ423');

update public.finanzapp_periods set status = 'settled' where id = '00000000-0000-0000-0000-0000000000e1';
select throws_ok($$ delete from public.finanzapp_transactions where id = '00000000-0000-0000-0000-0000000000f1' $$,
  'FZ423', 'Cannot delete transactions in a settled or locked period.',
  'deleting from a settled period raises FZ423 (message unchanged)');

-- FZ409: a second active household for a user already in an active one.
select throws_ok($$ insert into public.finanzapp_households (user_a_id, user_b_id, status)
                    values ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000c1', 'active') $$,
  'FZ409', 'User is already part of another active household.',
  'second active household raises FZ409 (message unchanged)');
select lives_ok($$ insert into public.finanzapp_households (user_a_id, user_b_id, status)
                   values ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000c1', 'pending') $$,
  'a pending household is still allowed');

-- Privileges survive CREATE OR REPLACE (lockdown intact).
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('check_period_locked', 'check_single_active_household')
              and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))),
  0, 'guard trigger functions remain non-executable by anon/authenticated');

select * from finish();
rollback;
