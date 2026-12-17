# ITMS server API and sync protocol

The server is Supabase (PostgreSQL 16 + Auth + Storage + Edge Functions).
The app talks to it in three ways:

1. **PostgREST tables and views**, protected by Row Level Security (RLS).
2. **RPC functions**, called with `supabase.rpc(...)`.
3. **Edge Functions**, used only where a secret must stay on the server.

Clients use only the public `anon` key plus the signed-in user's token.
The `service_role` key is never placed in the app.

## Migrations
| File | Contents |
|---|---|
| `backend/supabase/migrations/20261217000001_itms_schema.sql` | Schema v2: tables, lookups, sync columns, triggers, RLS, audit, vault metadata, `sync_pull` |
| `backend/supabase/migrations/20261217000002_itms_api.sql` | Grants, `my_profile`, `sync_push`, and Storage buckets with their policies |
| `backend/supabase/migrations/20261217000003_team_guards.sql` | Team safety rules (triggers) and `team_list()` |
| `backend/supabase/migrations/20261217000004_custody_review.sql` | Review rules for signed custody forms |
| `backend/supabase/migrations/20261217000005_procurement.sql` | Employee requests (`it_requests`), purchase orders (`purchases`), permissions `requests.*` / `procurement.*`, lookup `business_system`, `org_settings.request_signers` |

The first schema (`20261216000001_init.sql`) was removed. It was never deployed.

## Sign-in and permissions
- Accounts are created only by invitation (Edge Function `invite-user`).
  The e-mail must belong to `org_settings.allowed_email_domains`.
- `rpc('my_profile')` returns the signed-in user's profile:
  `{kind: 'it_user'|'employee'|null, id, full_name, role, tier, allowed_site_ids, permissions[]}`.
  The app takes its permissions from this answer. The database enforces the same rules through RLS and `has_perm()`.
- Role defaults live in `role_permissions`.
  The IT manager can grant or revoke a single permission for one person in `it_user_permissions`.
  Nobody can change their own permissions, and every change is audited.
- Team rules, enforced by triggers on `it_users` and `it_user_permissions` (and checked first in the app):
  - nobody changes their own role, branches or active flag, or deletes themselves;
  - nobody gives a role above their own, or edits someone ranked above them;
  - nobody grants a permission they do not hold;
  - at least one active IT manager always remains.
- The manager's screen edits `it_users` (role_id, allowed_site_ids, is_active, with `row_version`) and
  `it_user_permissions` (upsert = grant/revoke, delete = back to the role default) directly through PostgREST.
- First sign-in and forgotten password: `auth.signInWithOtp(shouldCreateUser: false)`, then `verifyOTP(type: email)`,
  then `updateUser(password)`. The Magic Link e-mail template must contain `{{ .Token }}`.

## Sync protocol
Synced tables, in the order they are pushed:
`sites, departments, vendors, employees, assets, asset_accessories, sim_cards, tickets, licenses_contracts, clearance_docs, custody_movements`.
`lookups`, `org_settings` and `it_users` are pulled only.

Every synced row has four sync columns:
- `updated_at`
- `deleted_at`: deletes are always soft.
- `row_version`: increases on every update.
- `sync_xid`: the id of the transaction that last wrote the row.

### Pull
`rpc('sync_pull', {p_table, p_since, p_after_id, p_limit})` returns `{rows, has_more, next_since, next_after_id}`.
- Start with `p_since = '0'`. Save `next_since` and `next_after_id` for each table, and keep calling while `has_more` is true.
- The cursor is based on the oldest transaction still open (`pg_snapshot_xmin`). A transaction that commits late is never skipped.
- RLS applies, so each user receives only the rows and sites they are allowed to see.

### Push
`rpc('sync_push', {p_table, p_rows})` takes a JSON array of rows and returns one result per row:
`{id, status: 'ok'|'conflict'|'error', row?, message?, code?}`. On `ok` and `conflict`, `row` is the server's current row.

- **New id:** the row is inserted.
- **Existing id:** only the columns that were sent are updated. The row must carry the `row_version` the client edited.
  - If the server's version has moved on, the result is `conflict`, together with the current server row.
  - The client then merges field by field. Columns the user changed locally (kept in `_changed`) win; the rest take the server's value. The client sends the merge again.
- Each row runs in its own sub-transaction, so one bad row does not block the others.
- Numbers the server assigns cannot be overwritten by a client: `ticket_number`, SLA due time, `doc_number` and `created_at`.
- Writing to `vault_secrets` and `audit_logs` is refused.

### Client loop (`app/lib/core/sync/sync_service.dart`)
1. Push the dirty rows of every table, sending only the changed columns. Conflicts are merged and sent again, up to 2 passes.
2. Pull every table from its saved cursor. A pulled row never overwrites a local row that is still dirty.
3. Pull `lookups` and `org_settings`.
4. Record the result: pushed, pulled, conflicts and errors.

## RPC reference
| Function | Purpose | Who |
|---|---|---|
| `my_profile()` | Profile and permissions of the signed-in user | any signed-in user |
| `my_permissions()` | Permission codes only | any signed-in user |
| `team_list()` | Team members with role, branches, state, invitation accepted, personal overrides | IT staff (RLS) |
| `sync_pull(table, since, after_id, limit)` | Changes since the cursor | per RLS |
| `sync_push(table, rows)` | Insert or update with conflict detection | per RLS |
| `audit_write(action, target_table, target_id, details)` | Append to the audit log | any signed-in user (actor taken from the token) |
| `vault_authorize_reveal(secret_id)` | Checks the right to reveal and audits it; called by the `vault` function | `vault.reveal` |
| `import_rollback(batch_id)` | Removes rows from a committed import that nobody has edited since | per RLS on the imported tables |
| `ticket_sla_breached(ticket)` | SLA check used by views and alerts | read |

Views: `vault_secrets_meta` (secret labels without values) and `v_licenses` (computed licence status).

## Edge Functions
| Function | Request | Secrets (Supabase → Edge Functions → Secrets) |
|---|---|---|
| `vault` | `{action:'put', target_type, target_id, label, username?, value}` stores a secret encrypted with AES-256-GCM. `{action:'reveal', secret_id}` returns `{value}` after `vault_authorize_reveal`. | `VAULT_KEY_ID` (e.g. `k1`), `VAULT_KEY_k1` (32 random bytes, base64). Several keys can live side by side for rotation. |
| `invite-user` | `{kind:'it_user', email, full_name, role_code, allowed_site_ids?}` needs `users.manage`. `{kind:'employee', employee_id}` needs `employees.write`. `{kind:'resend', it_user_id}` re-sends a pending invitation (needs `users.manage`). | `ITMS_INVITE_REDIRECT_URL` (optional) |

All functions also use `SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY`, which Supabase provides automatically.
- `extract-invoice` (`procurement.write`): `POST {purchase_id}` reads the vendor invoice uploaded at `purchases/<id>/invoice-...` with the Claude API (`claude-opus-5-5`, structured JSON: number, date, currency, lines with quantity, unit price and serial numbers, totals) and stores it in `purchases.invoice_extracted_json`. Answers 501 without `ANTHROPIC_API_KEY`; the app then asks for the invoice details by hand.

## Storage buckets
All three buckets are private. Access is governed by policies.
- `signed-forms`: signed custody and clearance forms and signatures, at `clearance_docs/<doc_id>/...` (read needs `custody.read`, upload needs `custody.write`). The SHA-256 of each file is stored in `clearance_docs.signed_file_sha256`.
- `signed-forms` also holds signed employee request forms at `requests/<request_id>/...` (read `requests.read`, upload `requests.write`) and reference signatures at `reference/signers/...` (upload `settings.manage`).
- `attachments`: ticket attachments.
- `imports`: uploaded Excel/CSV files.

## Deploy
```bash
supabase link --project-ref <ref>
supabase db push                                   # both migrations
supabase secrets set VAULT_KEY_ID=k1 VAULT_KEY_k1=$(openssl rand -base64 32)
supabase functions deploy vault
supabase functions deploy invite-user
```
Then follow the first-manager steps in `docs/DEPLOYMENT.md`.

## Tests
- Database: `backend/schema/tests/`. See `backend/schema/README.md`.
- App sync engine: `app/test/sync_test.dart`, which runs against an in-memory fake server.
- Edge Functions: `deno check backend/supabase/functions/*/index.ts`.


## Signed custody forms (migration 000004, Edge Function `extract-custody`)

Status flow of `clearance_docs`: `printed → uploaded → extracted → verified → approved | rejected`.

| Step | Who | What the server enforces |
|---|---|---|
| upload | `custody.write` | new rows may only start as draft / printed / uploaded; `uploaded_by_it_id`, `uploaded_at` stamped |
| read | `custody.write` | `POST functions/v1/extract-custody {doc_id}` sends the signed file to the Claude API (`claude-opus-5-5`, structured JSON output) and stores `extracted_json`, `field_confidence`, `signature_detected`. Answers 501 when `ANTHROPIC_API_KEY` is not set: the app then asks for a manual reading |
| verify | `custody.verify` | `verified_by_it_id`, `verified_at` stamped; the signed file and hash are frozen |
| approve / reject | `custody.approve` | stamped approver; whoever uploaded **and** verified a form cannot also approve it unless they are an IT manager; `rejection_reason` required to reject; an approved form is locked |

The app compares the reading with `expected_json` (what was printed): missing signature, other employee, a printed device absent or with another serial block verification; an extra device, a missing SIM or an accessory marked missing are shown as warnings. Approval applies the signed data to the employee file (accessories, returned devices and SIMs back to stock) and records a `custody_movements` row linked to the form.

## Employee requests and purchases (migration 000005)
- `it_requests`: what an employee asks IT for. Types: `new_device`, `replacement`, `upgrade`, `accessory`, `phone`, `email_account`, `system_account` (needs `target_system` from lookup `business_system`, e.g. Odoo, SAP; editable in Settings), `software`, `other`.
  Status: `submitted → approved | rejected → ordered → ready → fulfilled` (`cancelled` from any open step).
- Documented requests: the paper form signed by HR is attached (`hr_form_key`, `hr_form_sha256`); an approver compares its signature with the reference signatures in `org_settings.request_signers` and sets `hr_verification` to `verified` (documented) or `rejected` (needs notes). The server stamps who and when. Replacing the scan of a checked form is refused; approving a request that is not documented needs `decision_notes`.
- Each request is met by a `purchase` (optional `vendor_id` from the registered vendors, then a purchase order) or an `action` (account, handover from stock...; `action_notes` records what was done).
- `purchases`: purchase order with lines in `items` jsonb (`description, category, quantity, unit_price, request_id, received, hw`). Status: `draft → pending_approval → approved → ordered → received` (`cancelled`). `procurement.approve` approves; prices are locked after approval. Receiving in the app creates the stock devices (condition new, specs, `purchase_cost`) and marks linked requests `ready`.
- Receiving: the vendor invoice must be uploaded first (the server refuses `received` without `invoice_key`). The app compares the invoice with the order line by line (quantity, price, items missing or extra, total), the person confirms (differences need a reason, kept in `received_notes`), and the received quantities become assets with their serial numbers, cost and vendor.
- Staff accounts may insert their own requests (`source_channel` ≠ `it_app`, `hr_verification` `missing` or `pending`) and read them.
