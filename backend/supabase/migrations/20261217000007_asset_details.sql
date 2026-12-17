-- ITMS: fuller device records.
--
-- assets.usage_scope       : 'employee' (personal device, may be in someone's
--                            custody) or 'shared' (for all employees: router,
--                            access point, printer...; never in custody).
-- assets.created_by_it_id  : who registered the device. That person and the
--                            IT manager (vault.reveal) may reveal its
--                            credentials (admin user name and password,
--                            Wi-Fi password), which live in vault_secrets.
-- asset_events             : the device's history: registered, moved between
--                            sites/locations, handed over / transferred,
--                            upgraded (specs before -> after), status changes,
--                            credentials changed (never the values).

alter table assets add column if not exists usage_scope text not null default 'employee'
  check (usage_scope in ('employee','shared'));
alter table assets add column if not exists created_by_it_id uuid references it_users(id) on delete set null;
alter table assets add constraint ck_assets_shared_not_assigned
  check (usage_scope <> 'shared' or assigned_employee_id is null);

create or replace function fn_asset_stamp_creator() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if tg_op = 'INSERT' then
    if me.id is not null then new.created_by_it_id := me.id; end if;
  else
    new.created_by_it_id := old.created_by_it_id;   -- never reassigned by a client
  end if;
  return new;
end $$;
create trigger trg_assets_stamp_creator before insert or update on assets
  for each row execute function fn_asset_stamp_creator();

create table asset_events (
  id            uuid primary key default gen_random_uuid(),
  asset_id      uuid not null references assets(id) on delete cascade,
  event_type    text not null check (event_type in
                  ('registered','moved','handover','returned','transferred','upgraded','status','condition','credentials','note')),
  summary       text not null,
  details       jsonb not null default '{}'::jsonb,   -- {before:{...}, after:{...}}
  site_id       uuid references sites(id) on delete set null,
  employee_id   uuid references employees(id) on delete set null,
  by_it_id      uuid references it_users(id) on delete set null,
  occurred_at   timestamptz not null default now(),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  deleted_at    timestamptz,
  row_version   int not null default 1,
  sync_xid      xid8 not null default pg_current_xact_id()
);
create index idx_asset_events_asset on asset_events (asset_id, occurred_at desc) where deleted_at is null;

create or replace function fn_asset_event_stamp() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if tg_op = 'INSERT' and me.id is not null then new.by_it_id := me.id; end if;
  if tg_op = 'UPDATE' then          -- history is append-only
    new.asset_id := old.asset_id; new.event_type := old.event_type; new.summary := old.summary;
    new.details := old.details; new.occurred_at := old.occurred_at; new.by_it_id := old.by_it_id;
  end if;
  return new;
end $$;
create trigger trg_asset_events_stamp before insert or update on asset_events
  for each row execute function fn_asset_event_stamp();

-- The manager, or the IT member who registered the device, may reveal its credentials.
create or replace function vault_authorize_reveal(p_secret uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare ok boolean; s vault_secrets; me it_users := current_it_user(); creator uuid;
begin
  select * into s from vault_secrets where id = p_secret and deleted_at is null;
  if s.target_type = 'asset' then
    select created_by_it_id into creator from assets where id = s.target_id;
  end if;
  ok := coalesce(s.id is not null and me.id is not null and (
          (has_perm('vault.reveal') and coalesce(current_tier(), 0) >= s.min_role_tier)
       or (has_perm('assets.read') and (s.created_by_it_id = me.id or creator = me.id))), false);
  perform audit_write(case when ok then 'VAULT_REVEAL' else 'VAULT_REVEAL_DENIED' end,
                      'vault_secrets', p_secret::text, jsonb_build_object('label', s.label));
  return ok;
end $$;

create or replace function synced_tables() returns text[]
language sql immutable as $$
  select array[
    'sites','departments','employees','it_users','vendors',
    'assets','asset_accessories','asset_events','network_devices','servers','sim_cards',
    'clearance_docs','custody_movements','maintenance_logs',
    'corporate_systems','employee_accounts','licenses_contracts','integrations',
    'vault_secrets','backup_jobs','security_incidents',
    'tickets','ticket_comments','kb_articles',
    'lifecycle_checklists','lifecycle_runs','lifecycle_tasks',
    'policies','it_budgets','it_projects',
    'it_requests','purchases','vendor_inquiries']
$$;

create trigger trg_asset_events_sync before insert or update on asset_events for each row execute function fn_sync_row();
create trigger trg_asset_events_soft_delete before delete on asset_events for each row when (pg_trigger_depth() = 0) execute function fn_soft_delete();
create index idx_asset_events_sync on asset_events (sync_xid, id);
create trigger trg_asset_events_audit after insert or update on asset_events for each row execute function fn_audit_row();
alter table asset_events enable row level security;
alter table asset_events force row level security;
grant select, insert, update, delete on asset_events to authenticated;
grant all on asset_events to service_role;
select apply_it_policies('asset_events', 'assets', false);
