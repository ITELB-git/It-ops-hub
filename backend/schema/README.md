# ITMS database schema v2

The unified schema (7 modules) lives in `backend/supabase/migrations/20261217000001_itms_schema.sql`;
grants, `my_profile`, `sync_push` and Storage buckets are in `20261217000002_itms_api.sql`;
team safety rules and `team_list()` are in `20261217000003_team_guards.sql`.
The app is wired to it (see `docs/API.md`). The first schema (`20261216000001_init.sql`) was removed.

## What changed from the first proposal
| Area | v2 |
|---|---|
| Organization values (SIM operators, categories, currency) | `lookups` + `org_settings`, edited in Settings, nothing hard-coded |
| Sync | every synced table has `updated_at`, `deleted_at`, `row_version`, `sync_xid`; `sync_pull()` uses a snapshot cursor that cannot skip late commits |
| Offline conflicts | an update must carry the `row_version` it edited, otherwise `sync_conflict` |
| Deletes | always soft (`deleted_at`), needs `<module>.delete` |
| Security | RLS on every table via `auth.uid()`; `has_perm(code, site)` |
| Accounts | created only for the organization's e-mail domains (`org_settings.allowed_email_domains`); invitation by e-mail links the account (`link_account_by_email`) |
| Permissions | role gives defaults; the IT manager grants or revokes single permissions per person (`it_user_permissions`), audited; nobody can change their own |
| Vault | table not readable by clients; `vault_secrets_meta` view; reveal through the `vault` Edge Function after `vault_authorize_reveal()` (audited) |
| Audit | append-only: UPDATE/DELETE/TRUNCATE blocked; inserts only through `audit_write()` |
| Tickets | server numbering + SLA due time; sources `it_app`, `staff_app`, `whatsapp_bot`…; unknown WhatsApp senders = `pending_identity`; staff see only their own tickets and can only rate |
| WhatsApp | `inbound_messages`, idempotent on the provider message id |
| Import / export | `import_batches`; `import_rollback()` removes imported rows not edited since |
| Signed custody forms | `clearance_docs`: number `CUS-YYYY-NNNNNN`, draft → printed → uploaded → extracted → verified → approved/rejected, SHA-256 of file, AI extraction fields (provider pluggable: cloud or local), technician corrections, locked after approval |
| Licences | status computed (`v_licenses`), not stored |

## Test
```
psql -d test -f tests/stub.sql      # Supabase auth/storage stand-in
cat ../supabase/migrations/*.sql | psql -d test
psql -d test -f tests/v2_test.sql   # each "expect ERROR" line must fail
```
