-- ITMS: monthly internet and SIM bills, and the payment request sent to the
-- accounts department for each.
--
-- vendors.bill_service    : 'internet' or 'sims' when the vendor bills the IT
--                           department every month (internet provider, telecom
--                           company). A bill it sends over WhatsApp, or by
--                           e-mail from vendors.email, is picked up
--                           automatically (whatsapp-webhook / bills function).
-- telecom_bills           : one bill: service, who issued it, account /
--                           contract number, branch, month, amount, due date,
--                           the bill file, what was read from it, status:
--                             received -> checked -> payment_requested -> paid
--                             (or disputed)
--                           payment_request_number (PR-YYYY-NNNNN, same series
--                           as purchases) is given when the payment request is
--                           prepared.
-- org_settings.payment_request_template : the company's own payment request
--                           form (PDF in the signed-forms bucket) with where to
--                           write each value; the app fills it.

alter table vendors add column if not exists bill_service text check (bill_service in ('internet','sims'));
create index if not exists idx_vendors_email on vendors (lower(email)) where deleted_at is null and email is not null;

alter table inbound_messages drop constraint if exists inbound_messages_channel_check;
alter table inbound_messages add constraint inbound_messages_channel_check check (channel in ('whatsapp','email'));

create table telecom_bills (
  id                     uuid primary key default gen_random_uuid(),
  service                text not null default 'sims' check (service in ('internet','sims','other')),
  vendor_id              uuid references vendors(id) on delete set null,
  provider_code          text,                      -- lookup sim_provider, when the issuer is a telecom company
  account_ref            text,                      -- account / contract / line number on the bill
  bill_number            text,
  site_id                uuid references sites(id) on delete set null,
  period_month           date,                      -- first day of the billed month
  amount                 numeric(14,2),
  currency               char(3),
  due_date               date,
  status                 text not null default 'received'
                           check (status in ('received','checked','payment_requested','paid','disputed')),
  source                 text not null default 'upload' check (source in ('upload','email','whatsapp')),
  file_key               text,
  file_mime              text,
  file_sha256            text,
  extracted_json         jsonb,
  checked_at             timestamptz,
  checked_by_it_id       uuid references it_users(id) on delete set null,
  payment_request_number text unique,
  payment_requested_at   timestamptz,
  payment_request_to     text,
  paid_at                timestamptz,
  notes                  text,
  created_by_it_id       uuid references it_users(id) on delete set null,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  deleted_at             timestamptz,
  row_version            int not null default 1,
  sync_xid               xid8 not null default pg_current_xact_id(),
  constraint ck_bills_amount check (amount is null or amount >= 0),
  constraint ck_bills_checked check (status in ('received','disputed') or amount is not null),
  constraint ck_bills_period check (period_month is null or extract(day from period_month) = 1)
);
create index idx_telecom_bills_period on telecom_bills (period_month desc) where deleted_at is null;
-- The same file is never registered twice (WhatsApp and e-mail may both deliver it).
create unique index uq_telecom_bills_file on telecom_bills (file_sha256) where file_sha256 is not null and deleted_at is null;

alter table inbound_messages add column if not exists bill_id uuid references telecom_bills(id) on delete set null;

-- Server stamps: who registered / checked it, and the payment request number.
create or replace function fn_bill_stamp() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if tg_op = 'INSERT' then
    new.created_by_it_id := me.id;
  else
    new.created_by_it_id := old.created_by_it_id;
    new.source := old.source;
  end if;
  if new.status = 'checked' and (tg_op = 'INSERT' or old.status is distinct from 'checked') then
    new.checked_at := coalesce(new.checked_at, now());
    new.checked_by_it_id := coalesce(me.id, new.checked_by_it_id);
  end if;
  if new.status = 'payment_requested' and new.payment_request_number is null then
    new.payment_request_number := next_payment_request_number();
  end if;
  if tg_op = 'UPDATE' and old.payment_request_number is not null then
    new.payment_request_number := old.payment_request_number;   -- never renumbered
  end if;
  if new.status = 'payment_requested' then new.payment_requested_at := coalesce(new.payment_requested_at, now()); end if;
  if new.status = 'paid' then new.paid_at := coalesce(new.paid_at, now()); end if;
  return new;
end $$;
create trigger trg_telecom_bills_stamp before insert or update on telecom_bills for each row execute function fn_bill_stamp();

alter table org_settings add column if not exists payment_request_template jsonb;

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
    'telecom_bills']
$$;

create trigger trg_telecom_bills_sync before insert or update on telecom_bills for each row execute function fn_sync_row();
create trigger trg_telecom_bills_soft_delete before delete on telecom_bills for each row when (pg_trigger_depth() = 0) execute function fn_soft_delete();
create index idx_telecom_bills_sync on telecom_bills (sync_xid, id);
create trigger trg_telecom_bills_audit after insert or update on telecom_bills for each row execute function fn_audit_row();
alter table telecom_bills enable row level security;
alter table telecom_bills force row level security;
grant select, insert, update, delete on telecom_bills to authenticated;
grant all on telecom_bills to service_role;
select apply_it_policies('telecom_bills', 'sims', true);

-- Bill files: bills/<bill id>/... in the private signed-forms bucket (sims.read / sims.write);
-- the company's payment request form: reference/payment-request/... (settings.manage).
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    execute $p$create policy itms_bills_read on storage.objects for select to authenticated
             using (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'bills' and public.has_perm('sims.read'))$p$;
    execute $p$create policy itms_bills_write on storage.objects for insert to authenticated
             with check (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'bills' and public.has_perm('sims.write'))$p$;
    execute $p$create policy itms_payment_form_read on storage.objects for select to authenticated
             using (bucket_id = 'signed-forms' and name like 'reference/payment-request/%'
                    and (public.has_perm('sims.read') or public.has_perm('procurement.read')))$p$;
  end if;
end $$;
