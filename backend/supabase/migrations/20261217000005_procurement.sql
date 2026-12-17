-- ITMS: purchases made by the IT department and requests from employees.
--
-- it_requests  : what an employee asks for (new device, replacement, upgrade,
--                accessory, software...). Comes from the IT app today and
--                from the staff app / WhatsApp bot later (source_channel).
--                submitted -> approved | rejected -> purchasing (a vendor answered)
--                -> ordered -> ready -> fulfilled
--                (cancelled at any open step).
-- purchases    : a purchase order with its lines in `items` (jsonb):
--                [{description, category, quantity, unit_price, request_id, received}]
--                draft -> pending_approval -> approved -> ordered -> received
--                (cancelled at any open step). Receiving needs the vendor invoice
--                scan; the app reads it (Edge Function extract-invoice), compares
--                it with the order and, once confirmed, adds the items to assets.
-- Approving needs requests.approve / procurement.approve; the server stamps
-- who decided and when.
--
-- Documented requests: an employee request normally arrives on a paper form
-- signed by the HR manager. The scan is attached (hr_form_key, SHA-256) and an
-- IT approver compares its signature with the reference signatures kept in
-- org_settings.request_signers: hr_verification missing -> pending ->
-- verified ("documented") | rejected ("signature does not match").
-- Approving a request that is not documented needs a written reason.
-- Each request is classified as a purchase (pick one of the registered
-- vendors, then a purchase order) or an action (account, handover from stock...).
-- Account requests (system_account) name the system from the configurable
-- lookup list 'business_system' (e.g. the organization's ERP).

create sequence if not exists request_number_seq;
create sequence if not exists purchase_number_seq;

create table it_requests (
  id                 uuid primary key default gen_random_uuid(),
  request_number     text,
  employee_id        uuid not null references employees(id),
  site_id            uuid references sites(id) on delete set null,
  request_type       text not null default 'new_device'
                     check (request_type in ('new_device','replacement','upgrade','accessory','phone',
                                             'email_account','system_account','software','other')),
  item_category      text,                         -- asset_category code when it is a device
  target_system      text,                         -- lookup business_system code (system_account)
  fulfilment         text check (fulfilment in ('purchase','action')),  -- buy it, or an IT action (account, stock handover...)
  vendor_id          uuid references vendors(id) on delete set null,     -- chosen registered vendor when it is a purchase
  action_notes       text,                         -- what IT did, for an action
  title              text not null,
  details            text,
  quantity           int not null default 1 check (quantity > 0),
  priority           text not null default 'medium' check (priority in ('low','medium','high','critical')),
  status             text not null default 'submitted'
                     check (status in ('submitted','approved','rejected','purchasing','ordered','ready','fulfilled','cancelled')),
  source_channel     text not null default 'it_app' check (source_channel in ('it_app','staff_app','whatsapp','email')),
  decided_by_it_id   uuid references it_users(id),
  decided_at         timestamptz,
  decision_notes     text,
  purchase_id        uuid,
  fulfilled_asset_id uuid references assets(id) on delete set null,
  fulfilled_at       timestamptz,
  hr_form_key        text,                         -- storage key of the signed HR form scan
  hr_form_sha256     text,
  hr_form_mime       text,
  hr_verification    text not null default 'missing'
                     check (hr_verification in ('missing','pending','verified','rejected')),
  hr_signer          text,                         -- reference signer the signature was matched with
  hr_verified_by_it_id uuid references it_users(id),
  hr_verified_at     timestamptz,
  hr_verification_notes text,
  created_by_it_id   uuid references it_users(id),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  deleted_at         timestamptz,
  row_version        int not null default 1,
  sync_xid           xid8 not null default pg_current_xact_id(),
  constraint ck_request_rejected check (status <> 'rejected' or decision_notes is not null),
  constraint ck_request_form check (hr_verification = 'missing' or hr_form_key is not null),
  constraint ck_request_form_rejected check (hr_verification <> 'rejected' or hr_verification_notes is not null),
  constraint ck_request_system check (request_type <> 'system_account' or target_system is not null)
);
create unique index uq_request_number on it_requests (request_number) where request_number is not null;
create index idx_requests_status on it_requests (status, site_id) where deleted_at is null;

create table purchases (
  id                 uuid primary key default gen_random_uuid(),
  po_number          text,
  title              text not null,
  vendor_id          uuid references vendors(id) on delete set null,
  vendor_name        text,
  site_id            uuid references sites(id) on delete set null,
  status             text not null default 'draft'
                     check (status in ('draft','pending_approval','approved','ordered','received','cancelled')),
  items              jsonb not null default '[]'::jsonb,
  currency           char(3),
  total_amount       numeric(14,2) not null default 0,
  order_date         date,
  expected_date      date,
  received_date      date,
  invoice_number     text,
  document_key       text,                         -- quotation scan in storage (optional)
  invoice_key        text,                         -- vendor invoice scan: purchases/<id>/invoice-...
  invoice_sha256     text,
  invoice_mime       text,
  invoice_date       date,
  invoice_total      numeric(14,2),
  invoice_extracted_json jsonb,                    -- AI reading of the invoice (Edge Function extract-invoice)
  invoice_extracted_at timestamptz,
  received_notes     text,                         -- differences accepted at receipt
  received_by_it_id  uuid references it_users(id),
  notes              text,
  approved_by_it_id  uuid references it_users(id),
  approved_at        timestamptz,
  created_by_it_id   uuid references it_users(id),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  deleted_at         timestamptz,
  row_version        int not null default 1,
  sync_xid           xid8 not null default pg_current_xact_id(),
  constraint ck_purchase_items check (jsonb_typeof(items) = 'array')
);
create unique index uq_purchase_number on purchases (po_number) where po_number is not null;
alter table it_requests add constraint fk_request_purchase foreign key (purchase_id) references purchases(id) on delete set null;

-- Numbers assigned by the server (offline rows get theirs on first upload).
create or replace function fn_procurement_numbers() returns trigger
language plpgsql as $$
begin
  if tg_table_name = 'it_requests' then
    if tg_op = 'INSERT' then
      new.request_number := coalesce(new.request_number,
        'REQ-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('request_number_seq')::text, 5, '0'));
    else
      new.request_number := coalesce(new.request_number, old.request_number);
    end if;
  else
    if tg_op = 'INSERT' then
      new.po_number := coalesce(new.po_number,
        'PO-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('purchase_number_seq')::text, 5, '0'));
    else
      new.po_number := coalesce(new.po_number, old.po_number);
    end if;
    -- Total always follows the lines.
    new.total_amount := coalesce((
      select sum(coalesce((x->>'quantity')::numeric, 0) * coalesce((x->>'unit_price')::numeric, 0))
        from jsonb_array_elements(new.items) x), 0);
  end if;
  return new;
end $$;
create trigger trg_requests_number before insert or update on it_requests for each row execute function fn_procurement_numbers();
create trigger trg_purchases_number before insert or update on purchases for each row execute function fn_procurement_numbers();

-- Approval rules.
create or replace function fn_procurement_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if tg_op = 'INSERT' and auth.uid() is not null and me.id is not null then
    new.created_by_it_id := me.id;
  end if;
  if auth.uid() is null or me.id is null then return new; end if;
  if tg_table_name = 'it_requests' then
    if tg_op = 'INSERT' and new.status not in ('submitted') then
      raise exception 'a new request starts as submitted' using errcode = '42501';
    end if;
    if tg_op = 'UPDATE' and new.status is distinct from old.status and new.status in ('approved','rejected') then
      if not has_perm('requests.approve', new.site_id) then
        raise exception 'missing permission requests.approve' using errcode = '42501';
      end if;
      if new.status = 'approved' and new.hr_verification <> 'verified' and coalesce(btrim(new.decision_notes), '') = '' then
        raise exception 'approving a request without a verified signed form needs a reason' using errcode = '23514';
      end if;
      new.decided_by_it_id := me.id;
      new.decided_at := now();
    end if;
    if new.hr_verification in ('verified','rejected')
       and (tg_op = 'INSERT' or new.hr_verification is distinct from old.hr_verification) then
      if not has_perm('requests.approve', new.site_id) then
        raise exception 'missing permission requests.approve' using errcode = '42501';
      end if;
      new.hr_verified_by_it_id := me.id;
      new.hr_verified_at := now();
    end if;
    if tg_op = 'UPDATE' and new.hr_form_sha256 is distinct from old.hr_form_sha256 and new.hr_verification in ('verified','rejected') then
      raise exception 'a new form scan must be verified again' using errcode = '42501';
    end if;
    if tg_op = 'UPDATE' and new.status = 'fulfilled' and old.status <> 'fulfilled' then
      new.fulfilled_at := now();
    end if;
  else
    if tg_op = 'INSERT' and new.status not in ('draft','pending_approval') then
      raise exception 'a new purchase starts as draft or pending approval' using errcode = '42501';
    end if;
    if tg_op = 'UPDATE' and new.status is distinct from old.status and new.status = 'approved' then
      if not has_perm('procurement.approve', new.site_id) then
        raise exception 'missing permission procurement.approve' using errcode = '42501';
      end if;
      new.approved_by_it_id := me.id;
      new.approved_at := now();
    end if;
    if tg_op = 'UPDATE' and old.status in ('approved','ordered','received') and new.status <> 'cancelled'
       and new.items is distinct from old.items
       and exists (select 1 from jsonb_array_elements(old.items) o, jsonb_array_elements(new.items) n
                    where o->>'description' = n->>'description'
                      and coalesce(o->>'unit_price','') is distinct from coalesce(n->>'unit_price','')) then
      raise exception 'prices of an approved purchase cannot change' using errcode = '42501';
    end if;
    if tg_op = 'UPDATE' and new.status = 'received' and old.status <> 'received' then
      if new.invoice_key is null then
        raise exception 'upload the vendor invoice before receiving' using errcode = '23514';
      end if;
      new.received_by_it_id := me.id;
      new.received_date := coalesce(new.received_date, current_date);
    end if;
  end if;
  return new;
end $$;
create trigger trg_requests_guard before insert or update on it_requests for each row execute function fn_procurement_guard();
create trigger trg_purchases_guard before insert or update on purchases for each row execute function fn_procurement_guard();

-- Sync, soft delete, audit, RLS.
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
    'it_requests','purchases']
$$;

do $$
declare t text;
begin
  foreach t in array array['it_requests','purchases'] loop
    execute format('create trigger trg_%1$s_sync before insert or update on %1$I for each row execute function fn_sync_row()', t);
    execute format('create trigger trg_%1$s_soft_delete before delete on %1$I for each row when (pg_trigger_depth() = 0) execute function fn_soft_delete()', t);
    execute format('create index idx_%1$s_sync on %1$I (sync_xid, id)', t);
    execute format('create trigger trg_%1$s_audit after insert or update on %1$I for each row execute function fn_audit_row()', t);
    execute format('alter table %I enable row level security', t);
    execute format('alter table %I force row level security', t);
  end loop;
end $$;

grant select, insert, update, delete on it_requests, purchases to authenticated;
grant all on it_requests, purchases to service_role;
grant usage on sequence request_number_seq, purchase_number_seq to authenticated, service_role;
select apply_it_policies('it_requests', 'requests',    true);
select apply_it_policies('purchases',   'procurement', true);

-- Staff (employee accounts) see and create their own requests.
create policy p_it_requests_staff_read on it_requests for select to authenticated
  using (employee_id = current_employee_id());
create policy p_it_requests_staff_ins on it_requests for insert to authenticated
  with check (employee_id = current_employee_id() and status = 'submitted' and source_channel <> 'it_app'
              and hr_verification in ('missing','pending'));

insert into permissions (module_code, action_code, description_ar)
select split_part(a, '.', 1), a, d from (values
  ('requests.read','عرض طلبات الموظفين'), ('requests.write','تسجيل ومتابعة طلبات الموظفين'), ('requests.delete','حذف طلبات الموظفين'),
  ('requests.approve','الموافقة على طلبات الموظفين أو رفضها'),
  ('procurement.read','عرض المشتريات'), ('procurement.write','إنشاء ومتابعة أوامر الشراء'), ('procurement.delete','حذف أوامر الشراء'),
  ('procurement.approve','اعتماد أوامر الشراء')
) v(a, d);

insert into role_permissions (role_id, permission_id, scope)
select r.id, p.id, 'all' from roles r join permissions p on p.module_code in ('requests','procurement') where r.code = 'it_manager';
insert into role_permissions (role_id, permission_id, scope)
select r.id, p.id, 'site' from roles r join permissions p
    on p.action_code in ('requests.read','requests.write','procurement.read','procurement.write')
 where r.code = 'it_specialist';
insert into role_permissions (role_id, permission_id, scope)
select r.id, p.id, 'site' from roles r join permissions p
    on p.action_code in ('requests.read','requests.write','procurement.read')
 where r.code = 'it_help_desk';

-- Systems an account can be requested for (the organization edits the list).
alter table lookups drop constraint if exists lookups_list_code_check;
alter table lookups add constraint lookups_list_code_check check (list_code in (
  'sim_provider', 'ticket_category', 'license_category',
  'asset_category', 'vendor_type', 'accessory_type',
  'system_category', 'budget_category', 'incident_category', 'business_system'));
insert into lookups (list_code, code, label_ar, label_en, sort_order) values
  ('business_system','odoo','Odoo','Odoo',1),
  ('business_system','sap','SAP','SAP',2),
  ('business_system','other','نظام آخر','Other',99)
on conflict do nothing;

-- Reference signatures for documented requests:
-- [{"id","name","title","signature_key","sha256"}]. Managed with settings.manage.
alter table org_settings add column if not exists request_signers jsonb not null default '[]'::jsonb;

-- Signed request forms and reference signatures live in the signed-forms bucket:
--   requests/<request id>/...   (requests.read / requests.write)
--   reference/signers/...       (read: requests.read, write: settings.manage)
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    execute $p$create policy itms_request_forms_read on storage.objects for select to authenticated
             using (bucket_id = 'signed-forms' and split_part(name, '/', 1) in ('requests','reference')
                    and public.has_perm('requests.read'))$p$;
    execute $p$create policy itms_request_forms_write on storage.objects for insert to authenticated
             with check (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'requests'
                         and public.has_perm('requests.write'))$p$;
    execute $p$create policy itms_invoices_read on storage.objects for select to authenticated
             using (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'purchases'
                    and public.has_perm('procurement.read'))$p$;
    execute $p$create policy itms_invoices_write on storage.objects for insert to authenticated
             with check (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'purchases'
                         and public.has_perm('procurement.write'))$p$;
    execute $p$create policy itms_reference_signatures_write on storage.objects for insert to authenticated
             with check (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'reference'
                         and public.has_perm('settings.manage'))$p$;
  end if;
end $$;
