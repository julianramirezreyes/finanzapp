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
