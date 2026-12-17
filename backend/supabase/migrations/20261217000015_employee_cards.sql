-- ITMS: employee cards (a page of its own: settings, templates, issuing).
--
-- card_templates : the designs the department prints (employee ID, access
--   card...): size and orientation, colours, logo, company, which fields are
--   shown, the back text, validity and whether a QR code is printed. Managed
--   with settings.manage.
-- employee_cards : every card issued, numbered CARD-YYYY-NNNNN, with the
--   photo printed on it, validity and status. Issuing a new card of the same
--   template replaces the employee's active one. Issued with employees.write.

create table if not exists card_templates (
  id              uuid primary key default gen_random_uuid(),
  name            text not null,
  card_type       text not null default 'employee_id' check (card_type in ('employee_id','access','contractor','visitor','other')),
  orientation     text not null default 'portrait' check (orientation in ('portrait','landscape')),
  primary_color   text not null default '#0F2942' check (primary_color ~ '^#[0-9A-Fa-f]{6}$'),
  accent_color    text not null default '#38BDF8' check (accent_color ~ '^#[0-9A-Fa-f]{6}$'),
  company_code    text,                              -- lookup 'company'; else the organisation name
  title_text      text,                              -- line under the company name, e.g. "بطاقة موظف"
  logo_key        text,                              -- cards/templates/<id>/... in signed-forms
  fields          text[] not null default array['photo','name','job_title','department','emp_code','branch','expiry'],
  back_text       text,
  show_qr         boolean not null default true,
  validity_months int not null default 24 check (validity_months between 1 and 120),
  is_default      boolean not null default false,
  is_active       boolean not null default true,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz,
  row_version     int not null default 1,
  sync_xid        xid8 not null default pg_current_xact_id()
);

create sequence if not exists employee_card_seq;

create table if not exists employee_cards (
  id              uuid primary key default gen_random_uuid(),
  card_number     text,
  employee_id     uuid not null references employees(id) on delete cascade,
  template_id     uuid references card_templates(id) on delete set null,
  reason          text not null default 'new' check (reason in ('new','renewal','lost','damaged','data_change')),
  photo_key       text,                              -- cards/<card id>/photo.* in signed-forms
  issued_at       timestamptz not null default now(),
  expires_at      date,
  status          text not null default 'active' check (status in ('active','replaced','revoked','lost','returned')),
  status_reason   text,
  status_at       timestamptz,
  printed_count   int not null default 0,
  last_printed_at timestamptz,
  replaced_by     uuid references employee_cards(id) on delete set null,
  notes           text,
  issued_by_it_id uuid references it_users(id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz,
  row_version     int not null default 1,
  sync_xid        xid8 not null default pg_current_xact_id()
);
create unique index if not exists uq_employee_cards_number on employee_cards (card_number) where card_number is not null;
create index if not exists idx_employee_cards_employee on employee_cards (employee_id, issued_at desc) where deleted_at is null;

create or replace function next_card_number() returns text
language sql security definer set search_path = public as $$
  select 'CARD-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('employee_card_seq')::text, 5, '0')
$$;
revoke all on function next_card_number() from public;
grant execute on function next_card_number() to authenticated;

create or replace function fn_card_stamp() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if tg_op = 'INSERT' then
    if me.id is not null then new.issued_by_it_id := me.id; end if;
    if new.card_number is null then new.card_number := next_card_number(); end if;
    return new;
  end if;
  -- What was printed on a card never changes.
  new.card_number := old.card_number; new.employee_id := old.employee_id; new.template_id := old.template_id;
  new.photo_key := old.photo_key; new.issued_at := old.issued_at; new.expires_at := old.expires_at;
  new.reason := old.reason; new.issued_by_it_id := old.issued_by_it_id;
  if old.status <> 'active' and new.status = 'active' then
    raise exception 'a % card cannot become active again: issue a new one', old.status using errcode = '22023';
  end if;
  if new.status is distinct from old.status then new.status_at := now(); end if;
  return new;
end $$;
create trigger trg_employee_cards_stamp before insert or update on employee_cards for each row execute function fn_card_stamp();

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
    'telecom_bills','document_signatures','asset_files',
    'card_templates','employee_cards']
$$;

do $$
declare t text;
begin
  foreach t in array array['card_templates','employee_cards'] loop
    execute format('create trigger trg_%1$s_sync before insert or update on %1$I for each row execute function fn_sync_row()', t);
    execute format('create trigger trg_%1$s_soft_delete before delete on %1$I for each row when (pg_trigger_depth() = 0) execute function fn_soft_delete()', t);
    execute format('create index idx_%1$s_sync on %1$I (sync_xid, id)', t);
    execute format('create trigger trg_%1$s_audit after insert or update on %1$I for each row execute function fn_audit_row()', t);
    execute format('alter table %I enable row level security', t);
    execute format('alter table %I force row level security', t);
    execute format('grant select, insert, update, delete on %I to authenticated', t);
    execute format('grant all on %I to service_role', t);
  end loop;
end $$;

create policy p_card_templates_read on card_templates for select to authenticated using (has_perm('employees.read'));
create policy p_card_templates_write on card_templates for all to authenticated
  using (has_perm('settings.manage')) with check (has_perm('settings.manage'));
create policy p_employee_cards_read on employee_cards for select to authenticated using (has_perm('employees.read'));
create policy p_employee_cards_ins on employee_cards for insert to authenticated with check (has_perm('employees.write'));
create policy p_employee_cards_upd on employee_cards for update to authenticated
  using (has_perm('employees.write')) with check (has_perm('employees.write') and (deleted_at is null or has_perm('employees.delete')));
create policy p_employee_cards_del on employee_cards for delete to authenticated using (has_perm('employees.delete'));

-- Photos and logos: cards/... in the signed-forms bucket.
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    execute $p$create policy itms_cards_read on storage.objects for select to authenticated
             using (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'cards' and public.has_perm('employees.read'))$p$;
    execute $p$create policy itms_cards_write on storage.objects for insert to authenticated
             with check (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'cards'
                         and (public.has_perm('employees.write') or public.has_perm('settings.manage')))$p$;
  end if;
end $$;
