-- ITMS: talking to vendors over WhatsApp, and payment requests to accounting.
--
-- vendors.whatsapp         : the vendor's WhatsApp number (E.164, e.g. +2499...).
-- vendor_inquiries         : one message sent from the organization's WhatsApp
--                            Business number to a vendor about a request
--                            ("do you have this item, at what price?").
--   queued -> sent | failed -> replied -> available | unavailable -> invoiced -> closed
--   Replies arrive through the Edge Function whatsapp-webhook, which appends
--   them to `replies`, stores any invoice (image / PDF) in storage, and moves
--   the request to "purchasing".
-- Payment request ("طلب صرف"): prepared in the app from the vendor's invoice
--   and e-mailed to accounting by the person (payment_request_* columns).
-- org_settings.accounts_email / whatsapp_number: shown and used by the app.

alter table vendors add column if not exists whatsapp text check (whatsapp is null or whatsapp ~ '^\+[1-9][0-9]{6,14}$');
create index if not exists idx_vendors_whatsapp on vendors (whatsapp) where deleted_at is null;

alter table org_settings add column if not exists accounts_email text;
alter table org_settings add column if not exists whatsapp_number text;   -- the organization's WhatsApp Business number (display)

create sequence if not exists payment_request_seq;

create table vendor_inquiries (
  id                 uuid primary key default gen_random_uuid(),
  request_id         uuid references it_requests(id) on delete set null,
  vendor_id          uuid not null references vendors(id),
  site_id            uuid references sites(id) on delete set null,
  message_text       text not null,
  status             text not null default 'queued'
                     check (status in ('queued','sent','failed','replied','available','unavailable','invoiced','closed')),
  channel            text not null default 'whatsapp_api' check (channel in ('whatsapp_api','whatsapp_manual')),
  wa_message_id      text,                           -- id returned by the WhatsApp Cloud API
  sent_at            timestamptz,
  send_error         text,
  replies            jsonb not null default '[]'::jsonb, -- [{at, text, media_key, mime, provider_id}]
  last_reply_at      timestamptz,
  invoice_key        text,                           -- vendor invoice / quotation received (storage)
  invoice_mime       text,
  invoice_extracted_json jsonb,                      -- AI reading (Edge Function extract-invoice)
  quoted_amount      numeric(14,2),
  currency           text,
  payment_request_number text,
  payment_request_sent_at timestamptz,
  payment_request_to text,                           -- e-mail it was prepared for
  created_by_it_id   uuid references it_users(id),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  deleted_at         timestamptz,
  row_version        int not null default 1,
  sync_xid           xid8 not null default pg_current_xact_id()
);
create index idx_inquiries_vendor on vendor_inquiries (vendor_id, status) where deleted_at is null;
create index idx_inquiries_request on vendor_inquiries (request_id) where deleted_at is null;
create unique index uq_inquiries_wa_id on vendor_inquiries (wa_message_id) where wa_message_id is not null;
create unique index uq_payment_request_number on vendor_inquiries (payment_request_number) where payment_request_number is not null;

-- Messages from vendors are logged with the rest of the WhatsApp traffic.
alter table inbound_messages add column if not exists vendor_id uuid references vendors(id) on delete set null;
alter table inbound_messages add column if not exists inquiry_id uuid references vendor_inquiries(id) on delete set null;

create or replace function fn_inquiry_stamp() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if tg_op = 'INSERT' and me.id is not null then new.created_by_it_id := me.id; end if;
  if new.payment_request_sent_at is not null and new.payment_request_number is null then
    new.payment_request_number := 'PR-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('payment_request_seq')::text, 5, '0');
  end if;
  return new;
end $$;
create trigger trg_inquiries_stamp before insert or update on vendor_inquiries for each row execute function fn_inquiry_stamp();

-- Next payment request number (the app prints it on the form before e-mailing it).
create or replace function next_payment_request_number() returns text
language sql security definer set search_path = public as $$
  select 'PR-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('payment_request_seq')::text, 5, '0')
$$;
revoke all on function next_payment_request_number() from public;
grant execute on function next_payment_request_number() to authenticated;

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
    'policies','it_budgets','it_projects',
    'it_requests','purchases','vendor_inquiries']
$$;

create trigger trg_vendor_inquiries_sync before insert or update on vendor_inquiries for each row execute function fn_sync_row();
create trigger trg_vendor_inquiries_soft_delete before delete on vendor_inquiries for each row when (pg_trigger_depth() = 0) execute function fn_soft_delete();
create index idx_vendor_inquiries_sync on vendor_inquiries (sync_xid, id);
create trigger trg_vendor_inquiries_audit after insert or update on vendor_inquiries for each row execute function fn_audit_row();
alter table vendor_inquiries enable row level security;
alter table vendor_inquiries force row level security;
grant select, insert, update, delete on vendor_inquiries to authenticated;
grant all on vendor_inquiries to service_role;
grant usage on sequence payment_request_seq to authenticated, service_role;
select apply_it_policies('vendor_inquiries', 'procurement', true);

-- Invoices received over WhatsApp: purchases/inquiries/<inquiry id>/... (already
-- covered by the purchases/ storage policies of migration 000005).
