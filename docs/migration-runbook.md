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
