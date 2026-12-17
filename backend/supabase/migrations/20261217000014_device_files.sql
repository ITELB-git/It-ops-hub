-- ITMS: backups and configuration files kept with each registered device.
--
-- Person: for devices that are configured (routers, switches, firewalls,
-- servers, printers...), IT staff upload a backup, a configuration text or
-- any other file as needed, saved on the device's record.
--
-- asset_files: one row per upload (a file in storage, or text pasted
-- straight from the device's console). Backups and configurations usually
-- hold passwords, so a file marked sensitive (the default) is seen only by
-- the IT manager (vault.reveal), whoever uploaded it and whoever registered
-- the device, the same rule as device credentials. Files are never edited:
-- a new version is a new row; removal is a soft delete (assets.delete).

create table if not exists asset_files (
  id                uuid primary key default gen_random_uuid(),
  asset_id          uuid not null references assets(id) on delete cascade,
  kind              text not null default 'backup' check (kind in ('backup','config','firmware','document','other')),
  title             text not null,
  file_key          text,                              -- device-files/<asset id>/<id>/<name> in signed-forms
  file_name         text,
  mime              text,
  size_bytes        bigint check (size_bytes is null or size_bytes between 0 and 52428800),
  sha256            text check (sha256 is null or sha256 ~ '^[0-9a-f]{64}$'),
  text_content      text check (text_content is null or length(text_content) <= 1048576),
  sensitive         boolean not null default true,
  notes             text,
  created_by_it_id  uuid references it_users(id) on delete set null,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  row_version       int not null default 1,
  sync_xid          xid8 not null default pg_current_xact_id(),
  constraint ck_asset_files_payload check (file_key is not null or text_content is not null)
);
create index if not exists idx_asset_files_asset on asset_files (asset_id, created_at desc) where deleted_at is null;

-- Who may see a file's content.
create or replace function can_see_asset_file(f asset_files) returns boolean
language sql stable security definer set search_path = public as $$
  select has_perm('assets.read') and (
    not f.sensitive
    or has_perm('vault.reveal')
    or f.created_by_it_id = (current_it_user()).id
    or exists (select 1 from assets a where a.id = f.asset_id and a.created_by_it_id = (current_it_user()).id)
  )
$$;

create or replace function fn_asset_file_stamp() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if tg_op = 'INSERT' then
    if me.id is not null then new.created_by_it_id := me.id; end if;
    return new;
  end if;
  -- Content never changes; only the title, notes, sensitivity and deletion.
  new.asset_id := old.asset_id; new.file_key := old.file_key; new.file_name := old.file_name;
  new.mime := old.mime; new.size_bytes := old.size_bytes; new.sha256 := old.sha256;
  new.text_content := old.text_content; new.created_by_it_id := old.created_by_it_id; new.created_at := old.created_at;
  -- Only the manager or the uploader may make a sensitive file visible to all.
  if old.sensitive and not new.sensitive and not (has_perm('vault.reveal') or old.created_by_it_id = me.id) then
    new.sensitive := true;
  end if;
  return new;
end $$;
create trigger trg_asset_files_stamp before insert or update on asset_files for each row execute function fn_asset_file_stamp();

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
    'it_requests','purchases','vendor_inquiries',
    'strategies','strategy_goals','strategy_progress','training_lessons','employee_training',
    'telecom_bills','document_signatures','asset_files']
$$;

create trigger trg_asset_files_sync before insert or update on asset_files for each row execute function fn_sync_row();
create trigger trg_asset_files_soft_delete before delete on asset_files for each row when (pg_trigger_depth() = 0) execute function fn_soft_delete();
create index idx_asset_files_sync on asset_files (sync_xid, id);
create trigger trg_asset_files_audit after insert or update on asset_files for each row execute function fn_audit_row();
alter table asset_files enable row level security;
alter table asset_files force row level security;
grant select, insert, update, delete on asset_files to authenticated;
grant all on asset_files to service_role;
create policy p_asset_files_read on asset_files for select to authenticated using (can_see_asset_file(asset_files));
create policy p_asset_files_ins on asset_files for insert to authenticated with check (has_perm('assets.write'));
create policy p_asset_files_upd on asset_files for update to authenticated
  using (has_perm('assets.write') and can_see_asset_file(asset_files))
  with check (has_perm('assets.write') and (deleted_at is null or has_perm('assets.delete')));
create policy p_asset_files_del on asset_files for delete to authenticated using (has_perm('assets.delete'));

-- The files: device-files/<asset id>/... Reading follows the row (a sensitive
-- file is downloadable only by those who can see its row).
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    -- The original custody policies covered the whole bucket; limit them to
    -- custody forms now that every other folder has its own rule.
    execute 'drop policy if exists itms_signed_forms_read on storage.objects';
    execute 'drop policy if exists itms_signed_forms_write on storage.objects';
    execute $p$create policy itms_signed_forms_read on storage.objects for select to authenticated
             using (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'clearance_docs' and public.has_perm('custody.read'))$p$;
    execute $p$create policy itms_signed_forms_write on storage.objects for insert to authenticated
             with check (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'clearance_docs' and public.has_perm('custody.write'))$p$;
    execute $p$create policy itms_device_files_read on storage.objects for select to authenticated
             using (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'device-files'
                    and exists (select 1 from public.asset_files f where f.file_key = name and f.deleted_at is null))$p$;
    execute $p$create policy itms_device_files_write on storage.objects for insert to authenticated
             with check (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'device-files' and public.has_perm('assets.write'))$p$;
  end if;
end $$;
