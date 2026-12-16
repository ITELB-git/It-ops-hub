-- =============================================================================
-- IT-Ops Hub — central database schema (PostgreSQL / Supabase)
-- Works on Supabase Cloud or a self-hosted Supabase (Docker) on the company server.
-- =============================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Enums
-- ---------------------------------------------------------------------------
create type app_role as enum ('it_manager', 'it_specialist', 'help_desk');
create type device_type as enum ('network', 'computer', 'mobile', 'printer');
create type sim_status as enum ('active', 'inactive');
create type ticket_status as enum ('received', 'in_progress', 'resolved');
create type literacy_level as enum ('excellent', 'very_good', 'good', 'weak');

-- ---------------------------------------------------------------------------
-- Reference data
-- ---------------------------------------------------------------------------
create table branches (
  code        text primary key,               -- e.g. HQ, BR2 (edited from the app's Settings)
  name_ar     text not null,
  created_at  timestamptz not null default now()
);

-- One default branch; the IT Manager edits the list from Settings → Organization.
insert into branches (code, name_ar) values ('MAIN', 'الفرع الرئيسي');

-- One row per app user (linked to Supabase Auth).
create table profiles (
  user_id     uuid primary key references auth.users(id) on delete cascade,
  full_name   text not null,
  role        app_role not null default 'help_desk',
  branch      text references branches(code),   -- null = all branches
  created_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Common columns for synced tables:
--   id uuid, updated_at (bumped by trigger), deleted (soft delete for sync)
-- ---------------------------------------------------------------------------
create or replace function touch_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

create table devices (
  id           uuid primary key default gen_random_uuid(),
  code         text unique,                     -- human code e.g. DEV-01
  type         device_type not null,
  model        text not null,
  serial       text,
  branch       text not null references branches(code),
  location     text,
  specs        text,
  os_type      text,
  ssid         text,
  admin_url    text,
  assigned_employee_id uuid,
  in_warehouse boolean not null default false,
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

create table employees (
  id              uuid primary key default gen_random_uuid(),
  code            text unique,
  name            text not null,
  department      text,
  grade           text,
  branch          text not null references branches(code),
  phone           text,
  email           text,
  literacy        literacy_level not null default 'good',
  primary_device  text,
  os_type         text,
  sim_info        text,
  phone_info      text,
  mifi_info       text,
  accounts        text,
  acc_charger     boolean not null default false,
  acc_bag         boolean not null default false,
  acc_cover       boolean not null default false,
  acc_box         boolean not null default false,
  custody_status  text,
  on_leave        boolean not null default false,
  updated_at      timestamptz not null default now(),
  deleted         boolean not null default false
);

alter table devices
  add constraint devices_employee_fk foreign key (assigned_employee_id)
  references employees(id) on delete set null;

create table sims (
  id          uuid primary key default gen_random_uuid(),
  code        text unique,
  provider    text not null,                   -- Zain / Sudani / ...
  number      text not null,
  iccid       text,
  package     text,
  owner       text,
  employee_id uuid references employees(id) on delete set null,
  branch      text not null references branches(code),
  status      sim_status not null default 'active',
  updated_at  timestamptz not null default now(),
  deleted     boolean not null default false
);

create table tickets (
  id           uuid primary key default gen_random_uuid(),
  code         text unique,
  employee_id  uuid references employees(id) on delete set null,
  employee_name text not null,
  branch       text not null references branches(code),
  category     text not null,
  device       text,
  description  text not null,
  status       ticket_status not null default 'received',
  assigned_to  text,
  created_at   timestamptz not null default now(),
  resolved_at  timestamptz,
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

create table licenses (
  id           uuid primary key default gen_random_uuid(),
  title        text not null,
  organization text,
  starts_on    date not null default current_date,
  expires_on   date not null,
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

-- Signed custody / clearance forms (signature PNG stored in Storage bucket "signatures").
create table clearance_reports (
  id             uuid primary key default gen_random_uuid(),
  employee_id    uuid not null references employees(id) on delete cascade,
  kind           text not null default 'clearance',   -- clearance | handover
  signature_path text,
  snapshot       jsonb not null,                       -- custody state at signing
  signed_by      text,                                 -- name of the IT user who issued it
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted        boolean not null default false
);

create table audit_logs (
  id          bigint generated always as identity primary key,
  at          timestamptz not null default now(),
  user_id     uuid,
  user_role   app_role,
  action      text not null,
  details     text,
  entity      text,
  entity_id   text
);

-- ---------------------------------------------------------------------------
-- Secrets vault: credentials are never stored in plain text and never exposed
-- through table reads. Only reveal_secret() (IT Manager) can decrypt.
-- The key lives in a DB setting:  alter database postgres set app.vault_key = '...';
-- (on Supabase prefer Vault: select vault.create_secret('...','itops_vault_key')).
-- ---------------------------------------------------------------------------
create table secrets (
  owner_table text not null,                -- 'devices' | 'employees'
  owner_id    uuid not null,
  kind        text not null,                -- 'admin_password' | 'os_password' | 'wifi_password'
  cipher      bytea not null,
  updated_at  timestamptz not null default now(),
  primary key (owner_table, owner_id, kind)
);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
create or replace function current_role_app() returns app_role
language sql stable security definer set search_path = public as $$
  select role from profiles where user_id = auth.uid()
$$;

create or replace function current_branch_app() returns text
language sql stable security definer set search_path = public as $$
  select branch from profiles where user_id = auth.uid()
$$;

create or replace function can_see_branch(b text) returns boolean
language sql stable as $$
  select current_branch_app() is null or current_branch_app() = b
$$;

create or replace function vault_key() returns text
language plpgsql stable security definer set search_path = public as $$
declare k text;
begin
  begin
    select decrypted_secret into k from vault.decrypted_secrets where name = 'itops_vault_key';
  exception when others then k := null;
  end;
  if k is null then k := current_setting('app.vault_key', true); end if;
  if k is null or length(k) < 16 then
    raise exception 'Vault key not configured';
  end if;
  return k;
end $$;

create or replace function write_audit(p_action text, p_details text, p_entity text default null, p_entity_id text default null)
returns void language sql security definer set search_path = public as $$
  insert into audit_logs (user_id, user_role, action, details, entity, entity_id)
  values (auth.uid(), current_role_app(), p_action, p_details, p_entity, p_entity_id);
$$;

-- Store / replace a secret (IT Manager and IT Specialist may write; only manager reads).
create or replace function set_secret(p_owner_table text, p_owner_id uuid, p_kind text, p_value text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if current_role_app() not in ('it_manager', 'it_specialist') then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  insert into secrets (owner_table, owner_id, kind, cipher)
  values (p_owner_table, p_owner_id, p_kind, pgp_sym_encrypt(p_value, vault_key()))
  on conflict (owner_table, owner_id, kind)
  do update set cipher = excluded.cipher, updated_at = now();
  perform write_audit('تحديث كلمة مرور في الخزنة', p_kind, p_owner_table, p_owner_id::text);
end $$;

-- Reveal a secret: IT Manager only (others get NULL). Every attempt is audited.
create or replace function reveal_secret(p_owner_table text, p_owner_id uuid, p_kind text)
returns text language plpgsql security definer set search_path = public as $$
declare v text;
begin
  if current_role_app() is distinct from 'it_manager' then
    -- Return NULL instead of raising so the audit row is committed.
    perform write_audit('محاولة كشف باسويرد مرفوضة', p_kind, p_owner_table, p_owner_id::text);
    return null;
  end if;
  select pgp_sym_decrypt(cipher, vault_key()) into v
    from secrets where owner_table = p_owner_table and owner_id = p_owner_id and kind = p_kind;
  perform write_audit('كشف باسويرد من الخزنة', p_kind, p_owner_table, p_owner_id::text);
  return v;
end $$;

-- Which secrets exist (without values) so the UI can show the lock icon.
create or replace function list_secret_kinds(p_owner_table text, p_owner_id uuid)
returns setof text language sql stable security definer set search_path = public as $$
  select kind from secrets where owner_table = p_owner_table and owner_id = p_owner_id
$$;

-- Renew a license by N days (IT Manager only).
create or replace function renew_license(p_id uuid, p_days int default 365)
returns void language plpgsql security definer set search_path = public as $$
begin
  if current_role_app() is distinct from 'it_manager' then
    raise exception 'only IT Manager can renew licenses' using errcode = '42501';
  end if;
  update licenses set starts_on = current_date, expires_on = current_date + p_days where id = p_id;
  perform write_audit('تجديد ترخيص', p_days || ' يوم', 'licenses', p_id::text);
end $$;

-- Generic audit trigger for data changes.
create or replace function audit_row_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare label text;
begin
  label := case tg_op when 'INSERT' then 'إضافة' when 'UPDATE' then 'تعديل' else 'حذف' end;
  insert into audit_logs (user_id, user_role, action, details, entity, entity_id)
  values (auth.uid(), current_role_app(), label || ' ' || tg_table_name, null,
          tg_table_name, coalesce(new.id, old.id)::text);
  return coalesce(new, old);
end $$;

do $$
declare t text;
begin
  foreach t in array array['devices','employees','sims','tickets','licenses','clearance_reports'] loop
    execute format('create trigger %1$s_touch before update on %1$s for each row execute function touch_updated_at()', t);
    execute format('create trigger %1$s_audit after insert or update or delete on %1$s for each row execute function audit_row_change()', t);
    execute format('create index %1$s_updated_idx on %1$s (updated_at)', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Row Level Security (RBAC + branch scoping)
--   it_manager    : everything
--   it_specialist : read all, write devices/sims/employees/tickets, no deletes of assets
--   help_desk     : read, create & update tickets, cannot change SIM status or licenses
-- ---------------------------------------------------------------------------
alter table profiles          enable row level security;
alter table branches          enable row level security;
alter table devices           enable row level security;
alter table employees         enable row level security;
alter table sims              enable row level security;
alter table tickets           enable row level security;
alter table licenses          enable row level security;
alter table clearance_reports enable row level security;
alter table audit_logs        enable row level security;
alter table secrets           enable row level security;   -- no policies: only via RPC

create policy branches_read on branches for select to authenticated using (true);
create policy branches_admin on branches for all to authenticated
  using (current_role_app() = 'it_manager') with check (current_role_app() = 'it_manager');

create policy profiles_self on profiles for select to authenticated
  using (user_id = auth.uid() or current_role_app() = 'it_manager');
create policy profiles_admin on profiles for all to authenticated
  using (current_role_app() = 'it_manager') with check (current_role_app() = 'it_manager');

-- devices
create policy devices_read on devices for select to authenticated using (can_see_branch(branch));
create policy devices_insert on devices for insert to authenticated
  with check (current_role_app() in ('it_manager','it_specialist') and can_see_branch(branch));
create policy devices_update on devices for update to authenticated
  using (current_role_app() in ('it_manager','it_specialist') and can_see_branch(branch))
  with check (current_role_app() = 'it_manager' or (deleted = false and current_role_app() = 'it_specialist'));
create policy devices_delete on devices for delete to authenticated using (current_role_app() = 'it_manager');

-- employees
create policy employees_read on employees for select to authenticated using (can_see_branch(branch));
create policy employees_insert on employees for insert to authenticated
  with check (current_role_app() in ('it_manager','it_specialist') and can_see_branch(branch));
create policy employees_update on employees for update to authenticated
  using (can_see_branch(branch))
  with check (current_role_app() in ('it_manager','it_specialist'));
create policy employees_delete on employees for delete to authenticated using (current_role_app() = 'it_manager');

-- sims
create policy sims_read on sims for select to authenticated using (can_see_branch(branch));
create policy sims_write on sims for insert to authenticated
  with check (current_role_app() in ('it_manager','it_specialist'));
create policy sims_update on sims for update to authenticated
  using (current_role_app() in ('it_manager','it_specialist') and can_see_branch(branch));
create policy sims_delete on sims for delete to authenticated using (current_role_app() = 'it_manager');

-- tickets (everyone in IT can open and work tickets)
create policy tickets_read on tickets for select to authenticated using (can_see_branch(branch));
create policy tickets_insert on tickets for insert to authenticated with check (can_see_branch(branch));
create policy tickets_update on tickets for update to authenticated using (can_see_branch(branch));
create policy tickets_delete on tickets for delete to authenticated using (current_role_app() = 'it_manager');

-- licenses
create policy licenses_read on licenses for select to authenticated using (true);
create policy licenses_write on licenses for all to authenticated
  using (current_role_app() = 'it_manager') with check (current_role_app() = 'it_manager');

-- clearance reports
create policy clearance_read on clearance_reports for select to authenticated using (true);
create policy clearance_insert on clearance_reports for insert to authenticated with check (true);

-- audit log: read-only, manager sees all, others see their own
create policy audit_read on audit_logs for select to authenticated
  using (current_role_app() = 'it_manager' or user_id = auth.uid());
create policy audit_insert on audit_logs for insert to authenticated
  with check (user_id = auth.uid());

-- ---------------------------------------------------------------------------
-- Dashboard view (computed server-side, respects RLS of the caller)
-- ---------------------------------------------------------------------------
create or replace view dashboard_counts with (security_invoker = true) as
select
  (select count(*) from devices   where not deleted and not in_warehouse) as assigned_assets,
  (select count(*) from devices   where not deleted and in_warehouse)     as warehouse_assets,
  (select count(*) from sims      where not deleted and status = 'active') as active_sims,
  (select count(*) from tickets   where not deleted)                       as tickets_total,
  (select count(*) from tickets   where not deleted and status <> 'resolved') as tickets_open,
  (select count(*) from licenses  where not deleted and expires_on - current_date <= 20) as licenses_urgent;

-- Storage bucket for signatures (Supabase only)
insert into storage.buckets (id, name, public) values ('signatures', 'signatures', false)
on conflict do nothing;
create policy signatures_rw on storage.objects for all to authenticated
  using (bucket_id = 'signatures') with check (bucket_id = 'signatures');
