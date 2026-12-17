-- ITMS: signing documents on the spot or with a saved electronic signature.
--
-- Person's rule: any document is signed either live on the screen at the
-- moment of signing, or with the signer's electronic signature.
--
-- it_users.signature_key / signature_sha256 : each IT member's own saved
--   signature (drawn or uploaded), at signatures/<it_user id>/... in the
--   private signed-forms bucket. Set only through set_my_signature().
-- document_signatures : one row per signature placed on a document, kept as
--   evidence (who, as what, live or saved, when, on which device, and the
--   SHA-256 of the image). Append-only. A saved signature can only be placed
--   by its owner.

alter table it_users add column if not exists signature_key text;
alter table it_users add column if not exists signature_sha256 text check (signature_sha256 is null or signature_sha256 ~ '^[0-9a-f]{64}$');
alter table it_users add column if not exists signature_updated_at timestamptz;

create or replace function set_my_signature(p_key text, p_sha256 text) returns void
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if me.id is null then raise exception 'not an active IT user' using errcode = '42501'; end if;
  if p_key is not null and p_key not like 'signatures/' || me.id::text || '/%' then
    raise exception 'signature must be stored in the signer''s own folder' using errcode = '42501';
  end if;
  update it_users
     set signature_key = p_key,
         signature_sha256 = case when p_key is null then null else p_sha256 end,
         signature_updated_at = now()
   where id = me.id;
end $$;
revoke all on function set_my_signature(text, text) from public;
grant execute on function set_my_signature(text, text) to authenticated;

create table if not exists document_signatures (
  id                uuid primary key default gen_random_uuid(),
  doc_type          text not null check (doc_type in ('custody','financial_approval')),
  doc_ref           text not null,                 -- clearance_docs.id, or the payment request number
  signer_role       text not null check (signer_role in ('employee','it_staff','requester')),
  signer_name       text not null,
  employee_id       uuid references employees(id) on delete set null,
  it_user_id        uuid references it_users(id) on delete set null,
  method            text not null check (method in ('live','saved')),
  image_key         text not null,
  image_sha256      text not null check (image_sha256 ~ '^[0-9a-f]{64}$'),
  signed_at         timestamptz not null default now(),
  device            text,
  created_by_it_id  uuid references it_users(id) on delete set null,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  row_version       int not null default 1,
  sync_xid          xid8 not null default pg_current_xact_id(),
  constraint ck_docsig_saved_owner check (method = 'live' or it_user_id is not null)
);
create index if not exists idx_docsig_ref on document_signatures (doc_type, doc_ref) where deleted_at is null;

create or replace function fn_docsig_stamp() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if tg_op = 'UPDATE' then
    if new.deleted_at is not null and old.deleted_at is null and has_perm('audit.read_all') then
      return new; -- withdrawal, by someone who can read the whole audit trail
    end if;
    -- Anything else is ignored: a placed signature never changes (a client
    -- pushing the same row again must not fail the sync).
    new := old;
    return new;
  end if;
  if me.id is not null then
    new.created_by_it_id := me.id;
    -- A saved signature is placed only by its owner; an IT member signing
    -- live signs as themselves.
    if new.method = 'saved' or new.signer_role in ('it_staff','requester') then
      new.it_user_id := me.id;
    end if;
  end if;
  new.signed_at := least(coalesce(new.signed_at, now()), now());
  return new;
end $$;
create trigger trg_docsig_stamp before insert or update on document_signatures for each row execute function fn_docsig_stamp();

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
    'telecom_bills','document_signatures']
$$;

create trigger trg_docsig_sync before insert or update on document_signatures for each row execute function fn_sync_row();
create index idx_docsig_sync on document_signatures (sync_xid, id);
create trigger trg_docsig_audit after insert or update on document_signatures for each row execute function fn_audit_row();
alter table document_signatures enable row level security;
alter table document_signatures force row level security;
grant select, insert, update on document_signatures to authenticated;
grant all on document_signatures to service_role;
create policy p_document_signatures_read on document_signatures for select to authenticated
  using (has_perm('custody.read') or has_perm('procurement.read') or has_perm('sims.read'));
create policy p_document_signatures_ins on document_signatures for insert to authenticated
  with check (case doc_type when 'custody' then has_perm('custody.write')
                            else has_perm('procurement.write') or has_perm('sims.write') end);
create policy p_document_signatures_upd on document_signatures for update to authenticated
  using (has_perm('audit.read_all')) with check (has_perm('audit.read_all'));

-- Signature images in the private signed-forms bucket:
--   signatures/<it_user id>/...  the member's own saved signature (owner only)
--   signatures/docs/...          signatures placed on documents (any active IT member)
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    execute $p$create policy itms_signatures_read on storage.objects for select to authenticated
             using (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'signatures'
                    and (public.current_it_user()).id is not null
                    and split_part(name, '/', 2) in ('docs', (public.current_it_user()).id::text))$p$;
    execute $p$create policy itms_signatures_write on storage.objects for insert to authenticated
             with check (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'signatures'
                         and (public.current_it_user()).id is not null
                         and split_part(name, '/', 2) in ('docs', (public.current_it_user()).id::text))$p$;
    execute $p$create policy itms_signatures_update on storage.objects for update to authenticated
             using (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'signatures'
                    and split_part(name, '/', 2) = (public.current_it_user()).id::text)$p$;
  end if;
end $$;
