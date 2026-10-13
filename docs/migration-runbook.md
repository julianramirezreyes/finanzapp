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

Conclusion: no production `handle_new_user` exists, so the planned `fz_handle_new_user` trigger on
`auth.users` (C1.a) has no collision and nothing to reconcile, drop or replace. Today users are provisioned
just-in-time by the Go middleware (`INSERT INTO finanzapp_users ... ON CONFLICT DO NOTHING`).

Decisions and notes for C1.a:

- Keep the planned names `fz_handle_new_user` and trigger `fz_on_auth_user_created`.
- `finanzapp_users.id` is not a foreign key to `auth.users`, so the trigger must use `ON CONFLICT DO NOTHING`
  without a conflict target (per design), to stay safe against the Go middleware racing the trigger.
- Caveat: the BDJR project is shared with other apps. If a trigger on `auth.users` appears later, re-run
  query 1 right before applying C1.a (C1.c) and reconcile then.
- The optional third check from the task text (auth users without a `finanzapp_users` row) and the
  prod-vs-local schema diff were not run here; the backfill in C1.a covers the former and S.2 the latter.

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

| Object | Purpose |
|---|---|
| `fz_handle_new_user()` + trigger `fz_on_auth_user_created` (AFTER INSERT ON auth.users) | Provision a `finanzapp_users` row on signup. `ON CONFLICT DO NOTHING` without target; never raises (inner exception block downgrades any failure to a WARNING); skips users without an email. |
| `fz_backfill_finanzapp_users()` | Idempotent backfill of auth users without a row (executed once by the migration; EXECUTE for nobody but the owner). |
| `fz_ensure_current_user()` | Idempotent JIT fallback called by the app once per sign-in (FZ401 no session, FZ404 no auth user, FZ409 email owned by another profile id). |
| `fz_shares_household_with(uuid)` | SECURITY DEFINER helper for the partner read policy (pending or active household). |
| Policies `fz_users_select_own_or_partner`, `fz_users_update_own` | Own row (+ partner row) readable; only own row updatable. |
| Column grants for `authenticated` | SELECT `(id, email, full_name, created_at)` and UPDATE `(full_name)`; no INSERT/DELETE. Column level on purpose: prod may hold extra columns (a legacy `password_hash` is suspected) that must stay unreadable, and the table-level guards in `00_lockdown`/`01_new_table_guard` keep passing. |

Design notes and tradeoffs:

- Shared database. The trigger fires for EVERY signup in `auth.users`, including users of ramirx_*, mercapp_* and planning_web_*. It provisions every user that has an email: a profile row is two inert text columns under RLS, it matches Go (which provisioned any valid JWT holder), and the cutover check "auth users without a row = 0" stays meaningful. The stricter alternative (only signups carrying a FinanzApp marker in `raw_user_meta_data`) was not chosen because pre-marker and non-app users would depend on the ensure fallback alone. The trigger cannot break another app's signup: failures are swallowed (tested with a failing CHECK constraint).
- `full_name` is stored as `''`, not NULL: the Go API scans it into a non-null `string` and answers 500 on NULL while it still serves traffic.
- Email collisions (`finanzapp_users.email` is UNIQUE, `id` is not an FK to `auth.users`): the signup succeeds, no row is created for the new id, and `fz_ensure_current_user()` reports FZ409. Review such cases by hand (query below).
- Down file: `supabase/rollback/20250101000030_fz_user_provisioning.down.sql` (drops trigger, policies, grants, functions; keeps provisioned rows). Verified locally: re-apply x2, down, down x2, re-apply.
- pgTAP `03_authz_helpers` assertion 2 was generalized (SECURITY DEFINER `fz_*` must pin `search_path`; STABLE is required only for the four helpers) because this migration adds volatile functions.

### Production apply (C1.c) - user runs, NOT applied by the agent

1. Backup first (same procedure as T0.7, new folder for the date). The BDJR project is shared: do not touch other objects.
2. Re-check for foreign triggers on `auth.users` right before applying (T0.6 caveat):

```sql
select t.tgname, pg_get_triggerdef(t.oid)
from pg_trigger t
where t.tgrelid = 'auth.users'::regclass and not t.tgisinternal;
-- expect 0 rows, or only triggers you recognize; fz_on_auth_user_created must not exist yet
select proname from pg_proc where proname ilike '%new_user%' or proname ilike '%handle_user%';
```

3. Pre-check (read-only): how many users will be backfilled and which collide on email.

```sql
select count(*) filter (where f.id is null and nullif(btrim(coalesce(u.email, '')), '') is not null) as to_backfill,
       count(*) filter (where nullif(btrim(coalesce(u.email, '')), '') is null) as without_email,
       count(*) as total_auth_users
from auth.users u left join public.finanzapp_users f on f.id = u.id;

select u.id, u.email, f.id as existing_profile_id
from auth.users u join public.finanzapp_users f on f.email = u.email and f.id <> u.id;  -- expect 0 rows
```

4. Apply the full contents of `supabase/migrations/20250101000030_fz_user_provisioning.sql` (SQL Editor, or Supabase MCP `execute_sql` with explicit authorization; if a write times out, verify state read-only and check `pg_stat_activity` for lock waiters before retrying). It is idempotent.
5. Verify:

```sql
-- no auth user (with an email) left without a profile row: expect 0 (minus any collision found in step 3)
select count(*) from auth.users u left join public.finanzapp_users f on f.id = u.id
where f.id is null and nullif(btrim(coalesce(u.email, '')), '') is not null;

-- trigger listed, enabled ('O'), AFTER INSERT row trigger
select tgname, tgenabled, tgtype, tgrelid::regclass from pg_trigger
where tgrelid = 'auth.users'::regclass and not tgisinternal;

-- functions: security definer, search_path pinned, execute only where intended
select proname, prosecdef, proconfig,
       has_function_privilege('anon', oid, 'execute') as anon_exec,
       has_function_privilege('authenticated', oid, 'execute') as auth_exec
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('fz_handle_new_user', 'fz_backfill_finanzapp_users', 'fz_ensure_current_user', 'fz_shares_household_with');
-- expect prosecdef = t, proconfig contains search_path="", anon_exec = f everywhere,
-- auth_exec = t only for fz_ensure_current_user and fz_shares_household_with

select policyname, cmd, roles from pg_policies where tablename = 'finanzapp_users';           -- 2 rows
select grantee, privilege_type, column_name from information_schema.column_privileges
where table_name = 'finanzapp_users' and grantee in ('anon', 'authenticated') order by 1, 2, 3;
-- expect authenticated: SELECT on created_at, email, full_name, id; UPDATE on full_name; nothing for anon
select count(*) from information_schema.role_table_grants
where table_name like 'finanzapp\_%' and grantee in ('anon', 'authenticated');                 -- expect 0
```

6. Go keeps working: it uses the postgres pooler role (bypasses RLS) and the new rows have `full_name = ''`, never NULL. Smoke: log in with the existing app build (Go path) and confirm `/users/me` still loads.

## Live suite (test_live/, created in C1.b)

`test_live/` holds integration tests that run the Supabase repositories against the REAL local stack (PostgREST + GoTrue + RLS + triggers + RPCs). It is not under `test/`, so plain `flutter test` never runs it.

Setup (local stack only; never use hosted credentials):

1. `supabase start` (or `supabase db reset` on a running stack) so the migrations are applied.
2. Copy `env/local.example.json` to `env/local.json` (gitignored) and fill `SUPABASE_URL` / `SUPABASE_ANON_KEY` from `supabase status`. Only the anon key is needed: the suite signs up throwaway users (`fz-live-<random>@example.com`, random passwords generated in memory per run, never printed or stored) through the normal auth API; local email confirmation is disabled in `supabase/config.toml`.
3. `flutter test test_live --dart-define-from-file=env/local.json`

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

Note: `supabase_migrations` history in production is EMPTY (the Go runner kept its own `finanzapp_schema_migrations`). Applied via `execute_sql`, so no history rows were written; T0.8 (`migration repair`) is bookkeeping only.
