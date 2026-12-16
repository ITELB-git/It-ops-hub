-- =============================================================================
-- ITMS — unified database schema v2 (PostgreSQL 15+ / Supabase)
--
-- Based on the 7-module / 3-phase design, with these changes:
--   * Organization-specific values (SIM operators, ticket/licence/asset
--     categories, currency...) live in `lookups`, edited from Settings.
--     Only product logic (statuses, workflow steps) stays as CHECK lists.
--   * Every synced table has: updated_at, deleted_at, row_version, sync_xid.
--     Pull cursor is a transaction snapshot (xid8), which cannot skip rows
--     committed out of order (see sync_pull()).
--   * Optimistic locking: an UPDATE must carry the row_version it was based
--     on, otherwise it is rejected as a conflict (offline edits).
--   * Row Level Security on EVERY table, driven by roles/permissions and
--     auth.uid(). Vault ciphertext is never readable through the API.
--   * Additions: org_settings, WhatsApp intake (inbound_messages), staff app,
--     import_batches (import + undo), signed custody forms with AI extraction.
--
-- Ships EMPTY of operational data. Only structural defaults are inserted:
-- roles, permissions, SLA policies, generic lookups, one org_settings row.
-- =============================================================================

create extension if not exists pgcrypto;

-- ============================================================================
-- 0. PLUMBING: sync columns, optimistic locking, server-side numbering
-- ============================================================================

-- Sets updated_at, sync_xid and row_version on every write of a synced table.
create or replace function fn_sync_row() returns trigger
language plpgsql as $$
begin
  if tg_op = 'UPDATE' then
    -- Optimistic locking: the client must send the version it edited.
    if new.row_version is distinct from old.row_version then
      raise exception 'sync_conflict: % % expected row_version %, got %',
        tg_table_name, old.id, old.row_version, new.row_version
        using errcode = '40001';
    end if;
    new.row_version := old.row_version + 1;
  else
    new.row_version := 1;
  end if;
  new.updated_at := now();
  new.sync_xid := pg_current_xact_id();
  return new;
end $$;

-- Rows are never hard-deleted by clients: turn DELETE into a soft delete.
create or replace function fn_soft_delete() returns trigger
language plpgsql as $$
begin
  execute format('update %I.%I set deleted_at = now(), row_version = $1 where id = $2',
                 tg_table_schema, tg_table_name)
    using old.row_version, old.id;
  return null;
end $$;

-- ============================================================================
-- 1. ORGANIZATION & CONFIGURATION
-- ============================================================================

-- Single row: the organization profile (everything optional).
create table org_settings (
  id               boolean primary key default true check (id),
  org_name         text,                       -- printed on forms only
  default_currency char(3),                    -- e.g. USD, SDG, SAR (ISO 4217)
  timezone         text not null default 'UTC',
  logo_object_key  text,
  ai_extraction_enabled boolean not null default false,
  ai_extraction_provider text,                 -- 'cloud' | 'local' (pluggable)
  -- Accounts (IT staff and staff app) may only be created for these e-mail
  -- domains, e.g. {company.com}. Empty = account creation is blocked.
  allowed_email_domains text[] not null default '{}',
  updated_at       timestamptz not null default now()
);
insert into org_settings default values;

-- Editable lists. `code` is stable (used for sync and import); labels change.
create table lookups (
  list_code   text not null check (list_code in (
                'sim_provider', 'ticket_category', 'license_category',
                'asset_category', 'vendor_type', 'accessory_type',
                'system_category', 'budget_category', 'incident_category')),
  code        text not null check (code ~ '^[a-z0-9_]{1,40}$'),
  label_ar    text not null,
  label_en    text,
  sort_order  int not null default 0,
  is_active   boolean not null default true,
  primary key (list_code, code)
);

create table sites (
  id            uuid primary key default gen_random_uuid(),
  code          text not null check (code ~ '^[A-Z0-9_-]{1,20}$'),
  name_ar       text not null,
  name_en       text,
  site_type     text not null default 'branch'
                check (site_type in ('hq','branch','workshop','warehouse','remote_site','residence','other')),
  address       text,
  is_active     boolean not null default true,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  deleted_at    timestamptz,
  row_version   int not null default 1,
  sync_xid      xid8 not null default pg_current_xact_id()
);
create unique index uq_sites_code on sites (code) where deleted_at is null;

create table departments (
  id            uuid primary key default gen_random_uuid(),
  code          text,
  name_ar       text not null,
  name_en       text,
  parent_id     uuid references departments(id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  deleted_at    timestamptz,
  row_version   int not null default 1,
  sync_xid      xid8 not null default pg_current_xact_id()
);

-- Import batches are declared early because synced tables reference them.
create table import_batches (
  id             uuid primary key default gen_random_uuid(),
  entity         text not null check (entity in ('employees','assets','sim_cards','licenses_contracts','sites','departments','vendors')),
  file_name      text not null,
  file_object_key text,
  status         text not null default 'previewed'
                 check (status in ('previewed','committed','rolled_back','failed')),
  rows_total     int not null default 0,
  rows_ok        int not null default 0,
  rows_failed    int not null default 0,
  errors_json    jsonb not null default '[]'::jsonb,   -- [{row, field, message}]
  created_by     uuid,                                  -- it_users.id
  created_at     timestamptz not null default now(),
  committed_at   timestamptz,
  rolled_back_at timestamptz
);

create table employees (
  id                uuid primary key default gen_random_uuid(),
  emp_code          text,
  full_name_ar      text not null,
  full_name_en      text,
  department_id     uuid references departments(id) on delete set null,
  site_id           uuid references sites(id) on delete set null,
  job_title         text,
  phone             text,
  whatsapp_e164     text check (whatsapp_e164 ~ '^\+[1-9][0-9]{6,14}$'),  -- WhatsApp bot identity
  email             text,
  tech_literacy     text not null default 'good'
                    check (tech_literacy in ('excellent','very_good','good','weak')),
  employment_status text not null default 'active'
                    check (employment_status in ('onboarding','active','open_leave','suspended','resigned')),
  hired_at          date,
  terminated_at     date,
  auth_subject_id   uuid unique,               -- staff app login (Supabase Auth user id)
  notes             text,
  import_batch_id   uuid references import_batches(id) on delete set null,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  row_version       int not null default 1,
  sync_xid          xid8 not null default pg_current_xact_id()
);
create unique index uq_employees_code     on employees (emp_code)        where emp_code is not null and deleted_at is null;
create unique index uq_employees_email    on employees (lower(email))    where email is not null and deleted_at is null;
create unique index uq_employees_whatsapp on employees (whatsapp_e164)   where whatsapp_e164 is not null and deleted_at is null;
create index idx_employees_site_dept on employees (site_id, department_id) where deleted_at is null;

-- ============================================================================
-- 2. IDENTITY & ACCESS (RBAC)
-- ============================================================================
create table roles (
  id          uuid primary key default gen_random_uuid(),
  code        text unique not null,            -- it_manager, it_specialist, it_help_desk
  name_ar     text not null,
  tier_level  smallint not null,               -- 1=help desk, 2=specialist, 3=manager
  description text,
  created_at  timestamptz not null default now()
);

create table permissions (
  id             uuid primary key default gen_random_uuid(),
  module_code    text not null,
  action_code    text unique not null,          -- e.g. assets.write, vault.reveal
  description_ar text not null
);

create table role_permissions (
  role_id       uuid not null references roles(id) on delete cascade,
  permission_id uuid not null references permissions(id) on delete cascade,
  scope         text not null default 'all' check (scope in ('own','site','all')),
  primary key (role_id, permission_id)
);

create table it_users (
  id                uuid primary key default gen_random_uuid(),
  auth_subject_id   uuid unique,             -- Supabase Auth user id (set when the invitation is accepted)
  employee_id       uuid references employees(id) on delete set null,
  role_id           uuid not null references roles(id),
  email             text not null,           -- company e-mail: the login and invitation address
  username          text not null,
  full_name         text not null,
  allowed_site_ids  uuid[],                    -- NULL = all sites
  biometric_enabled boolean not null default true,
  mfa_enabled       boolean not null default false,
  is_active         boolean not null default true,
  last_login_at     timestamptz,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  row_version       int not null default 1,
  sync_xid          xid8 not null default pg_current_xact_id()
);
create unique index uq_it_users_username on it_users (lower(username)) where deleted_at is null;
create unique index uq_it_users_email    on it_users (lower(email))    where deleted_at is null;

-- Per-person permissions set by the IT manager. The role gives the default
-- set; each row here grants an extra permission or revokes one from the role.
create table it_user_permissions (
  it_user_id    uuid not null references it_users(id) on delete cascade,
  permission_id uuid not null references permissions(id) on delete cascade,
  effect        text not null check (effect in ('grant','revoke')),
  scope         text not null default 'site' check (scope in ('own','site','all')),
  set_by_it_id  uuid references it_users(id),
  set_at        timestamptz not null default now(),
  primary key (it_user_id, permission_id)
);

alter table import_batches
  add constraint import_batches_created_by_fk foreign key (created_by) references it_users(id) on delete set null;

create table vendors (
  id              uuid primary key default gen_random_uuid(),
  name            text not null,
  type_list       text generated always as ('vendor_type') stored,
  vendor_type     text not null,
  contact_name    text,
  phone           text,
  email           text,
  sla_terms       text,
  contract_notes  text,
  import_batch_id uuid references import_batches(id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz,
  row_version     int not null default 1,
  sync_xid        xid8 not null default pg_current_xact_id(),
  foreign key (type_list, vendor_type) references lookups(list_code, code)
);

-- ============================================================================
-- 3. ASSETS & CUSTODY (ITAM)
-- ============================================================================
create table assets (
  id                   uuid primary key default gen_random_uuid(),
  asset_tag            text,                   -- QR / barcode
  category_list        text generated always as ('asset_category') stored,
  category             text not null,
  brand                text,
  model                text,
  serial_imei          text,
  specs_json           jsonb not null default '{}'::jsonb,
  os_type              text,
  os_version           text,
  vendor_id            uuid references vendors(id) on delete set null,
  purchase_date        date,
  purchase_cost        numeric(14,2),
  currency             char(3),
  warranty_expiry_date date,
  site_id              uuid references sites(id) on delete set null,
  physical_location    text,
  assigned_employee_id uuid references employees(id) on delete set null,
  status               text not null default 'in_stock'
                       check (status in ('procured','in_stock','deployed','assigned','maintenance','lost_stolen','retired','disposed')),
  condition_grade      text not null default 'good'
                       check (condition_grade in ('new','good','fair','damaged')),
  notes                text,
  import_batch_id      uuid references import_batches(id) on delete set null,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  deleted_at           timestamptz,
  row_version          int not null default 1,
  sync_xid             xid8 not null default pg_current_xact_id(),
  foreign key (category_list, category) references lookups(list_code, code),
  -- "assigned" and the employee link must agree.
  constraint ck_assets_assignment check ((status = 'assigned') = (assigned_employee_id is not null))
);
create unique index uq_assets_tag    on assets (asset_tag)   where asset_tag is not null and deleted_at is null;
create unique index uq_assets_serial on assets (serial_imei) where serial_imei is not null and deleted_at is null;
create index idx_assets_status_site  on assets (status, site_id, category) where deleted_at is null;
create index idx_assets_employee     on assets (assigned_employee_id)       where deleted_at is null;

create table asset_accessories (
  id              uuid primary key default gen_random_uuid(),
  asset_id        uuid not null references assets(id) on delete cascade,
  type_list       text generated always as ('accessory_type') stored,
  accessory_type  text not null,
  is_present      boolean not null default true,
  condition_notes text,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz,
  row_version     int not null default 1,
  sync_xid        xid8 not null default pg_current_xact_id(),
  foreign key (type_list, accessory_type) references lookups(list_code, code)
);
create unique index uq_asset_accessory on asset_accessories (asset_id, accessory_type) where deleted_at is null;

create table network_devices (
  id                uuid primary key default gen_random_uuid(),
  device_name       text not null,
  asset_id          uuid references assets(id) on delete set null,
  site_id           uuid references sites(id) on delete set null,
  parent_device_id  uuid references network_devices(id) on delete set null,
  device_role       text not null check (device_role in ('firewall','router','mifi','gateway','switch','access_point','modem','nvr','other')),
  ip_address        inet,
  admin_url         text,
  ssid              text,
  vlan_info         text,
  vpn_peer_info     text,
  physical_location text,
  status            text not null default 'online' check (status in ('online','degraded','offline','maintenance','retired')),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  row_version       int not null default 1,
  sync_xid          xid8 not null default pg_current_xact_id()
);

create table servers (
  id           uuid primary key default gen_random_uuid(),
  hostname     text not null,
  asset_id     uuid references assets(id) on delete set null,
  site_id      uuid references sites(id) on delete set null,
  is_virtual   boolean not null default false,
  hosting_type text not null check (hosting_type in ('on_prem','cloud','hybrid')),
  ip_address   inet,
  os_type      text,
  purpose      text,
  cpu_cores    smallint,
  ram_gb       smallint,
  storage_tb   numeric(8,2),
  status       text not null default 'online' check (status in ('online','degraded','offline','maintenance','retired')),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz,
  row_version  int not null default 1,
  sync_xid     xid8 not null default pg_current_xact_id()
);
create unique index uq_servers_hostname on servers (lower(hostname)) where deleted_at is null;

create table sim_cards (
  id                   uuid primary key default gen_random_uuid(),
  provider_list        text generated always as ('sim_provider') stored,
  provider             text not null,
  phone_number         text,
  iccid_serial         text,
  sim_type             text not null default 'hybrid' check (sim_type in ('voice','data','hybrid','b2b','short_number','iot')),
  package_name         text,
  monthly_cost         numeric(12,2),
  currency             char(3),
  ussd_balance_code    text,
  assigned_employee_id uuid references employees(id) on delete set null,
  network_device_id    uuid references network_devices(id) on delete set null,
  assigned_asset_id    uuid references assets(id) on delete set null,
  site_id              uuid references sites(id) on delete set null,
  status               text not null default 'spare' check (status in ('active','spare','inactive','suspended','lost')),
  notes                text,
  import_batch_id      uuid references import_batches(id) on delete set null,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  deleted_at           timestamptz,
  row_version          int not null default 1,
  sync_xid             xid8 not null default pg_current_xact_id(),
  foreign key (provider_list, provider) references lookups(list_code, code)
);
create unique index uq_sim_iccid  on sim_cards (iccid_serial) where iccid_serial is not null and deleted_at is null;
create unique index uq_sim_number on sim_cards (phone_number) where phone_number is not null and deleted_at is null;

create table uptime_logs (
  id                bigint generated always as identity primary key,
  server_id         uuid references servers(id) on delete cascade,
  network_device_id uuid references network_devices(id) on delete cascade,
  status            text not null check (status in ('up','degraded','down')),
  latency_ms        int,
  error_detail      text,
  checked_at        timestamptz not null default now(),
  check ((server_id is not null)::int + (network_device_id is not null)::int = 1)
);
create index idx_uptime_checked_at on uptime_logs (checked_at desc);

-- Signed custody / clearance forms: print → sign → upload → AI extract →
-- technician verifies → applied to the employee file → approved & locked.
create sequence clearance_doc_seq;
create table clearance_docs (
  id                   uuid primary key default gen_random_uuid(),
  doc_number           text,                   -- assigned by the server (works offline)
  employee_id          uuid not null references employees(id),
  doc_type             text not null check (doc_type in ('handover','return','leave_return','final_clearance')),
  status               text not null default 'draft'
                       check (status in ('draft','printed','uploaded','extracted','verified','approved','rejected')),
  expected_json        jsonb not null default '{}'::jsonb,  -- items printed on the form (from the system)
  -- Signed copy
  signed_file_key      text,                   -- Object Storage key (image or PDF)
  signed_file_mime     text check (signed_file_mime in ('image/jpeg','image/png','image/heic','application/pdf')),
  signed_file_sha256   char(64),               -- tamper evidence
  uploaded_by_it_id    uuid references it_users(id),
  uploaded_at          timestamptz,
  -- AI extraction (provider is pluggable: cloud or local)
  extraction_provider  text,
  extracted_json       jsonb,                  -- {employee, assets:[{serial,...}], sims, accessories, ...}
  field_confidence     jsonb,                  -- {"assets[0].serial": 0.82, ...}
  signature_detected   boolean,
  extracted_at         timestamptz,
  -- Technician verification
  corrections_json     jsonb,                  -- fields changed by the technician
  mismatches_json      jsonb,                  -- differences vs expected_json
  verified_by_it_id    uuid references it_users(id),
  verified_at          timestamptz,
  applied_at           timestamptz,            -- data written to the employee file
  -- Approval
  approved_by_it_id    uuid references it_users(id),
  approved_at          timestamptz,
  rejection_reason     text,
  missing_items_notes  text,
  created_by_it_id     uuid references it_users(id),
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  deleted_at           timestamptz,
  row_version          int not null default 1,
  sync_xid             xid8 not null default pg_current_xact_id(),
  constraint ck_clearance_upload   check (status in ('draft','printed') or (signed_file_key is not null and signed_file_sha256 is not null)),
  constraint ck_clearance_approval check (status <> 'approved' or (signature_detected is true and verified_at is not null and approved_at is not null)),
  constraint ck_clearance_rejected check (status <> 'rejected' or rejection_reason is not null)
);
create unique index uq_clearance_doc_number on clearance_docs (doc_number) where doc_number is not null;

create or replace function fn_clearance_number() returns trigger
language plpgsql as $$
begin
  if new.doc_number is null then
    new.doc_number := 'CUS-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('clearance_doc_seq')::text, 6, '0');
  end if;
  return new;
end $$;
create trigger trg_clearance_number before insert on clearance_docs
  for each row execute function fn_clearance_number();

-- An approved form is locked.
create or replace function fn_clearance_lock() returns trigger
language plpgsql as $$
begin
  if old.status = 'approved' then
    raise exception 'clearance document % is approved and locked', old.doc_number using errcode = '42501';
  end if;
  return new;
end $$;
create trigger trg_clearance_lock before update on clearance_docs
  for each row execute function fn_clearance_lock();

create table custody_movements (
  id                   uuid primary key default gen_random_uuid(),
  employee_id          uuid not null references employees(id),
  asset_id             uuid references assets(id) on delete set null,
  sim_id               uuid references sim_cards(id) on delete set null,
  clearance_doc_id     uuid references clearance_docs(id) on delete set null,
  action_type          text not null check (action_type in ('handover','return','transfer','clearance')),
  accessories_snapshot jsonb not null default '{}'::jsonb,
  missing_items_notes  text,
  photo_object_key     text,
  performed_by_it_id   uuid references it_users(id),
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  deleted_at           timestamptz,
  row_version          int not null default 1,
  sync_xid             xid8 not null default pg_current_xact_id(),
  check (asset_id is not null or sim_id is not null)
);
create index idx_custody_employee on custody_movements (employee_id, created_at desc);

create table maintenance_logs (
  id               uuid primary key default gen_random_uuid(),
  asset_id         uuid not null references assets(id) on delete cascade,
  vendor_id        uuid references vendors(id) on delete set null,
  issue_summary    text not null,
  action_taken     text,
  cost             numeric(12,2) default 0,
  currency         char(3),
  status           text not null default 'open' check (status in ('open','in_repair','completed','unrepairable')),
  sent_date        date not null default current_date,
  returned_date    date,
  handled_by_it_id uuid references it_users(id),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz,
  row_version      int not null default 1,
  sync_xid         xid8 not null default pg_current_xact_id()
);

-- ============================================================================
-- 4. SYSTEMS & LICENSING
-- ============================================================================
create table corporate_systems (
  id            uuid primary key default gen_random_uuid(),
  code          text not null,                 -- e.g. EMAIL, ERP, HR_APP
  name          text not null,
  category_list text generated always as ('system_category') stored,
  category      text not null,
  server_id     uuid references servers(id) on delete set null,
  vendor_id     uuid references vendors(id) on delete set null,
  access_url    text,
  is_critical   boolean not null default false,
  status        text not null default 'active' check (status in ('active','maintenance','deprecated')),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  deleted_at    timestamptz,
  row_version   int not null default 1,
  sync_xid      xid8 not null default pg_current_xact_id(),
  foreign key (category_list, category) references lookups(list_code, code)
);
create unique index uq_corp_systems_code on corporate_systems (upper(code)) where deleted_at is null;

create table employee_accounts (
  id                 uuid primary key default gen_random_uuid(),
  employee_id        uuid not null references employees(id) on delete cascade,
  system_id          uuid not null references corporate_systems(id) on delete cascade,
  account_identifier text not null,
  license_tier       text,
  status             text not null default 'active' check (status in ('pending','active','suspended','revoked')),
  last_auth_at       timestamptz,
  provisioned_at     timestamptz default now(),
  revoked_at         timestamptz,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  deleted_at         timestamptz,
  row_version        int not null default 1,
  sync_xid           xid8 not null default pg_current_xact_id()
);
create unique index uq_employee_accounts on employee_accounts (employee_id, system_id, account_identifier) where deleted_at is null;

create table licenses_contracts (
  id               uuid primary key default gen_random_uuid(),
  title            text not null,
  category_list    text generated always as ('license_category') stored,
  category         text not null,
  site_id          uuid references sites(id) on delete set null,  -- NULL = organization-wide
  vendor_id        uuid references vendors(id) on delete set null,
  system_id        uuid references corporate_systems(id) on delete set null,
  reference_number text,
  seats_total      int,
  start_date       date,
  expiry_date      date not null,
  renewal_cost     numeric(14,2),
  currency         char(3),
  alert_days       int[] not null default array[60,30,15,7,1],
  auto_renew       boolean not null default false,
  is_cancelled     boolean not null default false,   -- "expiring/expired" is computed, not stored
  document_key     text,
  notes            text,
  import_batch_id  uuid references import_batches(id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz,
  row_version      int not null default 1,
  sync_xid         xid8 not null default pg_current_xact_id(),
  foreign key (category_list, category) references lookups(list_code, code)
);
create index idx_licenses_expiry on licenses_contracts (expiry_date) where deleted_at is null and not is_cancelled;

create table integrations (
  id               uuid primary key default gen_random_uuid(),
  name             text not null,
  source_system_id uuid not null references corporate_systems(id) on delete cascade,
  target_system_id uuid references corporate_systems(id) on delete set null,
  integration_type text not null check (integration_type in ('api','webhook','vpn_tunnel','etl','sso','other')),
  endpoint_summary text,
  owner_it_user_id uuid references it_users(id),
  status           text not null default 'active' check (status in ('active','degraded','disabled')),
  notes            text,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz,
  row_version      int not null default 1,
  sync_xid         xid8 not null default pg_current_xact_id()
);

-- ============================================================================
-- 5. VAULT, BACKUPS, INCIDENTS, AUDIT
-- ============================================================================
-- Encrypted with AES-256-GCM by the `vault` Edge Function (key never in SQL).
-- No client can SELECT this table; clients read vault_secrets_meta.
create table vault_secrets (
  id                  uuid primary key default gen_random_uuid(),
  target_type         text not null check (target_type in ('asset','network_device','server','corporate_system','employee','general')),
  target_id           uuid,
  label               text not null,           -- Admin WebUI, OS Login, WiFi PSK, SSH...
  username            text,
  ciphertext          bytea not null,
  nonce               bytea not null check (length(nonce) = 12),
  auth_tag            bytea not null check (length(auth_tag) = 16),
  key_id              text not null,           -- for key rotation
  min_role_tier       smallint not null default 3,
  password_updated_at timestamptz not null default now(),
  created_by_it_id    uuid references it_users(id),
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  deleted_at          timestamptz,
  row_version         int not null default 1,
  sync_xid            xid8 not null default pg_current_xact_id()
);
create index idx_vault_target on vault_secrets (target_type, target_id) where deleted_at is null;

create table backup_jobs (
  id                 uuid primary key default gen_random_uuid(),
  job_name           text not null,
  server_id          uuid references servers(id) on delete set null,
  system_id          uuid references corporate_systems(id) on delete set null,
  destination_type   text not null check (destination_type in ('local_nas','cloud_storage','offsite_server','external_drive','other')),
  schedule_cron      text,
  retention_days     int not null default 30,
  encryption_enabled boolean not null default true,
  is_active          boolean not null default true,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  deleted_at         timestamptz,
  row_version        int not null default 1,
  sync_xid           xid8 not null default pg_current_xact_id()
);

create table backup_runs (
  id              bigint generated always as identity primary key,
  job_id          uuid not null references backup_jobs(id) on delete cascade,
  status          text not null check (status in ('running','success','warning','failed')),
  size_mb         numeric(14,2),
  restore_tested  boolean not null default false,
  tested_by_it_id uuid references it_users(id),
  error_message   text,
  started_at      timestamptz not null default now(),
  finished_at     timestamptz
);

create sequence incident_seq;
create table security_incidents (
  id                uuid primary key default gen_random_uuid(),
  incident_code     text unique default ('INC-' || lpad(nextval('incident_seq')::text, 6, '0')),
  title             text not null,
  severity          text not null check (severity in ('low','medium','high','critical')),
  category_list     text generated always as ('incident_category') stored,
  category          text not null,
  site_id           uuid references sites(id) on delete set null,
  employee_id       uuid references employees(id) on delete set null,
  asset_id          uuid references assets(id) on delete set null,
  status            text not null default 'open' check (status in ('open','investigating','contained','closed')),
  root_cause        text,
  remediation       text,
  reported_by_it_id uuid references it_users(id),
  detected_at       timestamptz not null default now(),
  closed_at         timestamptz,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  row_version       int not null default 1,
  sync_xid          xid8 not null default pg_current_xact_id(),
  foreign key (category_list, category) references lookups(list_code, code)
);

-- Append-only. Written only through audit_write() / triggers.
create table audit_logs (
  id                bigint generated always as identity primary key,
  actor_it_user_id  uuid references it_users(id) on delete set null,
  actor_employee_id uuid references employees(id) on delete set null,
  actor_label       text not null,             -- name snapshot at event time
  action            text not null,             -- LOGIN, VAULT_REVEAL, ASSET_DELETE...
  target_table      text,
  target_id         text,
  ip_address        inet,
  device_info       text,
  details_json      jsonb not null default '{}'::jsonb,
  created_at        timestamptz not null default now()
);
create index idx_audit_created_at on audit_logs (created_at desc);
create index idx_audit_target     on audit_logs (target_table, target_id);

create or replace function fn_audit_immutable() returns trigger
language plpgsql as $$
begin
  raise exception 'audit_logs is append-only' using errcode = '42501';
end $$;
create trigger trg_audit_no_update   before update or delete on audit_logs for each row       execute function fn_audit_immutable();
create trigger trg_audit_no_truncate before truncate          on audit_logs for each statement execute function fn_audit_immutable();

-- ============================================================================
-- 6. SERVICE DESK (IT app + staff app + WhatsApp bot)
-- ============================================================================
create table sla_policies (
  id                  uuid primary key default gen_random_uuid(),
  name                text not null,
  priority            text unique not null check (priority in ('low','medium','high','critical')),
  first_response_mins int not null,
  resolution_mins     int not null,
  is_active           boolean not null default true
);

create sequence ticket_number_seq;
create table tickets (
  id                  uuid primary key default gen_random_uuid(),
  ticket_number       bigint,                  -- assigned by the server; offline shows a temp number
  employee_id         uuid references employees(id),   -- NULL: infrastructure ticket or unknown sender
  reporter_phone      text,                    -- WhatsApp sender when not matched yet
  intake_status       text not null default 'verified'
                      check (intake_status in ('verified','pending_identity')),
  site_id             uuid references sites(id) on delete set null,
  asset_id            uuid references assets(id) on delete set null,
  sim_id              uuid references sim_cards(id) on delete set null,
  system_id           uuid references corporate_systems(id) on delete set null,
  sla_policy_id       uuid references sla_policies(id) on delete set null,
  category_list       text generated always as ('ticket_category') stored,
  category            text not null,
  priority            text not null default 'medium' check (priority in ('low','medium','high','critical')),
  source_channel      text not null default 'it_app'
                      check (source_channel in ('it_app','staff_app','whatsapp_bot','phone','walk_in','email')),
  title               text,
  description         text,
  photo_object_key    text,
  voice_object_key    text,
  status              text not null default 'pending'
                      check (status in ('pending','in_progress','waiting_user','resolved','closed','cancelled')),
  assigned_it_user_id uuid references it_users(id) on delete set null,
  resolution_notes    text,
  rating_stars        smallint check (rating_stars between 1 and 5),
  rating_comment      text,
  first_response_at   timestamptz,
  sla_due_at          timestamptz,
  resolved_at         timestamptz,
  closed_at           timestamptz,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  deleted_at          timestamptz,
  row_version         int not null default 1,
  sync_xid            xid8 not null default pg_current_xact_id(),
  foreign key (category_list, category) references lookups(list_code, code),
  constraint ck_ticket_identity check (intake_status = 'pending_identity' or employee_id is not null or source_channel = 'it_app')
);
create unique index uq_ticket_number on tickets (ticket_number) where ticket_number is not null;
create index idx_tickets_status_emp on tickets (status, employee_id, category) where deleted_at is null;
create index idx_tickets_sla_due    on tickets (sla_due_at) where status in ('pending','in_progress') and deleted_at is null;

-- SLA breach is computed (not stored) so it is never stale.
create or replace function ticket_sla_breached(t tickets) returns boolean
language sql stable as $$
  select t.sla_due_at is not null and coalesce(t.resolved_at, now()) > t.sla_due_at
$$;

create or replace function fn_ticket_defaults() returns trigger
language plpgsql as $$
declare mins int;
begin
  if new.ticket_number is null then
    new.ticket_number := nextval('ticket_number_seq');
  end if;
  if new.sla_due_at is null then
    select id, resolution_mins into new.sla_policy_id, mins
      from sla_policies where priority = new.priority and is_active;
    if mins is not null then new.sla_due_at := new.created_at + make_interval(mins => mins); end if;
  end if;
  return new;
end $$;
create trigger trg_ticket_defaults before insert on tickets
  for each row execute function fn_ticket_defaults();

-- Offline clients may send NULL for numbers the server assigned: keep them.
create or replace function fn_keep_server_numbers() returns trigger
language plpgsql as $$
begin
  if tg_table_name = 'tickets' then
    new.ticket_number := coalesce(new.ticket_number, old.ticket_number);
    new.sla_due_at := coalesce(new.sla_due_at, old.sla_due_at);
    new.sla_policy_id := coalesce(new.sla_policy_id, old.sla_policy_id);
  elsif tg_table_name = 'clearance_docs' then
    new.doc_number := coalesce(new.doc_number, old.doc_number);
  end if;
  new.created_at := old.created_at;
  return new;
end $$;
create trigger trg_ticket_keep    before update on tickets        for each row execute function fn_keep_server_numbers();
create trigger trg_clearance_keep before update on clearance_docs for each row execute function fn_keep_server_numbers();

create table ticket_comments (
  id                 uuid primary key default gen_random_uuid(),
  ticket_id          uuid not null references tickets(id) on delete cascade,
  author_it_user_id  uuid references it_users(id) on delete set null,
  author_employee_id uuid references employees(id) on delete set null,
  body               text not null,
  attachment_key     text,
  is_internal_note   boolean not null default false,   -- hidden from staff app
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  deleted_at         timestamptz,
  row_version        int not null default 1,
  sync_xid           xid8 not null default pg_current_xact_id()
);

-- Raw inbound messages from the WhatsApp bot (written by the webhook with
-- the service role). Idempotent on provider_message_id.
create table inbound_messages (
  id                  uuid primary key default gen_random_uuid(),
  channel             text not null default 'whatsapp' check (channel in ('whatsapp')),
  provider_message_id text not null,
  from_e164           text not null,
  employee_id         uuid references employees(id) on delete set null,
  ticket_id           uuid references tickets(id) on delete set null,
  msg_type            text not null check (msg_type in ('text','image','audio','document','location','other')),
  body                text,
  media_object_key    text,
  raw_json            jsonb not null default '{}'::jsonb,
  status              text not null default 'received' check (status in ('received','linked','ignored','failed')),
  received_at         timestamptz not null default now(),
  processed_at        timestamptz
);
create unique index uq_inbound_provider_msg on inbound_messages (channel, provider_message_id);
create index idx_inbound_from on inbound_messages (from_e164, received_at desc);

create table kb_articles (
  id                uuid primary key default gen_random_uuid(),
  title             text not null,
  category          text not null,
  system_id         uuid references corporate_systems(id) on delete set null,
  symptoms          text,
  solution_steps    text not null,
  audience          text not null default 'it_only' check (audience in ('it_only','all_staff')),
  author_it_user_id uuid references it_users(id),
  is_published      boolean not null default false,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  row_version       int not null default 1,
  sync_xid          xid8 not null default pg_current_xact_id()
);

create table lifecycle_checklists (
  id                 uuid primary key default gen_random_uuid(),
  name               text not null,
  workflow_type      text not null check (workflow_type in ('onboarding','offboarding','open_leave','transfer')),
  default_steps_json jsonb not null default '[]'::jsonb,
  is_active          boolean not null default true,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  deleted_at         timestamptz,
  row_version        int not null default 1,
  sync_xid           xid8 not null default pg_current_xact_id()
);

create table lifecycle_runs (
  id                 uuid primary key default gen_random_uuid(),
  employee_id        uuid not null references employees(id),
  checklist_id       uuid references lifecycle_checklists(id) on delete set null,
  workflow_type      text not null check (workflow_type in ('onboarding','offboarding','open_leave','transfer')),
  status             text not null default 'in_progress' check (status in ('in_progress','completed','cancelled')),
  initiated_by_it_id uuid references it_users(id),
  target_date        date,
  completed_at       timestamptz,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  deleted_at         timestamptz,
  row_version        int not null default 1,
  sync_xid           xid8 not null default pg_current_xact_id()
);

create table lifecycle_tasks (
  id                  uuid primary key default gen_random_uuid(),
  run_id              uuid not null references lifecycle_runs(id) on delete cascade,
  step_title          text not null,
  module_code         text,
  assigned_it_user_id uuid references it_users(id) on delete set null,
  is_done             boolean not null default false,
  notes               text,
  completed_at        timestamptz,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  deleted_at          timestamptz,
  row_version         int not null default 1,
  sync_xid            xid8 not null default pg_current_xact_id()
);

-- ============================================================================
-- 7. GOVERNANCE & COMPLIANCE
-- ============================================================================
create table policies (
  id                 uuid primary key default gen_random_uuid(),
  code               text not null,
  title              text not null,
  version            text not null default '1.0',
  content_summary    text,
  pdf_object_key     text,
  requires_ack       boolean not null default true,
  effective_date     date not null default current_date,
  status             text not null default 'draft' check (status in ('draft','published','archived')),
  published_by_it_id uuid references it_users(id),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  deleted_at         timestamptz,
  row_version        int not null default 1,
  sync_xid           xid8 not null default pg_current_xact_id(),
  unique (code, version)
);

create table policy_acknowledgments (
  policy_id       uuid not null references policies(id) on delete cascade,
  employee_id     uuid not null references employees(id) on delete cascade,
  acknowledged_at timestamptz not null default now(),
  device_info     text,
  primary key (policy_id, employee_id)
);

create table data_quality_rules (
  id           uuid primary key default gen_random_uuid(),
  rule_code    text unique not null,
  title_ar     text not null,
  target_table text not null,
  check_sql    text,                           -- read-only query returning offending ids
  severity     text not null check (severity in ('info','warning','error')),
  is_active    boolean not null default true,
  created_at   timestamptz not null default now()
);

create table compliance_reports (
  id                 uuid primary key default gen_random_uuid(),
  title              text not null,
  report_type        text not null check (report_type in ('inventory_audit','security_review','license_status','data_quality','custody','other')),
  site_id            uuid references sites(id) on delete set null,
  period_start       date,
  period_end         date,
  summary_metrics    jsonb not null default '{}'::jsonb,
  file_object_key    text,
  generated_by_it_id uuid references it_users(id),
  created_at         timestamptz not null default now()
);

-- ============================================================================
-- 8. STRATEGY, BUDGET & KPIs
-- ============================================================================
create table it_budgets (
  id             uuid primary key default gen_random_uuid(),
  fiscal_year    smallint not null,
  site_id        uuid references sites(id) on delete set null,
  vendor_id      uuid references vendors(id) on delete set null,
  category_list  text generated always as ('budget_category') stored,
  category       text not null,
  planned_amount numeric(14,2) not null default 0,
  actual_amount  numeric(14,2) not null default 0,
  currency       char(3) not null,
  notes          text,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz,
  row_version    int not null default 1,
  sync_xid       xid8 not null default pg_current_xact_id(),
  foreign key (category_list, category) references lookups(list_code, code)
);

create table vendor_reviews (
  id                uuid primary key default gen_random_uuid(),
  vendor_id         uuid not null references vendors(id) on delete cascade,
  review_period     text not null,
  score_sla         smallint check (score_sla between 1 and 5),
  score_quality     smallint check (score_quality between 1 and 5),
  score_pricing     smallint check (score_pricing between 1 and 5),
  comments          text,
  reviewed_by_it_id uuid references it_users(id),
  created_at        timestamptz not null default now()
);

create table it_projects (
  id               uuid primary key default gen_random_uuid(),
  title            text not null,
  description      text,
  site_id          uuid references sites(id) on delete set null,
  owner_it_user_id uuid references it_users(id) on delete set null,
  budget_id        uuid references it_budgets(id) on delete set null,
  progress_pct     smallint not null default 0 check (progress_pct between 0 and 100),
  status           text not null default 'planned' check (status in ('planned','in_progress','on_hold','completed','cancelled')),
  start_date       date,
  target_end_date  date,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz,
  row_version      int not null default 1,
  sync_xid         xid8 not null default pg_current_xact_id()
);

create table kpi_snapshots (
  id            bigint generated always as identity primary key,
  snapshot_date date not null,
  site_id       uuid references sites(id) on delete set null,
  metric_code   text not null,
  metric_value  numeric(14,4) not null,
  metadata_json jsonb not null default '{}'::jsonb,
  created_at    timestamptz not null default now()
);
create index idx_kpi_lookup on kpi_snapshots (metric_code, snapshot_date desc);

-- ============================================================================
-- 9. SYNC CLIENTS
-- ============================================================================
create table sync_clients (
  id            uuid primary key default gen_random_uuid(),
  device_name   text not null,
  platform      text not null check (platform in ('windows','android','ios','macos','linux','web')),
  app_kind      text not null check (app_kind in ('it_app','staff_app')),
  it_user_id    uuid references it_users(id) on delete cascade,
  employee_id   uuid references employees(id) on delete cascade,
  last_cursor   xid8,
  last_synced_at timestamptz,
  created_at    timestamptz not null default now(),
  check (it_user_id is not null or employee_id is not null)
);

-- Accounts only for the organization's e-mail domains.
create or replace function email_domain_allowed(p_email text) returns boolean
language sql stable security definer set search_path = public as $$
  select p_email is not null
     and lower(split_part(p_email, '@', 2)) = any (select lower(d) from org_settings, unnest(allowed_email_domains) d)
$$;

create or replace function fn_check_account_email() returns trigger
language plpgsql as $$
declare em text := new.email;
begin
  if (tg_table_name = 'it_users' or new.auth_subject_id is not null)
     and (tg_op = 'INSERT' or new.email is distinct from old.email or new.auth_subject_id is distinct from old.auth_subject_id)
     and not email_domain_allowed(em) then
    raise exception 'account e-mail % is not in the organization''s allowed domains', em using errcode = '23514';
  end if;
  return new;
end $$;
create trigger trg_it_users_email before insert or update on it_users  for each row execute function fn_check_account_email();
create trigger trg_employees_email before insert or update on employees for each row execute function fn_check_account_email();

-- Called by the `invite-user` Edge Function after Supabase Auth sends the
-- invitation e-mail: links the new auth user to the IT user / employee row.
create or replace function link_account_by_email(p_auth_subject uuid, p_email text) returns text
language plpgsql security definer set search_path = public as $$
begin
  if not email_domain_allowed(p_email) then
    raise exception 'e-mail domain not allowed';
  end if;
  update it_users set auth_subject_id = p_auth_subject
   where lower(email) = lower(p_email) and deleted_at is null and auth_subject_id is null;
  if found then return 'it_user'; end if;
  update employees set auth_subject_id = p_auth_subject
   where lower(email) = lower(p_email) and deleted_at is null and auth_subject_id is null;
  if found then return 'employee'; end if;
  return 'none';
end $$;
revoke execute on function link_account_by_email(uuid, text) from public;

-- ============================================================================
-- 10. TRIGGERS ON ALL SYNCED TABLES
-- ============================================================================
create or replace function synced_tables() returns text[]
language sql immutable as $$
  select array[
    'sites','departments','employees','it_users','vendors',
    'assets','asset_accessories','network_devices','servers','sim_cards',
    'clearance_docs','custody_movements','maintenance_logs',
    'corporate_systems','employee_accounts','licenses_contracts','integrations',
    'vault_secrets','backup_jobs','security_incidents',
    'tickets','ticket_comments','kb_articles',
    'lifecycle_checklists','lifecycle_runs','lifecycle_tasks',
    'policies','it_budgets','it_projects']
$$;

do $$
declare t text;
begin
  foreach t in array synced_tables() loop
    execute format('create trigger trg_%1$s_sync before insert or update on %1$I for each row execute function fn_sync_row()', t);
    execute format('create trigger trg_%1$s_soft_delete before delete on %1$I for each row when (pg_trigger_depth() = 0) execute function fn_soft_delete()', t);
    execute format('create index idx_%1$s_sync on %1$I (sync_xid, id)', t);
  end loop;
end $$;
-- Vault rows are hard-deleted only by the Edge Function (service role) on rotation.

-- ============================================================================
-- 11. SECURITY HELPERS (all SECURITY DEFINER, fixed search_path)
-- ============================================================================
create or replace function current_it_user() returns it_users
language sql stable security definer set search_path = public as $$
  select * from it_users where auth_subject_id = auth.uid() and is_active and deleted_at is null
$$;

create or replace function current_employee_id() returns uuid
language sql stable security definer set search_path = public as $$
  select id from employees where auth_subject_id = auth.uid() and deleted_at is null
$$;

create or replace function current_tier() returns smallint
language sql stable security definer set search_path = public as $$
  select r.tier_level from it_users u join roles r on r.id = u.role_id
   where u.auth_subject_id = auth.uid() and u.is_active and u.deleted_at is null
$$;

-- Does the current IT user hold `perm`, and (if the row has a site) is the site in scope?
create or replace function has_perm(perm text, row_site uuid default null) returns boolean
language sql stable security definer set search_path = public as $$
  with me as (
    select u.id, u.role_id, u.allowed_site_ids from it_users u
     where u.auth_subject_id = auth.uid() and u.is_active and u.deleted_at is null
  ), p as (select id from permissions where action_code = perm),
  eff as (
    -- personal override wins over the role default
    select coalesce(o.effect = 'grant', rp.permission_id is not null) as allowed,
           coalesce(o.scope, rp.scope) as scope, me.allowed_site_ids
      from me cross join p
      left join it_user_permissions o on o.it_user_id = me.id and o.permission_id = p.id
      left join role_permissions rp   on rp.role_id = me.role_id and rp.permission_id = p.id
  )
  select coalesce((select allowed and (scope = 'all' or row_site is null or allowed_site_ids is null
                                       or row_site = any(allowed_site_ids)) from eff), false)
$$;

-- Effective permissions of the signed-in IT user (the app hides screens/buttons from this).
create or replace function my_permissions() returns table (action_code text, scope text)
language sql stable security definer set search_path = public as $$
  select p.action_code, coalesce(o.scope, rp.scope)
    from it_users u
    cross join permissions p
    left join it_user_permissions o on o.it_user_id = u.id and o.permission_id = p.id
    left join role_permissions rp   on rp.role_id = u.role_id and rp.permission_id = p.id
   where u.auth_subject_id = auth.uid() and u.is_active and u.deleted_at is null
     and coalesce(o.effect = 'grant', rp.permission_id is not null)
$$;

create or replace function audit_write(p_action text, p_target_table text default null,
                                       p_target_id text default null, p_details jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare u it_users; e uuid; label text;
begin
  u := current_it_user();
  if u.id is null then
    e := current_employee_id();
    select full_name_ar into label from employees where id = e;
  end if;
  insert into audit_logs (actor_it_user_id, actor_employee_id, actor_label, action, target_table, target_id, details_json)
  values (u.id, e, coalesce(u.full_name, label, 'system'), p_action, p_target_table, p_target_id, coalesce(p_details, '{}'::jsonb));
end $$;

-- Row-change audit on the important tables.
create or replace function fn_audit_user_perm() returns trigger
language plpgsql security definer set search_path = public as $$
declare r it_user_permissions := coalesce(new, old);
begin
  perform audit_write('USER_PERMISSION_' || tg_op, 'it_users', r.it_user_id::text,
    jsonb_build_object('permission', (select action_code from permissions where id = r.permission_id),
                       'effect', case when tg_op = 'DELETE' then 'role_default' else r.effect end, 'scope', r.scope));
  return null;
end $$;
create trigger trg_user_perm_audit after insert or update or delete on it_user_permissions
  for each row execute function fn_audit_user_perm();

create or replace function fn_audit_row() returns trigger
language plpgsql security definer set search_path = public as $$
declare act text;
begin
  act := case
           when tg_op = 'INSERT' then 'CREATE'
           when new.deleted_at is not null and old.deleted_at is null then 'DELETE'
           else 'UPDATE' end;
  perform audit_write(upper(tg_table_name) || '_' || act, tg_table_name, coalesce(new.id, old.id)::text,
                      case when tg_op = 'UPDATE' then jsonb_build_object('row_version', new.row_version) else '{}'::jsonb end);
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array['sites','employees','it_users','assets','sim_cards','clearance_docs',
                           'custody_movements','licenses_contracts','tickets','vault_secrets','network_devices','servers'] loop
    execute format('create trigger trg_%1$s_audit after insert or update on %1$I for each row execute function fn_audit_row()', t);
  end loop;
end $$;

-- ============================================================================
-- 12. ROW LEVEL SECURITY — every table
-- ============================================================================
do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table %I enable row level security', t.tablename);
    execute format('alter table %I force row level security', t.tablename);
  end loop;
end $$;

-- Configuration: everyone signed in reads; managers edit.
create policy p_org_read  on org_settings for select to authenticated using (true);
create policy p_org_write on org_settings for update to authenticated using (has_perm('settings.manage')) with check (has_perm('settings.manage'));
create policy p_lookups_read  on lookups for select to authenticated using (true);
create policy p_lookups_write on lookups for all to authenticated using (has_perm('settings.manage')) with check (has_perm('settings.manage'));
create policy p_roles_read on roles for select to authenticated using (true);
create policy p_perms_read on permissions for select to authenticated using (true);
create policy p_rp_read    on role_permissions for select to authenticated using (true);
create policy p_rp_write   on role_permissions for all to authenticated using (has_perm('users.manage')) with check (has_perm('users.manage'));
create policy p_sla_read   on sla_policies for select to authenticated using (true);
create policy p_sla_write  on sla_policies for all to authenticated using (has_perm('settings.manage')) with check (has_perm('settings.manage'));

-- Generic IT policies: read = <module>.read, write = <module>.write, scoped by site when the table has site_id.
-- (DELETE is converted to soft delete by trigger; it still needs <module>.delete.)
create or replace function apply_it_policies(tbl text, module text, has_site boolean) returns void
language plpgsql as $$
declare site_expr text := case when has_site then 'site_id' else 'null' end;
begin
  execute format('create policy p_%1$s_read on %1$I for select to authenticated using (has_perm(%2$L, %3$s))', tbl, module || '.read', site_expr);
  execute format('create policy p_%1$s_ins on %1$I for insert to authenticated with check (has_perm(%2$L, %3$s))', tbl, module || '.write', site_expr);
  execute format('create policy p_%1$s_upd on %1$I for update to authenticated using (has_perm(%2$L, %3$s)) with check (has_perm(%2$L, %3$s) and (deleted_at is null or has_perm(%4$L, %3$s)))',
                 tbl, module || '.write', site_expr, module || '.delete');
  execute format('create policy p_%1$s_del on %1$I for delete to authenticated using (has_perm(%2$L, %3$s))', tbl, module || '.delete', site_expr);
end $$;

select apply_it_policies('sites',              'org',        false);
select apply_it_policies('departments',        'org',        false);
select apply_it_policies('employees',          'employees',  true);
select apply_it_policies('vendors',            'vendors',    false);
select apply_it_policies('assets',             'assets',     true);
select apply_it_policies('asset_accessories',  'assets',     false);
select apply_it_policies('network_devices',    'network',    true);
select apply_it_policies('servers',            'network',    true);
select apply_it_policies('sim_cards',          'sims',       true);
select apply_it_policies('clearance_docs',     'custody',    false);
select apply_it_policies('custody_movements',  'custody',    false);
select apply_it_policies('maintenance_logs',   'assets',     false);
select apply_it_policies('corporate_systems',  'systems',    false);
select apply_it_policies('employee_accounts',  'systems',    false);
select apply_it_policies('licenses_contracts', 'licenses',   true);
select apply_it_policies('integrations',       'systems',    false);
select apply_it_policies('backup_jobs',        'security',   false);
select apply_it_policies('security_incidents', 'security',   true);
select apply_it_policies('kb_articles',        'tickets',    false);
select apply_it_policies('lifecycle_checklists','lifecycle', false);
select apply_it_policies('lifecycle_runs',     'lifecycle',  false);
select apply_it_policies('lifecycle_tasks',    'lifecycle',  false);
select apply_it_policies('policies',           'governance', false);
select apply_it_policies('it_budgets',         'strategy',   true);
select apply_it_policies('it_projects',        'strategy',   true);
create policy p_import_batches_read on import_batches for select to authenticated using (has_perm('import.read'));
create policy p_import_batches_ins  on import_batches for insert to authenticated with check (has_perm('import.write'));
create policy p_import_batches_upd on import_batches for update to authenticated using (has_perm('import.write')) with check (has_perm('import.write'));

-- Tables without soft-delete columns: simple read/write policies.
create policy p_uptime_read  on uptime_logs  for select to authenticated using (has_perm('network.read'));
create policy p_backup_runs  on backup_runs  for select to authenticated using (has_perm('security.read'));
create policy p_backup_runs_w on backup_runs for insert to authenticated with check (has_perm('security.write'));
create policy p_dq_read      on data_quality_rules for select to authenticated using (has_perm('governance.read'));
create policy p_dq_write     on data_quality_rules for all to authenticated using (has_perm('governance.write')) with check (has_perm('governance.write'));
create policy p_comp_read    on compliance_reports for select to authenticated using (has_perm('governance.read'));
create policy p_comp_write   on compliance_reports for insert to authenticated with check (has_perm('governance.write'));
create policy p_vrev_read    on vendor_reviews for select to authenticated using (has_perm('strategy.read'));
create policy p_vrev_write   on vendor_reviews for insert to authenticated with check (has_perm('strategy.write'));
create policy p_kpi_read     on kpi_snapshots for select to authenticated using (has_perm('strategy.read'));
create policy p_inbound_read on inbound_messages for select to authenticated using (has_perm('tickets.read'));
create policy p_inbound_link on inbound_messages for update to authenticated using (has_perm('tickets.write')) with check (has_perm('tickets.write'));
create policy p_sync_clients on sync_clients for all to authenticated
  using (it_user_id = (current_it_user()).id or employee_id = current_employee_id())
  with check (it_user_id = (current_it_user()).id or employee_id = current_employee_id());

-- IT users: everyone sees the team list; only managers change it.
create policy p_it_users_read  on it_users for select to authenticated using (current_tier() is not null);
create policy p_it_users_write on it_users for all to authenticated using (has_perm('users.manage')) with check (has_perm('users.manage'));

create policy p_user_perms_read  on it_user_permissions for select to authenticated
  using (has_perm('users.manage') or it_user_id = (current_it_user()).id);
create policy p_user_perms_write on it_user_permissions for all to authenticated
  using (has_perm('users.manage')) with check (has_perm('users.manage') and it_user_id <> (current_it_user()).id);

-- Audit: read by permission; no insert/update/delete policies (writes go through audit_write()).
create policy p_audit_read on audit_logs for select to authenticated
  using (has_perm('audit.read_all') or actor_it_user_id = (current_it_user()).id);

-- Vault: NO select policy on the table. Metadata only through this view.
create view vault_secrets_meta with (security_barrier = true) as
  select id, target_type, target_id, label, username, key_id, min_role_tier,
         password_updated_at, created_at, updated_at, deleted_at, row_version, sync_xid
    from vault_secrets
   where has_perm('vault.read_meta');
grant select on vault_secrets_meta to authenticated;

-- The `vault` Edge Function calls this with the user's JWT before decrypting.
create or replace function vault_authorize_reveal(p_secret uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare ok boolean; s vault_secrets;
begin
  select * into s from vault_secrets where id = p_secret and deleted_at is null;
  ok := s.id is not null and has_perm('vault.reveal') and coalesce(current_tier(), 0) >= s.min_role_tier;
  perform audit_write(case when ok then 'VAULT_REVEAL' else 'VAULT_REVEAL_DENIED' end,
                      'vault_secrets', p_secret::text, jsonb_build_object('label', s.label));
  return ok;
end $$;

-- Tickets: IT by permission + site; staff see and create their own (staff app).
create policy p_tickets_it_read on tickets for select to authenticated using (has_perm('tickets.read', site_id));
create policy p_tickets_it_ins  on tickets for insert to authenticated with check (has_perm('tickets.write', site_id));
create policy p_tickets_it_upd  on tickets for update to authenticated using (has_perm('tickets.write', site_id)) with check (has_perm('tickets.write', site_id));
create policy p_tickets_staff_read on tickets for select to authenticated using (employee_id = current_employee_id());
create policy p_tickets_staff_ins  on tickets for insert to authenticated
  with check (employee_id = current_employee_id() and source_channel = 'staff_app' and assigned_it_user_id is null);
-- Staff may only rate their own resolved tickets (column limits enforced by trigger below).
create policy p_tickets_staff_rate on tickets for update to authenticated
  using (employee_id = current_employee_id() and status in ('resolved','closed'))
  with check (employee_id = current_employee_id());

create or replace function fn_ticket_staff_guard() returns trigger
language plpgsql as $$
begin
  if current_user = 'authenticated' and current_tier() is null and current_employee_id() is not null then
    if (new.status, new.assigned_it_user_id, new.priority, new.category, new.resolution_notes, new.employee_id)
       is distinct from (old.status, old.assigned_it_user_id, old.priority, old.category, old.resolution_notes, old.employee_id) then
      raise exception 'staff can only rate their tickets' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
create trigger trg_ticket_staff_guard before update on tickets for each row execute function fn_ticket_staff_guard();

create policy p_comments_it on ticket_comments for all to authenticated
  using (has_perm('tickets.read')) with check (has_perm('tickets.write'));
create policy p_comments_staff_read on ticket_comments for select to authenticated
  using (not is_internal_note and exists (select 1 from tickets t where t.id = ticket_id and t.employee_id = current_employee_id()));
create policy p_comments_staff_ins on ticket_comments for insert to authenticated
  with check (not is_internal_note and author_employee_id = current_employee_id()
              and exists (select 1 from tickets t where t.id = ticket_id and t.employee_id = current_employee_id()));

-- Staff app: read own profile, published policies, acknowledge them.
create policy p_employees_self on employees for select to authenticated using (id = current_employee_id());
create policy p_policies_staff on policies for select to authenticated using (status = 'published' and deleted_at is null);
create policy p_policy_ack_read on policy_acknowledgments for select to authenticated
  using (employee_id = current_employee_id() or has_perm('governance.read'));
create policy p_policy_ack_ins on policy_acknowledgments for insert to authenticated
  with check (employee_id = current_employee_id());

-- ============================================================================
-- 13. SYNC API
-- ============================================================================
-- Pull changes since a snapshot cursor. RLS of the caller applies.
-- First call: p_since = '0'. Keep calling with next_since/next_after_id while
-- has_more; when has_more = false, store next_since as the cursor.
-- Rows committed by transactions still running at pull time have
-- sync_xid >= snapshot xmin, so they are picked up by the next pull: nothing
-- can be skipped (a few rows may be re-sent; clients upsert by id).
create or replace function sync_pull(p_table text, p_since xid8, p_after_id uuid default null, p_limit int default 500)
returns jsonb language plpgsql stable security invoker set search_path = public as $$
declare rows jsonb; n int; last_xid xid8; last_id uuid; safe_xmin xid8;
begin
  if not (p_table = any(synced_tables())) or p_table = 'vault_secrets' then
    raise exception 'table % is not syncable', p_table;
  end if;
  safe_xmin := pg_snapshot_xmin(pg_current_snapshot());
  execute format($q$
    select coalesce(jsonb_agg(to_jsonb(r) - 'sync_xid' order by r.sync_xid, r.id), '[]'::jsonb),
           count(*), max(r.sync_xid), (array_agg(r.id order by r.sync_xid desc, r.id desc))[1]
      from (select * from %I
             where (sync_xid, id) > ($1, coalesce($2, '00000000-0000-0000-0000-000000000000'::uuid))
             order by sync_xid, id
             limit $3) r $q$, p_table)
    into rows, n, last_xid, last_id
    using p_since, p_after_id, p_limit;
  if n = p_limit then
    return jsonb_build_object('rows', rows, 'has_more', true, 'next_since', last_xid::text, 'next_after_id', last_id);
  end if;
  return jsonb_build_object('rows', rows, 'has_more', false,
                            'next_since', safe_xmin::text, 'next_after_id', null);
end $$;

-- ============================================================================
-- 14. IMPORT UNDO
-- ============================================================================
create or replace function import_rollback(p_batch uuid) returns int
language plpgsql security invoker set search_path = public as $$
declare b import_batches; n int;
begin
  select * into b from import_batches where id = p_batch for update;
  if b.status <> 'committed' then raise exception 'batch % is not committed', p_batch; end if;
  -- Only rows not edited since the import (row_version = 1) are removed.
  execute format('update %I set deleted_at = now() where import_batch_id = $1 and deleted_at is null and row_version = 1', b.entity)
    using p_batch;
  get diagnostics n = row_count;
  update import_batches set status = 'rolled_back', rolled_back_at = now() where id = p_batch;
  perform audit_write('IMPORT_ROLLBACK', b.entity, p_batch::text, jsonb_build_object('rows', n));
  return n;
end $$;

-- ============================================================================
-- 15. COMPUTED VIEWS
-- ============================================================================
create view v_licenses with (security_invoker = true) as
  select l.*,
         (l.expiry_date - current_date) as days_left,
         case when l.is_cancelled then 'cancelled'
              when l.expiry_date < current_date then 'expired'
              when l.expiry_date - current_date <= 30 then 'expiring_soon'
              else 'active' end as computed_status
    from licenses_contracts l where l.deleted_at is null;

create view v_dashboard with (security_invoker = true) as
  select
    (select count(*) from assets where deleted_at is null and status = 'assigned')                       as assets_assigned,
    (select count(*) from assets where deleted_at is null and status = 'in_stock')                       as assets_in_stock,
    (select count(*) from sim_cards where deleted_at is null and status = 'active')                      as sims_active,
    (select count(*) from tickets where deleted_at is null and status in ('pending','in_progress','waiting_user')) as tickets_open,
    (select count(*) from tickets where deleted_at is null and intake_status = 'pending_identity')        as tickets_unidentified,
    (select count(*) from clearance_docs where deleted_at is null and status in ('uploaded','extracted','verified')) as custody_awaiting_approval,
    (select count(*) from v_licenses where computed_status in ('expiring_soon','expired'))               as licenses_attention;

-- ============================================================================
-- 16. STRUCTURAL DEFAULTS (no operational data)
-- ============================================================================
insert into roles (code, name_ar, tier_level, description) values
  ('it_help_desk',  'دعم فني',               1, 'استقبال ومعالجة البلاغات'),
  ('it_specialist', 'أخصائي أنظمة وشبكات',   2, 'إدارة الأصول والشبكات والعهد'),
  ('it_manager',    'مدير تقنية المعلومات',  3, 'صلاحيات كاملة');

insert into permissions (module_code, action_code, description_ar)
select split_part(a, '.', 1), a, d from (values
  ('org.read','عرض الفروع والأقسام'), ('org.write','تعديل الفروع والأقسام'), ('org.delete','حذف الفروع والأقسام'),
  ('employees.read','عرض الموظفين'), ('employees.write','تعديل الموظفين'), ('employees.delete','حذف الموظفين'),
  ('vendors.read','عرض الموردين'), ('vendors.write','تعديل الموردين'), ('vendors.delete','حذف الموردين'),
  ('assets.read','عرض الأصول'), ('assets.write','تعديل الأصول'), ('assets.delete','حذف الأصول'),
  ('network.read','عرض الشبكات والسيرفرات'), ('network.write','تعديل الشبكات والسيرفرات'), ('network.delete','حذف الشبكات والسيرفرات'),
  ('sims.read','عرض الشرائح'), ('sims.write','تعديل الشرائح'), ('sims.delete','حذف الشرائح'),
  ('custody.read','عرض العهد'), ('custody.write','إصدار ورفع نماذج العهد'), ('custody.delete','حذف نماذج العهد'),
  ('custody.verify','التحقق من نماذج العهد'), ('custody.approve','اعتماد نماذج العهد'),
  ('systems.read','عرض الأنظمة والحسابات'), ('systems.write','تعديل الأنظمة والحسابات'), ('systems.delete','حذف الأنظمة والحسابات'),
  ('licenses.read','عرض التراخيص'), ('licenses.write','تعديل التراخيص'), ('licenses.delete','حذف التراخيص'),
  ('security.read','عرض النسخ الاحتياطي والحوادث'), ('security.write','تعديل النسخ الاحتياطي والحوادث'), ('security.delete','حذف سجلات الأمن'),
  ('tickets.read','عرض البلاغات'), ('tickets.write','معالجة البلاغات'), ('tickets.delete','حذف البلاغات'),
  ('lifecycle.read','عرض دورة الموظف'), ('lifecycle.write','تنفيذ مهام التعيين والإخلاء'), ('lifecycle.delete','حذف مهام دورة الموظف'),
  ('governance.read','عرض السياسات والتقارير'), ('governance.write','نشر السياسات والتقارير'), ('governance.delete','حذف السياسات'),
  ('strategy.read','عرض الميزانية والمشاريع'), ('strategy.write','تعديل الميزانية والمشاريع'), ('strategy.delete','حذف الميزانية والمشاريع'),
  ('import.read','عرض عمليات الاستيراد'), ('import.write','استيراد البيانات'), ('import.delete','حذف عمليات الاستيراد'),
  ('export.run','تصدير البيانات والتقارير'),
  ('vault.read_meta','عرض قائمة كلمات المرور (بدون القيم)'), ('vault.write','حفظ كلمات المرور'), ('vault.reveal','كشف كلمات المرور'),
  ('audit.read_all','عرض سجل التدقيق كاملاً'),
  ('users.manage','إدارة مستخدمي IT وصلاحياتهم'), ('settings.manage','إدارة إعدادات الجهة')
) v(a, d);

-- Manager: everything.
insert into role_permissions (role_id, permission_id, scope)
select r.id, p.id, 'all' from roles r cross join permissions p where r.code = 'it_manager';

-- Specialist: read/write most modules within allowed sites; no deletes, reveal, users, settings, strategy.
insert into role_permissions (role_id, permission_id, scope)
select r.id, p.id, 'site' from roles r join permissions p on true
 where r.code = 'it_specialist'
   and (p.action_code like '%.read' or p.action_code like '%.write' or p.action_code in ('custody.verify','export.run','vault.read_meta'))
   and p.module_code not in ('strategy')
   and p.action_code not in ('org.write');

-- Help desk: tickets, read-only on employees/assets/sims/custody, verify nothing.
insert into role_permissions (role_id, permission_id, scope)
select r.id, p.id, 'site' from roles r join permissions p on true
 where r.code = 'it_help_desk'
   and p.action_code in ('org.read','employees.read','assets.read','sims.read','custody.read','systems.read',
                         'licenses.read','tickets.read','tickets.write','lifecycle.read','export.run');

insert into sla_policies (name, priority, first_response_mins, resolution_mins) values
  ('منخفضة', 'low',      480, 4320),
  ('متوسطة', 'medium',   240, 1440),
  ('عالية',  'high',      60,  480),
  ('حرجة',   'critical',  15,  240);

-- Generic, editable lists (no organization-specific values).
insert into lookups (list_code, code, label_ar, label_en, sort_order) values
  ('asset_category','laptop','لابتوب','Laptop',1), ('asset_category','desktop','حاسوب مكتبي','Desktop',2),
  ('asset_category','phone','هاتف','Phone',3), ('asset_category','tablet','تابلت','Tablet',4),
  ('asset_category','printer','طابعة','Printer',5), ('asset_category','router','راوتر','Router',6),
  ('asset_category','mifi','ماي فاي','MiFi',7), ('asset_category','switch','سويتش','Switch',8),
  ('asset_category','access_point','نقطة وصول','Access point',9), ('asset_category','firewall','جدار حماية','Firewall',10),
  ('asset_category','server','سيرفر','Server',11), ('asset_category','ups','UPS','UPS',12),
  ('asset_category','storage','تخزين','Storage',13), ('asset_category','accessory','ملحق','Accessory',14),
  ('asset_category','other','أخرى','Other',99),
  ('accessory_type','charger','شاحن','Charger',1), ('accessory_type','bag','شنطة','Bag',2),
  ('accessory_type','cover','كفر','Cover',3), ('accessory_type','box','كرتونة','Box',4),
  ('accessory_type','mouse','ماوس','Mouse',5), ('accessory_type','keyboard','لوحة مفاتيح','Keyboard',6),
  ('accessory_type','cable','كابل','Cable',7), ('accessory_type','other','أخرى','Other',99),
  ('ticket_category','hardware','أعطال الأجهزة','Hardware',1), ('ticket_category','printer','الطابعات','Printers',2),
  ('ticket_category','network','الشبكة والإنترنت','Network',3), ('ticket_category','email_account','البريد والحسابات','Email & accounts',4),
  ('ticket_category','business_app','الأنظمة والتطبيقات','Business apps',5), ('ticket_category','phone_sim','الهواتف والشرائح','Phones & SIMs',6),
  ('ticket_category','security','أمن المعلومات','Security',7), ('ticket_category','other','أخرى','Other',99),
  ('license_category','software','ترخيص برمجيات','Software',1), ('license_category','domain_ssl','نطاق وشهادة SSL','Domain & SSL',2),
  ('license_category','isp','عقد إنترنت','ISP contract',3), ('license_category','telecom','ترخيص اتصالات','Telecom licence',4),
  ('license_category','security','اشتراك أمني','Security subscription',5), ('license_category','support','عقد دعم وصيانة','Support contract',6),
  ('license_category','other','أخرى','Other',99),
  ('vendor_type','hardware','أجهزة','Hardware',1), ('vendor_type','telecom','اتصالات','Telecom',2),
  ('vendor_type','software','برمجيات','Software',3), ('vendor_type','maintenance','صيانة','Maintenance',4),
  ('vendor_type','isp','مزود إنترنت','ISP',5), ('vendor_type','cloud','خدمات سحابية','Cloud',6), ('vendor_type','other','أخرى','Other',99),
  ('system_category','erp','نظام موارد المؤسسة','ERP',1), ('system_category','accounting','محاسبة','Accounting',2),
  ('system_category','email','بريد','Email',3), ('system_category','hr','موارد بشرية','HR',4),
  ('system_category','security','أمن','Security',5), ('system_category','internal_app','تطبيق داخلي','Internal app',6),
  ('system_category','other','أخرى','Other',99),
  ('budget_category','hardware','أجهزة','Hardware',1), ('budget_category','telecom','اتصالات','Telecom',2),
  ('budget_category','software','برمجيات وتراخيص','Software',3), ('budget_category','maintenance','صيانة','Maintenance',4),
  ('budget_category','cloud','سحابة','Cloud',5), ('budget_category','training','تدريب','Training',6), ('budget_category','projects','مشاريع','Projects',7),
  ('incident_category','phishing','تصيد','Phishing',1), ('incident_category','malware','برمجيات خبيثة','Malware',2),
  ('incident_category','unauthorized_access','وصول غير مصرح','Unauthorized access',3), ('incident_category','data_leak','تسرب بيانات','Data leak',4),
  ('incident_category','device_loss','فقدان جهاز','Device loss',5), ('incident_category','outage','انقطاع خدمة','Outage',6),
  ('incident_category','other','أخرى','Other',99),
  ('sim_provider','other','أخرى','Other',99);   -- the organization adds its own operators

-- Storage buckets, grants and the client API are in the next migration.
