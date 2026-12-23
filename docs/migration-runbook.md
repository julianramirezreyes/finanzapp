# Migration runbook: remove Go backend, Flutter talks to Supabase directly

Change: `remove-backend-flutter-only`. This file accumulates tooling decisions,
prod apply logs and verification output. Never record secrets or keys here.

## Tooling status (T0.1, checked 2026-10-12)

| Tool | Result |
|------|--------|
| Supabase CLI | 2.117.0 installed (latest available: 2.120.0, upgrade optional) |
| Docker | 29.9.0, daemon running |
| Docker Compose | v5.6.0 |
| Flutter / Dart | 3.47.4 stable / 3.13.3 |
| Node / npm | v24.21.0 / 11.19.0 |
| Go | not installed (not needed; backend is being retired) |

### Decision

- Supabase CLI is available: local stack (`supabase start`, `supabase db reset`,
  `supabase test db`) is the dev and test path.
- Production changes: SQL Editor remains the safe fallback (MCP times out).
  `supabase db push` / `migration repair` are used only if the project is
  linked and the user explicitly approves it (see T0.8).
- No project linking and no production access were performed in T0.1/T0.2.

## Production apply log

| Version | Date | Backup path | Verification output |
|---------|------|-------------|---------------------|
| (none yet) | | | |

## Baseline migration mapping (T0.3)

Go migrations 000-026 were copied verbatim (byte-identical) from the retired backend. Production already has them applied by the Go runner (table finanzapp_schema_migrations); these files are history and local-reset only. Do NOT push them to production (see T0.8 for history repair).

| Original | New file |
|----------|----------|
| 000_baseline_schema.sql | 20250101000000_000_baseline_schema.sql |
| 001_core_hardening.sql | 20250101000001_001_core_hardening.sql |
| 002_vault_and_ordering.sql | 20250101000002_002_vault_and_ordering.sql |
| 003_split_method.sql | 20250101000003_003_split_method.sql |
| 004_allow_null_user_b.sql | 20250101000004_004_allow_null_user_b.sql |
| 005_fix_transaction_delete_cascade.sql | 20250101000005_005_fix_transaction_delete_cascade.sql |
| 006_fix_period_trigger.sql | 20250101000006_006_fix_period_trigger.sql |
| 007_paid_with_credit_card_and_tax_cc_flag.sql | 20250101000007_007_paid_with_credit_card_and_tax_cc_flag.sql |
| 008_automation_context_budget.sql | 20250101000008_008_automation_context_budget.sql |
| 009_soft_delete_accounts.sql | 20250101000009_009_soft_delete_accounts.sql |
| 010_credit_card_fields.sql | 20250101000010_010_credit_card_fields.sql |
| 011_pockets.sql | 20250101000011_011_pockets.sql |
| 012_vault_card_id.sql | 20250101000012_012_vault_card_id.sql |
| 013_installments.sql | 20250101000013_013_installments.sql |
| 014_user_tax_settings.sql | 20250101000014_014_user_tax_settings.sql |
| 015_household_snapshot_sync.sql | 20250101000015_015_household_snapshot_sync.sql |
| 016_capture_refactor_columns.sql | 20250101000016_016_capture_refactor_columns.sql |
| 017_consolidate_balance_trigger.sql | 20250101000017_017_consolidate_balance_trigger.sql |
| 018_backfill_debt_identity.sql | 20250101000018_018_backfill_debt_identity.sql |
| 019_fix_recurring_payment_date.sql | 20250101000019_019_fix_recurring_payment_date.sql |
| 020_transaction_description_not_null.sql | 20250101000020_020_transaction_description_not_null.sql |
| 021_vault_soft_delete.sql | 20250101000021_021_vault_soft_delete.sql |
| 022_tax_total_purchases_exclude_balance.sql | 20250101000022_022_tax_total_purchases_exclude_balance.sql |
| 023_tax_status_bogota_timezone.sql | 20250101000023_023_tax_status_bogota_timezone.sql |
| 024_cc_consumption_guards.sql | 20250101000024_024_cc_consumption_guards.sql |
| 025_split_method_proportional_default.sql | 20250101000025_025_split_method_proportional_default.sql |
| 026_household_budget_ordering.sql | 20250101000026_026_household_budget_ordering.sql |

## fz_rls_lockdown (20250101000027) - already applied in production

Captures the manual Phase 0a/0b lockdown done in prod on 2026-10-12 (RLS on and anon/authenticated
revoked on all finanzapp_* tables; EXECUTE revoked on 10 FinanzApp functions). It is idempotent and
therefore a no-op in prod. Never run it with `db push`; mark it applied in the prod history with
`supabase migration repair --status applied 20250101000027` (T0.8). The down file lives in
`supabase/rollback/` and is DANGEROUS (re-exposes data to the anon key); manual use only.
Local has 18 finanzapp_* tables, prod 19 (finanzapp_schema_migrations); the migration loops dynamically.

## New finanzapp_* table convention (T0.5, default privileges guard)

Supabase default privileges grant `anon`/`authenticated` on every new `public` table (verified on the
local stack: a fresh table is selectable by anon). The project BDJR is shared with other apps
(mercapp_*, planning_web_*), so NO blanket `ALTER DEFAULT PRIVILEGES` is used.

Convention: every migration that creates a `finanzapp_*` table MUST, in the same migration:

```sql
alter table public.finanzapp_<name> enable row level security;
revoke all on public.finanzapp_<name> from anon, authenticated;
```

Enforced by pgTAP: `supabase/tests/00_lockdown.test.sql` (all existing tables) and
`supabase/tests/01_new_table_guard.test.sql` (guard proven against a scratch table:
catches a non-compliant table, passes a compliant one). Run `supabase db reset && supabase test db`.

Optional read-only prod check (SQL Editor), to inspect default ACLs:

```sql
select defaclrole::regrole, defaclnamespace::regnamespace, defaclobjtype, defaclacl from pg_default_acl;
```

Option (b), NOT implemented, only if the user confirms after sharing that output and verifying that
mercapp_* / planning_web_* do not rely on defaults: `ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA
public REVOKE ALL ON TABLES FROM anon, authenticated;` (affects only tables created by that role in
the whole schema, including other apps' future tables).

## T0.6 handle_new_user drift check (production, 2026-10-12)

The user ran two read-only queries in the PRODUCTION Supabase SQL Editor on 2026-10-12 and reported the results.

Query 1, non-internal triggers on `auth.users`:

```sql
select t.tgname
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'auth' and c.relname = 'users' and not t.tgisinternal;
```

Result: 0 rows.

Query 2, functions that look like a user-provisioning handler (all schemas):

```sql
select n.nspname, p.proname
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where p.proname ilike '%new_user%' or p.proname ilike '%handle_user%';
```

Result: 0 rows.

Conclusion: no production `handle_new_user` exists. (Superseded: C1.a no longer creates any trigger on
`auth.users`; see the C1.a section.) Today users are provisioned just-in-time by the Go middleware
(`INSERT INTO finanzapp_users ... ON CONFLICT DO NOTHING`).

Notes for C1.a (superseded by the JIT-only decision, see the C1.a section):

- `finanzapp_users.id` is not a foreign key to `auth.users`, so inserts use `ON CONFLICT DO NOTHING` without a
  conflict target, to stay safe against the Go middleware racing `fz_ensure_current_user()`.
- The BDJR project is shared with other apps. The C1.a migration adds nothing on `auth.users`; the trigger
  list is still checked read-only before the apply for information.

## Cutover gate checklist (T6.3, spec SDA-5 / RLS-7 / SDA-2)

A repository group MUST NOT have its default flipped from `http` to `supabase` unless every item below is checked
with evidence. The flip is its own commit (`feat(<area>): default <area> repository to supabase`), made by editing
`DataSourceFlags._defaults`. Record the evidence (command output, dates, backup path) in the "Production apply log".

### Test harness layers

| Layer | Command | Runs in default `flutter test` | Purpose |
| --- | --- | --- | --- |
| pgTAP | `supabase db reset && supabase test db` | no (needs local Docker stack) | RLS, RPC, trigger and catalog behavior |
| Transport | `flutter test test/features test/core` | yes | Supabase impl against `FakeSupabaseHttp` (`test/support/fake_supabase_http.dart`): exact method, path, query, body, error mapping |
| Contract | `flutter test test/contract` | yes | One shared suite per repository, run against every implementation |
| Live | `flutter test test_live --dart-define-from-file=env/local.json` | no (never; lives outside `test/`) | Real local stack with two throwaway users; credentials only from `--dart-define` / the gitignored `env/local.json`; refuses non-local URLs |

A contract variant whose Supabase implementation does not exist yet is registered as a pending driver and
reported as skipped (`~N` in the test output). A skipped Supabase variant counts as NOT green for this gate.

### Checklist per repository group (copy into the flip commit body or the apply log)

1. [ ] Supabase migration (policies, grants, RPCs) written RED-first with pgTAP; `supabase db reset && supabase test db` green, output recorded.
2. [ ] Rollback file exists in `supabase/rollback/` for the migration.
3. [ ] Supabase repository implemented; transport tests green with `FakeSupabaseHttp`.
4. [ ] Shared contract suite for the repository is green against the Supabase driver (no skipped Supabase variant), including error cases: conflict (409), period closed, has movements, forbidden, validation.
5. [ ] Live suite green locally (`flutter test test_live`), run by the user against the local stack.
6. [ ] [PROD] Backup taken and stored outside the repos; migration applied in production with explicit user confirmation; verification queries run and recorded (RLS-7: nothing is flipped before the RLS/RPC migration is live).
7. [ ] [USER] Android smoke test with `--dart-define=FZ_DS_<KEY>=supabase` completed; scenarios listed in the C-phase task passed.
8. [ ] Full `flutter test` and `flutter analyze` green on the flip commit (no new analyzer findings).
9. [ ] Flip is a separate commit touching only the default for this group; other groups remain independent.

Rollback of a flip: revert the flip commit, or build with `--dart-define=FZ_DS_<KEY>=http`. No data migration is needed.

## fz_error_codes (20250101000028, T7.1) - local only until bundled with the first prod migration

`check_period_locked` now raises SQLSTATE `FZ423` and `check_single_active_household` raises `FZ409`
(messages and logic unchanged; down file in `supabase/rollback/`). Not applied to production yet (T7.3).

Go-compat analysis (why the live API keeps its behavior): `handlers/errors.go mapDBError` maps only
23514/23505/23503/23502 and returns 500 for everything else. These triggers previously raised the default
`P0001`, which is also unmapped, so through Go the DB-level path was already a 500 and stays a 500. The
user-visible 400 for locked periods comes from Go's service-layer pre-check (`transaction_service.go`,
`ErrValidation`) which runs before the trigger and is untouched. `FZ409` for households likewise surfaces as
the same generic error as before. No Go code or message matching depends on `P0001` or the message text.

## fz_authz_helpers (20250101000029, T7.2) - local only until T7.3

`fz_is_active_member`, `fz_is_household_party`, `fz_owns_account`, `fz_owns_vault_item` (SECURITY DEFINER, STABLE,
`search_path=''`, EXECUTE for `authenticated` only). Down file: `supabase/rollback/20250101000029_fz_authz_helpers.down.sql`.

Production verification (T7.3, run by the user after applying 028 + 029, read-only):

```sql
select proname, prosecdef, proconfig, proacl from pg_proc where proname like 'fz\_%' and pronamespace = 'public'::regnamespace;
-- expect 4 rows: prosecdef = t, proconfig contains search_path="", proacl has no '=X' (PUBLIC) and no anon entry
select has_function_privilege('anon', 'public.fz_owns_account(uuid)', 'execute');          -- expect false
select has_function_privilege('authenticated', 'public.fz_owns_account(uuid)', 'execute'); -- expect true
```

## fz_user_provisioning (20250101000030, C1.a) - local only until C1.c

Moves user provisioning from the Go JIT middleware to the database (spec RPC-12, AUTH-1, AUTH-4).

Decision (JIT only on sign-in): the production database BDJR is shared with other apps (ramirx_*, mercapp_*, planning_web_*), and FinanzApp must not provision or copy data of users who never used it. The migration therefore has NO trigger on `auth.users` (other apps' signups are not affected at all) and NO bulk backfill. This is parity with the Go middleware, which created the row on the first authenticated request. Users who already used FinanzApp through Go already have a row; users who never used it get one on their first sign-in via `fz_ensure_current_user()`. An earlier local draft with a signup trigger and a backfill was dropped before any production apply.

| Object | Purpose |
|---|---|
| `fz_ensure_current_user()` | Idempotent JIT provisioning called by the app once per sign-in (FZ401 no session, FZ404 no auth user or no email, FZ409 email owned by another profile id). `full_name` stored as `''`, never NULL. |
| `fz_shares_household_with(uuid)` | SECURITY DEFINER helper for the partner read policy (pending or active household). |
| Policies `fz_users_select_own_or_partner`, `fz_users_update_own` | Own row (+ partner row) readable; only own row updatable. |
| Column grants for `authenticated` | SELECT `(id, email, full_name, created_at)` and UPDATE `(full_name)`; no INSERT/DELETE. Column level on purpose: prod may hold extra columns (a legacy `password_hash` is suspected) that must stay unreadable, and the table-level guards in `00_lockdown`/`01_new_table_guard` keep passing. |

Design notes:

- `full_name` is stored as `''`, not NULL: the Go API scans it into a non-null `string` and answers 500 on NULL while it still serves traffic.
- Email collisions (`finanzapp_users.email` is UNIQUE, `id` is not an FK to `auth.users`): no row is created for the new id and `fz_ensure_current_user()` reports FZ409. Review such cases by hand (pre-check c below).
- The cutover check "auth users without a row = 0" no longer applies: auth users of other apps legitimately have no `finanzapp_users` row.
- Down file: `supabase/rollback/20250101000030_fz_user_provisioning.down.sql` (drops policies, grants, functions; keeps provisioned rows; the trigger/backfill drops are IF EXISTS leftovers for local databases that applied the earlier draft). Verified locally: re-apply, down, down x2, re-apply.
- pgTAP `03_authz_helpers` assertion 2 was generalized (SECURITY DEFINER `fz_*` must pin `search_path`; STABLE is required only for the four helpers) because this migration adds volatile functions.
- pgTAP `04_user_provisioning` asserts the absence of the trigger and the backfill, that creating an auth user creates no row, and the ensure/policy/grant behavior.

### Production apply (C1.c) - user runs, NOT applied by the agent

1. Backup first (same procedure as T0.7, new folder for the date). The BDJR project is shared: do not touch other objects.
2. Pre-checks (all read-only):

```sql
-- (a) informational: existing triggers on auth.users (the migration adds none)
select t.tgname, pg_get_triggerdef(t.oid)
from pg_trigger t
where t.tgrelid = 'auth.users'::regclass and not t.tgisinternal;

-- (b) informational: auth users vs FinanzApp profiles (a gap is expected: other apps' users)
select (select count(*) from auth.users) as auth_users,
       (select count(*) from public.finanzapp_users) as finanzapp_users;

-- (c) email collisions: expect 0 rows (each would get FZ409 on sign-in)
select u.id, u.email, f.id as existing_profile_id
from auth.users u join public.finanzapp_users f on f.email = u.email and f.id <> u.id;
```

3. Apply the full contents of `supabase/migrations/20250101000030_fz_user_provisioning.sql` (SQL Editor, or Supabase MCP `execute_sql` with explicit authorization; if a write times out, verify state read-only and check `pg_stat_activity` for lock waiters before retrying). It is idempotent and touches only `fz_*` functions, two policies and column grants on `finanzapp_users`.
4. Verify:

```sql
-- functions: security definer, search_path pinned, execute only where intended
select proname, prosecdef, proconfig,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('fz_ensure_current_user', 'fz_shares_household_with');
-- expect 2 rows: prosecdef = t, proconfig contains search_path="", anon_exec = f, auth_exec = t

-- no new trigger on auth.users: same list as pre-check (a), no fz_* entry
select tgname from pg_trigger where tgrelid = 'auth.users'::regclass and not tgisinternal;

select policyname, cmd, roles from pg_policies where tablename = 'finanzapp_users';           -- 2 rows
select grantee, privilege_type, column_name from information_schema.column_privileges
where table_name = 'finanzapp_users' and grantee in ('anon', 'authenticated') order by 1, 2, 3;
-- expect authenticated: SELECT on created_at, email, full_name, id; UPDATE on full_name; nothing for anon
select count(*) from information_schema.role_table_grants
where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');                 -- expect 0
```

5. Go keeps working: it uses the postgres pooler role (bypasses RLS) and rows created by ensure have `full_name = ''`, never NULL. Smoke: log in with the existing app build (Go path) and confirm `/users/me` still loads.

## Live suite (test_live/, created in C1.b)

`test_live/` holds integration tests that run the Supabase repositories against the REAL local stack (PostgREST + GoTrue + RLS + RPCs). It is not under `test/`, so plain `flutter test` never runs it.

Setup (local stack only; never use hosted credentials):

1. `supabase start` (or `supabase db reset` on a running stack) so the migrations are applied.
2. Copy `env/local.example.json` to `env/local.json` (gitignored) and fill `SUPABASE_URL` / `SUPABASE_ANON_KEY` from `supabase status`. Only the anon key is needed: the suite signs up throwaway users (`fz-live-<random>@example.com`, random passwords generated in memory per run, never printed or stored) through the normal auth API; local email confirmation is disabled in `supabase/config.toml`.
3. `flutter test test_live --dart-define-from-file=env/local.json`
   Optional `SUPABASE_DB_CONTAINER` (default name `supabase_db_finanzapp`, see `env/local.example.json`): tests that need fixtures a client cannot create (vault card, household, settled period) run `psql` inside that container via `docker exec` (`test_live/support/live_admin.dart`, setup only, no password involved). Without it those tests are skipped with a hint.

Behavior:

- Without the defines every live test is reported as skipped with a hint.
- `LiveConfig` (`test_live/support/local_guard.dart`, unit-tested in `test/test_live_support/`) refuses any URL whose host is not loopback, so throwaway users can never be created in a hosted project.
- `test_live/support/live_harness.dart` provides `LiveHarness.signUp()` and `LiveHarness.twoUsers()` (independent clients and sessions) for isolation checks in later phases.
- Throwaway users stay in the local database until the next `supabase db reset`.
- If the stack's API gateway (Kong) stops answering from the host after `supabase start` (the known post-start hang), `supabase db reset` restarts the containers; if requests still time out, restart the stack before running the live suite.

## C1.b Flutter user cutover (FZ_DS_USER) - default still `http`

- `SupabaseUserRepository` (`getMe`, `updateProfile`, `ensureProvisioned`) is selected with `--dart-define=FZ_DS_USER=supabase`. Reads/updates go through PostgREST on `finanzapp_users` filtered by the session user, with `withSessionRetry` and `mapPostgrestError`.
- `userProvisioningProvider` (`auth_controller.dart`, primed in `main.dart`) calls `fz_ensure_current_user` on `signedIn` and when a persisted session is restored, only when the flag is `supabase`; failures are logged and never block the session.
- Shared contract: `test/contract/user_contract.dart` runs against the Http and Supabase drivers (no skipped Supabase variant for `user`).
- Not flipped: the default changes in C1.e, after the production apply (C1.c) and the Android smoke test (C1.d).

## fz_accounts and fz_pockets (20250101000031, 20250101000032, C2.a) - local only until C2.c

Ports `account_service.go` and `pocket_service.go` for the `FZ_DS_ACCOUNTS` cutover (accounts + pockets). pgTAP: `05_accounts` (102 asserts) and `06_pockets` (103 asserts); full suite 7 files, 296 tests.

| Object | Purpose |
|---|---|
| `fz_bogota_month_start(timestamptz)`, `fz_days_until_cutoff(timestamptz, int)` | Pure Bogota helpers (STABLE, INVOKER, `search_path=''`): first instant of the Bogota month; Go `daysUntilCutoff`. Reused by later phases. |
| `finanzapp_accounts` policies `fz_accounts_select_own`, `fz_accounts_update_own` | Owner only. UPDATE also requires `deleted_at IS NULL`. |
| `finanzapp_accounts` column grants (authenticated) | SELECT `id, user_id, name, type, balance, currency, include_in_net_worth, created_at, deleted_at, display_order, cutoff_day`; UPDATE `name, type, currency, include_in_net_worth, cutoff_day`. No INSERT, no DELETE. |
| Constraint `fz_accounts_cutoff_day_range` | `cutoff_day` NULL or 1..31, created `NOT VALID` (existing rows are not scanned; Go enforces the same range in its handler). |
| `fz_create_account(name, type, currency, initial_balance, include_in_net_worth)` | Atomic: account (display_order = MAX active + 1, serialized with an advisory lock) + "Initial Balance" income transaction for non-credit with amount > 0; credit stores the initial balance as negative balance and creates no transaction. Returns the account as json. |
| `fz_delete_account(id)` | Soft delete (`deleted_at = now()`). |
| `fz_reorder_accounts(items jsonb)` | `[{id, order[, expected_order]}]`, validated before any write, one transaction. |
| `fz_account_debt_summary(id)` | `{total_debt, month_debt, cutoff_day, days_until_cutoff}`; month window from the Bogota month start (inclusive, no upper bound). |
| `finanzapp_pockets` policies `fz_pockets_select_own`, `fz_pockets_update_own` | Owner through a live (not soft-deleted) account. |
| `finanzapp_pockets` column grants | SELECT all six columns; UPDATE `name` only. No INSERT, no DELETE. |
| `fz_create_pocket(account_id, name, initial_balance)`, `fz_pocket_deposit(pocket_id, amount)`, `fz_pocket_withdraw(pocket_id, amount)`, `fz_delete_pocket(pocket_id)` | Atomic balance moves; lock order account then pocket; deposit needs account balance >= amount, withdraw needs pocket balance >= amount; delete returns the pocket balance to the account. Return the pocket as json (`created_at`/`updated_at` with a UTC offset). |
| `fz_pocket_to_json(pockets)` | Internal helper, not executable by clients. |

All RPCs are SECURITY DEFINER with `search_path = ''`, caller identity only from `auth.uid()`, EXECUTE revoked from public/anon and granted to authenticated.

### Decisions (read before C2.b / C2.c)

- No household partner access to accounts or pockets: the Go endpoints are strictly `user_id` scoped and design D5 says a partner never sees accounts.
- Missing, foreign and soft-deleted resources are indistinguishable: `FZ404` ("Cuenta no encontrada" / "Bolsillo no encontrado"). Spec RPC-5 says "forbidden" for a foreign pocket and SDA-4 allows "forbidden/not found"; FZ404 was chosen so existence never leaks and to match Go's "pocket not found". Switching to FZ403 is a one-word change per function if the user prefers it.
- Errors: `FZ401` no session, `FZ400` validation / non-positive amount / insufficient funds (Go answered 400 for deposit and withdraw), `FZ404` not found. Messages are Spanish (Go's were raw English strings).
- `fz_account_debt_summary` is SECURITY DEFINER (design D6 said INVOKER) because `authenticated` has no SELECT policy on `finanzapp_transactions` until C3.
- The six transaction trigger functions (`update_account_balance`, `audit_transaction_changes`, `check_period_locked`, `check_transfer_ownership`, `check_household_membership`, `check_period_household_coherence`) now carry `SET search_path = public, pg_temp`. They reference tables without a schema and failed with "relation does not exist" when fired from a `search_path = ''` DEFINER RPC (found by the Initial Balance insert). Metadata only, bodies unchanged; Go is unaffected. The other three legacy functions (`calculate_tax_status`, `execute_recurring_payment`, `sync_household_snapshot`) get the same treatment in their phases.
- Go parity quirks kept on purpose (all are candidates for a product decision, none blocks C2):
  1. Creating a pocket with an initial balance does not debit the account (the UI asks for that balance), so deleting it later credits the account: money appears from nothing. Deposit/withdraw/delete are consistent with each other; only create is not. **Accepted known quirk (user decision 2026-10-12): exact Go parity is kept; `fz_create_pocket` is not changed.**
  2. The debt summary field `cutoff_day` is always 0 (the UI does not read it).
  3. A negative initial balance on a credit account becomes a positive balance (`-(-x)`).
  4. Reorder ignores `expected_order` (Go has no conflict semantics for accounts) and silently skips ids that are unknown or belong to someone else.
  5. A credit account (negative balance) can never fund a pocket deposit.
- Rename through the direct UPDATE does not bump `pockets.updated_at` (Go did). Deleting a pocket referenced by a transfer fails with 23503 and rolls everything back (Go failed with a 500).
- Hints for C2.b: `getAccounts` = PostgREST select with `.is_('deleted_at', null)` ordered by `display_order, created_at desc`; `getAccountWithPockets` composes account + pockets (pockets list: `.eq('account_id', id)`, `order name` for the list and `created_at` for the with-pockets view) and `total_value = balance + sum(pocket.balance)`; `updateAccount` = direct UPDATE of the five granted columns (0 rows = `NotFoundFailure`); pocket rename = direct UPDATE of `name`. Pocket timestamps read straight from the table have no offset: treat them as UTC. PostgREST returns `numeric` columns as JSON numbers.

Down files: `supabase/rollback/20250101000031_fz_accounts.down.sql`, `supabase/rollback/20250101000032_fz_pockets.down.sql` (drop RPCs, helpers, policies, column grants, constraint; reset trigger function `search_path`; data untouched). Verified locally for both: apply, re-apply, down, down x2, re-apply; suite green afterwards.

### C2.b Flutter accounts + pockets cutover (FZ_DS_ACCOUNTS) - default still `http`

- `SupabaseAccountRepository` and `SupabasePocketRepository` are selected with `--dart-define=FZ_DS_ACCOUNTS=supabase` (one key covers both). Reads use PostgREST with an explicit owner filter (`user_id = session user`; pockets through an inner join on the parent account); writes use the `fz_*` RPCs, except the account UPDATE of the five granted columns and the pocket rename (`name`).
- Both go through `withSessionRetry` + `mapPostgrestError` (`lib/core/supabase/supabase_call.dart`). Pocket timestamps read from the table have no offset and are parsed as UTC.
- `getDebtSummary` and `getAccountWithPockets` keep returning maps with the Go keys (`total_debt`, `month_debt`, `days_until_cutoff`; account fields + `pockets` + `total_value`).
- Tests: transport twins `test/features/accounts/supabase_{account,pocket}_repository_test.dart`; shared contracts `test/contract/{account,pocket}_contract_test.dart` run the Http and Supabase drivers; live suite `test_live/account_pocket_live_test.dart` (two users: isolation, create credit/non-credit with initial balance, soft delete, reorder, debt summary, pocket deposit/withdraw/rename/delete, withdraw above balance, anon denied). The debt summary live test only covers a card without expenses and the non-credit rejection: authenticated clients cannot insert transactions until C3 (the sum itself is covered by pgTAP `05_accounts`).
- Not flipped: the default changes in C2.e, after the production apply (C2.c) and the Android smoke test (C2.d).

### Production apply (C2.c) - user runs, NOT applied by the agent

Files, in this order (each idempotent, `lock_timeout = 5s`): `supabase/migrations/20250101000031_fz_accounts.sql`, then `supabase/migrations/20250101000032_fz_pockets.sql`.

1. Backup first (T0.7 procedure, new dated folder). BDJR is shared: the migrations touch only `finanzapp_accounts`, `finanzapp_pockets`, six FinanzApp trigger functions and new `fz_*` functions.
2. Pre-checks (all read-only):

```sql
-- (a) the six trigger functions exist, no custom config yet: expect 6 rows, proconfig null
select p.oid::regprocedure as fn, p.proconfig
from pg_proc p
where p.pronamespace = 'public'::regnamespace
  and p.proname in ('update_account_balance', 'audit_transaction_changes', 'check_period_locked',
                    'check_transfer_ownership', 'check_household_membership', 'check_period_household_coherence');

-- (b) none of the new objects exists yet: expect 0 rows
select proname from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('fz_bogota_month_start', 'fz_days_until_cutoff', 'fz_create_account', 'fz_delete_account',
                  'fz_reorder_accounts', 'fz_account_debt_summary', 'fz_pocket_to_json', 'fz_create_pocket',
                  'fz_pocket_deposit', 'fz_pocket_withdraw', 'fz_delete_pocket');

-- (c) no policy yet on the two tables: expect 0 rows
select policyname from pg_policies where tablename in ('finanzapp_accounts', 'finanzapp_pockets');

-- (d) informational: cutoff_day values outside 1..31 (the constraint is NOT VALID, so these rows stay as they are)
select count(*) from public.finanzapp_accounts where cutoff_day is not null and cutoff_day not between 1 and 31;

-- (e) informational: columns of the two tables (the column grants name exactly these; any extra column stays ungranted)
select table_name, string_agg(column_name, ', ' order by ordinal_position)
from information_schema.columns
where table_schema = 'public' and table_name in ('finanzapp_accounts', 'finanzapp_pockets')
group by table_name;

-- (f) no lock waiters before applying (ALTER FUNCTION / ADD CONSTRAINT take brief locks)
select pid, state, wait_event_type, left(query, 80) from pg_stat_activity
where datname = current_database() and state <> 'idle' and pid <> pg_backend_pid();
```

3. Apply 031 then 032 (SQL Editor, or Supabase MCP `execute_sql` with explicit authorization; if a write times out, verify state read-only before retrying).
4. Verify:

```sql
-- functions: expect 11 rows. SECURITY DEFINER (t) for the 8 RPCs, search_path "" everywhere, anon_exec = f;
-- auth_exec = t except fz_pocket_to_json (f). Helpers fz_bogota_month_start / fz_days_until_cutoff are INVOKER (f).
select proname, prosecdef, proconfig,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('fz_bogota_month_start', 'fz_days_until_cutoff', 'fz_create_account', 'fz_delete_account',
                  'fz_reorder_accounts', 'fz_account_debt_summary', 'fz_pocket_to_json', 'fz_create_pocket',
                  'fz_pocket_deposit', 'fz_pocket_withdraw', 'fz_delete_pocket')
order by proname;

-- no PUBLIC execute on any of them: expect 0
select count(*) from pg_proc p
cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%' and a.grantee = 0;

-- policies: expect 4 rows (2 per table)
select tablename, policyname, cmd, roles from pg_policies
where tablename in ('finanzapp_accounts', 'finanzapp_pockets') order by 1, 2;

-- column grants: accounts SELECT 11 cols + UPDATE (currency, cutoff_day, include_in_net_worth, name, type);
-- pockets SELECT 6 cols + UPDATE (name); nothing for anon
select table_name, grantee, privilege_type, string_agg(column_name, ', ' order by column_name)
from information_schema.column_privileges
where table_schema = 'public' and table_name in ('finanzapp_accounts', 'finanzapp_pockets')
  and grantee in ('anon', 'authenticated')
group by 1, 2, 3 order by 1, 2, 3;

-- still no table-level grants on any finanzapp table: expect 0
select count(*) from information_schema.role_table_grants
where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');

-- the six trigger functions pin search_path: expect 6 rows with {"search_path=public, pg_temp"}
select p.oid::regprocedure as fn, p.proconfig
from pg_proc p
where p.pronamespace = 'public'::regnamespace
  and p.proname in ('update_account_balance', 'audit_transaction_changes', 'check_period_locked',
                    'check_transfer_ownership', 'check_household_membership', 'check_period_household_coherence');

-- constraint exists, not validated against old rows: expect 1 row, convalidated = f
select conname, convalidated from pg_constraint where conname = 'fz_accounts_cutoff_day_range';

-- pure helpers (read-only): 2026-06-01 04:30 UTC must give 2026-05-01 05:00 UTC; day count 15
select public.fz_bogota_month_start('2026-06-01 04:30:00+00'), public.fz_days_until_cutoff('2026-02-01 04:30:00+00', 15);
```

5. Go keeps working (it uses the postgres pooler role, bypasses RLS, and the trigger functions still resolve `public`): with the existing app build, create a transaction on a test account and confirm the balance changes, list accounts, deposit into a pocket.
6. C2.d smoke (after C2.b ships a build with `FZ_DS_ACCOUNTS=supabase`): create a credit and a non-credit account (the Initial Balance transaction appears for the non-credit one), reorder, deposit/withdraw a pocket, delete a pocket and an account.

## fz_transactions, fz_pay_credit_card and fz_transaction_lists (20250101000033, 20250101000034, 20250101000035, C3.a) - local only until C3.c

Ports `transaction_service.go` (create, update, delete, list, budget history, household list, pay credit card) for the `FZ_DS_TRANSACTIONS` cutover. pgTAP: `07_transactions` (193 asserts), `08_pay_credit_card` (56), `09_transaction_lists` (57); full suite 10 files, 602 tests. All three migrations are idempotent and have a down file; apply and verify them together in C3.c.

| Object | Purpose |
|---|---|
| `finanzapp_transactions` policy `fz_transactions_select` | SELECT when the account is owned by the caller OR (`context = 'household'` AND active member of `household_id`). |
| `finanzapp_transactions` column grants (authenticated) | SELECT on all 20 columns. NO insert, update or delete privilege of any kind: every write is an RPC. |
| `fz_create_transaction(p jsonb)`, `fz_update_transaction(p_id uuid, p jsonb)`, `fz_delete_transaction(p_id uuid)` | Go Create/Update/DeleteTransaction. Payload keys are the Go JSON keys; unknown keys (`user_id`, `id`, `period_id`, `is_internal_transfer`) are never read. Create/update return the row as Go JSON, delete returns void. |
| `fz_pay_credit_card(p jsonb)` | Go PayCreditCard: ONE `Pago Tarjeta` expense keyed to `vault_card_id`; the balance trigger lowers the source and the derived debt drops. |
| `fz_list_transactions(p_account_id, p_start, p_end, p_budget_id, p_limit)` | Go GetTransactions: caller-owned accounts only, inclusive date range, limit 50 (max 500). A budget id routes to the history and ignores the other filters (Go handler). Returns a JSON array. |
| `fz_budget_history(p_budget_id, p_limit)` | Go GetBudgetHistory (eligible consumption SQL; recurrent budgets only the current Bogota month). Foreign or unknown budget = `[]`. |
| `fz_list_household_transactions(p_household_id)` | Go GetHouseholdTransactions, fixed limit 100, ACTIVE membership required. |
| `fz_transaction_to_json(row)`, `fz_tx_period_for(household, date)` | Internal helpers, not executable by clients. The second one finds or creates the Bogota-month period (ON CONFLICT DO NOTHING + re-select) and raises FZ423 when it is settled/locked. |

All RPCs are SECURITY DEFINER with `search_path = ''`, caller identity only from `auth.uid()` (no identity parameter), EXECUTE revoked from public/anon and granted to authenticated. The balance trigger (017) stays the single source of truth: no RPC computes or writes a balance. Errors: `FZ401` no session, `FZ400` validation, `FZ403` forbidden, `FZ404` not found, `FZ423` period closed; DB constraint errors (for example numeric overflow 22003) propagate and roll the whole call back.

### Intentional deltas vs the Go API - ACCEPTED by the user on 2026-10-12

The user accepted deltas 1 to 6 below on 2026-10-12 (delta 4 follows the spec: update does find-or-create of the target period). The prod apply (C3.c) is no longer blocked by this review; it still needs a fresh backup and explicit authorization.

1. **Household transaction list requires ACTIVE membership (FZ403).** Go's `GET /households/{h}/transactions` had no membership check: any authenticated caller could read any household's transactions. This closes the gap (requested). Visible effect: a former or pending member that opens household history now gets a forbidden failure instead of the data.
2. **Household writes require ACTIVE membership.** Creating a household-context transaction (or attaching any `household_id`, also on a personal one) needs `fz_is_active_member` (spec RLS-3 / RPC-9). Go only checked, through a trigger, that the account owner is `user_a` or `user_b` of the household in ANY status (a pending household could receive transactions). On update, a member who left keeps editing/deleting their own rows (the period is simply not re-resolved).
3. **Period month is computed in America/Bogota** (spec RPC-9 / RPC-14). Go used the month of the request date in the request's own location (Flutter sends UTC). Only transactions between 19:00 and 24:00 Bogota on the last day of a month change month: `2026-06-01 04:30 UTC` now belongs to May.
4. **Update resolves the target period with find-or-create** (spec RPC-9, "creating or editing"). Go reused an existing target period and otherwise silently kept the OLD period (so a household transaction moved to a new month stayed linked to the previous one).
5. **Referenced ids are ownership-checked** (the RLS "ceiling" for IDs): budget (own, or household budget of an active household), pocket (on an own account), legacy `credit_card_account_id` (own account), transfer destination (own account, any type), vault card (own and not archived, as Go). Go relied on foreign keys only, so a crafted request could attach a foreign budget or pocket id. On update a reference is re-validated only when it changes, so editing a purchase of an archived card still works.
6. **Budget history for household budgets requires ACTIVE membership** (Go accepted any household status for the budget owner/member test). The eligible-rows predicate is unchanged.
7. Smaller differences: a missing `date` is rejected (FZ400; Go stored year 0001); missing `category`/`description` become `''` (as Go); `installments` omitted on create is 1 and omitted on update keeps the stored value (Go stored 0); a foreign or missing source account is `FZ404` and a foreign vault card/destination/budget is `FZ403` with Spanish messages (Go answered a generic 500 for most of these); list ordering adds `created_at desc, id desc` as tie-breakers.

### Go parity quirks kept on purpose (none blocks C3; the pay-card guards and the pocket drift are ACCEPTED by the user, 2026-10-12)

- Creating a transaction never changes a pocket balance, but deleting an income with a `pocket_id` subtracts it from that pocket and deleting an expense adds it back (transfers are untouched). A create/delete cycle on a pocket therefore drifts the pocket balance. Same behavior as Go.
- `update` never writes `context`; an empty `context` means "unchanged". Balance flags (`exclude_from_balance`, `paid_with_credit_card`) can never be changed by an edit. A canonical card payment keeps type, category, household, card and installments = 1; a card purchase keeps card, budget and installments when the client omits them.
- Soft-deleted source accounts still accept transactions (Go never checked `deleted_at` there).
- `fz_pay_credit_card` has no overpayment guard and no source-balance guard, the amount is limited to 0 < x <= 10,000,000, and the vault item is not required to be a credit card. The raw derived debt can go negative (readers clamp at 0).
- The budget history SQL does NOT exclude card purchases (`paid_with_credit_card = true`) although the Go comment says it does; the SQL was ported, not the comment.
- Only the owner of the account can edit or delete; the household partner can read household rows (policy) but not change them.

### Hints for C3.b (Dart `SupabaseTransactionRepository`)

- `getTransactions({startDate, endDate, budgetId, limit})` = `rpc('fz_list_transactions', params: {p_start, p_end, p_budget_id, p_limit})` (named parameters, omit nulls; there is no account filter in the interface). The result is a JSON array shaped like `Transaction.fromJson` (all 20 keys, `date` and `created_at` as ISO strings with an offset).
- `getHouseholdTransactions(id)` = `rpc('fz_list_household_transactions', params: {p_household_id})`.
- `createTransaction(...)` = `rpc('fz_create_transaction', params: {'p': payload})` with the same payload the Http repository builds (`date.toUtc().toIso8601String()`); `updateTransaction(t)` = `rpc('fz_update_transaction', params: {'p_id': t.id, 'p': t.toJson()})` (`toJson` also sends `id`/`user_id`; the RPC ignores them); `deleteTransaction(id)` = `rpc('fz_delete_transaction', params: {'p_id': id})`; `payCreditCard(...)` = `rpc('fz_pay_credit_card', params: {'p': {vault_card_id, amount, account_id, date, description}})`.
- Failures map through `mapPostgrestError`: `FZ423` -> `PeriodClosedFailure`, `FZ403` -> forbidden, `FZ404` -> not found, `FZ400` -> validation.
- The returned rows are not needed by the interface (`Future<void>`), but they are the committed rows (useful for contract tests).

### C3.b Flutter transactions cutover (FZ_DS_TRANSACTIONS) - default still `http`

- `SupabaseTransactionRepository` (`lib/features/transactions/data/supabase_transaction_repository.dart`) is selected with `--dart-define=FZ_DS_TRANSACTIONS=supabase` and implements the unchanged `TransactionRepository` interface: lists via `fz_list_transactions` (a budget id routes to the history on the server) and `fz_list_household_transactions`; writes via `fz_create_transaction`, `fz_update_transaction`, `fz_delete_transaction` and `fz_pay_credit_card`. No direct table access (the table has no client write grants). Dates are always sent as UTC ISO strings; `updateTransaction` sends the id as `p_id` and strips `id`/`user_id` from the body.
- All calls go through `supabaseCall` (`withSessionRetry` + `mapPostgrestError`). The UI only shows `Error: $e`, so a `DataFailure` prints its Spanish server message (for example the period-closed message) where the Http repository printed a wrapped Dio exception. No screen branches on the exception type.
- Tests: transport twins `test/features/transactions/supabase_transaction_repository_test.dart` (RPC names, argument shapes, pagination/limit, UTC dates, FZ423/FZ403/FZ404/FZ400, expired JWT, offline, timeout, SQL text never leaked); shared contract `test/contract/transaction_contract_test.dart` runs the Http and Supabase drivers (7 scenarios each); live suite `test_live/transaction_live_test.dart` (11 tests against the local stack: expense/income balance through the trigger, transfer, update/delete, list filters and order, two-user isolation, validation message, anon denied, pay card 500k - 200k = 300k with source 800k, foreign card forbidden, household member vs outsider, settled period rejects create/update/delete).
- Not flipped: the default changes in C3.e, after the production apply (C3.c) and the Android smoke test (C3.d).

### Verified locally

`supabase db reset` OK; `supabase test db`: 10 files, 602 tests pass. Each migration: apply, re-apply x2, down, down x2, re-apply; full chain down 035 -> 034 -> 033 then up 033 -> 034 -> 035; suite green afterwards. Real concurrency check (two psql sessions creating the first household transaction of a new month at the same time, each holding its transaction open for 1.5 s): both succeeded, one `finanzapp_periods` row, both transactions linked to it. The pgTAP file also covers the same-month reuse path.

Down files: `supabase/rollback/20250101000033_fz_transactions.down.sql`, `...034_fz_pay_credit_card.down.sql`, `...035_fz_transaction_lists.down.sql` (drop RPCs and helpers; 033 also drops the policy and the column grants; data, periods already created and balances are untouched).

### Production apply (C3.c) - user runs, NOT applied by the agent

Files, in this order (each idempotent, `lock_timeout = 5s`): `supabase/migrations/20250101000033_fz_transactions.sql`, `20250101000034_fz_pay_credit_card.sql`, `20250101000035_fz_transaction_lists.sql`. Prerequisites already in production: 028 (FZ423), 029 (authz helpers), 031/032 (search_path on the six trigger functions).

0. Deltas 1 to 6 above were ACCEPTED by the user on 2026-10-12 (no further acceptance needed).
1. Backup first (T0.7 procedure, new dated folder, `finanzapp_tables.dump` + schema). The migrations touch only `finanzapp_transactions` (one policy + column grants) and new `fz_*` functions; periods are created lazily by the RPCs.
2. Pre-checks (all read-only):

```sql
-- (a) prerequisites: 3 authz helpers exist: expect 3 rows
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_owns_account', 'fz_owns_vault_item', 'fz_is_active_member');

-- (b) the six trigger functions already pin search_path (031): expect 6 rows with {"search_path=public, pg_temp"}
select p.oid::regprocedure as fn, p.proconfig from pg_proc p
where p.pronamespace = 'public'::regnamespace
  and p.proname in ('update_account_balance', 'audit_transaction_changes', 'check_period_locked',
                    'check_transfer_ownership', 'check_household_membership', 'check_period_household_coherence');

-- (c) none of the new objects exists yet: expect 0 rows
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_transaction_to_json', 'fz_tx_period_for', 'fz_create_transaction', 'fz_update_transaction',
                  'fz_delete_transaction', 'fz_pay_credit_card', 'fz_budget_history', 'fz_list_transactions',
                  'fz_list_household_transactions');

-- (d) no policy yet on transactions: expect 0 rows
select policyname from pg_policies where tablename = 'finanzapp_transactions';

-- (e) the 20 columns the grant names must all exist (a missing one would abort the migration): expect 20 rows;
--     any extra prod-only column simply stays ungranted
select column_name from information_schema.columns
where table_schema = 'public' and table_name = 'finanzapp_transactions'
  and column_name in ('id', 'account_id', 'amount', 'type', 'category', 'description', 'date', 'context', 'household_id',
                      'period_id', 'destination_account_id', 'created_at', 'exclude_from_balance', 'paid_with_credit_card',
                      'credit_card_account_id', 'is_internal_transfer', 'vault_card_id', 'installments', 'budget_id', 'pocket_id');

-- (f) fz_tx_period_for relies on a UNIQUE constraint on (household_id, year, month) for ON CONFLICT: expect 1 row
select conname, pg_get_constraintdef(oid) from pg_constraint
where conrelid = 'public.finanzapp_periods'::regclass and contype = 'u';

-- (g) period date columns are DATE (the RPC inserts dates): expect start_date/end_date = date
select column_name, data_type from information_schema.columns
where table_schema = 'public' and table_name = 'finanzapp_periods' and column_name in ('start_date', 'end_date');

-- (h) informational: household transactions by household status; rows of non-active households stop being readable
--     through the household list and policy (delta 1/2)
select h.status, count(*) from public.finanzapp_transactions t
join public.finanzapp_households h on h.id = t.household_id group by 1;

-- (i) informational: transactions whose household is NOT one of the owner's households (data written before triggers)
select count(*) from public.finanzapp_transactions t
join public.finanzapp_accounts a on a.id = t.account_id
join public.finanzapp_households h on h.id = t.household_id
where t.context = 'household' and a.user_id not in (h.user_a_id, h.user_b_id);

-- (j) no lock waiters before applying
select pid, state, wait_event_type, left(query, 80) from pg_stat_activity
where datname = current_database() and state <> 'idle' and pid <> pg_backend_pid();
```

3. Apply 033, 034, 035 (SQL Editor, or Supabase MCP `execute_sql` with explicit authorization; if a write times out, verify state read-only before retrying).
4. Verify:

```sql
-- functions: expect 9 rows. prosecdef = t for 8 of them (fz_transaction_to_json is INVOKER, f), search_path "" for all 9,
-- anon_exec = f everywhere; auth_exec = t except fz_transaction_to_json and fz_tx_period_for (f)
select proname, prosecdef, proconfig,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('fz_transaction_to_json', 'fz_tx_period_for', 'fz_create_transaction', 'fz_update_transaction',
                  'fz_delete_transaction', 'fz_pay_credit_card', 'fz_budget_history', 'fz_list_transactions',
                  'fz_list_household_transactions')
order by proname;

-- no PUBLIC execute on any fz_ function: expect 0
select count(*) from pg_proc p
cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%' and a.grantee = 0;

-- policy: expect 1 row (fz_transactions_select, cmd SELECT, roles {authenticated})
select policyname, cmd, roles from pg_policies where tablename = 'finanzapp_transactions';

-- column grants on transactions: authenticated SELECT x20; no INSERT/UPDATE rows; nothing for anon
select grantee, privilege_type, count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name = 'finanzapp_transactions' and grantee in ('anon', 'authenticated')
group by 1, 2 order by 1, 2;

-- still no table-level grants on any finanzapp table: expect 0
select count(*) from information_schema.role_table_grants
where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');

-- every finanzapp table still has RLS on: expect 0
select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
  and c.relname like 'finanzapp\_%' and not c.relrowsecurity;

-- every SECURITY DEFINER fz_ function pins search_path to empty: expect 0
select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
  and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false);

-- optional read-only functional check as a real user (replace the uuid with your auth user id; rolls back)
begin;
select set_config('request.jwt.claims', '{"sub":"<your-user-uuid>","role":"authenticated"}', true);
set local role authenticated;
select jsonb_array_length(public.fz_list_transactions(p_limit => 5));
select public.fz_budget_history('00000000-0000-0000-0000-000000000000');   -- expect []
rollback;
```

5. Go keeps working (it uses the postgres pooler role and bypasses RLS; no trigger or table definition changed): with the existing app build create, edit and delete a transaction and open the dashboard.
6. C3.d smoke (after C3.b ships a build with `FZ_DS_TRANSACTIONS=supabase`): create an expense, an income and a transfer; edit amount/date/account; delete; pay a credit card (partial); filter the budget history; household transactions wait for C9.

## Card payment flow (single use case)

- Debt rule (server, `fz_vault_debt_summary`): a card's debt is DERIVED. A payment is an expense with category exactly `Pago Tarjeta`, `paid_with_credit_card = false` and `vault_card_id` = the card. Only `fz_pay_credit_card` writes such a row; a plain expense (even described "Pago de deuda tarjeta") does NOT reduce any debt.
- Dart: `PayCreditCardUseCase` (`lib/features/transactions/domain/pay_credit_card_use_case.dart`, provider in `data/pay_credit_card_provider.dart`) is the only caller of `TransactionRepository.payCreditCard`. It owns the validation (card chosen, `0 < amount <= 10,000,000`, source is not a credit account), the default description (`Pago Tarjeta de Crédito`) and returns a typed `PayCreditCardResult`. The vault "Pagar Tarjeta" dialog and the "Pagar Tarjeta de Crédito" toggle of the movement form both delegate to it, and both refresh the same `kCardPaymentScope` (transactions + balances + debt).
- The form never falls back to a plain expense: with the toggle on, a missing card or invalid amount blocks the save with a message; without cards or payable accounts the toggle is disabled. The date is the form picker (the dialog uses now).
- Edits: the server keeps `exclude_from_balance`, `paid_with_credit_card` and `context` of the stored row and fixes a canonical payment's type, category and card, so the form shows those controls locked on edit.
- Tests: `test/features/transactions/pay_credit_card_use_case_test.dart`, `add_transaction_card_flow_test.dart` (form payloads per kind), `supabase/tests/33_transaction_kind_matrix.test.sql` (balance and debt per kind for create, update and delete through the real functions).

## fz_budgets, fz_reorder_budgets and fz_budget_configs (20250101000036, 20250101000037, 20250101000038, C4.a) - local only until C4.c

Ports `budget_service.go`, `budget_config_service.go` and their handlers. Three migrations, each with a pgTAP file written first (RED observed, then GREEN) and a down file. Nothing was applied to production.

| Object | What it is |
|---|---|
| `fz_budgets_select` policy + `finanzapp_budgets` column grants (authenticated) | SELECT own personal budgets (`household_id is null and user_id = uid`) or household budgets as an ACTIVE member (`fz_is_active_member`). SELECT on 17 columns; `current_amount` (stale column) and `order_index` (legacy) are NOT granted. No INSERT/UPDATE/DELETE privilege: every write is an RPC. |
| `fz_list_budgets(p_household_id uuid default null)` | Go GetBudgets as a JSON array (Go json keys, `amount` exposed as `limit_amount`, computed `current_amount`, archived hidden, ordered by `display_order, category, id`). DEFINER because a household budget sums the rows of BOTH members. NOT in the original C4.a list: the Supabase repository cannot read `current_amount` from the table, so it was added. |
| `fz_create_budget(p jsonb)` | Go CreateBudget. Keys: `category, amount, period, type, target_amount, target_date, icon, color, months, is_recurrent, household_id`. Returns the row as Go JSON. |
| `fz_update_budget(p_id uuid, p jsonb)` | Go UpdateBudget (same keys; `household_id`, owner, `display_order`, `is_archived` are never changed). Returns the row. |
| `fz_delete_budget(p_id uuid)` | Go DeleteBudget: unlinks `finanzapp_transactions.budget_id` and `finanzapp_recurring_payments.budget_id`, then hard-deletes, in one transaction. Go has NO archive endpoint, so there is no archive semantics to port. |
| `fz_reorder_budgets(p_household_id uuid, p_items jsonb)` | Go personal + household reorder with `expected_order` (RPC-3). Returns void. |
| `fz_get_budget_config(p_type text, p_household_id uuid default null)` | Go GET /budget-configs/{type}: `household` needs `p_household_id`; anything else is the caller's personal config. Returns the row as Go JSON or SQL `NULL` when none exists (the repository maps NULL to the empty config, like the Go 404). |
| `fz_upsert_budget_config(p jsonb)` | Go POST /budget-configs with the waterfall validation. Returns the saved row. |
| `fz_budget_to_json`, `fz_budget_payload`, `fz_budget_config_to_json` | Internal helpers, not executable by clients. |
| `fz_budget_configs_select` policy + `finanzapp_budget_configs` column grants | SELECT own personal config or a household config as ACTIVE member; SELECT on all 13 columns; no write privilege. |

All callable functions are SECURITY DEFINER with `search_path = ''`, caller identity only from `auth.uid()` (no identity parameter), EXECUTE revoked from public/anon and granted to authenticated. Errors: `FZ401` no session, `FZ400` validation, `FZ403` forbidden, `FZ404` not found, `FZ409` stale reorder. Messages are Spanish.

### Decisions to know

- **Waterfall validation (read from Go source, not guessed):** percentages are REJECTED (never clamped) unless `pct_expense + pct_savings + pct_investment == 100` exactly (FZ400; Go answered 500 with "percentages must sum to 100"). Go does not check individual percentages (a set like -10/60/50 is accepted) and does not validate or clamp `custom_split_a/b` at save time: they are stored as sent and the settlement clamps `custom_split_a` to 0..1 later (RPC-1, C9). The RPC keeps exactly that; only values the column types cannot hold (`numeric(5,4)` split at |x| >= 10, income >= 1e13, fractional percentage) and a missing/unknown `split_method` are FZ400. Spec RPC-4 says "rejected, or clamped exactly as Go does": Go does neither on save.
- **Row locks, not advisory locks, serialize writes:** Go locks the `finanzapp_users` row (personal) or the `finanzapp_households` row (household) `FOR UPDATE` and then the budget rows in `(display_order, id)` order. The RPCs lock the same rows in the same order, so concurrent reorders serialize against each other AND against the Go API during the transition. Household membership is checked before the household row is locked, so a non-member can never hold that lock.
- **Reorder error precedence = Go:** the structural JSON pass runs first (types only), then the items are validated in order and the FIRST problem wins (a stale `expected_order` in item 1 beats a duplicate order in item 3). Nothing is written unless the whole batch is valid; the final update is a single statement.
- Missing, foreign and unauthorized budgets are indistinguishable on update/delete (`FZ404`). In reorder an existing-but-foreign id is `FZ403` and an unknown id is `FZ400` (spec RPC-3 / Go).
- Go parity kept: personal `display_order` = MAX over ALL own personal rows (archived included) + 1; household = MAX over non-archived + 1; `months <= 0` becomes 1; quota = amount when recurrent else `round(amount / months, 2)`; an unparseable `target_date` (anything but `YYYY-MM-DD`) is ignored; update writes every field from the payload (an absent `target_amount`/`target_date`/`icon`/`color` clears it; `type` and `period` are required); archived budgets can still be edited and deleted by id.
- **Known quirk (existing trigger, same through Go):** deleting a budget that still has a linked transaction in a settled or locked period fails with `FZ423`, because `check_period_locked` rejects ANY update of such a transaction (Go surfaced a 500). Nothing is deleted or unlinked in that case.

### Intentional deltas vs the Go API - 1 to 4 ACCEPTED by the user on 2026-10-13, 5 kept as before (user decision 2026-10-13)

1. **ACCEPTED.** **Update and delete need ownership (personal) or ACTIVE household membership.** Go's `UpdateBudget`/`DeleteBudget` accepted a household in ANY status (pending, closed) and also the budget's creator regardless of membership (`user_id = caller`), so a removed member could still edit or delete the household's budgets. Visible effect: the creator of a household budget who is no longer an active member can no longer change it.
2. **ACCEPTED.** **Delete of a missing, foreign or unauthorized budget raises `FZ404`.** Go answered 200 and, worse, unlinked the transactions and recurring payments of a budget the caller did not own BEFORE checking ownership (a data-integrity gap this closes).
3. **ACCEPTED.** **Listing a household's budgets (`fz_list_budgets`) and reading or writing its config (`fz_get_budget_config`, `fz_upsert_budget_config`) require ACTIVE membership.** Go had no check on config reads/writes and none on `GET /budgets?household_id=`. Household config rows never keep a `user_id` (Go kept whatever the client sent).
4. **ACCEPTED.** Smaller: reorder checks household membership before inspecting the batch (Go answered 400 for an empty batch even to an outsider) and rejects an item without `order` (Go decoded it as 0); a missing/invalid `period` or `type` and amounts beyond `numeric(15,2)` are `FZ400` (Go: 400 through CHECK / 500); a user_id of another user in a config payload is `FZ403` (Go parity), the caller's own is accepted.

5. **Kept as before (user decision 2026-10-13, exact Go parity):** negative individual percentages and `custom_split_a/b` outside 0..1 are still accepted at save time; only the `pct_expense + pct_savings + pct_investment == 100` rule rejects. No hardening was added and no SQL changed. The live suite pins this behavior (`kept as before` test).

### Hints for C4.b (Dart Supabase repositories)

- `getBudgets({householdId})` = `rpc('fz_list_budgets', params: {'p_household_id': householdId})` (omit when null) -> JSON array for `Budget.fromJson` (keys `limit_amount`, `display_order`, `current_amount`, ...). `createBudget(...)` = `rpc('fz_create_budget', params: {'p': {category, amount, period, type, target_amount, target_date: 'YYYY-MM-DD', icon, color, months, is_recurrent, household_id}})` (same payload as the Http repository). `updateBudget(b, {householdId})` = `rpc('fz_update_budget', params: {'p_id': b.id, 'p': {... same keys ...}})`. `deleteBudget(id)` = `rpc('fz_delete_budget', params: {'p_id': id})`.
- `reorderBudgets(budgets, {householdId})` = `rpc('fz_reorder_budgets', params: {'p_household_id': householdId, 'p_items': [{id, order: index, expected_order: displayOrder}, ...]})`. Both parameters are required (pass `null` for personal). `FZ409` -> `ConflictFailure` through `mapPostgrestError`; `FZ400` validation; `FZ403` forbidden.
- `getConfig(type, {householdId})` = `rpc('fz_get_budget_config', params: {'p_type': type, 'p_household_id': householdId})`; a `null` result is the empty `BudgetConfig(id: '', ...)`. `upsertConfig(c)` = `rpc('fz_upsert_budget_config', params: {'p': c.toJson()})` (its `id`, and for household rows its `user_id`, are ignored; `updated_at` is set by the server).
- Direct table reads are possible (policy + column grants) but `current_amount` is not readable that way; use the RPC.

### C4.b Flutter budgets cutover (FZ_DS_BUDGETS) - default still `http`

- `SupabaseBudgetRepository` and `SupabaseBudgetConfigRepository` (`lib/features/budgets/data/`) are selected with `--dart-define=FZ_DS_BUDGETS=supabase` (one flag for both, like the Http pair). They satisfy the same interfaces, so presentation is unchanged. Every call goes through `supabaseCall` (session retry + `mapPostgrestError`).
- Reads use `fz_list_budgets` (computed `current_amount`, not readable from the table) and `fz_get_budget_config`; writes use `fz_create_budget`, `fz_update_budget`, `fz_delete_budget`, `fz_reorder_budgets` and `fz_upsert_budget_config`. `fz_reorder_budgets` always sends BOTH `p_household_id` (JSON `null` for personal) and `p_items` (`id`, `order`, `expected_order`).
- Stale reorder: `FZ409` -> `ConflictFailure`, so `executeBudgetReorder` (catch `DataFailure`, conflict = `is ConflictFailure`) keeps its single refresh-and-retry recovery; the live suite exercises that flow end to end against the real RPC. Other failures (`FZ400` partial/duplicate batch, `FZ403` foreign budget) are never conflicts.
- `getConfig` maps SQL `NULL` (no config yet) to the empty config (blank id), like the Go 404; the Http path is unchanged.
- Differences visible through the repositories (accepted deltas): update/delete of a missing or foreign budget is `NotFoundFailure` (`FZ404`), household reads/writes by a non-active member are `ForbiddenFailure` (`FZ403`), the percentage rule is `ValidationFailure` (`FZ400`, Go answered 500).
- Tests: transport twins `test/features/budgets/supabase_budget_repository_test.dart`, `supabase_budget_config_repository_test.dart`, `supabase_budget_create_payload_test.dart` (Supabase twins of `budget_create_payload`, `budget_reorder`, `household_budget_reorder`); shared contracts `test/contract/budget_contract.dart` and `budget_config_contract.dart` run by the Http and Supabase drivers (stale reorder included); live suite `test_live/budget_live_test.dart` (18 tests: CRUD, two-user isolation, computed `current_amount` and unlink on delete, reorder success/stale/partial/foreign, member vs outsider vs pending household, config upsert with the sum rule, kept-as-before pct behavior).
- Live run note: the pgTAP file `12_budget_configs.test.sql` counts ALL config rows as the database owner (assertion 65), so it only passes on a freshly reset database. Run `supabase db reset` before `supabase test db` if the live suite ran first.
- Not flipped: the default changes in C4.e, after the production apply (C4.c) and the Android smoke test (C4.d).

### Verified locally

`supabase db reset` OK; `supabase test db`: 13 files, 867 tests pass (baseline before C4.a: 10 files, 602). New files: `10_budgets.test.sql` (129), `11_budget_reorder.test.sql` (63), `12_budget_configs.test.sql` (73). Each migration: apply, re-apply x2, down, down x2, re-apply; chain down 038 -> 037 -> 036 (0 budget functions left) then up 036 -> 037 -> 038; suite green afterwards. Real two-session concurrency check for the reorder (pgTAP is single-session): session 1 reorders and keeps its transaction open for 4 s; session 2 starts 1.5 s later with a payload built on the old orders: it BLOCKED until session 1 committed (2.5 s) and then failed with `FZ409`, orders = session 1's result. pgTAP covers: stale reorder, partial batch, duplicate id/order, out-of-range/missing/fractional order, foreign budget (FZ403), unknown id, archived excluded, household outsider/pending/removed/nonexistent, first-error-wins, replay of an applied payload, whole-payload validation before any write, cross-user isolation, anon and no-session denial, SECURITY DEFINER catalog guard, waterfall cases, atomic rollback of delete.

Down files: `supabase/rollback/20250101000036_fz_budgets.down.sql`, `...037_fz_reorder_budgets.down.sql`, `...038_fz_budget_configs.down.sql` (drop RPCs/helpers, policies and column grants; budget and config rows, unlinked transactions are data and untouched).

### Production apply (C4.c) - user runs, NOT applied by the agent

Files, in this order (each idempotent, `lock_timeout = 5s`): `supabase/migrations/20250101000036_fz_budgets.sql`, `20250101000037_fz_reorder_budgets.sql`, `20250101000038_fz_budget_configs.sql`. Prerequisites already in production: 029 (`fz_is_active_member`), 033 to 035 (`fz_budget_history` keeps working; 036 does not touch it).

0. The intentional deltas above are ACCEPTED (1 to 4) / kept as before (5) as of 2026-10-13; nothing else blocks the apply.
1. Backup first (T0.7 procedure, new dated folder, `finanzapp_tables.dump` + schema). The migrations touch only grants/policies on `finanzapp_budgets` and `finanzapp_budget_configs` and add new `fz_*` functions; no data changes.
2. Pre-checks (all read-only):

```sql
-- (a) prerequisite helper exists: expect 1 row
select proname from pg_proc where pronamespace = 'public'::regnamespace and proname = 'fz_is_active_member';

-- (b) none of the new objects exists yet: expect 0 rows
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_budget_to_json', 'fz_budget_payload', 'fz_list_budgets', 'fz_create_budget', 'fz_update_budget',
                  'fz_delete_budget', 'fz_reorder_budgets', 'fz_budget_config_to_json', 'fz_get_budget_config',
                  'fz_upsert_budget_config');

-- (c) no policy yet on the two tables: expect 0 rows
select tablename, policyname from pg_policies where tablename in ('finanzapp_budgets', 'finanzapp_budget_configs');

-- (d) every column the grants name must exist (a missing one would abort the migration): expect 17 and 13 rows
select table_name, count(*) from information_schema.columns
where table_schema = 'public'
  and ((table_name = 'finanzapp_budgets' and column_name in ('id', 'user_id', 'household_id', 'category', 'amount',
         'period', 'type', 'target_amount', 'target_date', 'icon', 'color', 'is_archived', 'months', 'is_recurrent',
         'monthly_quota', 'display_order', 'created_at'))
    or (table_name = 'finanzapp_budget_configs' and column_name in ('id', 'household_id', 'user_id', 'income_a',
         'income_b', 'personal_income', 'pct_expense', 'pct_savings', 'pct_investment', 'split_method',
         'custom_split_a', 'custom_split_b', 'updated_at')))
group by 1 order by 1;

-- (e) the config upsert uses ON CONFLICT ON CONSTRAINT: both unique constraints must exist by name: expect 2 rows
select conname from pg_constraint
where conrelid = 'public.finanzapp_budget_configs'::regclass and conname in ('unique_user_config', 'unique_household_config');

-- (f) config rows that carry BOTH a household and a user (Go kept the client user_id on household rows): info, expect 0.
--     If > 0 the personal lookup (household_id is null) will not see those rows; tell the agent before applying.
select count(*) from public.finanzapp_budget_configs where household_id is not null and user_id is not null;

-- (g) household budgets of households that are not active (their creator loses edit access, delta 1): info
select h.status, count(*) from public.finanzapp_budgets b join public.finanzapp_households h on h.id = b.household_id
where h.status <> 'active' group by 1;

-- (h) rows the new validation would refuse to re-save (period/type outside the CHECK sets): info, expect 0
select count(*) from public.finanzapp_budgets
where period is null or period not in ('monthly', 'yearly') or type is null or type not in ('expense', 'saving', 'investment');

-- (i) nobody is holding locks on the two tables: expect 0
select count(*) from pg_locks l join pg_class c on c.oid = l.relation
where c.relname in ('finanzapp_budgets', 'finanzapp_budget_configs') and not l.granted;
```

3. Apply the three files in order (Supabase MCP `execute_sql` / SQL Editor, one file at a time). If a statement times out, check the catalog before retrying (it is idempotent).
4. Verification (read-only):

```sql
-- the 7 callable functions: secdef t, search_path "", anon false, authenticated true. The 3 internal helpers: secdef f, auth_exec false.
select proname, prosecdef, proconfig, has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('fz_budget_to_json', 'fz_budget_payload', 'fz_list_budgets', 'fz_create_budget', 'fz_update_budget',
                  'fz_delete_budget', 'fz_reorder_budgets', 'fz_budget_config_to_json', 'fz_get_budget_config',
                  'fz_upsert_budget_config')
order by proname;

-- total fz_ functions: expect 36 (26 before C4.a + 10); no PUBLIC execute on any fz_ function: expect 0
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';
select count(*) from pg_proc p
cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%' and a.grantee = 0;

-- policies: expect 2 rows (fz_budget_configs_select, fz_budgets_select; cmd SELECT, roles {authenticated})
select tablename, policyname, cmd, roles from pg_policies where tablename in ('finanzapp_budgets', 'finanzapp_budget_configs');

-- column grants: authenticated SELECT x17 on budgets and x13 on configs; no INSERT/UPDATE rows; nothing for anon
select table_name, grantee, privilege_type, count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name in ('finanzapp_budgets', 'finanzapp_budget_configs')
  and grantee in ('anon', 'authenticated')
group by 1, 2, 3 order by 1, 2, 3;

-- still no table-level grants on any finanzapp table: expect 0
select count(*) from information_schema.role_table_grants
where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');

-- every finanzapp table still has RLS on: expect 0
select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
  and c.relname like 'finanzapp\_%' and not c.relrowsecurity;

-- every SECURITY DEFINER fz_ function pins search_path to empty: expect 0
select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
  and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false);

-- row counts unchanged (compare with the pre-apply numbers)
select (select count(*) from public.finanzapp_budgets) as budgets, (select count(*) from public.finanzapp_budget_configs) as configs;

-- optional read-only functional check as a real user (replace the uuid with your auth user id; rolls back)
begin;
select set_config('request.jwt.claims', '{"sub":"<your-user-uuid>","role":"authenticated"}', true);
set local role authenticated;
select jsonb_array_length(public.fz_list_budgets());                -- expect = your active personal budgets
select public.fz_get_budget_config('personal');                    -- your config, or NULL
select count(*) from public.finanzapp_budgets;                      -- own personal + household budgets visible to you
rollback;
```

5. Go keeps working (it uses the postgres pooler role and bypasses RLS; no table definition or trigger changed): with the existing app build list, create, edit, reorder and delete a budget and open the planning screen.
6. C4.d smoke (after C4.b ships a build with `FZ_DS_BUDGETS=supabase`): create personal and household budgets, edit, delete a budget with movements, reorder personal and household budgets, reorder from two devices/emulators to see the stale-conflict message, save and reload the waterfall configuration (percentages that do not sum to 100 must be refused).

## fz_vault and fz_assets (20250101000039, 20250101000040, C5.a) - local only until C5.c

Local only. Ports `vault_service.go` / `vault_handler.go` and `asset_service.go` / `asset_handler.go`. Both tables already have RLS on and no grants (027); these migrations add ONE SELECT policy and column-level SELECT grants each, plus SECURITY DEFINER RPCs (`search_path = ''`, identity only from `auth.uid()`, EXECUTE `authenticated` only). The client has NO direct INSERT/UPDATE/DELETE on either table (the accounts pattern).

| Object | Kind | Go source |
|---|---|---|
| `fz_vault_days_until_cutoff(timestamptz, int[])` | pure IMMUTABLE helper (INVOKER) | `GetVaultDebtSummary` cutoff loop, array order kept |
| `fz_create_vault_item(account, title, data text, is_card)` | RPC, returns the Go item JSON (`data` as a STRING) | `CreateVaultItem` |
| `fz_update_vault_item(item, title, data text, is_card)` | RPC, returns the item JSON | `UpdateVaultItem` |
| `fz_delete_vault_item(item)` | RPC, `FZ412` when the card has movements | `DeleteVaultItem` |
| `fz_archive_vault_item(item)` | RPC | `ArchiveVaultItem` |
| `fz_settle_vault_card(item)` -> numeric | RPC, idempotent (0 on the second call) | `SettleVaultCardDebt` |
| `fz_vault_debt_summary(account)` -> jsonb array | RPC | `GetVaultDebtSummary` |
| `fz_create_asset(name, value, type, is_taxable)`, `fz_update_asset(id, ...)`, `fz_delete_asset(id)` | RPCs | `CreateAsset`, `UpdateAsset`, `DeleteAsset` |
| policy `fz_vault_select_own` (live items of accounts you own), `fz_assets_select_own` (`user_id = auth.uid()`) | SELECT, `authenticated` | `GetVaultItems`, `GetAssets` |

### Decisions to know

- Writes are RPC-only (design D5 listed direct INSERT/UPDATE for vault and CRUD for assets). Reason: vault payloads are secret, `finanzapp_assets.id` has no default, and the value rule must run first. Reads stay direct (RLS is the ceiling; the client still filters `account_id` and `deleted_at is null`).
- Missing, foreign and archived items are indistinguishable (`FZ403`), like Go's `ErrVaultItemForbidden`: the existence of a card or of its movements never leaks to another user (a foreign card with movements answers `FZ403`, not `FZ412`).
- Delete is race-safe without SERIALIZABLE: it locks the card row `FOR UPDATE`, then checks movements. A movement insert takes `FOR KEY SHARE` on the card through the `vault_card_id` foreign key, which conflicts with that lock. So either the delete sees the committed movement (`FZ412`) or the insert fails on the foreign key after the delete committed (`23503`): history is never destroyed. Settle takes the same lock, so two settles serialize and the second returns 0.
- Debt = SUM(card purchases: `type='expense' and paid_with_credit_card`) minus SUM(payments: `type='expense' and category='Pago Tarjeta' and not paid_with_credit_card`), keyed by `vault_card_id`, clamped at 0; month debt adds `date >= start of the Bogota month`. This is exactly what `fz_pay_credit_card` writes (pgTAP: debt 500k, pay 200k -> 300k, settle returns 300k, then 0). A card counts as credit only when its JSON `data.card_type` is the string `credit` (not the `card_type` column), `is_card` is true and it is not archived.
- Settle writes ONE forgiveness row: account = the card owner account, `Pago Tarjeta`, description `Saldo de deuda (perdón)`, date now, `paid_with_credit_card=false`, `exclude_from_balance=true` (no cash moved). The response is the numeric amount (Go answered `{"settled_amount": x}`).
- Go parity quirks kept on purpose: `fz_update_asset` / `fz_delete_asset` are silent no-ops on a missing or foreign id (update returns `null`); empty name/type are accepted; `cutoff_days` keep their stored order, so the "next cutoff" is the first element greater than today in array order (else days left in the month + the first element); installments `3.9` truncates to 3; a negative or already-settled debt settles as 0.

### Intentional deltas vs the Go API - ACCEPTED by the user on 2026-10-13 (C5.c may proceed)

1. **Archived cards can no longer be deleted by id.** Go's `DeleteVaultItem` ownership check (account join) ignored `deleted_at`, so the owner could hard-delete an archived card that had no movements. Now an archived card is `FZ403` for delete, update, settle and archive (same as Go's update/settle/archive). Effect: an archived card without movements stays in the table (invisible to the client) instead of being removable. Note: ownership itself was already checked in Go for every operation (delete and archive by owner account); the only gap closed is `deleted_at`.
2. **Reading the vault of an account that is not yours returns an empty list** (Go: 403), because the read is a direct RLS-filtered SELECT. The debt summary RPC still answers `FZ403` for a foreign or missing account. The UI never requests foreign accounts.
3. **Input validation is explicit.** Invalid JSON / empty `data` or a null title on a vault item, and for assets a null name/type/value, a name over 255 chars, a type over 50, NaN or a value outside numeric(15,2), now raise `FZ400` (Go: unmapped 500 from the database). Asset `value < 0` was already a 400 in Go.
4. **Debt summary shape:** an account without credit cards returns `[]` (Go: JSON `null`) and a card without cutoff days returns `cutoff_days: []` (Go: `null`). The Dart consumer already tolerates both.
5. **Response shapes:** `fz_settle_vault_card` returns a bare number; vault create/update return the item with `data` as a JSON string (Go parity) but JSON-normalized (key order/spaces may differ); `fz_create_asset` returns the real stored row (Go echoed a zero `created_at`).

### Hints for C5.b (Dart Supabase repositories)

- `getVaultItems(accountId)`: direct `from('finanzapp_account_vault').select('id, account_id, title, data:data::text, is_card, card_type, created_at, updated_at').eq('account_id', id).is_('deleted_at', null).order('created_at', ascending: false)`. PostgREST returns `data` as an OBJECT unless cast: the cast above (or `jsonEncode`) is needed because `VaultItem.fromJson` expects a String.
- `createVaultItem` = `rpc('fz_create_vault_item', params: {'p_account_id', 'p_title', 'p_data', 'p_is_card'})`; `updateVaultItem(accountId, itemId, ...)` = `rpc('fz_update_vault_item', params: {'p_item_id', 'p_title', 'p_data', 'p_is_card'})` (`accountId` is not needed); `deleteVaultItem` = `rpc('fz_delete_vault_item', params: {'p_item_id'})` (`FZ412` -> `HasMovementsFailure` through `mapPostgrestError`, which makes `vault_screen.dart` offer settle + archive); `archiveCard` = `rpc('fz_archive_vault_item', params: {'p_item_id'})`; `settleCardDebt` = `rpc('fz_settle_vault_card', params: {'p_item_id'})` -> number; `getVaultDebtSummary` = `rpc('fz_vault_debt_summary', params: {'p_account_id'})` -> list of maps with `vault_card_id, card_title, total_debt, month_debt, cutoff_days, days_until_cutoff, installments`.
- Assets: `getAssets()` = direct `from('finanzapp_assets').select().eq('user_id', uid).order('created_at', ascending: false)` (explicit owner filter, RLS is only the ceiling); `createAsset` = `rpc('fz_create_asset', params: {'p_name', 'p_value', 'p_type', 'p_is_taxable'})`; `updateAsset(id, ...)` = `rpc('fz_update_asset', params: {'p_id', 'p_name', 'p_value', 'p_type', 'p_is_taxable'})`; `deleteAsset` = `rpc('fz_delete_asset', params: {'p_id'})`.
- Flags: `FZ_DS_VAULT` and `FZ_DS_ASSETS` are independent; both stay `http` until C5.e.

### C5.b - Supabase vault and asset repositories (done locally, defaults still `http`)

- `SupabaseVaultRepository` (`lib/features/accounts/data/supabase_vault_repository.dart`, `--dart-define=FZ_DS_VAULT=supabase`) and `SupabaseAssetRepository` (`lib/features/assets/data/supabase_asset_repository.dart`, `--dart-define=FZ_DS_ASSETS=supabase`) satisfy the unchanged `VaultRepository` / `AssetRepository` interfaces; presentation does not change. Every call goes through `supabaseCall` (session retry + `mapPostgrestError`).
- Vault list = direct select with the `data:data::text` cast (the jsonb column would arrive as an object, `VaultItem` keeps a JSON string), filters `account_id`, `deleted_at is null` and the session owner (inner join on the account), newest first. Writes only through `fz_create_vault_item`, `fz_update_vault_item` (the account id is not sent), `fz_delete_vault_item`, `fz_archive_vault_item`, `fz_settle_vault_card`; debt through `fz_vault_debt_summary`.
- `FZ412` becomes `HasMovementsFailure` (mapper), so `vault_screen.dart` keeps offering settle + archive. `settleCardDebt` adapts the RPC's bare number to the interface's `double` (a null result is 0; the second call returns 0).
- Assets: list = direct select filtered by `user_id`; create/update/delete through the RPCs; update/delete of a missing or foreign id stay silent no-ops (Go parity, accepted).
- Tests: transport twins `test/features/accounts/supabase_vault_repository_test.dart` and `test/features/assets/supabase_asset_repository_test.dart` (RPC names, argument shapes, select columns and filters, the `data` cast, FZ400/FZ401/FZ403/FZ404/FZ412, offline, timeout, SQL text never leaked); shared contracts `test/contract/{vault,asset}_contract_test.dart` run the Http and Supabase drivers (delete with movements, idempotent settle, silent no-op on unknown asset ids); live suite `test_live/vault_asset_live_test.dart` (13 tests against the local stack, no privileged SQL: create/list/update, validation, two-user isolation and IDOR, delete with and without movements, settle then archive, archived card refused, double settle 300000 then 0, debt summary 500k - 200k = 300k consistent with the transaction RPCs, asset CRUD and bounds, anon denied).
- Next: C5.c (user applies 039 and 040 in prod), C5.d smoke with `FZ_DS_VAULT=supabase FZ_DS_ASSETS=supabase`, C5.e flip.

### Verified locally

`supabase db reset` OK; `supabase test db`: 15 files, 1098 tests pass (baseline before C5.a: 13 files, 867). New files: `13_vault.test.sql` (162), `14_assets.test.sql` (69). RED observed first for both (missing functions/policies). Each migration: apply, re-apply, down, down again, re-apply; chain down 040 -> 039 (0 vault/asset functions, policies and grants left) then up 039 -> 040; suite green afterwards. Real two-session concurrency check against the local database (pgTAP is single-session): (1) settle holds the card lock 3 s, a delete started 1 s later BLOCKED and then failed with `FZ412` (the forgiveness row), card and rows intact; (2) two concurrent settles of a 700 debt: first returned 700.00, second returned 0, exactly one forgiveness row; (3) delete holds the lock while a charge to the same card is attempted: the charge failed on the foreign key after the delete committed, card gone, no orphan movement; (4) a charge in an open transaction first, then a delete: the delete BLOCKED and then failed with `FZ412`, card and charge intact.

Down files: `supabase/rollback/20250101000039_fz_vault.down.sql`, `20250101000040_fz_assets.down.sql` (drop RPCs/helper, policy and column grants; vault rows, archive flags, forgiveness transactions and assets are data and untouched).

### Production apply (C5.c) - user runs, NOT applied by the agent

Files, in this order (each idempotent, `lock_timeout = 5s`): `supabase/migrations/20250101000039_fz_vault.sql`, `20250101000040_fz_assets.sql`. Prerequisites already in production: 029 (`fz_owns_account`, `fz_owns_vault_item`), 031 (`fz_bogota_month_start`), 033/034 (transactions and `fz_pay_credit_card`).

0. The intentional deltas above (1 to 5) were ACCEPTED by the user on 2026-10-13; nothing else blocks the apply.
1. Backup first (T0.7 procedure, new dated folder, `finanzapp_tables.dump` + schema). The migrations only add grants/policies on `finanzapp_account_vault` and `finanzapp_assets` and new `fz_*` functions; no data changes.
2. Pre-checks (all read-only):

```sql
-- (a) prerequisites exist: expect 3 rows
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_owns_account', 'fz_owns_vault_item', 'fz_bogota_month_start');

-- (b) none of the new objects exists yet: expect 0 rows
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_vault_days_until_cutoff', 'fz_create_vault_item', 'fz_update_vault_item', 'fz_delete_vault_item',
                  'fz_archive_vault_item', 'fz_settle_vault_card', 'fz_vault_debt_summary',
                  'fz_create_asset', 'fz_update_asset', 'fz_delete_asset');

-- (c) no policy yet on the two tables: expect 0 rows
select tablename, policyname from pg_policies where tablename in ('finanzapp_account_vault', 'finanzapp_assets');

-- (d) every column the grants name must exist (a missing one would abort the migration): expect 9 and 8
select table_name, count(*) from information_schema.columns
where table_schema = 'public'
  and ((table_name = 'finanzapp_account_vault' and column_name in ('id', 'account_id', 'title', 'data', 'is_card',
         'card_type', 'created_at', 'updated_at', 'deleted_at'))
    or (table_name = 'finanzapp_assets' and column_name in ('id', 'user_id', 'name', 'value', 'type', 'is_taxable',
         'created_at', 'updated_at')))
group by 1 order by 1;

-- (e) data shape, info only: vault rows, archived rows, and archived rows WITHOUT movements (delta 1: these stay
--     undeletable from the client). The 'data' column type must be jsonb.
select count(*) as vault_rows, count(*) filter (where deleted_at is not null) as archived,
       count(*) filter (where deleted_at is not null
         and not exists (select 1 from public.finanzapp_transactions t where t.vault_card_id = v.id)) as archived_without_movements,
       count(*) filter (where jsonb_typeof(data) <> 'object') as data_not_object
from public.finanzapp_account_vault v;
select data_type from information_schema.columns where table_name = 'finanzapp_account_vault' and column_name = 'data';

-- (f) assets that the new bounds would refuse to re-save: expect 0 (info)
select count(*) from public.finanzapp_assets where value < 0 or char_length(name) > 255 or char_length(type) > 50;

-- (g) baseline numbers to compare AFTER the apply: derived debt per live credit card exactly as Go computes it
select v.id, v.title,
       greatest(coalesce(sum(t.amount) filter (where t.type = 'expense' and t.paid_with_credit_card = true), 0)
              - coalesce(sum(t.amount) filter (where t.type = 'expense' and t.category = 'Pago Tarjeta' and t.paid_with_credit_card = false), 0), 0) as total_debt
from public.finanzapp_account_vault v left join public.finanzapp_transactions t on t.vault_card_id = v.id
where v.deleted_at is null and v.is_card and jsonb_typeof(v.data) = 'object' and v.data ->> 'card_type' = 'credit'
group by v.id, v.title order by v.title;
select (select count(*) from public.finanzapp_account_vault) as vault, (select count(*) from public.finanzapp_assets) as assets;

-- (h) nobody is holding locks on the two tables: expect 0
select count(*) from pg_locks l join pg_class c on c.oid = l.relation
where c.relname in ('finanzapp_account_vault', 'finanzapp_assets') and not l.granted;
```

3. Apply the two files in order (Supabase MCP `execute_sql` / SQL Editor, one file at a time). If a statement times out, check the catalog before retrying (it is idempotent).
4. Verification (read-only):

```sql
-- the 10 new functions: secdef t (helper f), search_path "" (helper too), anon false, authenticated true
select proname, prosecdef, proconfig, has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('fz_vault_days_until_cutoff', 'fz_create_vault_item', 'fz_update_vault_item', 'fz_delete_vault_item',
                  'fz_archive_vault_item', 'fz_settle_vault_card', 'fz_vault_debt_summary',
                  'fz_create_asset', 'fz_update_asset', 'fz_delete_asset')
order by proname;

-- total fz_ functions: expect 46 (36 before C5.a + 10); no PUBLIC execute on any fz_ function: expect 0
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';
select count(*) from pg_proc p
cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%' and a.grantee = 0;

-- policies: expect 2 rows (fz_vault_select_own, fz_assets_select_own; cmd SELECT, roles {authenticated})
select tablename, policyname, cmd, roles from pg_policies where tablename in ('finanzapp_account_vault', 'finanzapp_assets');

-- column grants: authenticated SELECT x9 on vault and x8 on assets; no INSERT/UPDATE rows; nothing for anon
select table_name, grantee, privilege_type, count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name in ('finanzapp_account_vault', 'finanzapp_assets')
  and grantee in ('anon', 'authenticated')
group by 1, 2, 3 order by 1, 2, 3;

-- still no table-level grants on any finanzapp table: expect 0
select count(*) from information_schema.role_table_grants
where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');

-- every finanzapp table still has RLS on: expect 0
select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
  and c.relname like 'finanzapp\_%' and not c.relrowsecurity;

-- every SECURITY DEFINER fz_ function pins search_path to empty: expect 0
select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
  and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false);

-- row counts unchanged (compare with the pre-apply numbers (g))
select (select count(*) from public.finanzapp_account_vault) as vault, (select count(*) from public.finanzapp_assets) as assets;

-- optional read-only functional check as a real user (replace both uuids; rolls back). Debt must equal pre-check (g).
begin;
select set_config('request.jwt.claims', '{"sub":"<your-user-uuid>","role":"authenticated"}', true);
set local role authenticated;
select public.fz_vault_debt_summary('<one-of-your-account-uuids-with-cards>');   -- total_debt per card = pre-check (g)
select count(*) from public.finanzapp_account_vault;                              -- your live items only
select count(*) from public.finanzapp_assets;                                     -- your assets only
rollback;
```

5. Go keeps working (postgres pooler role bypasses RLS; no table definition or trigger changed): with the existing app build open the vault, add and edit an item, view the debt summary and the assets list.
6. C5.d smoke (after C5.b ships a build with `FZ_DS_VAULT=supabase FZ_DS_ASSETS=supabase`): add and edit a card and a secure item; open the vault debt view and compare with the Go build; delete a card WITHOUT movements; delete a card WITH movements (the settle-and-archive offer must appear), settle (debt goes to 0, cash balances unchanged), archive (card disappears, its movements stay); settle twice (second does nothing); create, edit and delete an asset and a negative-value attempt (must be refused).

## fz_legacy_search_path and fz_recurring_payments (20250101000041, 20250101000042, C6.a) - local only until C6.c

Local only. Ports `automation_service.go` / `automation_handler.go` and wraps the legacy SQL function `execute_recurring_payment` (migrations 008/019). `finanzapp_recurring_payments` already has RLS on and no grants (027); 042 adds ONE SELECT policy, column-level SELECT grants and SECURITY DEFINER RPCs (`search_path = ''`, identity only from `auth.uid()`, EXECUTE `authenticated` only). The client has NO direct INSERT/UPDATE/DELETE on the table (the accounts/vault pattern, chosen over direct writes with WITH CHECK: the same checks run inside the RPCs and the create/update checks need cross-table lookups).

| Object | Kind | Go source |
|---|---|---|
| `execute_recurring_payment(uuid)` + `search_path = public, extensions, pg_temp` (041) | legacy function, metadata only, body byte-identical (md5 pinned in pgTAP 15), still SECURITY INVOKER and still not executable by clients | `ExecutePayment` |
| `fz_pending_recurring_payments()` -> jsonb array | RPC, STABLE DEFINER | `GetPendingPayments` |
| `fz_execute_recurring_payment(id)` -> uuid (new transaction id) | RPC wrapper around the legacy function | `ExecutePayment` |
| `fz_create_recurring_payment(p jsonb)`, `fz_update_recurring_payment(id, p jsonb)` -> jsonb (Go JSON shape) | RPCs | `CreateRecurringPayment`, `UpdateRecurringPayment` |
| `fz_delete_recurring_payment(id)` | RPC | `DeleteRecurringPayment` |
| `fz_recurring_payment_to_json(row)`, `fz_recurring_payment_input(p jsonb, for_update bool)` | internal helpers, no client EXECUTE | - |
| policy `fz_recurring_payments_select_own` (`user_id = auth.uid()`), 16 column SELECT grants | SELECT, `authenticated` | `GetAllPayments` (a plain select ordered by `next_execution_date`) |

### Decisions to know

- Why 041 exists: `execute_recurring_payment` uses unqualified table names and `uuid_generate_v4()` (schema `extensions` on Supabase). Called from a DEFINER RPC with `search_path = ''` it failed with `relation "finanzapp_recurring_payments" does not exist` (RED observed in pgTAP 15). The pin includes `extensions`: pinning only `public, pg_temp` would have broken the household branch (period creation) for BOTH Go and the RPC. The Go API resolves the same objects as before (its default path is `"$user", public, extensions`). `calculate_tax_status` (C7) and `sync_household_snapshot` (C9) are deliberately left to their phases.
- The wrapper locks the payment row first (`FOR UPDATE`), so two concurrent executions serialize: the second re-reads the advanced next date and gets `FZ409` (checked with two real sessions, below). It then checks, in order: owned (else `FZ403`), active (else `FZ409`), due on the Bogota day (else `FZ409` with the next date in the message), account still owned (`FZ403`), household still an active membership (`FZ403`), budget still accessible (`FZ403`). For household payments it find-or-creates the period of the DUE month race-safely (`fz_tx_period_for`, `FZ423` if settled/locked, before anything is written) and finally calls the unchanged legacy function. Everything is one RPC call = one transaction: any failure (including the period trigger) leaves no transaction, no balance change and no next-date change.
- Everything the legacy function does is kept: one `expense` transaction, category replaced by the linked budget's category, description `Pago Automático` when null, dated on the DUE date (migration 019), budget and household linked, balance debited by the existing trigger, next date + 1 month / 1 week / 1 year with plain Postgres interval arithmetic. Month ends therefore drift exactly like Go: Jan 31 -> Feb 28 -> Mar 28; Jan 31 2024 -> Feb 29 2024; Feb 29 2024 yearly -> Feb 28 2025. A payment overdue by several periods advances ONE step per execution and stays pending until caught up.
- Create ignores `id`, `user_id`, `created_at`, `last_executed_at` and the sent `next_date` (next date starts at `start_date`), forces `is_active = true`, defaults the context to `personal`. Update is a full replace like Go (`next_date` and `is_active` come from the payload). Dates: an RFC 3339 instant becomes its UTC calendar date (what Go's `time.Time` -> DATE conversion did); a bare `YYYY-MM-DD` is also accepted. Amounts are rounded to 2 decimals (Dart doubles carry float noise) and must be > 0 and < 10^13.
- Responses keep the Go JSON keys (`next_date`, RFC 3339 midnight-UTC dates, `amount` as a number). For the "all payments" list use a direct select with an alias: `select('*, next_date:next_execution_date')` (or map the column) ordered by `next_execution_date` ascending.

### DECIDED by the user on 2026-10-13 (product semantics found while porting; the implemented default is Go parity)

1. **Transaction date of an executed payment lands on the previous Bogota day.** The legacy function casts the due `DATE` to `timestamptz` using the session TimeZone, which is UTC on Supabase, so a payment due 2026-06-01 creates a transaction at `2026-06-01 00:00:00+00` = 2026-05-31 19:00 in Bogota. Any Bogota-based view (budget history, monthly summary, tax) therefore files a payment due on the 1st under the previous month, while the household period (taken from the DATE) is the due month. This is the behavior Go has had since migration 019, and the RPC reproduces it exactly (the wrapper pins `TimeZone = UTC` so it is also independent of the caller's session; pgTAP proves it). Changing it means a new migration that dates the transaction at Bogota midnight (`2026-06-01 05:00:00+00`); that also changes what existing Go-generated rows look like next to new ones. NOT done. **DECISION 2026-10-13: KEEP EXACT PARITY with how the app behaved before** (no SQL change; the wrapper keeps pinning `TimeZone = UTC`).
2. **Pending and "is it due" use the Bogota day; Go used the database session day (UTC).** Between 19:00 and 24:00 Bogota the UTC date is already tomorrow, so Go showed (and allowed executing) payments due tomorrow during that window. Now they appear at 00:00 Bogota. This follows spec RPC-14 and the task; it is listed below as delta 4. **DECISION 2026-10-13: ACCEPTED** (pending and "is it due" use the Bogota day).

### Intentional deltas vs the Go API - all six ACCEPTED/kept by the user on 2026-10-13 (C6.c may proceed)

1. **References are authorized** (Go checked none): create/update require the account to be the caller's (`FZ404`), the household to be an ACTIVE membership (`FZ403`; also for a personal payment that carries a household_id) and the budget to be the caller's personal budget or one of an active household (`FZ403`). In Go any user could create a payment on another user's account and then execute it, charging that account (IDOR).
2. **Execute re-verifies those references at run time.** A payment created through Go before the cutover that points at a foreign account, budget or non-active household can no longer be executed (`FZ403`); it can still be edited or deleted. The pre-check (f) below counts such rows in prod (expected 0).
3. **Error model.** Missing, foreign or not-owned payment => `FZ403` on execute, update and delete (Go: 500 "payment not found or unauthorized"; spec: forbidden; one code so ids cannot be probed). Not due and inactive => `FZ409` (Go: 500 with an English message; the not-due outcome is therefore the same: an error, nothing written). Validation => `FZ400` with Spanish messages: missing/invalid amount (<= 0 after rounding), frequency outside monthly/weekly/yearly, missing category, missing/invalid `start_date` (and `next_date` on update), unknown context, household context without `household_id`. Go ran no validation (a bad amount only failed at execution with a check violation; a bad frequency was a 500 from the database; only create required household_id).
4. **Pending on the Bogota day** (decision 2 above) and ordered by next date, then creation time (Go: unordered).
5. **Update normalizes an empty context to `personal`** (Go stored an empty string that then failed at execution) and now requires `household_id` for the household context (Go only checked on create).
6. **Response shapes.** Execute returns the id of the created transaction (Go: empty 200). Delete of a missing id is `FZ403` (Go: 500). Create/update return the stored row in the Go JSON shape (`is_active`/`is_auto_confirm` null coerced to false).

### Hints for C6.b (Dart `SupabaseAutomationRepository`, interface `AutomationRepository`)

- `getPendingPayments()` = `rpc('fz_pending_recurring_payments')` -> list of maps in the Go shape (`RecurringPayment.fromJson` works unchanged).
- `getAllPayments()` = `from('finanzapp_recurring_payments').select('*, next_date:next_execution_date').eq('user_id', uid).order('next_execution_date', ascending: true)`; dates arrive as `YYYY-MM-DD`, which `DateTime.parse` accepts; `description` may be null (`fromJson` already defaults to '').
- `executePayment(id)` = `rpc('fz_execute_recurring_payment', params: {'p_id': id})`; `createPayment(p)` = `rpc('fz_create_recurring_payment', params: {'p': p.toJson()})`; `updatePayment(p)` = `rpc('fz_update_recurring_payment', params: {'p_id': p.id, 'p': p.toJson()})` (the existing `toJson` already sends the exact keys, dates as UTC ISO strings); `deletePayment(id)` = `rpc('fz_delete_recurring_payment', params: {'p_id': id})`.
- Failures through `mapPostgrestError`: `FZ403` -> Forbidden, `FZ409` -> Conflict (not due, inactive), `FZ400` -> Validation, `FZ404` -> NotFound (account), `FZ423` -> PeriodClosed (household payment due in a settled month). Flag: `FZ_DS_AUTOMATION` stays `http` until C6.e.

### C6.b - Supabase automation repository (done locally, default stays `http`)

- `SupabaseAutomationRepository` (`lib/features/automation/data/supabase_automation_repository.dart`, `--dart-define=FZ_DS_AUTOMATION=supabase`) satisfies the unchanged `AutomationRepository` interface; presentation and the invalidation flow after execute do not change. Every call goes through `supabaseCall` (session retry + `mapPostgrestError`).
- Pending = `fz_pending_recurring_payments` (Go JSON shape). All payments = direct select of 13 explicit columns (`next_date:next_execution_date` alias), filtered by the session user and ordered by `next_execution_date` ascending. Plain `YYYY-MM-DD` dates are pinned to UTC midnight (the Go JSON gave RFC 3339 midnight UTC) and null flags read as false, so both implementations return the same instants. Create, update, delete and execute go through the `fz_*` RPCs; `fz_execute_recurring_payment` returns the new transaction id, which the repository ignores (the interface returns `void`).
- Failures: `FZ409` (not due, inactive) is `ConflictFailure`, `FZ403` (foreign or missing id) `ForbiddenFailure`, `FZ423` (household period settled) `PeriodClosedFailure`, `FZ400` `ValidationFailure`, `FZ404` (foreign account on create/update) `NotFoundFailure`, offline/timeout `NetworkFailure`.
- Tests: transport twins `test/features/automation/supabase_automation_repository_test.dart` (RPC names, argument shapes, UTC dates with `Z`, select columns and owner filter, error mapping, offline, timeout, SQL text never leaked, provider flag); shared contract `test/contract/automation_contract_test.dart` runs the Http and Supabase drivers; live suite `test_live/automation_live_test.dart` (11 tests against the local stack, no privileged SQL: create/list/update/delete, ordering, pending boundary at the Bogota day, execute creates exactly one transaction and debits once with the next date advanced, weekly step, not-due refused with nothing written, inactive refused, double execution refused, validation, two-user isolation/IDOR on list/update/delete/execute/create, anon denied).
- Next: C6.c (user applies 041 and 042 in prod), C6.d smoke with `FZ_DS_AUTOMATION=supabase`, C6.e flip.

### Verified locally

`supabase db reset` OK; `supabase test db`: 17 files, 1239 tests pass (baseline before C6.a: 15 files, 1098). New files: `15_legacy_search_path.test.sql` (12), `16_recurring_payments.test.sql` (129). RED observed first for both (15: `relation "finanzapp_recurring_payments" does not exist` from a definer context, pin missing; 16: all RPC/policy/grant assertions failing against missing objects). Mutation checks on the GREEN suite (removing the account re-check, the TimeZone pin) failed the expected assertions. Each migration: apply, re-apply, down, down again, re-apply; chain down 042 -> 041 (0 recurring functions/policy, pin removed) then up 041 -> 042; suite green afterwards. Real two-session concurrency check (pgTAP is single-session): session 1 executes a payment due today and holds the transaction open 3 s; session 2 started 1 s later BLOCKED on the row lock, then failed with `FZ409` "El pago aún no vence. Próxima ejecución: <+1 month>"; exactly one transaction, balance debited once.

Down files: `supabase/rollback/20250101000042_fz_recurring_payments.down.sql` (run first), `20250101000041_fz_legacy_search_path.down.sql` (payment rows and generated transactions are data and untouched).

### Production apply (C6.c) - user runs, NOT applied by the agent

Files, in this order (each idempotent, `lock_timeout = 5s`): `supabase/migrations/20250101000041_fz_legacy_search_path.sql`, `20250101000042_fz_recurring_payments.sql`. Prerequisites already in production: 029 (`fz_owns_account`, `fz_is_active_member`), 033 (`fz_tx_period_for`, FZ423), 028.

0. The intentional deltas above (1 to 6) and the two decisions were ACCEPTED/decided by the user on 2026-10-13 (parity for the execution date, Bogota day for pending). C6.c may proceed once the user authorizes the apply.
1. Backup first (T0.7 procedure, new dated folder, `finanzapp_tables.dump` + schema). 041 is metadata on one function; 042 adds a policy, grants and functions; no data changes.
2. Pre-checks (all read-only):

```sql
-- (a) prerequisites exist: expect 3 rows
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_owns_account', 'fz_is_active_member', 'fz_tx_period_for');

-- (b) none of the new objects exists yet: expect 0 rows; and the legacy function is not pinned yet (proconfig null)
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_pending_recurring_payments', 'fz_execute_recurring_payment', 'fz_create_recurring_payment',
                  'fz_update_recurring_payment', 'fz_delete_recurring_payment', 'fz_recurring_payment_to_json',
                  'fz_recurring_payment_input');
select proname, prosecdef, proconfig, md5(prosrc) as body_md5 from pg_proc
where proname = 'execute_recurring_payment';   -- 1 row; local replay body_md5 = 79e661bababe71b01b078bc255386703 (info: a different md5 means whitespace/drift, STOP only if the logic differs)

-- (c) uuid_generate_v4 lives in the schema the pin names: expect exactly one row, schema 'extensions'
--     (if it is another schema, STOP: the pin in 041 must list that schema instead)
select n.nspname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.proname = 'uuid_generate_v4';

-- (d) no policy yet and no client grants on the table: expect 0 and 0
select count(*) from pg_policies where tablename = 'finanzapp_recurring_payments';
select count(*) from information_schema.column_privileges
where table_name = 'finanzapp_recurring_payments' and grantee in ('anon', 'authenticated');

-- (e) every column the grants name must exist (a missing one would abort 042): expect 16
select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'finanzapp_recurring_payments'
  and column_name in ('id', 'user_id', 'account_id', 'category', 'description', 'amount', 'frequency', 'start_date',
                      'next_execution_date', 'last_executed_at', 'is_auto_confirm', 'is_active', 'created_at',
                      'context', 'household_id', 'budget_id');

-- (f) BASELINE of pending/active payments (record this output). pending_session_day is what Go shows today,
--     pending_bogota_day what the RPC will show; they differ only between 19:00 and 24:00 Bogota.
select count(*) as total,
       count(*) filter (where is_active) as active,
       count(*) filter (where is_active and next_execution_date <= (now() at time zone 'America/Bogota')::date) as pending_bogota_day,
       count(*) filter (where is_active and next_execution_date <= current_date) as pending_session_day,
       count(*) filter (where frequency = 'monthly') as monthly,
       count(*) filter (where context = 'household') as household
from public.finanzapp_recurring_payments;
show timezone;   -- expect UTC (executed payments are dated at midnight UTC of the due date, decision 1)
select user_id, count(*) as payments, count(*) filter (where is_active) as active from public.finanzapp_recurring_payments group by 1 order by 1;

-- (g) rows the new authorization would refuse to EXECUTE (delta 2): expect 0 in each (info; they stay editable/deletable)
select count(*) as foreign_account from public.finanzapp_recurring_payments r
left join public.finanzapp_accounts a on a.id = r.account_id where a.user_id is distinct from r.user_id;
select count(*) as unreachable_budget from public.finanzapp_recurring_payments r
where r.budget_id is not null and not exists (
  select 1 from public.finanzapp_budgets b where b.id = r.budget_id
    and ((b.household_id is null and b.user_id = r.user_id)
         or (b.household_id is not null and exists (select 1 from public.finanzapp_households h
              where h.id = b.household_id and h.status = 'active' and r.user_id in (h.user_a_id, h.user_b_id)))));
select count(*) as non_active_household from public.finanzapp_recurring_payments r
where r.household_id is not null and not exists (
  select 1 from public.finanzapp_households h where h.id = r.household_id and h.status = 'active'
    and r.user_id in (h.user_a_id, h.user_b_id));
select count(*) as odd_values from public.finanzapp_recurring_payments
where context not in ('personal', 'household') or amount <= 0 or (context = 'household' and household_id is null);

-- (h) nobody is holding or waiting for locks on the tables the apply and the first executions touch: expect 0
select count(*) from pg_locks l join pg_class c on c.oid = l.relation
where c.relname in ('finanzapp_recurring_payments', 'finanzapp_transactions', 'finanzapp_accounts') and not l.granted;
select count(*) from pg_stat_activity where state like 'idle in transaction%' and datname = current_database();
```

3. Apply the two files in order (Supabase MCP `execute_sql` / SQL Editor, one file at a time). If a statement times out, check the catalog before retrying (both are idempotent).
4. Verification (read-only):

```sql
-- legacy function: still INVOKER (prosecdef f), pinned, body unchanged (md5 equals pre-check (b)), no client execute
select proname, prosecdef, proconfig, md5(prosrc) as body_md5,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc where proname = 'execute_recurring_payment';
-- expect proconfig {"search_path=public, extensions, pg_temp"}, anon_exec f, auth_exec f

-- the 7 new functions: RPCs secdef t / search_path "" / anon f / auth t (execute also has TimeZone=UTC);
-- fz_recurring_payment_input secdef t but auth f; fz_recurring_payment_to_json secdef f, auth f
select proname, prosecdef, proconfig, has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('fz_pending_recurring_payments', 'fz_execute_recurring_payment', 'fz_create_recurring_payment',
                  'fz_update_recurring_payment', 'fz_delete_recurring_payment', 'fz_recurring_payment_to_json',
                  'fz_recurring_payment_input')
order by proname;

-- total fz_ functions: expect 53 (46 before C6.a + 7); no PUBLIC execute on any fz_ function: expect 0
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';
select count(*) from pg_proc p
cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%' and a.grantee = 0;

-- every SECURITY DEFINER fz_ function pins search_path to empty: expect 0
select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
  and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false);

-- policy: expect 1 row (fz_recurring_payments_select_own, SELECT, {authenticated})
select policyname, cmd, roles from pg_policies where tablename = 'finanzapp_recurring_payments';

-- column grants: authenticated SELECT x16, no INSERT/UPDATE rows, nothing for anon
select grantee, privilege_type, count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name = 'finanzapp_recurring_payments' and grantee in ('anon', 'authenticated')
group by 1, 2 order by 1, 2;

-- still no table-level grants on any finanzapp table: expect 0; RLS on everywhere: expect 0
select count(*) from information_schema.role_table_grants
where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');
select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
  and c.relname like 'finanzapp\_%' and not c.relrowsecurity;

-- data unchanged: the baseline (f) again (total/active/monthly/household identical, nothing was written)
select count(*) as total, count(*) filter (where is_active) as active from public.finanzapp_recurring_payments;

-- optional read-only functional check as a real user (replace the uuid; rolls back): own pending only,
-- count equals your baseline (f) pending_bogota_day for that user
begin;
select set_config('request.jwt.claims', '{"sub":"<your-user-uuid>","role":"authenticated"}', true);
set local role authenticated;
select jsonb_array_length(public.fz_pending_recurring_payments());
select count(*) from public.finanzapp_recurring_payments;                      -- your payments only
rollback;
```

5. Go keeps working (postgres pooler role bypasses RLS; the only change visible to Go is the function-level search_path, which resolves the same objects): with the existing app build open Recurring Payments, list, create, edit and run a pending one.
6. C6.d smoke (after C6.b ships a build with `FZ_DS_AUTOMATION=supabase`): list all and pending; create a monthly payment and one with a budget and one household payment; edit and deactivate it; run a due payment (one expense appears in the account, balance drops once, next date moves one period); run it again (must be refused as not yet due); delete one. Compare the date of the generated transaction with the Go build (decision 1).
7. Rollback if needed: apply `supabase/rollback/20250101000042_fz_recurring_payments.down.sql` then `20250101000041_fz_legacy_search_path.down.sql`; flip `FZ_DS_AUTOMATION=http`. Payment rows and generated transactions are data and are untouched.

## fz_tax_legacy_search_path and fz_tax (20250101000043, 20250101000044, C7.a) - local only until C7.c

Local only. Ports the database half of `tax_service.go` / `tax_handler.go` (`GET /tax/status`, `PUT /tax/uvt`) and wraps the legacy SQL function `calculate_tax_status` (migrations 022-024). Both tax tables already have RLS on and no grants (027); 044 adds ONE SELECT policy per table, column-level SELECT grants and two SECURITY DEFINER RPCs (`search_path = ''`, identity only from `auth.uid()`, EXECUTE `authenticated` only). The client has NO direct write on either table.

| Object | Kind | Go source |
|---|---|---|
| `calculate_tax_status(uuid, integer)` + `search_path = public, extensions, pg_temp` (043) | legacy function, metadata only, body byte-identical (md5 `b0ad59e684edea1a87ad71996878dafd`, pinned in pgTAP 17), still SECURITY INVOKER and still not executable by clients | `GetTaxStatus` step 2 |
| `fz_tax_aggregates(p_year integer)` -> jsonb | RPC, DEFINER: one consistent snapshot (aggregates + movements + thresholds + custom UVT) | `GetTaxStatus` steps 1, 2, 2b, 4 (data part) |
| `fz_set_user_uvt(p_year integer, p_uvt_value numeric)` -> jsonb `{year, uvt_value}` | RPC, DEFINER upsert on `(user_id, year)` | `SetCustomUvtValue` + `UpdateUvtValue` validation |
| policy `fz_user_tax_settings_select_own` (`user_id = auth.uid()`), 6 column SELECT grants | SELECT, `authenticated` | `GetCustomUvtValue` (not needed by the client: the snapshot carries it) |
| policy `fz_tax_thresholds_select` (`using (true)`), 8 column SELECT grants | SELECT, `authenticated`, shared reference data | `SELECT * FROM finanzapp_tax_thresholds` |

### Decision: where the post-processing lives (D4 rule)

I read `tax_service.go` fully. `GetTaxStatus` does five things: (1) threshold row lookup with a hard-coded fallback, (2) the legacy aggregates, (2b) three extra SQL sums for "movements", (3) pure arithmetic over those numbers: five categories, `limit = threshold_uvt x uvt`, `percentage = value / limit` (0 when limit is 0), `is_exceeded = value >= limit`, `should_declare`, (4) custom UVT lookup and recalculation of the same arithmetic.

- **SQL** (needs the caller's rows, atomicity or authorization): 1, 2, 2b and the custom UVT lookup. They run in ONE call keyed by `auth.uid()`, so the five numbers, the thresholds and the override come from a single consistent snapshot (Go ran six statements with no transaction). The movements sums are not pure presentation: they read transactions with the Bogota year window, so they belong next to the aggregates.
- **Dart** (C7.b, pure functions over numbers already in hand, unit-testable with `flutter test`): steps 3 and 4. This is the D4 rule ("pure computation over data the caller can already read MAY live in Dart") and the preference stated in the task. Consequence: there is NO `fz_get_tax_status`; the `TaxStatus` DTO is assembled client-side. Cost: the threshold arithmetic exists once, in Dart, and cannot be exercised by pgTAP; it gets its own Dart domain tests.
- No genuine product tradeoff here: Go's arithmetic is deterministic over its inputs and `double` math is identical in Go and Dart. The one behavioural question found while reading is listed under "Needs a user decision" below (`should_declare` with a custom UVT).

### `fz_tax_aggregates(year)` response (C7.b input)

```json
{ "year": 2026,
  "gross_income": 1022, "gross_assets": 805000, "cc_consumption": 150, "total_purchases": 550, "total_consignments": 1022,
  "movements": 2667,
  "thresholds": { "uvt_value": 49799, "gross_income_uvt": 1400, "gross_assets_uvt": 4500,
                  "cc_consumption_uvt": 1400, "total_purchases_uvt": 1400, "total_transfers_uvt": 1400 },
  "custom_uvt_value": null }
```

- `thresholds` is the seeded row for the year (2024: 47065, 2025: 49799 in the seed) or, when the year is not seeded, the Go fallback (uvt 49799, 1400 / 4500 / 1400 / 1400 / 1400). All numbers are JSON numbers; Dart reads them with `(x as num).toDouble()`.
- `custom_uvt_value` is the caller's stored override for that year, or `null`.
- Dart evaluation to reproduce, in this exact order and with these exact names (they are the strings the screen shows): `Tope de Ingresos Brutos` (gross_income, `gross_income_uvt`), `Tope de Patrimonio Bruto` (gross_assets, `gross_assets_uvt`), `Tope de Compras y Consumos Totales` (total_purchases, `total_purchases_uvt`), `Tope de Consumos mediante Tarjeta de Crédito` (cc_consumption, `cc_consumption_uvt`), `Movimientos (Consignaciones, Depósitos o Inversiones)` (movements, `total_transfers_uvt`). Effective UVT = `custom_uvt_value` when it is non-null and > 0, else `thresholds.uvt_value`. `threshold_value = threshold_uvt x uvt`; `percentage = limit > 0 ? value / limit : 0`; `is_exceeded = value >= limit` (so a zero limit is "exceeded"); `uvt_value` of the DTO is the effective UVT. Note `total_consignments` is returned by the legacy function but Go never used it in the DTO.
- Set: `rpc('fz_set_user_uvt', params: {'p_year': year, 'p_uvt_value': value})`. Aggregates: `rpc('fz_tax_aggregates', params: {'p_year': year})`. Failures through `mapPostgrestError`: `FZ400` Validation, `FZ401` Unauthenticated, `FZ404` NotFound (profile not provisioned yet).

### Intentional deltas vs the Go API - ACCEPTED by the user 2026-10-13 (all six)

1. **Input validation** (Go: none beyond `uvt > 0`): the year must be in 1900..2200 on both calls (`FZ400`; Go accepted any int and answered 500 for years the date constructor rejects). A UVT that is null, NaN, <= 0, that rounds to 0.00 (e.g. 0.004) or is >= 10^10 (outside `numeric(12,2)`) is `FZ400` (Go: 500 on overflow, silently stored 0.00 for a tiny value, which then counted as "no override"). Spanish messages instead of Go's English `UVT value must be positive`.
2. **A missing `year` query parameter** no longer defaults to the server's current year: the client always sends a year (the screen already does). An unparsable year in Go also fell back to the current year; now it cannot be expressed.
3. **Set requires a provisioned profile** (`FZ404` when there is no `finanzapp_users` row). Go JIT-inserted the row in its middleware; here `fz_ensure_current_user` runs on sign-in (C1), so this only happens in a sign-in race. Aggregates for a user without data simply return zeros.
4. **Response shapes**: set returns `{year, uvt_value}` (Go: `{"message": "UVT value updated successfully"}`); the status is no longer one DTO but the snapshot above, assembled in Dart (the final DTO the screen sees is identical). The Go fallback thresholds are applied by the RPC instead of the service.
5. **One consistent snapshot** instead of six independent statements (a transaction inserted between Go's queries could appear in one figure and not another). Strictly safer; numbers are equal when nothing changes concurrently.
6. **Authorization**: identity only from `auth.uid()`; the RPCs have no user parameter (a spoofed `p_user_id` is an undefined-function error, pgTAP-proven). Go also derived it from the JWT, so there is no behaviour change for honest clients; the legacy function itself stays non-executable by clients.

### Decision: `should_declare` with a custom UVT - option (b), recorded 2026-10-13

- **`should_declare` ignored the custom UVT in Go.** `addCategory` set `ShouldDeclare = true` using the DEFAULT threshold UVT while building the categories; the later custom-UVT block recomputed `ThresholdValue`, `Percentage` and `IsExceeded` per category but never `ShouldDeclare`, so with a custom UVT the flags and `should_declare` could disagree.
- **Decided (user, 2026-10-13): option (b).** The Dart evaluation derives `should_declare` from the FINAL categories (`any(is_exceeded)` after the custom UVT, if any, is applied). This intentionally differs from Go for users with a custom UVT: a lower custom UVT can now turn it on, a higher one can turn it off. The shared contract suite skips that single scenario for the Http driver with this reason (Go keeps the old behaviour until the Http implementation is deleted).

### Go parity quirks kept on purpose (none blocks C7)

- `calculate_tax_status` ends the year at **Dec 31 23:59:59 Bogota**, so a row in the last fractional second of the year (23:59:59.000001 to 23:59:59.999999) is outside its aggregates. Go's movements window ends one microsecond before the next Jan 1, so such a row IS in movements. Both are reproduced (pgTAP 18 pins it). The legacy body is not touched.
- `gross_assets` is a point-in-time sum of the balances of ALL the caller's accounts, **soft-deleted ones included**, not a balance at year end, and identical for every year (legacy function; pgTAP pins it).
- `movements` counts `exclude_from_balance` rows (only internal transfers are excluded) and counts transfers twice; `total_purchases` and `cc_consumption` exclude both.
- Household-context transactions of the caller's own accounts count (the legacy function filters by account owner only).

### Verified locally

`supabase db reset` OK; `supabase test db`: 19 files, 1329 tests pass (baseline before C7.a: 17 files, 1239). New files: `17_tax_legacy_search_path.test.sql` (10), `18_tax.test.sql` (80). RED observed first for both (17: `relation "finanzapp_transactions" does not exist` from a definer context and the pin missing; 18: every catalog/RPC assertion failing against missing objects). Mutation check on the GREEN suite (movements transfers counted once; movements window widened) failed the expected assertions. Each migration: apply, re-apply, down, down again, re-apply; chain down 044 -> 043 then up 043 -> 044; suite green afterwards. Real concurrency check: four parallel sessions upserting the same (user, year) produced exactly one row and no error.

Down files (run in this order): `supabase/rollback/20250101000044_fz_tax.down.sql`, then `20250101000043_fz_tax_legacy_search_path.down.sql` (settings and threshold rows are data and untouched).

### Production apply (C7.c) - user runs, NOT applied by the agent

Files, in this order (each idempotent, `lock_timeout = 5s`): `supabase/migrations/20250101000043_fz_tax_legacy_search_path.sql`, `20250101000044_fz_tax.sql`. Prerequisites already in production: 027 (RLS on, no grants), 033 not needed (no period logic), `finanzapp_user_tax_settings` with `UNIQUE (user_id, year)` (migration 014).

0. The intentional deltas above (1 to 6) are ACCEPTED and the `should_declare` decision (b) is recorded (2026-10-13). C7.c may proceed only after explicit authorization.
1. Backup first (T0.7 procedure, new dated folder, `finanzapp_tables.dump` + schema). 043 is metadata on one function; 044 adds two policies, grants and two functions; no data changes.
2. Pre-checks (all read-only):

```sql
-- (a) the legacy function exists once, is NOT pinned yet, is INVOKER and is the 024 version
--     (Bogota boundaries + card guards); local replay body_md5 = b0ad59e684edea1a87ad71996878dafd
--     (a different md5 means whitespace/drift: compare the logic, STOP only if bogota/guards are false)
select proname, prosecdef, proconfig, md5(prosrc) as body_md5,
       position('America/Bogota' in prosrc) > 0 as has_bogota,
       position('paid_with_credit_card = TRUE' in prosrc) > 0 as has_cc,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc where proname = 'calculate_tax_status';   -- expect 1 row, prosecdef f, proconfig null, anon_exec f, auth_exec f

-- (b) none of the new objects exists yet: expect 0 rows
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_tax_aggregates', 'fz_set_user_uvt');

-- (c) no policy yet and no client grants on the two tables: expect 0 and 0
select count(*) from pg_policies where tablename in ('finanzapp_user_tax_settings', 'finanzapp_tax_thresholds');
select count(*) from information_schema.column_privileges
where table_name in ('finanzapp_user_tax_settings', 'finanzapp_tax_thresholds') and grantee in ('anon', 'authenticated');

-- (d) every column the grants name must exist (a missing one would abort 044): expect 6 and 8
select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'finanzapp_user_tax_settings'
  and column_name in ('id', 'user_id', 'year', 'uvt_value', 'created_at', 'updated_at');
select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'finanzapp_tax_thresholds'
  and column_name in ('year', 'uvt_value', 'gross_income_uvt', 'gross_assets_uvt', 'cc_consumption_uvt',
                      'total_purchases_uvt', 'total_transfers_uvt', 'created_at');

-- (e) the upsert target exists: expect 1 row, UNIQUE (user_id, year)
select conname, pg_get_constraintdef(oid) from pg_constraint
where conrelid = 'public.finanzapp_user_tax_settings'::regclass and contype = 'u';

-- (f) reference data and existing overrides (info; record). Seed expected: 2024, 2025 at least.
select * from public.finanzapp_tax_thresholds order by year;
select user_id, year, uvt_value from public.finanzapp_user_tax_settings order by user_id, year;
show timezone;

-- (g) BASELINE of the tax figures per user for the current year (record this output; replace 2026 as needed).
--     The legacy aggregates (what Go gets) and the movements sums (what Go computes in its 3 extra queries).
select u.id as user_id, s.gross_income, s.gross_assets, s.cc_consumption, s.total_purchases, s.total_consignments
from public.finanzapp_users u
cross join lateral public.calculate_tax_status(u.id, 2026) s
order by u.id;

select a.user_id,
       coalesce(sum(t.amount) filter (where t.type = 'income'), 0) as income,
       coalesce(sum(t.amount) filter (where t.type = 'expense'), 0) as expense,
       coalesce(sum(t.amount) filter (where t.type = 'transfer'), 0) as transfer,
       coalesce(sum(t.amount) filter (where t.type = 'income'), 0)
         + coalesce(sum(t.amount) filter (where t.type = 'expense'), 0)
         + 2 * coalesce(sum(t.amount) filter (where t.type = 'transfer'), 0) as movements
from public.finanzapp_transactions t
join public.finanzapp_accounts a on a.id = t.account_id
where t.date >= make_timestamptz(2026, 1, 1, 0, 0, 0, 'America/Bogota')
  and t.date <  make_timestamptz(2027, 1, 1, 0, 0, 0, 'America/Bogota')
  and coalesce(t.is_internal_transfer, false) = false
group by a.user_id order by a.user_id;

-- (h) nobody is holding or waiting for locks on the tables the apply touches: expect 0 and 0
select count(*) from pg_locks l join pg_class c on c.oid = l.relation
where c.relname in ('finanzapp_user_tax_settings', 'finanzapp_tax_thresholds', 'finanzapp_transactions') and not l.granted;
select count(*) from pg_stat_activity where state like 'idle in transaction%' and datname = current_database();
```

3. Apply the two files in order (Supabase MCP `execute_sql` / SQL Editor, one file at a time). If a statement times out, check the catalog before retrying (both are idempotent).
4. Verification (read-only):

```sql
-- legacy function: still INVOKER (prosecdef f), pinned, body unchanged (md5 equals pre-check (a)), no client execute
select proname, prosecdef, proconfig, md5(prosrc) as body_md5,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc where proname = 'calculate_tax_status';
-- expect proconfig {"search_path=public, extensions, pg_temp"}, anon_exec f, auth_exec f

-- the 2 new RPCs: secdef t / search_path "" / anon f / auth t
select proname, prosecdef, proconfig, has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc where pronamespace = 'public'::regnamespace and proname in ('fz_tax_aggregates', 'fz_set_user_uvt')
order by proname;

-- total fz_ functions: expect 55 (53 + 2); no PUBLIC execute on any fz_ function: expect 0
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';
select count(*) from pg_proc p
cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%' and a.grantee = 0;

-- every SECURITY DEFINER fz_ function pins search_path to empty: expect 0
select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
  and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false);

-- policies: expect 2 rows (fz_user_tax_settings_select_own, fz_tax_thresholds_select), SELECT, {authenticated}
select tablename, policyname, cmd, roles from pg_policies
where tablename in ('finanzapp_user_tax_settings', 'finanzapp_tax_thresholds') order by 1;

-- column grants: authenticated SELECT x6 (settings) and x8 (thresholds), no INSERT/UPDATE rows, nothing for anon
select table_name, grantee, privilege_type, count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name in ('finanzapp_user_tax_settings', 'finanzapp_tax_thresholds')
  and grantee in ('anon', 'authenticated')
group by 1, 2, 3 order by 1, 2, 3;

-- still no table-level grants on any finanzapp table: expect 0; RLS on everywhere: expect 0
select count(*) from information_schema.role_table_grants
where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');
select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
  and c.relname like 'finanzapp\_%' and not c.relrowsecurity;

-- data unchanged: pre-check (f) again (same override rows, same thresholds) and the legacy aggregates of (g) again

-- functional check as a real user (replace the uuid; rolls back, nothing is written): the figures must equal your
-- baseline (g) for that user, i.e. gross_income/gross_assets/cc_consumption/total_purchases/total_consignments and
-- movements = income + expense + 2 x transfer
begin;
select set_config('request.jwt.claims', '{"sub":"<your-user-uuid>","role":"authenticated"}', true);
set local role authenticated;
select public.fz_tax_aggregates(2026);
select public.fz_tax_aggregates(2025);
select * from public.finanzapp_user_tax_settings;                     -- your overrides only
select year from public.finanzapp_tax_thresholds order by year;       -- reference rows
rollback;
```

5. Go keeps working (postgres pooler role bypasses RLS; the only change visible to Go is the function-level search_path, which resolves the same objects): with the existing app build open Taxes for the current year and for 2025, and change the UVT once (then restore it).
6. C7.d smoke (after C7.b ships a build with `FZ_DS_TAX=supabase`): open the tax screen for the current and previous year and compare every figure with the Go build; set a custom UVT and check thresholds and percentages move (and the should_declare decision once taken); set it back.
7. Rollback if needed: apply `supabase/rollback/20250101000044_fz_tax.down.sql` then `20250101000043_fz_tax_legacy_search_path.down.sql`; flip `FZ_DS_TAX=http`. Override rows and thresholds are data and are untouched.

## fz_history (20250101000045, C8.a) - local only until C8.c

Local only. Ports `transaction_service.go` `GetPersonalHistory` / `GetYearlySummary` (`GET /history/personal`, `GET /history/yearly-summary`). 045 adds NO table, policy or grant: `finanzapp_transactions` keeps its single SELECT policy and column grants (033) and the client still has no write privilege. It adds two SECURITY DEFINER RPCs (`search_path = ''`, identity only from `auth.uid()`, EXECUTE `authenticated` only, no user parameter).

| Object | Kind | Go source |
|---|---|---|
| `fz_personal_history(p_month integer default null, p_year integer default null)` -> jsonb `{total_income, total_expense, expense_personal, expense_household, movements, balance, count, transactions[]}` | RPC, DEFINER | `GetPersonalHistory` + `HistoryHandler.GetPersonalHistory` |
| `fz_yearly_summary(p_year integer default null)` -> jsonb `{total_income, total_expense, balance, personal_income, personal_expense, household_income, household_expense}` | RPC, DEFINER | `GetYearlySummary` + `HistoryHandler.GetYearlySummary` |

Both return the same JSON key names and number shapes the Dart `PersonalHistorySummary.fromJson` / `YearlySummary.fromJson` already read (`count` is a JSON integer, money is a JSON number, `transactions` is the 20-key `domain.Transaction` array shared with the transaction RPCs).

### Go semantics ported (verbatim in behavior)

- Rows: transactions of accounts OWNED by the caller (`accounts.user_id = auth.uid()`), soft-deleted accounts included, any context. A household partner's rows are never included. Membership status is not looked at: the caller's own household-context rows stay in their own history after the household is closed (pgTAP pins it).
- Window: the America/Bogota calendar month / year of `transactions.date` (Go: `EXTRACT(... FROM date AT TIME ZONE 'America/Bogota')`; here a half-open instant range with `make_timestamptz(... 'America/Bogota')`, the same row set). Edges pinned in pgTAP: `2026-06-01 04:30 UTC` is May 31 23:30 Bogota (May), `05:00 UTC` is June 1 00:00 (June); `2026-01-01 04:30 UTC` is Dec 31 2025 (2025), `05:00 UTC` is 2026; `2027-01-01 04:30 UTC` is still 2026.
- Personal history: income -> `total_income` and `movements` (no flag is looked at); expense counts only when `paid_with_credit_card` is false AND `exclude_from_balance` is false -> `total_expense`, `movements`, `expense_personal` / `expense_household` by context; transfer -> `movements += 2 x amount` only; `balance = income - expense`; `count` and `transactions` hold EVERY row of the month (also the rows the expense figures leave out), newest first. No pagination or limit (as Go).
- Yearly summary: income -> `total_income` and `personal_income` / `household_income` by context (no flag looked at); expense under the same two flags -> `total_expense` and `personal_expense` / `household_expense`; transfers ignored; `balance = income - expense`.
- `is_internal_transfer` is NOT a filter anywhere in Go and is not one here.

### Intentional deltas vs the Go API - ACCEPTED by the user 2026-10-13 (all seven)

1. **Defaults in Bogota time**: `month` / `year` omitted (NULL) default to the current month / year in America/Bogota. Go used the server clock (UTC on Render): the two differ only during the last five hours of a Bogota month / year (e.g. May 31 20:00-23:59 Bogota is already June in UTC). The Dart screen always sends month and year today, so this only matters for a call with no arguments.
2. **Validation**: month must be 1..12 and year 1900..2200 (`FZ400`, Spanish message). Go accepted any integer and answered 200 with an empty result, and ignored an unparsable value (fell back to the current month / year). A non-numeric value cannot be expressed through the typed RPC.
3. **Errors**: `FZ401` without a session (Go: 401 from its middleware). Go's 500 `Failed to fetch history: <SQL error>` leaked SQL text; here no SQL text is exposed.
4. **Ordering tie-break**: rows with the same `date` are ordered by `created_at desc, id desc` (Go ordered by `date` only, tie order undefined).
5. **Exact sums**: amounts are summed as exact `numeric` (Go summed `float64`); any difference is below one cent and can only improve on Go.
6. **One statement-consistent snapshot** instead of "fetch rows, then loop in Go".
7. **Authorization**: identity only from `auth.uid()`, no user parameter (a spoofed `p_user_id` is an undefined-function error, pgTAP-proven). Go also derived the user from the JWT, so there is no change for honest clients. The two RPCs read only accounts owned by the caller; no new table access is granted to the client.

Household decision (user decision 2026-10-13): **kept as before**. History keeps counting the caller's OWN household-context rows after the household is closed or the member is removed (Go parity; pgTAP and the live suite pin it). Restricting them to ACTIVE households would silently shrink past totals, so it was NOT done.

### Verified locally

`supabase db reset` OK; `supabase test db`: 20 files, 1414 tests pass (baseline before C8.a: 19 files, 1329). New file: `19_history.test.sql` (85). RED observed first: every catalog assertion failing against missing objects and `function public.fz_personal_history(integer, integer) does not exist`. Mutation checks on the GREEN suite (exclude_from_balance filter dropped; Bogota replaced with UTC) failed the expected assertions. Migration: apply, re-apply, down, down again, re-apply; suite green afterwards. Down file: `supabase/rollback/20250101000045_fz_history.down.sql` (drops the two functions; no data, table, policy or grant is involved).

### C8.b (Dart `SupabaseHistoryRepository`, interface `HistoryRepository`) - DONE locally, `FZ_DS_HISTORY` default still http

Implementation `lib/features/history/data/supabase_history_repository.dart`, wired in `historyRepositoryProvider` for `FZ_DS_HISTORY=supabase`; transport tests `test/features/history/`, shared contract `test/contract/history_contract*.dart` (Http + Supabase drivers; the out-of-range period case is skipped on Http with the accepted-delta reason), live suite `test_live/history_live_test.dart` (10 tests, local stack through migration 045). There were no Http history transport tests to twin. Live-run note: `supabase test db` must run on a fresh `supabase db reset`; leftover live-suite rows make `12_budget_configs` test 65 fail (data pollution, not a SQL defect).

Original hints:

- `getPersonalHistory({month, year})` -> `rpc('fz_personal_history', params: {'p_month': month, 'p_year': year})` (omit nulls); `getYearlySummary({year})` -> `rpc('fz_yearly_summary', params: {'p_year': year})`. Both go through `supabaseCall`. Feed the result map to the existing `PersonalHistorySummary.fromJson` / `YearlySummary.fromJson` unchanged.
- Failures: `FZ400` Validation, `FZ401` Unauthenticated (via `mapPostgrestError`). The Http impl wraps everything in a plain `Exception('Failed to fetch ...')`; the screen only shows the message.

### Production apply (C8.c) - user runs, NOT applied by the agent

File (one, idempotent, `lock_timeout = 5s`): `supabase/migrations/20250101000045_fz_history.sql`. Prerequisites already in production: 033 (`fz_transaction_to_json`), 027 (RLS, no table grants). Two functions are created; no table lock beyond a catalog lock on `pg_proc`.

0. The intentional deltas above (1 to 7) are ACCEPTED (2026-10-13) and the household question is decided (kept as before). C8.c itself still needs the user's explicit go-ahead.
1. Backup first (T0.7 procedure, new dated folder, `finanzapp_tables.dump` + schema). 045 adds two functions and changes no data.
2. Pre-checks (all read-only):

```sql
-- (a) the helper the RPCs depend on exists: expect 1 row, prosecdef f, immutable
select proname, prosecdef, provolatile from pg_proc
where pronamespace = 'public'::regnamespace and proname = 'fz_transaction_to_json';

-- (b) none of the new objects exists yet: expect 0 rows
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_personal_history', 'fz_yearly_summary');

-- (c) the baseline fz_ function count before the apply: expect 55
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';

-- (d) the transactions table keeps exactly one policy and no client write grants: expect 1 and 0
select count(*) from pg_policies where tablename = 'finanzapp_transactions';
select count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name = 'finanzapp_transactions'
  and grantee in ('anon', 'authenticated') and privilege_type in ('INSERT', 'UPDATE');

-- (e) BASELINE of the history figures per user, computed with the Go predicate and loop (independent of the new
--     RPCs). Record this output; after the apply the RPCs must return the same numbers for the same user/period.
--     Replace 2026 / 10 with the year / month you want to compare (current month recommended; also run for 9 and 5).
select a.user_id,
       coalesce(sum(t.amount) filter (where t.type = 'income'), 0) as total_income,
       coalesce(sum(t.amount) filter (where t.type = 'expense' and not coalesce(t.paid_with_credit_card, false)
                                        and not coalesce(t.exclude_from_balance, false)), 0) as total_expense,
       coalesce(sum(t.amount) filter (where t.type = 'expense' and not coalesce(t.paid_with_credit_card, false)
                                        and not coalesce(t.exclude_from_balance, false) and t.context = 'personal'), 0) as expense_personal,
       coalesce(sum(t.amount) filter (where t.type = 'expense' and not coalesce(t.paid_with_credit_card, false)
                                        and not coalesce(t.exclude_from_balance, false) and t.context = 'household'), 0) as expense_household,
       coalesce(sum(t.amount) filter (where t.type = 'income'), 0)
         + coalesce(sum(t.amount) filter (where t.type = 'expense' and not coalesce(t.paid_with_credit_card, false)
                                            and not coalesce(t.exclude_from_balance, false)), 0)
         + 2 * coalesce(sum(t.amount) filter (where t.type = 'transfer'), 0) as movements,
       count(*) as count
from public.finanzapp_transactions t
join public.finanzapp_accounts a on a.id = t.account_id
where extract(year from (t.date at time zone 'America/Bogota')) = 2026
  and extract(month from (t.date at time zone 'America/Bogota')) = 10
group by a.user_id order by a.user_id;

-- same for the yearly summary (Go predicate: year only)
select a.user_id,
       coalesce(sum(t.amount) filter (where t.type = 'income'), 0) as total_income,
       coalesce(sum(t.amount) filter (where t.type = 'income' and t.context = 'personal'), 0) as personal_income,
       coalesce(sum(t.amount) filter (where t.type = 'income' and t.context = 'household'), 0) as household_income,
       coalesce(sum(t.amount) filter (where t.type = 'expense' and not coalesce(t.paid_with_credit_card, false)
                                        and not coalesce(t.exclude_from_balance, false)), 0) as total_expense,
       coalesce(sum(t.amount) filter (where t.type = 'expense' and not coalesce(t.paid_with_credit_card, false)
                                        and not coalesce(t.exclude_from_balance, false) and t.context = 'personal'), 0) as personal_expense,
       coalesce(sum(t.amount) filter (where t.type = 'expense' and not coalesce(t.paid_with_credit_card, false)
                                        and not coalesce(t.exclude_from_balance, false) and t.context = 'household'), 0) as household_expense
from public.finanzapp_transactions t
join public.finanzapp_accounts a on a.id = t.account_id
where extract(year from (t.date at time zone 'America/Bogota')) = 2026
group by a.user_id order by a.user_id;

-- (f) the row volume the monthly RPC will serialize in one call (no pagination, as Go): info; expect well under a few thousand
select a.user_id, date_trunc('month', t.date at time zone 'America/Bogota') as month, count(*) as rows_in_month
from public.finanzapp_transactions t join public.finanzapp_accounts a on a.id = t.account_id
group by 1, 2 order by rows_in_month desc limit 5;

-- (g) nobody is holding or waiting for locks on the tables the functions read: expect 0 and 0
select count(*) from pg_locks l join pg_class c on c.oid = l.relation
where c.relname in ('finanzapp_transactions', 'finanzapp_accounts') and not l.granted;
select count(*) from pg_stat_activity where state like 'idle in transaction%' and datname = current_database();
```

3. Apply the file (Supabase MCP `execute_sql` / SQL Editor). If it times out, check the catalog before retrying (the file is idempotent).
4. Verification (read-only):

```sql
-- the 2 new RPCs: secdef t / search_path "" / anon f / auth t
select proname, pg_get_function_identity_arguments(oid) as args, prosecdef, proconfig,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc where pronamespace = 'public'::regnamespace and proname in ('fz_personal_history', 'fz_yearly_summary')
order by proname;
-- expect 2 rows: args "p_month integer DEFAULT NULL::integer, p_year integer DEFAULT NULL::integer" and
-- "p_year integer DEFAULT NULL::integer", prosecdef t, proconfig {"search_path=\"\""}, anon_exec f, auth_exec t

-- total fz_ functions: expect 57 (55 + 2); no PUBLIC execute on any fz_ function: expect 0
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';
select count(*) from pg_proc p
cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%' and a.grantee = 0;

-- every SECURITY DEFINER fz_ function pins search_path to empty: expect 0
select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
  and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false);

-- no table-level or write grants appeared; transactions still has exactly 1 policy: expect 0, 0, 1
select count(*) from information_schema.role_table_grants
where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');
select count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name = 'finanzapp_transactions'
  and grantee in ('anon', 'authenticated') and privilege_type in ('INSERT', 'UPDATE');
select count(*) from pg_policies where tablename = 'finanzapp_transactions';

-- functional check as a real user (replace the uuid; rolls back, nothing is written): the figures must equal the
-- baseline (e) for that user and period, including count and movements
begin;
select set_config('request.jwt.claims', '{"sub":"<your-user-uuid>","role":"authenticated"}', true);
set local role authenticated;
select (public.fz_personal_history(10, 2026)) - 'transactions' as personal_oct;   -- compare with baseline (e)
select jsonb_array_length(public.fz_personal_history(10, 2026) -> 'transactions') as rows_oct;  -- equals count
select public.fz_yearly_summary(2026);                                              -- compare with yearly baseline (e)
select public.fz_personal_history() - 'transactions' as current_month_default;    -- the current Bogota month
rollback;
```

5. Go keeps working (045 touches no table and no Go-called function): with the existing app build open the history screen and compare the current month and the year with the numbers above.
6. C8.d smoke (after C8.b ships a build with `FZ_DS_HISTORY=supabase`): open the history screen for the current month, a previous month and the yearly summary; compare every figure with the Go build (same account, same period); check a month with a household expense (personal vs household split) and one with a transfer (movements counts it twice); move across the month edge if you have a transaction near 00:00 Bogota.
7. Rollback if needed: apply `supabase/rollback/20250101000045_fz_history.down.sql`; flip `FZ_DS_HISTORY=http`. No data is touched.

## fz_household_legacy_search_path and fz_households (20250101000046, 20250101000047, C9.a slice 1: membership) - local only until C9.c

Local only. First slice of C9.a (the others, in order: periods, settlement, snapshots, policies/remaining tables, are separate later commits and are NOT part of this apply). Ports `household_service.go` + `household_handler.go` (`GET /households/me`, `POST /households/request`, `POST /households/{id}/accept`, `POST /households/{id}/invite`, `DELETE /households/{id}/members/{memberId}`, `DELETE /households/{id}`). No Dart repository exists yet (C9.b); `FZ_DS_HOUSEHOLD` stays `http`.

| File | Content |
|---|---|
| `20250101000046_fz_household_legacy_search_path.sql` | Metadata only: `alter function check_single_active_household() set search_path = public, extensions, pg_temp` (guarded by `to_regprocedure`; body md5 unchanged, pgTAP 20). Without it the FZ409 rule fails with 42P01 when fired from a SECURITY DEFINER RPC (search_path = ''). Go keeps working (same default path resolution). |
| `20250101000047_fz_households.sql` | One SELECT policy `fz_households_select_party` (`fz_is_household_party(id)`: owner or invitee, ANY status) + column-level SELECT (`id, user_a_id, user_b_id, status, created_at, closed_at`) for `authenticated`; NO client INSERT/UPDATE/DELETE. RPCs (all SECURITY DEFINER, `search_path = ''`, caller only from `auth.uid()`, EXECUTE `authenticated` only): `fz_get_my_household()`, `fz_request_household(p_email)`, `fz_accept_household(p_household_id)`, `fz_invite_household_member(p_household_id, p_email)`, `fz_remove_household_member(p_household_id, p_member_id)` (target id, never the caller), `fz_close_household(p_household_id)`. Plus internal `fz_household_json(uuid)` (SECURITY INVOKER, EXECUTE revoked from every API role). |

Down files: `supabase/rollback/20250101000047_fz_households.down.sql` then `..._046_..._down.sql` (047 first). Data is never touched by either.

### Response shapes (input for C9.b)

- `fz_get_my_household()` -> jsonb `{id, user_a_id, user_b_id, user_a_email, user_b_email, status, created_at[, closed_at]}` or SQL `null` (no household; the Go 404). Exactly the keys `Household.fromJson` reads. `fz_request_household` returns the same JSON for the new pending row. The other four return void.
- Error contract (`mapPostgrestError`): `FZ401` no session; `FZ400` validation (blank email, request/invite yourself, admin leaving); `FZ403` not a party / not the invitee / not the admin / unauthorized removal; `FZ404` unknown email; `FZ409` conflict (not pending, not active, household full, closed household, duplicate pending request, requester or a member already in another ACTIVE household). All messages are Spanish.

### Go semantics ported (verbatim in behavior)

- `GET /households/me`: the user's ACTIVE household, else the most recent PENDING one (`created_at desc`); closed households are never returned; both emails joined from `finanzapp_users`.
- Request: lookup of the invitee by EXACT (case-sensitive) `finanzapp_users.email`; unknown email -> error; yourself -> error; inserts `pending` (the single-active trigger only fires for `active` rows).
- Accept: sets `status = 'active'` on a `pending` household; the `check_single_active_household` trigger raises FZ409 when either user is active elsewhere (the RPC re-raises its English text in Spanish, same code).
- Remove: A removes B or B leaves -> `user_b_id = NULL`; status and every other row stay. The admin cannot leave ("delete household instead"). Anything else is "unauthorized action".
- Invite: admin only; the slot (`user_b_id`) must be empty; lookup by email; not yourself; `UPDATE user_b_id`. On an ACTIVE household the invitee is attached directly (the trigger enforces the single-active rule); on a PENDING household with an empty slot the invitee stays pending and must accept.
- Close: admin (user_a) only; status must be `active`; sets `status = 'closed'` and `closed_at = now()`; members are NOT detached. Closing releases the single-active rule (pgTAP: A accepts another pending household afterwards).
- What happens to data on remove/close: NOTHING is deleted or modified (periods, snapshots, settlements, budgets, transactions, items stay). Access simply disappears because every household-data policy requires ACTIVE membership (`fz_is_active_member`): a removed member and both members of a closed household see no household budgets/transactions (pgTAP-proven against the existing budget and transaction policies). Each user's own transactions stay visible to them through account ownership, and a user's history keeps counting their own household-context rows (C8 decision).
- Email lookup oracle: as in Go, a user with a session can learn whether an email has a FinanzApp profile (FZ404 vs success on request, and on invite for the household admin). No difference introduced; no additional information is revealed (the invitee's membership in another household is NOT checked at request time, it only surfaces at accept as the generic FZ409).

### Intentional deltas vs the Go API - all eight ACCEPTED by the user on 2026-10-13 (C9.c may proceed once the other slices are in)

1. **Accept: invitee only.** Go let either party accept, including the requester accepting their own request. Now `FZ403` for the requester. NOTE for C9.b/UI: `household_screen.dart` shows the "Aceptar Invitacion" button to BOTH parties of a pending household; the requester will now get a Spanish error (the UI should hide the button for the requester, a small C9.b change).
2. **Request while already active.** Go created the pending row and failed later at accept. Now `FZ409 "Ya perteneces a un hogar activo"` at request time for a requester who is active in a household. The invitee's state is deliberately NOT checked at request (would leak another user's membership).
3. **Duplicate pending requests.** Go allowed unlimited pending rows between the same two users (a harassment/clutter vector: the invitee only ever sees the newest). Now `FZ409` when a pending household already exists between the two users in either direction. Blank email -> `FZ400`.
4. **Closed households are immutable.** Remove and invite on a `closed` household are `FZ409` (Go allowed both, including adding a user to a closed household).
5. **Uniform denial for non-members.** Accept, invite, remove and close answer a non-party and a nonexistent id with the same `FZ403` (Go: 500 for a missing id, 403/other text for a stranger; no id probing).
6. **Error vocabulary.** Stable FZ codes + Spanish messages (Go: English plain-text 400/500 bodies, `mapDBError` 500 for the trigger text because the old ERRCODE P0001 was unmapped; since 028 it is FZ409).
7. **Policy visibility.** The client can now read `finanzapp_households` directly (the six columns, rows where it is owner or invitee in any status, including closed ones). Go exposed no such path; no secret column exists. Writes stay RPC-only.
8. **Concurrency.** Mutating RPCs lock the household row (`FOR UPDATE`); real two-session check: a second concurrent accept blocks until the first commits and then fails with "El hogar no esta pendiente". Go did read-then-write without a lock.

### PRODUCT DECISIONS A, B and C - KEPT as Go parity by the user on 2026-10-13

- **A. Invite into an ACTIVE household adds the person WITHOUT consent** (Go parity). The schema has one status per household, so a "pending member" of an active household cannot be represented; the invitee becomes an active member the moment the admin submits the email (the UI says "Invitacion enviada"). The only consent-based path is request -> accept (pending household). A consent-based alternative needs a schema change (e.g. a pending-invite table) and is out of scope for this migration slice. Decide: keep Go parity, or schedule the alternative.
- **B. A pending household cannot be cancelled by the requester**, only emptied (A "removes" B, which leaves an orphan pending row with an empty slot that can be re-invited). Go parity; no new cancel action was added. The orphan is harmless (grants nothing). Decide if a cancel (close of a pending household) is wanted.
- **C. The solo-active household path is gone.** In Go the requester could "accept" their own orphan pending household and become the sole active member, then invite B (instant add). With delta 1 that path no longer exists; a household with a free slot now arises only after a member leaves/is removed from an ACTIVE household.

### Verified locally

`supabase db reset` OK; `supabase test db`: 22 files, 1547 tests pass (baseline before C9.a: 20 files, 1414). New files: `20_household_search_path.test.sql` (9), `21_household_membership.test.sql` (124; users A/B/C/D/E/G). RED observed first for both: 20 -> 4 of 9 failing (`have: NULL` proconfig; 42P01 instead of FZ409 from an empty search_path), 21 -> `function public.fz_get_my_household() does not exist` plus failing catalog/policy/grant assertions. Mutation checks on the GREEN suite (requester-accept check removed; policy switched to active-member; closed check removed from remove; admin check removed from close; FZ409 rewrap removed) each failed the expected assertions. Migrations: apply, re-apply, down x2, chain down (047 then 046) and up again OK. Real two-session concurrency check (double accept; accept blocked by the single-active trigger) OK.

### Production apply (C9.c, slice 1) - user runs, NOT applied by the agent

Files, in this order, both idempotent with `lock_timeout = 5s`: (1) `supabase/migrations/20250101000046_fz_household_legacy_search_path.sql`, (2) `supabase/migrations/20250101000047_fz_households.sql`. Prerequisites already in production: 027 (RLS on, no grants), 029 (`fz_is_household_party`, `fz_is_active_member`), 030 (finanzapp_users policies), 028 (FZ409 trigger). The apply takes only brief table-level locks for `ALTER FUNCTION` / `CREATE POLICY` / `GRANT` on `finanzapp_households` (a tiny table); the file fails fast after 5s instead of queueing behind a long transaction. Do this slice's apply together with, or independently of, the later C9.a slices (nothing here depends on them).

0. The deltas 1-8 above are ACCEPTED and decisions A-C are KEPT as Go parity (user, 2026-10-13). C9.c itself needs the user's explicit go-ahead.
1. Backup first (T0.7 procedure, new dated folder, `finanzapp_tables.dump` + schema). Nothing here changes data.
2. Pre-checks (all read-only):

```sql
-- (a) helpers and the legacy trigger function exist: expect 3 rows; record md5 and proconfig of the trigger function
--     (proconfig NULL today). The md5 must be identical after the apply (metadata-only change).
select proname, prosecdef, proconfig, md5(prosrc) as body_md5 from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('fz_is_household_party', 'fz_is_active_member', 'check_single_active_household') order by proname;

-- (b) none of the new objects exists yet: expect 0 rows
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_get_my_household', 'fz_request_household', 'fz_accept_household', 'fz_invite_household_member',
                  'fz_remove_household_member', 'fz_close_household', 'fz_household_json');

-- (c) baseline fz_ function count before the apply: expect 57
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';

-- (d) finanzapp_households: RLS on, ZERO policies and ZERO grants to API roles today: expect t, 0, 0
select relrowsecurity from pg_class where oid = 'public.finanzapp_households'::regclass;
select count(*) from pg_policies where tablename = 'finanzapp_households';
select count(*) from information_schema.role_table_grants
where table_name = 'finanzapp_households' and grantee in ('anon', 'authenticated');

-- (e) BASELINE of households by status and member shape (record it; after the apply the same query must be identical)
select status, (user_b_id is not null) as has_user_b, (closed_at is not null) as has_closed_at, count(*) as households
from public.finanzapp_households group by 1, 2, 3 order by 1, 2, 3;
select count(*) as total_households, count(distinct user_a_id) as distinct_admins from public.finanzapp_households;

-- (f) members per household and the rule the trigger protects: users in more than one ACTIVE household. Expect 0 rows.
select u.id, count(*) as active_households from (
  select user_a_id as id from public.finanzapp_households where status = 'active'
  union all
  select user_b_id from public.finanzapp_households where status = 'active' and user_b_id is not null
) u group by u.id having count(*) > 1;

-- (g) data shapes the new rules treat specially (info, no action needed): pending duplicates between the same pair
--     (Go allowed them; the new request RPC refuses new ones), active households with an empty slot, orphan pending rows
select least(user_a_id, user_b_id) as u1, greatest(user_a_id, user_b_id) as u2, count(*) as pending_rows
from public.finanzapp_households where status = 'pending' and user_b_id is not null
group by 1, 2 having count(*) > 1;
select count(*) filter (where status = 'active' and user_b_id is null) as active_without_b,
       count(*) filter (where status = 'pending' and user_b_id is null) as orphan_pending,
       count(*) filter (where status = 'closed') as closed
from public.finanzapp_households;

-- (h) households with data attached (periods/snapshots/budgets) per status: info, shows what close/remove leaves behind
select h.status, count(distinct h.id) as households, count(distinct p.id) as periods, count(distinct s.id) as snapshots
from public.finanzapp_households h
left join public.finanzapp_periods p on p.household_id = h.id
left join public.finanzapp_household_snapshots s on s.household_id = h.id
group by h.status order by h.status;

-- (i) emails that would be ambiguous for the exact-match lookup (same email differing only by case): expect 0 rows
select lower(email), count(*) from public.finanzapp_users group by 1 having count(*) > 1;

-- (j) LOCK WAITERS: nobody holds or waits for locks on finanzapp_households / finanzapp_users, no idle-in-transaction
--     sessions. Expect 0 and 0 (re-run right before applying).
select count(*) from pg_locks l join pg_class c on c.oid = l.relation
where c.relname in ('finanzapp_households', 'finanzapp_users') and not l.granted;
select count(*) from pg_stat_activity
where state like 'idle in transaction%' and datname = current_database() and now() - state_change > interval '10 seconds';
```

3. Apply the two files in order (Supabase MCP `execute_sql` / SQL Editor). If one times out (5s lock timeout), check the catalog before retrying (idempotent).
4. Verification (read-only):

```sql
-- trigger function: search_path pinned, body md5 EQUAL to the pre-check (a), still secdef f, still not executable by API roles
select proname, prosecdef, proconfig, md5(prosrc) as body_md5,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc where oid = 'public.check_single_active_household()'::regprocedure;
-- expect prosecdef f, proconfig {"search_path=public, extensions, pg_temp"}, same md5, anon_exec f, auth_exec f

-- the 6 RPCs: secdef t / search_path "" / anon f / auth t; the internal builder: secdef f / anon f / auth f
select proname, pg_get_function_identity_arguments(oid) as args, prosecdef, proconfig,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_get_my_household', 'fz_request_household', 'fz_accept_household', 'fz_invite_household_member',
                  'fz_remove_household_member', 'fz_close_household', 'fz_household_json')
order by proname;

-- total fz_ functions: expect 64 (57 + 7); no PUBLIC execute on any fz_ function: expect 0
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';
select count(*) from pg_proc p
cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%' and a.grantee = 0;

-- every SECURITY DEFINER fz_ function pins search_path to empty: expect 0
select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
  and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false);

-- households: exactly 1 policy, 6 SELECT column grants for authenticated, no table-level grants, no write privileges,
-- anon has nothing: expect 1, 6, 0, 0, 0
select count(*) from pg_policies where tablename = 'finanzapp_households';
select count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name = 'finanzapp_households' and grantee = 'authenticated' and privilege_type = 'SELECT';
select count(*) from information_schema.role_table_grants
where table_name = 'finanzapp_households' and grantee in ('anon', 'authenticated');
select count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name = 'finanzapp_households' and grantee = 'authenticated' and privilege_type in ('INSERT', 'UPDATE');
select count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name = 'finanzapp_households' and grantee = 'anon';

-- no other table changed: still no table-level grants anywhere and RLS on everywhere: expect 0 and 0
select count(*) from information_schema.role_table_grants
where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');
select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
  and c.relname like 'finanzapp\_%' and not c.relrowsecurity;

-- the baseline (e) is unchanged (the apply writes no data)

-- functional check as a real household user (replace the uuid; rolls back, nothing is written):
begin;
select set_config('request.jwt.claims', '{"sub":"<your-user-uuid>","role":"authenticated"}', true);
set local role authenticated;
select public.fz_get_my_household();                       -- same household/status/emails the Go app shows
select id, status, user_a_id, user_b_id from public.finanzapp_households;   -- only rows where you are owner or invitee
rollback;
-- as a second, UNRELATED user: fz_get_my_household() is null and the table select returns 0 rows
```

5. Go keeps working (046 is metadata only; 047 adds a policy and grants for `authenticated`, which Go does not use, and functions): with the existing app build open the household screen (active household, members dialog) and confirm it loads as before; do NOT invite/accept/remove/close in production just to test.
6. C9.d (two-account E2E) is a later step, after C9.b and the remaining C9.a slices: invite -> accept -> shared budget split -> snapshot sync -> settle -> reopen -> remove member -> close.
7. Rollback if needed: apply `supabase/rollback/20250101000047_fz_households.down.sql`, then `supabase/rollback/20250101000046_fz_household_legacy_search_path.down.sql`. No data is touched; `FZ_DS_HOUSEHOLD` is still `http`.

## fz_periods and fz_settlements (20250101000048, 20250101000049, C9.a slices 2 and 3) - local only until C9.c

Local only. Slices 2 (periods) and 3 (settlement) of C9.a (remaining: snapshots, then policies/remaining tables). Ports `period_service.go` + `period_handler.go` (`GET/POST /households/{h}/periods`) and `settlement_service.go` + `settlement_row.go` + `settlement_handler.go` (`POST /households/{h}/periods/{p}/settle`, `GET /households/{h}/periods/{p}/settlement`). No Dart repository exists yet (C9.b); `FZ_DS_HOUSEHOLD` stays `http`.

| File | Content |
|---|---|
| `20250101000048_fz_periods.sql` | One SELECT policy `fz_periods_select` (`fz_is_active_member(household_id)`: ACTIVE members only) + column-level SELECT (`id, household_id, year, month, start_date, end_date, status, created_at`) for `authenticated`; NO client INSERT/UPDATE/DELETE. RPCs (SECURITY DEFINER, `search_path = ''`, caller only from `auth.uid()`, EXECUTE `authenticated` only): `fz_list_periods(p_household_id)`, `fz_create_period(p_household_id, p_year, p_month)`. Internal `fz_period_json(finanzapp_periods)` (EXECUTE revoked from every API role). |
| `20250101000049_fz_settlements.sql` | One SELECT policy `fz_settlements_select` (active member of the period's household, reads periods as the invoking role, so 048 is a prerequisite) + column-level SELECT on all 18 columns; NO client writes. RPCs (same discipline): `fz_toggle_settlement(p_period_id)`, `fz_get_settlement(p_period_id)`. Internal `fz_settlement_compute(uuid)` and `fz_settlement_row_json(finanzapp_settlements)` (EXECUTE revoked from every API role). No new table, no table-level grant. |

Down files: `supabase/rollback/20250101000049_fz_settlements.down.sql` then `..._048_fz_periods.down.sql` (049 first). Data is never touched by either.

### Response shapes (input for C9.b)

- `fz_list_periods(household)` -> jsonb ARRAY (`[]` when empty), newest first (`year desc, month desc`), each `{id, household_id, year, month, start_date, end_date, status, created_at}` with dates as `YYYY-MM-DDT00:00:00Z` (Go list format). `fz_create_period(household, year, month)` -> the same object for the (possibly pre-existing) period. `Period.fromJson` reads it as is. `PeriodRepository.createPeriod` returns void, so the Dart side ignores the body.
- `fz_get_settlement(period)` and `fz_toggle_settlement(period)` -> jsonb `{period_id, total_amount, share_a, share_b, paid_by_a, paid_by_b, diff_a, diff_b, debtor_id, creditor_id, balance, proportion_a, proportion_b}`; `debtor_id` / `creditor_id` are JSON null when balanced (`Settlement.fromJson` maps null to `''`). Numbers are JSON numerics (`350000.00` or `0.75`); the Dart side must read them as `num`. The Dart repository calls the RPCs with ONLY the period id; `getSettlement(householdId, periodId)` / `executeSettlement(householdId, periodId)` keep their signatures and ignore the household id.
- Error contract (`mapPostgrestError`): `FZ401` no session; `FZ400` validation (year outside 1900..2200, month outside 1..12, null); `FZ403` not an active member of the (period's) household, including nonexistent ids, pending / closed households and removed members; `FZ423` toggling a LOCKED period (maps to `PeriodClosedFailure`). All messages are Spanish.
- `executeSettlement` is a TOGGLE (as in Go): the first call settles, the next call on the same settled period reopens it. The UI must refresh the period list / preview after each call. Both members can do either direction.

### Go semantics ported (verbatim in behavior)

- Periods: a period is a calendar month of a household (`start_date` = first day, `end_date` = last day; the month number is the Bogota calendar month the caller asks for or, for transactions, the one `fz_tx_period_for` derives). A period created here and the one a household transaction creates for the same month are the SAME row (pgTAP-proven in both orders, including the Bogota boundary 2026-08-01 04:30 UTC = July).
- Settlement math (spec RPC-1, exact): incomes and payments are summed from the snapshot items of the period's (household, year, month) with `is_excluded = false` per payer (user_a / user_b; other or NULL payers are ignored). Proportion: `equal` -> 0.5, `custom` -> clamp(`custom_split_a`, 0, 1), `proportional` / any other / NO config row -> incomeA / (incomeA + incomeB), 0.5 when both are 0 (default 'proportional' since 025). `shareA = round(total * proportionA, 2)`, `shareB = round(total - shareA, 2)`, `diff = paid - share`, threshold `diff > 0.005` decides creditor / debtor / amount, else balanced (amount 0, no debtor, no creditor).
- Frozen row (`finanzapp_settlements`, one per period): incomes, total, proportions (stored with 4 decimals), responsibilities, paid, deltas, debtor, creditor, amount due, status `pending`. A READ of a settled period returns the stored (4-decimal) values; the settle / reopen / open-preview responses carry the unrounded proportions (same quirk as Go).
- Reopen: status back to `open` and the frozen row deleted in the same transaction; the response is a live preview over the CURRENT data.
- The snapshot is read AS IT IS. Go never synced it nor checked its freshness when settling, so: a period with no snapshot settles at zero (balanced, proportion 0.5, frozen row of zeros); a stale snapshot settles on its stale numbers. This slice does NOT use `sync_household_snapshot` (slice 4); the UI/user flow (sync, then settle) stays as it was.
- A settled period with no frozen row (legacy) reads as a live preview and can be reopened (the delete is a no-op).

### Intentional deltas vs the Go API - all eleven ACCEPTED by the user on 2026-10-13 (C9.c may proceed once all slices are in)

The user accepted all eleven deltas of slices 2 and 3 on 2026-10-13: idempotent create returning the existing row, year 1900..2200 / month 1..12 validation, household row `FOR SHARE` on create, FZ codes with Spanish messages (same FZ403 for a stranger and a nonexistent household), a locked period is neither settled nor reopened (FZ423), concurrent toggles serialize, EXACT `numeric` arithmetic instead of `float64` (the half-cent tie difference vs Go was explicitly accepted), uniform FZ403 for non-member / wrong household / pending / closed / removed / nonexistent period, RPCs take only the period id, the response omits Go's always-zero `id` and `created_at`, and active members can SELECT periods and settlements directly.

Slice 2 (periods):

1. **Create is idempotent.** An existing (household, year, month) returns that row untouched (any status, even settled) instead of Go's HTTP 409 on the unique violation. Race-safe (`ON CONFLICT DO NOTHING` + re-select; 6 parallel sessions on a fresh month -> one row, one id).
2. **Validation.** Year 1900..2200 and month 1..12, else `FZ400` (Go stored anything, e.g. month 0 or 13, with `time.Date` normalizing only the dates).
3. **Locking.** `fz_create_period` takes the household row `FOR SHARE`, so a concurrent remove / close (`FOR UPDATE`) serializes with it. Go checked membership and wrote without a lock.
4. **Error vocabulary.** Stable FZ codes + Spanish messages (Go: plain-text 403/400/500). Stranger and nonexistent household are both `FZ403`, as in Go.

Slice 3 (settlement):

5. **Locked periods are not toggled.** Go treated `locked` as "not settled": the first toggle turned it into `settled` and the next one into `open`, bypassing the lock. Now `FZ423` and nothing changes. (Nothing in Go's code ever sets `locked`, so no production period is expected to be affected; check (f) below.)
6. **Concurrent toggles serialize.** Household `FOR SHARE` + period `FOR UPDATE`: two simultaneous toggles behave like two sequential Go calls (settle, then reopen) instead of both freezing; a concurrent remove / close waits for the toggle. Real two-session check: the second toggle blocked until the first committed, then reopened; a third-session remove waited for both.
7. **Exact decimal arithmetic.** `numeric` instead of Go's `float64`. Identical on every spec fixture; differs only when a half-cent tie is misrepresented in binary: Go `round(1.15 * 0.5, 2)` gives 0.57 (1.15 is 1.14999...), the RPC gives 0.58 (round half away from zero on the exact value, spec RPC-14). The sums are exact in both (numeric(15,2) columns).
8. **Uniform denial.** Non-member, period of another household, pending / closed household, removed member and nonexistent period all answer the same `FZ403` "No tienes acceso a este periodo" (Go: 403 for a stranger or a mismatched household, a 500 "period not found" for a missing id).
9. **Household id is derived from the period.** The RPCs take the period id only; Go's route carried both and rejected a mismatch, which can no longer happen.
10. **Response omits `id` and `created_at`.** Go always sent a zero UUID and a zero time for them; the Dart `Settlement` never read them.
11. **Policy visibility.** The client can now read `finanzapp_periods` and `finanzapp_settlements` directly (active members of the household only; the frozen row includes both incomes and the debtor / creditor ids). Go exposed no such path.

### Verified locally

`supabase db reset` OK; `supabase test db`: 24 files, 1741 tests pass (baseline for these slices: 22 files, 1547). New files: `22_periods.test.sql` (85) and `23_settlement.test.sql` (109). RED observed first for both (22: every list/create/catalog assertion failing with `function public.fz_list_periods(unknown) does not exist`; 23: fixtures loaded, 23 of the first 33 assertions failing and the file aborting at the first call to the missing `fz_get_settlement`). Mutation checks on the GREEN suites: periods (list order asc, active-status check removed, month check removed, policy `using (true)`) and settlement (`round` -> `trunc`, clamp removed, threshold 0.005 -> 0.015, excluded filter removed, equal 0.5 -> 0.4, zero-income branch removed, locked check removed, delete on reopen removed) each failed the expected assertions. Money fixtures (spec RPC-1) pass exactly: proportional 3,000,000 / 1,000,000 with expenses 400,000 / 600,000 -> shares 750,000 / 250,000, diffs -350,000 / +350,000, creditor B, debtor A, amount due 350,000; equal 50/50; custom 1.4 -> proportion 1 (and -0.3 -> 0, 0.6 -> 60/40); zero income -> 0.5 (with and without a config row); 100.01 -> 50.01 / 50.00; balanced -> amount 0 with NULL debtor / creditor; excluded, non-member and payer-less items ignored; one cent total -> 0.01 / 0 balanced; 0.03 -> 0.02 / 0.01 with a 0.01 creditor amount (threshold); atomicity (a failing settlement INSERT leaves the period open with no row; a failing DELETE on reopen leaves it settled with its row). Migrations: apply, re-apply, down x2, chain down (049 then 048) and up again OK. Real concurrency checks OK (6 parallel `fz_create_period` -> one row; two toggles + a remove serialized).

### Production apply (C9.c, slices 2 and 3) - user runs, NOT applied by the agent

Files, in this order, both idempotent with `lock_timeout = 5s` (apply them together with, or after, the slice 1 files 046 and 047; 048 needs 029 and 047, 049 needs 048): (1) `supabase/migrations/20250101000048_fz_periods.sql`, (2) `supabase/migrations/20250101000049_fz_settlements.sql`. They take brief table-level locks for `CREATE POLICY` / `GRANT` on `finanzapp_periods` and `finanzapp_settlements` (small tables) and fail fast after 5s. No data is written. The Go API is unaffected (it uses a role that bypasses RLS; the new policies and grants are for `authenticated`).

0. The deltas 1-11 above are ACCEPTED (user, 2026-10-13). C9.c itself needs the user's explicit go-ahead; apply these two files together with the whole C9.c plan below (046 to 052, in order).
1. Backup first (T0.7 procedure, new dated folder). Nothing here changes data.
2. Pre-checks (all read-only):

```sql
-- (a) prerequisites exist: expect 4 rows (fz_is_active_member, fz_tx_period_for, fz_get_my_household from 047, check_period_locked)
select proname, prosecdef, proconfig from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_is_active_member', 'fz_tx_period_for', 'fz_get_my_household', 'check_period_locked') order by proname;

-- (b) none of the new objects exists yet: expect 0 rows
select proname from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_list_periods', 'fz_create_period', 'fz_period_json', 'fz_toggle_settlement', 'fz_get_settlement',
                  'fz_settlement_compute', 'fz_settlement_row_json');

-- (c) baseline fz_ function count before: expect 64 (57 + the 7 of slice 1); after both files it must be 71
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';

-- (d) RLS on, ZERO policies and ZERO grants to API roles today on both tables: expect t, t, 0, 0, 0, 0
select relname, relrowsecurity from pg_class where oid in ('public.finanzapp_periods'::regclass, 'public.finanzapp_settlements'::regclass) order by relname;
select tablename, count(*) from pg_policies where tablename in ('finanzapp_periods', 'finanzapp_settlements') group by 1;
select table_name, count(*) from information_schema.role_table_grants
where table_name in ('finanzapp_periods', 'finanzapp_settlements') and grantee in ('anon', 'authenticated') group by 1;

-- (e) BASELINES (record them; after the apply the same queries must return identical numbers - the apply writes no data)
select status, count(*) as periods, min(year * 100 + month) as first_ym, max(year * 100 + month) as last_ym
from public.finanzapp_periods group by status order by status;
select h.status as household_status, p.status as period_status, count(*) as periods
from public.finanzapp_periods p join public.finanzapp_households h on h.id = p.household_id group by 1, 2 order by 1, 2;
select s.status, count(*) as settlements, sum(s.amount_due) as total_amount_due, count(*) filter (where s.amount_due = 0) as balanced
from public.finanzapp_settlements s group by s.status order by 1;
select count(*) as total_settlements from public.finanzapp_settlements;

-- (f) data shapes the new rules treat specially (info). LOCKED periods (delta 5): expect 0 (Go never sets 'locked').
select count(*) as locked_periods from public.finanzapp_periods where status = 'locked';
-- periods whose month is outside 1..12 or year outside 1900..2200 (Go stored anything; the RPCs never create them): expect 0
select id, household_id, year, month from public.finanzapp_periods where month not between 1 and 12 or year not between 1900 and 2200;
-- consistency Go maintained: settled periods WITHOUT a frozen row (read as a preview) and frozen rows of NON-settled periods
-- (reopen deletes them; a row on an open period would be stale). Record both.
select count(*) filter (where s.id is null) as settled_without_row from public.finanzapp_periods p
left join public.finanzapp_settlements s on s.period_id = p.id where p.status = 'settled';
select count(*) as rows_on_non_settled_periods from public.finanzapp_settlements s
join public.finanzapp_periods p on p.id = s.period_id where p.status <> 'settled';

-- (g) budget configs the math reads: households with a config, split methods, custom splits outside 0..1 (clamped, info),
--     NULL split_method / custom_split_a (treated as proportional / 0.5, info)
select split_method, count(*) as configs, count(*) filter (where custom_split_a < 0 or custom_split_a > 1) as custom_out_of_range,
       count(*) filter (where custom_split_a is null) as custom_null
from public.finanzapp_budget_configs where household_id is not null group by 1 order by 1;

-- (h) settled periods and their snapshot: a settled period whose snapshot no longer exists or has no items (info)
select p.id, p.year, p.month, (select count(*) from public.finanzapp_household_snapshots hs
  where hs.household_id = p.household_id and hs.year = p.year and hs.month = p.month) as snapshots
from public.finanzapp_periods p where p.status = 'settled' order by p.year, p.month;

-- (i) LOCK WAITERS: nobody holds or waits for locks on the three tables, no idle-in-transaction sessions.
--     Expect 0 and 0 (re-run right before applying).
select count(*) from pg_locks l join pg_class c on c.oid = l.relation
where c.relname in ('finanzapp_periods', 'finanzapp_settlements', 'finanzapp_households') and not l.granted;
select count(*) from pg_stat_activity
where state like 'idle in transaction%' and datname = current_database() and now() - state_change > interval '10 seconds';
```

3. Apply the two files in order (Supabase MCP `execute_sql` / SQL Editor). If one times out (5s lock timeout), check the catalog before retrying (idempotent).
4. Verification (read-only):

```sql
-- the 4 API RPCs: secdef t / search_path "" / anon f / auth t; the 3 internal helpers: anon f / auth f
select proname, pg_get_function_identity_arguments(oid) as args, prosecdef, proconfig,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('fz_list_periods', 'fz_create_period', 'fz_toggle_settlement', 'fz_get_settlement',
                  'fz_period_json', 'fz_settlement_compute', 'fz_settlement_row_json')
order by proname;

-- total fz_ functions: expect 71 (64 + 7); no PUBLIC execute on any fz_ function: expect 0
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';
select count(*) from pg_proc p
cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%' and a.grantee = 0;

-- every SECURITY DEFINER fz_ function pins search_path to empty: expect 0
select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
  and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false);

-- periods: 1 policy, 8 SELECT column grants, settlements: 1 policy, 18 SELECT column grants; no table-level grants and no
-- INSERT / UPDATE column privileges for API roles on either: expect 1, 8, 1, 18, 0, 0, 0
select count(*) from pg_policies where tablename = 'finanzapp_periods';
select count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name = 'finanzapp_periods' and grantee = 'authenticated' and privilege_type = 'SELECT';
select count(*) from pg_policies where tablename = 'finanzapp_settlements';
select count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name = 'finanzapp_settlements' and grantee = 'authenticated' and privilege_type = 'SELECT';
select count(*) from information_schema.role_table_grants
where table_name in ('finanzapp_periods', 'finanzapp_settlements') and grantee in ('anon', 'authenticated');
select count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name in ('finanzapp_periods', 'finanzapp_settlements')
  and grantee in ('anon', 'authenticated') and privilege_type in ('INSERT', 'UPDATE');
select count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name in ('finanzapp_periods', 'finanzapp_settlements') and grantee = 'anon';

-- no other table changed: still no table-level grants anywhere and RLS on everywhere: expect 0 and 0
select count(*) from information_schema.role_table_grants
where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');
select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
  and c.relname like 'finanzapp\_%' and not c.relrowsecurity;

-- the baselines (e) are unchanged (the apply writes no data)

-- functional check as a real household member (replace the uuids; EVERYTHING rolls back, nothing is written):
begin;
select set_config('request.jwt.claims', '{"sub":"<your-user-uuid>","role":"authenticated"}', true);
set local role authenticated;
select public.fz_list_periods('<your-household-uuid>');          -- same periods, newest first, as the Go app shows
select * from public.finanzapp_periods;                           -- only your household's periods
select public.fz_get_settlement('<a-settled-period-uuid>');       -- the FROZEN numbers the Go screen shows
select public.fz_get_settlement('<an-open-period-uuid>');         -- the live preview (compare with the Go preview)
-- optional, still inside the transaction: settle an OPEN period and reopen it; the rollback below undoes both
-- select public.fz_toggle_settlement('<an-open-period-uuid>');
rollback;
-- as a second, UNRELATED user: fz_list_periods(<your household>) raises FZ403 and the table selects return 0 rows
```

5. Go keeps working (048 and 049 add policies and grants for `authenticated`, which Go does not use, and functions): with the existing app build open the periods / settlement screen (preview of an open period, frozen numbers of a settled one) and confirm it loads as before; do NOT settle / reopen in production just to test (a rolled-back transaction above is the safe check).
6. C9.d (two-account E2E) is a later step, after C9.b and the remaining C9.a slices: invite -> accept -> shared budget split -> snapshot sync -> settle -> reopen -> remove member -> close.
7. Rollback if needed: apply `supabase/rollback/20250101000049_fz_settlements.down.sql`, then `supabase/rollback/20250101000048_fz_periods.down.sql`. No data is touched (frozen rows and period statuses stay); `FZ_DS_HOUSEHOLD` is still `http`.

## fz_snapshots, fz_household_items and the household policy matrix (20250101000050, 20250101000051, 20250101000052, C9.a slices 4 and 5) - local only until C9.c

Local only. Slice 4 (snapshots) and slice 5 (remaining policies/grants review) of C9.a; with them the SQL side of C9.a is complete locally. Ports `household_snapshot_service.go` + `period_guard.go` + `household_snapshot_handler.go` (`POST /households/{h}/sync`, `POST /households/{h}/clear`, `GET /households/{h}/snapshot`, `PUT/DELETE /household-items/{id}`) and the legacy SQL function `sync_household_snapshot` (migration 015, UNCHANGED). No Dart repository exists yet (C9.b); `FZ_DS_HOUSEHOLD` stays `http`.

| File | Content |
|---|---|
| `20250101000050_fz_snapshot_legacy_search_path.sql` | Metadata only: `alter function sync_household_snapshot(uuid,int,int) set search_path = public, extensions, pg_temp`, guarded with `to_regprocedure`. Body untouched (pgTAP asserts `md5(prosrc) = 388e93a827bdfa84c3def38485133f5c`), still SECURITY INVOKER, EXECUTE still revoked from every API role. No time zone is pinned on the legacy function itself. |
| `20250101000051_fz_snapshots.sql` | SELECT policies `fz_household_snapshots_select` (`fz_is_active_member(household_id)`) and `fz_household_items_select` (active member of the snapshot's household) + column-level SELECT on all 11 columns of each table; NO client INSERT/UPDATE/DELETE. RPCs (SECURITY DEFINER, `search_path = ''`, caller only from `auth.uid()`, EXECUTE `authenticated` only): `fz_sync_household_snapshot(p_household_id, p_year, p_month) -> uuid`, `fz_clear_household_snapshot(p_household_id, p_year, p_month) -> void`, `fz_get_household_snapshot(p_household_id, p_year, p_month) -> jsonb`. Internal `fz_snapshot_assert_open` and `fz_household_snapshot_json` (EXECUTE revoked from every API role). |
| `20250101000052_fz_household_items.sql` | RPCs (same discipline): `fz_update_household_item(p_item_id, p_amount, p_description, p_is_excluded) -> void`, `fz_delete_household_item(p_item_id) -> void`. No table change. |

Down files: `supabase/rollback/20250101000052_fz_household_items.down.sql`, then `..._051_fz_snapshots.down.sql`, then `..._050_fz_snapshot_legacy_search_path.down.sql` (newest first). Data is never touched by any of them.

### Slice 5 result: nothing was missing

The review of every client-reachable surface of the six household tables against the production audit (2026-10-13) found exactly the intended state, so slice 5 adds NO migration, only the catalog guard `supabase/tests/27_household_policy_matrix.test.sql` (52 asserts): RLS enabled and NOT forced on all six tables (Go's owner role keeps bypassing it, D7); no table-level grants for anon / authenticated / PUBLIC; exactly one permissive SELECT policy for `authenticated` per table (`fz_households_select_party`, `fz_periods_select`, `fz_settlements_select`, `fz_household_snapshots_select`, `fz_household_items_select`) and none on `finanzapp_transaction_audit_log`; exactly the intended column-level SELECT grants (households 6, periods 8, settlements 18, snapshots 11, items 11, audit log 0); no INSERT/UPDATE/REFERENCES column privilege and no DELETE/TRUNCATE/TRIGGER for any client role; the 15 household RPCs authenticated-only, SECURITY DEFINER with an empty search_path and no identity parameter; the 7 internal helpers and the 2 legacy functions (`sync_household_snapshot`, `check_single_active_household`) executable by nobody; behavior for an active member, the partner, another household, an outsider, a pending invitee (sees only the household row) and a closed-household party (sees only the household row, policy 047); anon denied everywhere. The guard fails if a later migration widens any of this (mutation-checked with 8 mutants: anon grant, UPDATE column grant, extra PUBLIC policy, RLS disabled, legacy function granted, audit-log column grant, a missing column grant, FORCE RLS).

**Reported, NOT changed: duplicate unique index.** `finanzapp_household_snapshots` has the constraint-backed index `finanzapp_household_snapshots_household_id_year_month_key` AND the plain unique index `idx_finanzapp_household_snapshots_household_year_month` on the same `(household_id, year, month)` (production has both, created by 015 on top of the table's original constraint). The second one is redundant write overhead on a tiny table, not a risk: dropping it is safe (`ON CONFLICT (household_id, year, month)` in the legacy function infers either index, the constraint stays) but the task for this slice was to report it, so it was NOT dropped. Optional cleanup for a later migration: `drop index if exists public.idx_finanzapp_household_snapshots_household_year_month;`.

### Response shapes (input for C9.b)

- `fz_sync_household_snapshot` -> the snapshot id as a JSON string (Go: `{"id": "..."}`). `fz_clear_household_snapshot`, `fz_update_household_item`, `fz_delete_household_item` -> void (HTTP 200/204 without a body; Go: empty 200).
- `fz_get_household_snapshot(household, year, month)` -> `{"snapshot": {id, household_id, year, month, status, total_income_a, total_income_b, total_expenses, balance, created_at, updated_at}, "items": [{id, snapshot_id, original_transaction_id, user_id, amount, type, description, category, date, is_excluded, created_at}]}`; items newest first (`date desc`, then `created_at desc, id desc`); `items` is `[]` for an empty snapshot; timestamps are ISO UTC (`2026-05-31T23:59:59.000000Z`, parsed by `DateTime.parse`); amounts are JSON numerics (the Dart models read them as `num`); `description`, `category`, `user_id`, `original_transaction_id` can be JSON null. This is exactly what `HouseholdSnapshot.fromJson` / `HouseholdItem.fromJson` read.
- Errors (`mapPostgrestError`): `FZ401` no session; `FZ400` year/month out of range or an item amount that is null, <= 0 or beyond `numeric(15,2)`; `FZ403` not an active member of the (item's) household, including nonexistent ids, pending / closed households and removed members; `FZ404` get/clear of a month without a snapshot (get -> `NotFoundFailure`, which the interface documents for "no snapshot yet"); `FZ423` sync / clear / update / delete on a settled or locked period (maps to `PeriodClosedFailure`, as the Http impl does for HTTP 409). All messages are Spanish.
- The Dart repository must call the RPCs with the household id for sync / clear / get (the routes carried it) and with ONLY the item id for update / delete.

### Go semantics ported (verbatim in behavior)

- Sync: caller is an ACTIVE member; the period with the same natural key `(household_id, year, month)` must not be `settled`/`locked` (no period at all is allowed); then the UNCHANGED legacy function runs: upsert of the snapshot (`updated_at` bumped), insert of the items not copied yet (type income/expense only; household transactions OR incomes of either member of any context; category = the budget's category when the transaction has a budget), totals recomputed over the NON-excluded items (`total_income_a/b` per member, `total_expenses`, `balance = incomes - expenses`). Existing items are never updated: edited amounts and exclusions survive a re-sync; an item deleted by hand is copied AGAIN by the next sync (its transaction still exists); excluded items are not duplicated. Sync does not create a period and never changes any status.
- Clear: same membership and period guard; the snapshot must exist; its items are deleted, its totals are zeroed and its status goes back to `open` (even if it was `locked`/`settled`: the guard looks at the PERIOD, never at the snapshot status).
- Get: ACTIVE member; reading is never guarded by the period.
- Update item: the amount must be `> 0` (checked FIRST, before any lookup, so even an outsider gets the validation error); ANY active member of the item's household may edit ANY item of it (item -> snapshot -> household; there is no per-owner rule in Go); amount, description and `is_excluded` are overwritten and nothing else changes; a null description is stored as `''` and a null flag as `false` (Go decoded missing fields to zero values). Delete item: same membership and period guard, hard delete.
- Neither update nor delete recomputes the snapshot totals; the next sync does (the settlement of 049 reads the items directly, so a settle after an edit uses the edited numbers; pgTAP-proven).
- Settlement interaction (pgTAP-proven): sync after settle is `FZ423`; reopen allows it again; settle after a sync uses the synced numbers (3,000 / 1,000 incomes with 400 / 600 expenses -> due 350, proportion 0.75).

### THE TIME ZONE QUIRK - kept as Go parity (user decision 2026-10-14: the snapshot month window stays UTC, as the app behaved before)

`sync_household_snapshot` builds its month window with `make_timestamptz(year, month, 1, 0, 0, 0)` in the SESSION time zone and ends it ONE SECOND before the next month (`BETWEEN start AND start + 1 month - 1 second`). Production sessions run in UTC (the audit found no time zone override; the local stack is UTC too), so the app has always synced the UTC month, NOT the America/Bogota month, and a transaction in the last second of the month (23:59:59.xxx after the whole second) is never copied. The wrapper `fz_sync_household_snapshot` pins `TimeZone = 'UTC'` (function-level `SET`, like 042), so it never depends on the caller's session and reproduces the previous behavior exactly (pgTAP: a Bogota session still gets the UTC window; the first instant of June UTC belongs to June). The spec has no snapshot-specific time rule (RPC-10 says nothing about the window; RPC-14 is the general "month/period boundaries in Bogota" rule), so per the standing rule (exact parity unless the spec says otherwise) the quirk was kept, NOT fixed, and no conflict was declared. Visible consequence to be aware of: periods and transactions use Bogota months, so a household transaction between 19:00 and 24:00 Bogota on the last day of a month sits in that month's PERIOD but in the NEXT month's snapshot window. Fixing it needs a new function with a Bogota window and a product decision on how existing snapshots are re-synced; it is NOT part of this change.

### Intentional deltas vs the Go API - all seven (12-18) ACCEPTED by the user on 2026-10-14 (slice 4)

12. **Validation.** Year 1900..2200 and month 1..12 on sync, clear and get, else `FZ400` (Go: zeros rejected only on get / clear, sync sent anything to SQL and answered 500 for month 13). Item amounts beyond `numeric(15,2)` are `FZ400` (Go: 500). The `> 0` amount rule is Go's own and is kept.
13. **Clear of a month without a snapshot raises `FZ404`** (Go: 500 "sql: no rows"). Get without a snapshot is `FZ404` too (Go: 404 for ANY error, including real 500s); the Dart side maps it to the documented "no snapshot yet" `NotFoundFailure`.
14. **Locking.** Household row `FOR SHARE`, then the period row `FOR SHARE`, then snapshot / item rows `FOR UPDATE`, always in that order; the settlement toggle (049) takes household `FOR SHARE` then period `FOR UPDATE` and never locks items, so there is no cycle. A sync / edit waits for a running settle (then answers `FZ423`), a settle waits for a running sync / edit (then settles the new numbers). When no period existed at the start, sync re-checks after writing, so a period created and settled in between aborts the sync. Go checked the status and wrote without locks. Real two-session checks and a 150-operation 6-session soak (sync / clear / get / update / delete / toggle at random): no deadlock, only expected `FZ423` / `FZ403`.
15. **Uniform denial and error vocabulary.** Non-member, other household, pending, closed, removed, deleted and nonexistent household / item all answer the same `FZ403` ("No tienes acceso a este hogar" / "No tienes acceso a este elemento"); stable FZ codes with Spanish messages instead of Go's plain-text bodies.
16. **Atomicity.** Sync and clear are single transactions (a failing item insert / delete leaves no snapshot row and no partial totals; pgTAP-proven). In Go, sync was already one SQL function but clear opened its own transaction; no behavior change beyond the extra guards.
17. **Item ordering and timestamps.** Items newest first with deterministic ties (`created_at`, `id`) and ISO-UTC timestamps (Go: `ORDER BY date DESC` with undefined ties, RFC3339).
18. **Policy visibility.** The client can now read `finanzapp_household_snapshots` and `finanzapp_household_items` directly (active members of the household only). Go exposed no such path.

Product decisions, all KEPT AS BEFORE by the user on 2026-10-14: (1) the snapshot month window stays UTC (legacy quirk (d) below); (2) any active member can edit or delete any household item, including the partner's (quirk (b)); (3) item edits and deletes leave the snapshot totals stale until the next sync, and a deleted item reappears on the next sync (quirk (a)).

Not deltas (Go quirks kept on purpose, flagged for the product owner): (a) edits and deletes leave the snapshot totals stale until the next sync, and a deleted item comes back on the next sync; (b) any active member can edit or delete the PARTNER's items, including their income (which changes the proportional split) - Go never had a per-owner rule, so spec RLS-3's "member edits others' item where Go required ownership" does not apply; an owner-only rule would be a new product rule; (c) the guard is the period status, never the snapshot status; (d) the UTC window quirk above.

### Verified locally

`supabase db reset` OK; `supabase test db`: 28 files, 2029 tests pass (baseline for these slices: 24 files, 1741). New files: `24_snapshot_search_path.test.sql` (8), `25_snapshots.test.sql` (148), `26_household_items.test.sql` (80), `27_household_policy_matrix.test.sql` (52). RED observed first: 24 -> 4 of 8 failing (`have: NULL` proconfig; 42P01 from an empty search_path; snapshot not created); 25 -> fixtures loaded, catalog / policy / grant assertions failing and the script aborting at the first call to the missing `fz_sync_household_snapshot`; 26 -> every call failing with `function public.fz_update_household_item(...) does not exist`; 27 is a guard over existing state, so its evidence is the mutation checks (8 mutants, each failing the expected assertions). Mutation checks on the GREEN suites: snapshots (sync guard removed from both places -> 6 failures, clear status kept, clear delete removed, time zone pin changed to Bogota -> failures in the window assertions, get membership removed, guard only on settled, ordering ascending) and items (period guard removed, amount `>= 0`, member check removed, pending accepted, null description kept, extra column written) each failed the expected assertions. The second period check inside sync is only observable under concurrency (a single session cannot create and settle a period mid-call), so it was verified with the real two-session test instead. Migrations: apply, re-apply, down x2, chain down (052, 051, 050) and up again OK. Real concurrency: toggle holding the period lock while a sync waited -> `FZ423`, no snapshot created; a sync holding its lock while a toggle waited -> the toggle settled the synced numbers; the same for an item edit; soak OK (no deadlock).

## C9.b - Supabase household, period and snapshot repositories (Dart, local only) - `FZ_DS_HOUSEHOLD` stays `http`

`FZ_DS_HOUSEHOLD=supabase` now selects three Supabase implementations that satisfy the existing interfaces exactly (same signatures, same returned models). Every call goes through `supabaseCall` (session retry + `mapPostgrestError`); identity is always `auth.uid()` on the server, no user id is ever sent.

| Repository | RPCs (parameters) |
|---|---|
| `SupabaseHouseholdRepository` (`lib/features/household/data/`) | `fz_get_my_household()` (SQL `null` -> `null`), `fz_request_household(p_email)`, `fz_accept_household(p_household_id)`, `fz_invite_household_member(p_household_id, p_email)`, `fz_remove_household_member(p_household_id, p_member_id)` |
| `SupabasePeriodRepository` (`lib/features/periods/data/`) | `fz_list_periods(p_household_id)`, `fz_create_period(p_household_id, p_year, p_month)`, `fz_get_settlement(p_period_id)`, `fz_toggle_settlement(p_period_id)` |
| `SupabaseHouseholdSnapshotRepository` (`lib/features/household/data/`) | `fz_sync_household_snapshot` / `fz_clear_household_snapshot` / `fz_get_household_snapshot` (`p_household_id, p_year, p_month`), `fz_update_household_item(p_item_id, p_amount, p_description, p_is_excluded)`, `fz_delete_household_item(p_item_id)` |

Notes:

- `executeSettlement` is a TOGGLE (as in Go): settle, then reopen. `getSettlement` / `executeSettlement` ignore their `householdId` (the household is derived from the period). `createPeriod` is idempotent. `updateItem` / `deleteItem` send only the item id. `getSnapshot` maps `FZ404` to `NotFoundFailure` ("no snapshot yet") and returns the same `{'snapshot', 'items'}` map as the Http one. Numbers are JSON numerics read as `num`.
- `fz_close_household` has no method in `HouseholdRepository` (the app has no close action, neither did the Http implementation); it is exercised in the live suite through the RPC directly.
- Error mapping the UI sees: `FZ423` -> `PeriodClosedFailure`, `FZ403` -> `ForbiddenFailure`, `FZ404` -> `NotFoundFailure`, `FZ409` -> `ConflictFailure`, `FZ400` -> `ValidationFailure`, network/timeout -> `NetworkFailure`. The household screens show `Error: $e`, i.e. the Spanish SQL message.

UI changes (the only ones):

1. **Accept is invitee-only (accepted slice-1 delta 1).** `household_screen.dart` shows "Aceptar Invitación" for a pending household only to the invitee (`household.userBId == current user id`; the requester is always `user_a`); the requester sees the waiting text without the button. The current user id comes from `UserRepository.getMe()` (`householdCurrentUserIdProvider`), so it is correct with BOTH data sources. While the user id is unknown (loading or failed) nobody is offered the button.
2. **Empty month detection.** `household_history_screen.dart` showed the "Este mes no ha sido iniciado" empty state when the snapshot error TEXT contained `404` (the Http `NotFoundFailure` text says so). The Supabase failure carries the Spanish SQL message, so the check is now `e is NotFoundFailure || text contains '404'` (same behavior for Http, correct for Supabase). Widget test covers it.

Tests: transport twins `test/features/household/supabase_household_repository_test.dart`, `supabase_household_snapshot_repository_test.dart`, `test/features/periods/supabase_period_repository_test.dart` (RPC names, argument shapes, mapping of FZ400/401/403/404/409/423, offline, timeout, unknown error without SQL text, malformed payloads, no session = no request); seam test selects all three with one flag; widget tests `household_screen_test.dart`; shared contracts `test/contract/{household,period,snapshot}_contract_test.dart` run the Http and Supabase drivers. Contract scenarios skipped on the Http driver, each with its reason (accepted deltas): the requester accepting their own request (Go allowed it), settling a LOCKED period (Go bypassed the lock) and creating an existing period (Go answered 409, Supabase is idempotent). Live suite `test_live/household_live_test.dart` (14 tests against the local stack with real users, no privileged fixtures): request -> accept invitee-only, validations, concurrent accepts, leave / invite into the free slot / remove / admin cannot leave, close, full lifecycle with the spec numbers (incomes 3,000,000 / 1,000,000, expenses 400,000 / 600,000 -> A owes 350,000 to B), settle -> FZ423 on sync / clear / update / delete -> reopen -> edit -> totals stale and deleted item reappears (kept as before) -> clear -> remove -> close, balanced split, concurrent toggles, parallel period creation, validation ranges, outsider / pending invitee / anon denied on every call, direct table reads and denied direct writes, random 24-operation soak.

C9.d two-account checklist (user): with `--dart-define=FZ_DS_HOUSEHOLD=supabase` on both phones: A sends the invitation by email (A must NOT see "Aceptar Invitación"), B sees the button and accepts; both open the household history; add household transactions on both; "Iniciar Historial" (sync) in a month without a snapshot, then sync again; compare the preview with the Go build; settle, check that sync / edit / delete now say the period is settled, reopen; remove B and confirm B's open screen shows an error or empty state; close the household.

## C9.c - combined production apply plan for C9.a (046 to 052) - user runs, NOT applied by the agent

Prerequisite state in production: migrations through 045 applied (prod fz_ function count 57). Seven files, in THIS order, all idempotent, each with `lock_timeout = 5s`:

| # | File | Needs | Locks (brief) |
|---|---|---|---|
| 1 | `supabase/migrations/20250101000046_fz_household_legacy_search_path.sql` | 028 | `ALTER FUNCTION` on `check_single_active_household` |
| 2 | `supabase/migrations/20250101000047_fz_households.sql` | 029, 046 | policy / grants on `finanzapp_households` |
| 3 | `supabase/migrations/20250101000048_fz_periods.sql` | 029, 047 | policy / grants on `finanzapp_periods` |
| 4 | `supabase/migrations/20250101000049_fz_settlements.sql` | 048 | policy / grants on `finanzapp_settlements` |
| 5 | `supabase/migrations/20250101000050_fz_snapshot_legacy_search_path.sql` | 015 | `ALTER FUNCTION` on `sync_household_snapshot` |
| 6 | `supabase/migrations/20250101000051_fz_snapshots.sql` | 047, 048, 050 | policies / grants on snapshots and items |
| 7 | `supabase/migrations/20250101000052_fz_household_items.sql` | 051 | none (functions only) |

No data is written by any of them. The Go API is unaffected: it uses a role that bypasses RLS, the new policies and grants are for `authenticated`, and the two legacy functions only gain a `search_path` setting (bodies unchanged). Deltas: slice 1 (1-8, decisions A-C) and slices 2-3 (1-11) are ACCEPTED (user, 2026-10-13); the slice 4 deltas (12-18) and the three snapshot product decisions are ACCEPTED / KEPT AS BEFORE (user, 2026-10-14). C9.b (the Dart repositories) is done locally; C9.c itself needs the user's explicit go-ahead. Do NOT apply anything until then.

1. Backup first (T0.7 procedure, new dated folder, verify the dump is non-empty and lists 19 tables). Nothing here changes data.
2. Pre-checks (all read-only; save the output):

```sql
-- (a) prerequisites: expect fz_is_active_member, fz_is_household_party, fz_tx_period_for, check_period_locked,
--     check_single_active_household, sync_household_snapshot (6 rows). The two legacy functions must still be INVOKER with
--     NO proconfig and the original bodies (comment-stripped md5 values are in the audit fn_md5.tsv if the raw md5 differs):
--     sync_household_snapshot 388e93a827bdfa84c3def38485133f5c, check_single_active_household d7c58306...
select proname, prosecdef, proconfig, md5(prosrc) as body_md5 from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('fz_is_active_member', 'fz_is_household_party', 'fz_tx_period_for', 'check_period_locked',
                  'check_single_active_household', 'sync_household_snapshot') order by proname;

-- (b) none of the new objects exists yet: expect 0 rows
select proname from pg_proc where pronamespace = 'public'::regnamespace and proname in (
  'fz_household_json', 'fz_get_my_household', 'fz_request_household', 'fz_accept_household', 'fz_invite_household_member',
  'fz_remove_household_member', 'fz_close_household', 'fz_list_periods', 'fz_create_period', 'fz_period_json',
  'fz_toggle_settlement', 'fz_get_settlement', 'fz_settlement_compute', 'fz_settlement_row_json',
  'fz_sync_household_snapshot', 'fz_clear_household_snapshot', 'fz_get_household_snapshot', 'fz_snapshot_assert_open',
  'fz_household_snapshot_json', 'fz_update_household_item', 'fz_delete_household_item');

-- (c) baseline fz_ function count: expect 57 before; 78 after all seven files (+7 slice 1, +7 slices 2-3, +7 slices 4)
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';

-- (d) RLS on and ZERO policies / grants for API roles on the six tables today:
--     expect six rows with relrowsecurity t, no policy rows, no grant rows
select relname, relrowsecurity, relforcerowsecurity from pg_class
where oid in ('public.finanzapp_households'::regclass, 'public.finanzapp_periods'::regclass, 'public.finanzapp_settlements'::regclass,
              'public.finanzapp_household_snapshots'::regclass, 'public.finanzapp_household_items'::regclass,
              'public.finanzapp_transaction_audit_log'::regclass) order by relname;
select tablename, policyname from pg_policies
where tablename in ('finanzapp_households', 'finanzapp_periods', 'finanzapp_settlements', 'finanzapp_household_snapshots',
                    'finanzapp_household_items', 'finanzapp_transaction_audit_log');
select table_name, grantee, count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name in ('finanzapp_households', 'finanzapp_periods', 'finanzapp_settlements',
      'finanzapp_household_snapshots', 'finanzapp_household_items', 'finanzapp_transaction_audit_log')
  and grantee in ('anon', 'authenticated', 'PUBLIC') group by 1, 2;

-- (e) BASELINES (record them; after the apply the same queries must return identical numbers - nothing writes data)
select status, count(*) as households, count(*) filter (where user_b_id is null) as without_partner from public.finanzapp_households group by 1 order by 1;
select status, count(*) as periods, min(year * 100 + month) as first_ym, max(year * 100 + month) as last_ym from public.finanzapp_periods group by 1 order by 1;
select status, count(*) as settlements, sum(amount_due) as total_amount_due from public.finanzapp_settlements group by 1 order by 1;
select status, count(*) as snapshots, min(year * 100 + month) as first_ym, max(year * 100 + month) as last_ym,
       sum(total_expenses) as sum_expenses from public.finanzapp_household_snapshots group by 1 order by 1;
select s.status as snapshot_status, i.type, i.is_excluded, count(*) as items, sum(i.amount) as total
from public.finanzapp_household_items i join public.finanzapp_household_snapshots s on s.id = i.snapshot_id group by 1, 2, 3 order by 1, 2, 3;
select count(*) as total_items, count(*) filter (where original_transaction_id is null) as manual_items from public.finanzapp_household_items;

-- (f) data shapes the new rules treat specially (info; record them)
-- snapshots outside 1900..2200 / 1..12 (the RPCs reject those inputs; existing rows stay readable only through direct SELECT): expect 0
select id, household_id, year, month from public.finanzapp_household_snapshots where month not between 1 and 12 or year not between 1900 and 2200;
-- items with amount <= 0 (an edit requires > 0, so these can be read but only re-saved with a positive amount): expect 0
select count(*) as nonpositive_items from public.finanzapp_household_items where amount <= 0;
-- snapshots whose period (natural key) is settled or locked: sync / clear / edit / delete are denied for them (FZ423)
select p.status as period_status, count(*) as snapshots from public.finanzapp_household_snapshots hs
join public.finanzapp_periods p on p.household_id = hs.household_id and p.year = hs.year and p.month = hs.month group by 1 order by 1;
-- snapshots with a non-open own status (Go only sets 'open'; clear resets to 'open'): expect only 'open'
select status, count(*) from public.finanzapp_household_snapshots group by 1;
-- duplicate unique index on the snapshot natural key (reported, not dropped): expect 2 rows (constraint index + legacy index)
select indexname from pg_indexes where tablename = 'finanzapp_household_snapshots' and indexdef like '%(household_id, year, month)%';

-- (g) TIME ZONE of the sessions the Go API uses: expect no timezone override (the quirk the wrapper reproduces is UTC)
show timezone;
select r.rolname, d.setconfig from pg_db_role_setting d left join pg_roles r on r.oid = d.setrole where d.setconfig::text ilike '%timezone%';
select rolname, rolconfig from pg_roles where rolconfig::text ilike '%timezone%';

-- (h) LOCK WAITERS: nobody holds or waits for locks on the household tables, no idle-in-transaction sessions.
--     Expect 0 and 0 (re-run right before applying).
select count(*) from pg_locks l join pg_class c on c.oid = l.relation
where c.relname in ('finanzapp_households', 'finanzapp_periods', 'finanzapp_settlements', 'finanzapp_household_snapshots',
                    'finanzapp_household_items') and not l.granted;
select count(*) from pg_stat_activity
where state like 'idle in transaction%' and datname = current_database() and now() - state_change > interval '10 seconds';
```

3. Apply the seven files in the order of the table (Supabase MCP `execute_sql` / SQL Editor, one at a time; record the result of each). If one times out (5s lock timeout), check the catalog before retrying (idempotent).
4. Verification (read-only; after file 7):

```sql
-- total fz_ functions: expect 78; no PUBLIC execute on any fz_ function: expect 0; every SECURITY DEFINER fz_ function
-- pins search_path to empty: expect 0
select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'fz\_%';
select count(*) from pg_proc p cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%' and a.grantee = 0;
select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
  and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false);

-- the 15 household RPCs: secdef t / search_path "" / anon f / auth t (the sync wrapper also has TimeZone=UTC);
-- the 7 internal helpers: secdef f / anon f / auth f
select proname, pg_get_function_identity_arguments(oid) as args, prosecdef, proconfig,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc where pronamespace = 'public'::regnamespace and proname in (
  'fz_get_my_household', 'fz_request_household', 'fz_accept_household', 'fz_invite_household_member', 'fz_remove_household_member',
  'fz_close_household', 'fz_list_periods', 'fz_create_period', 'fz_toggle_settlement', 'fz_get_settlement',
  'fz_sync_household_snapshot', 'fz_clear_household_snapshot', 'fz_get_household_snapshot', 'fz_update_household_item',
  'fz_delete_household_item', 'fz_household_json', 'fz_period_json', 'fz_settlement_compute', 'fz_settlement_row_json',
  'fz_snapshot_assert_open', 'fz_household_snapshot_json') order by proname;

-- the two legacy functions: pinned search_path {search_path=public, extensions, pg_temp}, SAME body md5 as in pre-check (a),
-- still INVOKER, not executable by anon / authenticated
select proname, prosecdef, proconfig, md5(prosrc) as body_md5, has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc where pronamespace = 'public'::regnamespace and proname in ('check_single_active_household', 'sync_household_snapshot') order by 1;

-- FULL HOUSEHOLD POLICY / GRANT MATRIX. Expect exactly:
--   households 1 policy / 6 cols, periods 1 / 8, settlements 1 / 18, household_snapshots 1 / 11, household_items 1 / 11,
--   transaction_audit_log 0 / 0; RLS t and force f on all six
select c.relname, c.relrowsecurity as rls, c.relforcerowsecurity as forced,
       (select count(*) from pg_policies p where p.tablename = c.relname) as policies,
       (select count(*) from information_schema.column_privileges cp where cp.table_schema = 'public' and cp.table_name = c.relname
          and cp.grantee = 'authenticated' and cp.privilege_type = 'SELECT') as select_cols,
       (select string_agg(p.policyname || ':' || p.cmd || ':' || p.roles::text, ', ') from pg_policies p where p.tablename = c.relname) as policy_detail
from pg_class c where c.oid in ('public.finanzapp_households'::regclass, 'public.finanzapp_periods'::regclass,
  'public.finanzapp_settlements'::regclass, 'public.finanzapp_household_snapshots'::regclass,
  'public.finanzapp_household_items'::regclass, 'public.finanzapp_transaction_audit_log'::regclass) order by c.relname;
-- no table-level grants, no INSERT / UPDATE / REFERENCES column privilege for API roles, nothing at all for anon on these six:
-- expect 0, 0, 0
select count(*) from information_schema.role_table_grants
where table_name in ('finanzapp_households', 'finanzapp_periods', 'finanzapp_settlements', 'finanzapp_household_snapshots',
                     'finanzapp_household_items', 'finanzapp_transaction_audit_log') and grantee in ('anon', 'authenticated');
select count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name in ('finanzapp_households', 'finanzapp_periods', 'finanzapp_settlements',
      'finanzapp_household_snapshots', 'finanzapp_household_items', 'finanzapp_transaction_audit_log')
  and grantee in ('anon', 'authenticated', 'PUBLIC') and privilege_type in ('INSERT', 'UPDATE', 'REFERENCES');
select count(*) from information_schema.column_privileges
where table_schema = 'public' and table_name in ('finanzapp_households', 'finanzapp_periods', 'finanzapp_settlements',
      'finanzapp_household_snapshots', 'finanzapp_household_items', 'finanzapp_transaction_audit_log') and grantee in ('anon', 'PUBLIC');

-- no other table changed: still no table-level grants anywhere and RLS on everywhere: expect 0 and 0
select count(*) from information_schema.role_table_grants where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');
select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
  and c.relname like 'finanzapp\_%' and not c.relrowsecurity;

-- the baselines (e) and data shapes (f) are unchanged (the apply writes no data)

-- functional check as a real household member (replace the uuids; EVERYTHING rolls back, nothing is written):
begin;
select set_config('request.jwt.claims', '{"sub":"<your-user-uuid>","role":"authenticated"}', true);
set local role authenticated;
select public.fz_get_my_household();                                         -- same household and members as the Go app shows
select public.fz_list_periods('<your-household-uuid>');                      -- same periods, newest first
select public.fz_get_household_snapshot('<your-household-uuid>', <year>, <month>);   -- same snapshot and items as the Go app
select * from public.finanzapp_household_snapshots;                          -- only your household's snapshots
select public.fz_get_settlement('<a-settled-period-uuid>');                  -- the FROZEN numbers
-- optional, still inside the transaction (the rollback undoes it): re-sync an OPEN month and compare the totals with Go's
-- select public.fz_sync_household_snapshot('<your-household-uuid>', <year>, <month>);
rollback;
-- as a second, UNRELATED user: fz_get_household_snapshot(<your household>, ...) raises FZ403 and every select returns 0 rows
```

5. Go keeps working: with the existing app build open the household screen (members, periods, snapshot, settlement preview) and confirm it loads as before; do NOT sync / clear / edit / settle in production just to test (the rolled-back transaction above is the safe check). The sync / settle / reopen / remove / close flow is exercised end to end in C9.d with two real accounts.
6. C9.d (two-account E2E) is a later step, after C9.b: invite -> accept -> shared budget split -> snapshot sync -> settle -> reopen -> remove member -> close; the removed member's open session must get empty/forbidden.
7. Rollback if needed (newest first, after a backup; no data is touched): `supabase/rollback/20250101000052_fz_household_items.down.sql`, `..._051_fz_snapshots.down.sql`, `..._050_fz_snapshot_legacy_search_path.down.sql`, `..._049_fz_settlements.down.sql`, `..._048_fz_periods.down.sql`, `..._047_fz_households.down.sql`, `..._046_fz_household_legacy_search_path.down.sql`. `FZ_DS_HOUSEHOLD` is still `http`.

## Card cash advance and migration 059 (20250101000057, 20250101000059) - 059 APPLIED to production 2026-12-01

- 057 (credit card cash advance and card-paid recurring payments) is LIVE in production, applied by the user.
- 057 relaxed the function checks but not the table constraint `check_transfer_self` from the baseline
  (`account_id <> destination_account_id`). An advance from a card into an account of the SAME bank fails with
  SQLSTATE 23514 in production until 059 is applied.
- 059 drops and re-adds the constraint: same account is allowed only when `vault_card_id is not null and pocket_id is null`.
  A NULL destination still passes; plain same-account transfers and same-account transfers with a pocket are still rejected.
- Verified locally: `supabase db reset && supabase test db` (35 files, all green, incl. 32 and the new 34), down file and
  re-apply (idempotent).

### Production apply plan for 059 - user runs, NOT applied by the agent

1. Backup first, same procedure as the previous sections (T0.7 / C9.c: dump from the Session pooler to `~/backups/finanzapp/<date>/`, verify).
2. Apply with a lock timeout (existing rows already satisfy the stricter old check, so validation passes):

```sql
set lock_timeout = '5s';
alter table public.finanzapp_transactions drop constraint if exists check_transfer_self;
alter table public.finanzapp_transactions add constraint check_transfer_self
  check (account_id <> destination_account_id
         or (vault_card_id is not null and pocket_id is null));
```

3. Verify: `select pg_get_constraintdef(oid) from pg_constraint where conname='check_transfer_self';` must return
   `CHECK (((account_id <> destination_account_id) OR ((vault_card_id IS NOT NULL) AND (pocket_id IS NULL))))`.
4. Rollback: `supabase/rollback/20250101000059_fz_card_advance_same_account.down.sql`. It fails if same-account card
   advances already exist; delete or move them first.

## T0.7 Production backup (2026-10-12)

Taken by the user from their own terminal (Session pooler, IPv4; the direct `db.<ref>` host is IPv6-only and unreachable from this network). Stored OUTSIDE the repos in `~/backups/finanzapp/2026-10-12/` (contains user emails: never commit).

| File | Size | Content | Check |
|---|---|---|---|
| `finanzapp_tables.dump` | ~263 KB | `pg_dump -Fc -t 'public.finanzapp_*'` (schema + data) | `pg_restore --list` shows 19 `TABLE DATA` entries |
| `schema_public.sql` | ~102 KB | `pg_dump --schema-only --schema=public` (tables, functions, triggers; includes other apps' objects in BDJR) | 35 `CREATE TABLE`, 13 functions, 0 errors, complete footer |

Plan/backups availability: free plan, no dashboard backups or PITR, so manual dumps are the only safety net. Repeat this procedure before EVERY production apply (T7.3, C*.c) and once after the last migration (S.2/X2.1).

Restore sketch (scratch DB only, never over production without a fresh dump): `pg_restore --no-owner -d <scratch> finanzapp_tables.dump`.

## Production apply log

| Version | Date | Applied via | Backup | Verification |
|---|---|---|---|---|
| 20250101000027 (fz_rls_lockdown) | 2026-10-12 | SQL Editor, by hand (equivalent statements, before the file existed) | n/a (grants/RLS only, reversible) | 19/19 tables RLS on, 0 anon/authenticated grants; 10 functions EXECUTE revoked (10/10 false) |
| 20250101000028 (fz_error_codes) | 2026-10-12 | Supabase MCP `execute_sql` (first attempt timed out and did NOT apply; checked, then retried) | `~/backups/finanzapp/2026-10-12/` (taken before) | `check_period_locked` has FZ423, `check_single_active_household` has FZ409; anon/authenticated still cannot execute them |
| 20250101000029 (fz_authz_helpers) | 2026-10-12 | Supabase MCP `execute_sql` | same backup | 4 `fz_*` functions: SECURITY DEFINER, `search_path=""`, STABLE, anon=false, authenticated=true, no PUBLIC grant |
| 20250101000030 (fz_user_provisioning, JIT-only) | 2026-10-12 | Supabase MCP `execute_sql` (first attempt applied cleanly) | same backup `~/backups/finanzapp/2026-10-12/` (no data changed by this migration) | `fz_ensure_current_user` and `fz_shares_household_with`: SECURITY DEFINER, `search_path=""`, anon=false, authenticated=true; 0 triggers on auth.users; 2 policies on finanzapp_users; authenticated column grants SELECT(id,email,full_name,created_at) + UPDATE(full_name), none for anon; 0 table-level grants; finanzapp_users rows unchanged (4); pre-check: 0 email collisions |
| 20250101000031 (fz_accounts) | 2026-10-12 | Supabase MCP `execute_sql` (applied clean on first attempt) | `~/backups/finanzapp/2026-10-12-c2/` (taken minutes before; 19 tables, 265 KB + 110 KB schema) | pre-checks: 6 trigger fns without config, no fz_* accounts/pockets objects, 0 policies, 0 cutoff_day out of range, 0 lock waiters. After: 6 trigger fns `search_path=public, pg_temp`; 6 new fns anon=false/auth=true, no PUBLIC; 2 policies; column grants SELECT x11 / UPDATE x5; `fz_accounts_cutoff_day_range` validated=false; 0 table grants; `fz_bogota_month_start('2026-06-01 04:30+00')` = `2026-05-01 05:00+00` |
| 20250101000032 (fz_pockets) | 2026-10-12 | Supabase MCP `execute_sql` | same C2 backup | 5 pocket fns (4 RPCs secdef + internal `fz_pocket_to_json` not executable by anyone but owner), anon=false; 2 policies; column grants SELECT x6 / UPDATE x1; total 17 `fz_*` fns, 0 PUBLIC EXECUTE; 0 tables with RLS off; 0 table grants |
| 20250101000033 (fz_transactions) | 2026-10-12 | Supabase MCP `execute_sql` (applied clean) | `~/backups/finanzapp/2026-10-12-c3/` (19 tables, 272 KB + 135 KB schema, verified) | pre-checks (a)-(j) all as expected (3 helpers, 6 trigger fns pinned, 0 new objects, 0 policies, 20 columns, UNIQUE (household_id,year,month), period dates `date`, 181 household tx all in ACTIVE households, 0 foreign-owner rows, 0 lock waiters). After: 5 fns (secdef, `search_path=""`, anon=false; internal helpers not executable), 1 policy `fz_transactions_select`, authenticated SELECT x20 and no write privilege, 0 table grants, 0 RLS off |
| 20250101000034 (fz_pay_credit_card) | 2026-10-12 | Supabase MCP `execute_sql` | same C3 backup | secdef, `search_path=""`, anon=false, auth=true |
| 20250101000035 (fz_transaction_lists) | 2026-10-12 | Supabase MCP `execute_sql` | same C3 backup | 3 list fns OK. Totals: 26 `fz_*` fns, 0 PUBLIC EXECUTE, 0 secdef without empty search_path, 7 fz policies, 904 transactions unchanged, 0 lock waiters. Functional check as a real user (jwt claims + `set local role authenticated`, rolled back): personal list 464 rows, direct table read 560 (= own 464 + 96 household rows visible to an active member), unknown budget history `[]` |
| 20250101000036 (fz_budgets) | 2026-10-13 | Supabase MCP `execute_sql` (applied clean) | `~/backups/finanzapp/2026-10-13-c4/` (first attempt was 0 bytes and was rejected; second verified: 19 tables, 278 KB + 169 KB schema) | pre-checks (a)-(i) all as expected (helper exists, 0 new objects, 0 policies, 17/13 columns, both unique constraints, 0 configs with household+user, 0 budgets in non-active households, 0 invalid period/type, 0 lock waiters; 23 budgets, 4 configs). After: 4 callable fns + 2 internal helpers (secdef, `search_path=""`, anon=false, helpers not executable), 1 policy, SELECT x17 no writes |
| 20250101000037 (fz_reorder_budgets) | 2026-10-13 | Supabase MCP `execute_sql` | same C4 backup | secdef, `search_path=""`, anon=false, auth=true |
| 20250101000038 (fz_budget_configs) | 2026-10-13 | Supabase MCP `execute_sql` | same C4 backup | 2 RPCs + helper OK, 1 policy, SELECT x13 no writes. Totals: 36 `fz_*` fns, 0 PUBLIC EXECUTE, 0 secdef without empty search_path, 0 table grants, 0 RLS off, 23 budgets and 4 configs unchanged, 0 lock waiters. Functional check as a real user (jwt claims + `set local role authenticated`, rolled back): `fz_list_budgets()` 10 rows with `current_amount`, direct table read 16 (= 10 own + 6 household rows of an active member), personal config present |
| 20250101000039 (fz_vault) | 2026-10-13 | Supabase MCP `execute_sql` (first attempt timed out and did NOT apply; verified read-only incl. lock waiters, then retried clean) | `~/backups/finanzapp/2026-10-13-c5/` (19 tables, 286 KB + 203 KB schema, verified) | pre-checks (a)-(h) as expected (3 prereqs, 0 new objects, 0 policies, 9/8 columns, `data` is jsonb, 16 vault rows of which 2 archived both WITH movements, 0 invalid assets, 0 lock waiters; baseline derived debt of the 1 live credit card = 766392.00). After: 7 fns (6 secdef + 1 pure helper, `search_path=""`, anon=false, auth=true), 1 policy `fz_vault_select_own`, SELECT x9 no writes; derived debt unchanged 766392.00; rows unchanged |
| 20250101000040 (fz_assets) | 2026-10-13 | Supabase MCP `execute_sql` | same C5 backup | 3 fns secdef, `search_path=""`, anon=false, auth=true; 1 policy `fz_assets_select_own`, SELECT x8 no writes. Totals: 46 `fz_*` fns, 0 PUBLIC EXECUTE, 0 secdef without empty search_path, 0 table grants, 0 RLS off, vault=16 assets=4 unchanged, 0 lock waiters. Functional check as a real user (jwt claims + `set local role authenticated`, rolled back): sees 10 of 16 vault rows and 2 of 4 assets (isolation), debt summary total_debt 766392.00 = baseline |
| 20250101000041 (fz_legacy_search_path) | 2026-10-13 | Supabase MCP `execute_sql` (applied clean) | `~/backups/finanzapp/2026-10-13-c6/` (first attempt failed with pooler ECHECKOUTTIMEOUT and was 0 bytes, rejected; second verified: 19 tables, 291 KB + 227 KB schema) | pre-checks (a)-(h) all as expected (3 prereqs, 0 new objects, legacy fn unpinned with body md5 79e661ba... = local replay, `uuid_generate_v4` in `extensions`, 0 policies/grants, 16 columns, TimeZone UTC, **0 recurring payments in prod**, 0 foreign refs, 0 lock waiters). After: legacy fn `search_path=public, extensions, pg_temp`, still INVOKER, body md5 UNCHANGED, no client EXECUTE |
| 20250101000042 (fz_recurring_payments) | 2026-10-13 | Supabase MCP `execute_sql` | same C6 backup | 7 new fns (5 RPCs secdef, `search_path=""`, anon=false, auth=true; execute also `TimeZone=UTC`; 2 internal helpers not executable), 1 policy `fz_recurring_payments_select_own`, SELECT x16 no writes. Totals: 53 `fz_*` fns, 0 PUBLIC EXECUTE, 0 secdef without empty search_path, 0 table grants, 0 RLS off, 0 payments and 904 transactions unchanged, 0 lock waiters, 0 idle-in-transaction. Optional functional check as real user timed out (connector) and was skipped: nothing to list (0 payments) |
| 023, 024, 025, 026 (CATCH-UP of the Go runner history, found 2026-10-13) | 2026-10-13 | Supabase MCP `execute_sql`, in order, one at a time (the 025+026 write timed out first and did NOT apply; verified read-only, then retried clean) | `~/backups/finanzapp/2026-10-13-c7/` (19 tables, 296 KB + 245 KB schema, verified) | **Finding**: prod `finanzapp_schema_migrations` (Go runner) had 23 rows = versions 0..22; 023-026 had never been applied. Prod `calculate_tax_status` was the 022 body (md5 582805d8..., no Bogota boundaries, no cc guards). After 023: Bogota present, ACL unchanged (anon/auth cannot execute), 2026 aggregates identical. After 024: body md5 = b0ad59e684edea1a87ad71996878dafd (= local replay), 2026 `cc_consumption` 5,550,564.00 -> **972,207.00** (4,578,357 of card expenses flagged internal-transfer/excluded-from-balance are no longer counted; income/assets/purchases unchanged). 025: default already `'proportional'` (no-op). 026: 1 household with non-contiguous active budget order normalized (6 active household budgets, none lost; 23 budgets total unchanged). Totals unchanged: 53 `fz_*` fns, 0 table grants, 0 RLS off, 0 lock waiters. Not recorded in `finanzapp_schema_migrations` (the Go runner is being retired) |
| 20250101000043 (fz_tax_legacy_search_path) | 2026-10-13 | Supabase MCP `execute_sql` (after the 023-026 catch-up; pre-checks re-run: function md5 = local, Bogota present, 0 new objects, 0 policies/grants, 0 locks) | `~/backups/finanzapp/2026-10-13-c7/` | `calculate_tax_status` `search_path=public, extensions, pg_temp`, body md5 UNCHANGED (b0ad59e6...), INVOKER, no client EXECUTE |
| 20250101000044 (fz_tax) | 2026-10-13 | Supabase MCP `execute_sql` | same C7 backup | 2 RPCs secdef, `search_path=""`, anon=false, auth=true; 2 policies (`fz_user_tax_settings_select_own`, `fz_tax_thresholds_select`), SELECT x6 and x8, no writes. Totals: 55 `fz_*` fns, 0 PUBLIC EXECUTE, 0 secdef without empty search_path, 0 table grants, 0 RLS off, 0 lock waiters, user overrides unchanged (1). Functional check as a real user (jwt claims + `set local role authenticated`, rolled back): `fz_tax_aggregates(2026)` returns the snapshot incl. custom UVT 52374 and the Go fallback thresholds for the unseeded year; sees 2 threshold rows and own 1 override |
| 20250101000045 (fz_history) | 2026-10-13 | Supabase MCP `execute_sql` (applied clean on first attempt) | `~/backups/finanzapp/2026-10-13-c8/` (19 tables, 300 KB + 254 KB schema, verified) | pre-checks (a)-(g) as expected (helper `fz_transaction_to_json` present, 0 new objects, 55 fz fns, 1 tx policy, 0 write grants, busiest month 85 rows, 0 lock waiters; baseline Go-predicate Oct 2026: income 12,500.00 expense 1,493,427.00 over 37 rows (2 users); year 2026: income 129,141,764.00 expense 96,437,989.00 over 904 rows (3 users)). After: 2 fns secdef, `search_path=""`, anon=false, auth=true; 57 `fz_*` fns, 0 PUBLIC EXECUTE, 0 secdef without empty search_path, 1 tx policy, 0 table grants, 0 RLS off, 904 transactions unchanged, 0 lock waiters. Functional check as the busiest real user (rolled back): Oct 2026 count 26 = array length, total_expense 1,044,772 (personal 932,240 + household 112,532); year 2026 income 77,281,288 (= tax gross_income), expense 47,664,779 (personal 37,444,291 + household 10,220,488); default month ok |
| 20250101000046 (pin check_single_active_household) | 2026-10-14 | Supabase MCP `execute_sql` | `~/backups/finanzapp/2026-10-14-c9/` (verified dump + schema) | metadata only (search_path pin); baselines unchanged (10 snapshots, 204 items, 1 active household) |
| 20250101000050 (pin sync_household_snapshot) | 2026-10-14 | Supabase MCP `execute_sql` | `~/backups/finanzapp/2026-10-14-c9/` (verified dump + schema) | metadata only; legacy body md5 388e93a8 unchanged; baselines unchanged (10 snapshots, 204 items, 1 active household) |
| 20250101000047 (fz_households) | 2026-10-14 | Supabase MCP `execute_sql` | `~/backups/finanzapp/2026-10-14-c9/` (verified dump + schema) | policy + 6 column grants + household RPCs; baselines unchanged (10 snapshots, 204 items, 1 active household) |
| 20250101000048 (fz_periods) | 2026-10-14 | Supabase MCP `execute_sql` | `~/backups/finanzapp/2026-10-14-c9/` (verified dump + schema) | policy + list/create period RPCs; baselines unchanged (10 snapshots, 204 items, 1 active household) |
| 20250101000049 (fz_settlements) | 2026-10-14 | Supabase MCP `execute_sql` | `~/backups/finanzapp/2026-10-14-c9/` (verified dump + schema) | policy + toggle/get settlement RPCs; baselines unchanged (10 snapshots, 204 items, 1 active household) |
| 20250101000051 (fz_household_snapshots) | 2026-10-14 | Supabase MCP `execute_sql` | `~/backups/finanzapp/2026-10-14-c9/` (verified dump + schema) | policies + snapshot RPCs (sync calls unchanged legacy function); baselines unchanged (10 snapshots, 204 items, 1 active household) |
| 20250101000052 (fz_household_items) | 2026-10-14 | Supabase MCP `execute_sql` | `~/backups/finanzapp/2026-10-14-c9/` (verified dump + schema) | update/delete item RPCs; after: 78 fz_* fns, 0 PUBLIC EXECUTE, 0 secdef without empty search_path, both RPCs secdef/anon=false/auth=true; baselines unchanged (10 snapshots, 204 items, 1 active household) |

Note: `supabase_migrations` history in production is EMPTY (the Go runner kept its own `finanzapp_schema_migrations`). Applied via `execute_sql`, so no history rows were written; T0.8 (`migration repair`) is bookkeeping only.

### C7.b - Dart side (local, `FZ_DS_TAX` default still `http`)

- Pure domain: `lib/features/tax/domain/tax_aggregates.dart` (snapshot model, every number read as `num`) and `tax_evaluation.dart` (`evaluateTaxStatus`, no I/O), 18 unit tests in `test/features/tax/tax_evaluation_test.dart`.
- `SupabaseTaxRepository` (`getTaxStatus(year)` = `fz_tax_aggregates` + `evaluateTaxStatus`; `updateUvtValue` = `fz_set_user_uvt`; both through `supabaseCall`); selected with `FZ_DS_TAX=supabase`. Transport tests: `test/features/tax/supabase_tax_repository_test.dart`; shared contract (Http + Supabase): `test/contract/tax_contract_test.dart`; live suite (11 tests): `test_live/tax_live_test.dart`.
- Live suite note: it leaves users and rows in the local database; `supabase db reset` before running pgTAP again (pgTAP 12 counts global rows and fails on a polluted database).
- C7.d smoke with a `FZ_DS_TAX=supabase` build: open the tax screen for the current and previous year and compare every figure with the Go build; set a custom UVT and check thresholds, percentages and `should_declare` move together; set it back.

### C9.e - household default flipped to supabase (2026-10-14)

`DataSourceFlags._defaults` now has `household` on `supabase` (household + snapshots + periods). Every repository is on Supabase by default. Rollback is a rebuild with `--dart-define=FZ_DS_HOUSEHOLD=http` (the Http implementations are still in the tree until X1). `flutter test`: 951 pass, 5 skipped. C9.d was a one-account read-only smoke test plus a rolled-back SQL check of the write RPCs as the real user (settled period refuses update/delete/sync with FZ423, outsider gets FZ403, amount 0 gets FZ400); production data unchanged afterwards.

### X1.1 - Http repositories and flag plumbing removed (2026-10-18)

Providers now return the `Supabase*Repository` implementations directly. Deleted: the 14 `Http*Repository` classes, `data_source_flags.dart` (`DataSourceFlags`, `RepoKey`, `dataSourceFlagsProvider`, `parseDataSource`), `dio_failure_mapper.dart`, the 14 Http contract drivers, the Http transport tests and the flag / mapper tests. The shared contract suites now run against the Supabase driver only (409/400/403 cases still covered). Seam tests assert the provider yields the Supabase repository. New guard: `test/architecture/no_http_transport_test.dart`.

`flutter test`: 957 pass, 5 skipped before; 774 pass, 0 skipped after (the 5 skips were Http contract deltas; the difference is Http-only tests removed). `flutter analyze`: the same 9 pre-existing `onReorder` info hints.

Recovery: local annotated tag `pre-http-removal` (state right before this task). `git checkout pre-http-removal` or revert the X1.1 commits restores the Http implementations and the `FZ_DS_*` flags. Still present for X1.2: `dio_client.dart`, `BackendConfig`, `test/support/fake_dio_adapter.dart` (used by `budgets_tab_harness.dart` and `vault_screen_brand_header_test.dart`).

### X1.2 - Dio, BackendConfig and the backend settings card removed (2026-10-18)

- Deleted `core/network/dio_client.dart`, `core/config/backend_config*.dart`, `settings/.../backend_config_card.dart`, `test/support/fake_dio_adapter.dart`.
- Settings now shows only the theme card (the "backend configuration" and "about the backend" cards are gone).
- `pubspec.yaml`: removed `dio`, `json_annotation`, `json_serializable`, `build_runner` (nothing in lib/ or test/ used them).
- Stale SharedPreferences keys `backend_mode` / `backend_local_url` are left in place (harmless, unread).
- Guard: `test/architecture/no_http_transport_test.dart` fails on any dio import/wiring, deleted file or `dio:` dependency.

### X1.3 to X1.5 done (2026-10-18)

- X1.3: `SplashHealthNotifier` is now `SplashBootstrapNotifier` (`splashBootstrapProvider`, `splash_bootstrap_notifier.dart`). The unreachable `error` state, `retry()` and the "Sin conexion con el servidor" / "Reintentar" UI are deleted: the preload already swallowed every failure, so an offline or hanging start always reaches `ready` within `kPreloadTimeout` (8 s), covered by tests.
- X1.4: `kSupabaseUrl` / `kSupabaseAnonKey` read `--dart-define=SUPABASE_URL` / `SUPABASE_ANON_KEY` and fall back to the public defaults (`kDefaultSupabaseUrl` / `kDefaultSupabaseAnonKey`), so a plain `flutter run` / `flutter build apk` is unchanged. `test/architecture/no_secrets_test.dart` fails on a service_role JWT, a Postgres URL with a password, an `sb_secret_` key or a private LAN IP in `lib/`, `env/*.example.json` and `supabase/config.toml`, and asserts the anon constant decodes to role `anon`.
- X1.5: README rewritten for the Flutter + Supabase architecture; this restore drill added.

## Restore drill (BR-4)

Goal: be able to bring back the data and the app code after the Go backend and the Http transport were removed. Nothing here has credentials; use your own connection strings from the Supabase dashboard (Session pooler, IPv4) and keep them out of git and shell history files that are committed anywhere.

### What exists

| Asset | Where | Notes |
|---|---|---|
| Final data backup | `~/backups/finanzapp/2026-10-18-final/` (outside the repos, contains user emails: never commit) | taken after the last migration |
| `finanzapp_tables.dump` | custom format (`pg_dump -Fc`), schema + data of the `public.finanzapp_*` tables | `pg_restore --list` shows the tables, ACLs and `TABLE DATA` entries |
| `schema_public.sql` | plain SQL, schema-only dump of `public` (tables, functions, triggers; includes other apps' objects of the shared BDJR project) | reference / rebuild aid; do not run it blindly on a shared project |
| `auth_users.dump` | custom format, `auth.users` and `auth.identities` (schema + data) | needed so user ids and password hashes survive |
| Flutter code before the Http removal | tag `pre-http-removal` in this repository (local tag, not pushed) | Http repositories, `FZ_DS_*` flags, Dio and BackendConfig |
| Go backend | tag `final-before-removal` in the `finanzapp-backend` repository (pushed) | last backend state before retirement |
| Schema | `supabase/migrations` (53 files) | source of truth; replays on an empty database |

### A. Restore the database

Always rehearse on a scratch database first (local stack: `supabase start`, then the `postgresql://postgres:postgres@127.0.0.1:54322/postgres` URL printed by `supabase status`). Never restore over production without taking a fresh dump first.

1. Inspect the dumps (no changes): `pg_restore --list finanzapp_tables.dump` and `pg_restore --list auth_users.dump`.
2. Target = a new or empty Supabase project (or the local stack after `supabase db reset`). Apply the schema from the repo, not from the dump: `supabase db push` against the linked project, or `supabase db reset` locally. This recreates tables, RLS, grants and the `fz_*` functions exactly as in git.
3. Restore auth users first (they own the ids the app tables refer to): `pg_restore --no-owner --data-only --disable-triggers -d "$TARGET_DB_URL" auth_users.dump`. If the target already has users with the same ids, restore into a scratch database and compare before touching the real project.
4. Restore the application data: `pg_restore --no-owner --data-only --disable-triggers -d "$TARGET_DB_URL" finanzapp_tables.dump`. On an empty scratch database where you want schema and data straight from the dump instead, drop `--data-only` and add `--clean --if-exists`, then re-apply the repo's lockdown migration (`20250101000027_fz_rls_lockdown.sql`) because dump ACLs depend on the source roles.
5. Verify: `supabase test db` (locally) passes; row counts of `finanzapp_users`, `finanzapp_accounts`, `finanzapp_transactions` match the backup; the lockdown queries in the T0.4 section return 0.
6. Point the app at the restored project with `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...` (anon key from that project's dashboard).

Status: the dump contents were inspected with `pg_restore --list` while writing this drill. A full restore rehearsal onto a scratch database has not been executed as part of this change; run steps 1 to 5 locally once so the procedure is proven before you ever need it.

### B. Roll back the code

- Flutter app with the Go/Http transport: `git checkout pre-http-removal` in `finanzapp`, or create a branch from it (`git switch -c restore-http pre-http-removal`). That state still has the `FZ_DS_*` flags and Http repositories, but the Go service is suspended, so a rollback of the app alone does not bring the API back.
- Go backend: in the `finanzapp-backend` repository `git checkout final-before-removal`, redeploy it (Render) with its own environment variables (database URL, JWT secret: set in the host dashboard, not in git), and build the app from `pre-http-removal` pointing at it.
- Database: migrations are idempotent and their `down` files are in `supabase/rollback/` (manual use, after a fresh backup). Data is never rolled back by git; use section A.

### C. What is NOT recoverable from git or these backups

- Secrets: the Go `JWT_SECRET`, the Postgres password, any `service_role` key and Render environment values were never committed. If lost, regenerate them in the Supabase / Render dashboards.
- Supabase project settings that are not SQL (Auth providers, SMTP, redirect URLs, dashboard-only config) are not in the dumps.
- Other apps in the shared BDJR project (`mercapp_*`, `planning_web_*`) are outside these dumps except where `schema_public.sql` mentions them.
- Data created after 2026-10-18 16:40 (backup time) exists only in production.
- The `pre-http-removal` tag is local only: if this machine is lost it is lost too, unless it was pushed.

### 059 applied to production (2026-12-01)

Applied via Supabase MCP `execute_sql` (`set lock_timeout = '5s'` + drop/add of `check_transfer_self`, one call). Exception to the usual rule: NO fresh full backup was taken first, by the user's decision, because 059 changes one table constraint and touches no row (0 rows with account_id = destination_account_id beforehand; rollback is `supabase/rollback/20250101000059_fz_card_advance_same_account.down.sql`). The last full backup is `~/backups/finanzapp/2026-10-18-final` (stale for data).
Pre-checks: original constraint present, 0 offending rows, 0 lock waiters, 1110 transactions (85 transfers), 27 accounts, 92 fz_* functions.
After: constraint = `CHECK (((account_id <> destination_account_id) OR ((vault_card_id IS NOT NULL) AND (pocket_id IS NULL))))`, validated; counts unchanged.
Functional check as the real user in a rolled-back transaction: a same-account card advance of 1000 credits the account once (+1000) and adds 1000 of card debt; a same-account transfer without a card is still rejected (FZ400). After the rollback: 1110 transactions, balance unchanged, 0 test rows.

## Quick accesses and migration 060 (20250101000060) - 060 APPLIED to production 2026-12-15

- 060 adds `finanzapp_user_preferences` (one row per user, `quick_access jsonb`) so the dashboard "Accesos rápidos" survive reinstalling the app. RLS on, no table privileges for anon/authenticated, column SELECT for the owner only, writes only through `fz_get_quick_access()` / `fz_set_quick_access(jsonb)` (SECURITY DEFINER, search_path = '', auth.uid()).
- The app keeps a per-user SharedPreferences cache; Supabase is the source on login. Without 060 the sync fails quietly and the local copy is used.
- Rollback: `supabase/rollback/20250101000060_fz_user_preferences.down.sql` (drops the two RPCs and the table; the app falls back to the local copy).

### 060 applied to production (2026-12-15)

Applied via Supabase MCP `apply_migration` (name `fz_user_preferences`), user-approved. New table only, no existing row touched, so no fresh full backup was taken.
After: table present with RLS enabled, policy `fz_user_preferences_select`, no table-level grants to anon/authenticated, column SELECT (user_id, quick_access, updated_at) for authenticated; both RPCs SECURITY DEFINER with search_path = '', EXECUTE for authenticated, not for anon.
Functional check as the real user inside a rolled-back block: set then get returned the same object, 1 visible row; after the rollback the table has 0 rows.
Security advisors: only the two expected `authenticated_security_definer_function_executable` warnings for the new RPCs (same intentional pattern as every other `fz_*` RPC). Performance advisors: nothing for this table.


## Pocket creation debits the account: migration 061 (20250101000061) - 061 APPLIED to production 2026-12-23

- 061 replaces `fz_create_pocket(account_id, name, initial_balance)` so that creating a pocket or investment ("Inversiones" in investment accounts) with an initial balance debits that amount from the account's available balance, atomically (account row locked `FOR UPDATE`). If the account holds less than the initial balance it fails with `FZ400` 'Saldo insuficiente en la cuenta' and nothing is created. Initial balance 0 leaves the account unchanged; a negative initial balance or a blank name is rejected (`FZ400`).
- Supersedes the 2026-10-12 "accepted known quirk" of 032 (create did not debit the account, so deleting the pocket later created money). User decision 2026-12-23.
- Only future creations change; existing pockets and balances are not touched.
- The app (vault screen) refreshes `accountsListProvider` / `dashboardProvider` after creating a pocket so the header balance updates immediately, and shows the server message on error.
- Rollback: `supabase/rollback/20250101000061_fz_create_pocket_debit_account.down.sql` (restores the 032 definition).

### 061 applied to production (2026-12-23)

Applied via Supabase MCP `apply_migration` (name `fz_create_pocket_debit_account`, recorded as version 20261223192516), user-approved. Function replacement only, no existing row touched, so no fresh full backup was taken.
After: `fz_create_pocket` is SECURITY DEFINER with search_path = '', EXECUTE for authenticated, not for anon.
Functional check as the real user inside a block that ends by raising (rolled back): create with 1000 on an investment account of 4,597,951 left 4,596,951; create with balance + 1 failed with FZ400 'Saldo insuficiente en la cuenta' and left the balance and pocket count unchanged; create with 0 and with null left the balance unchanged; negative initial balance and blank name -> FZ400; another user's account -> FZ404; create with exactly the balance left 0. Afterwards: 6 pockets, 0 verification rows, 1223 transactions, account balances hash unchanged.
