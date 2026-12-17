-- ITMS: the staff app (reports / tickets / requests for employees), designed
-- and published by the IT manager.
--
-- staff_app_profiles : one row (the published design). The manager picks the
--   app's name, the company name shown, logo, colours, light or dark theme,
--   layout, welcome text, support contacts, and which services employees see
--   (tickets, requests, my items, my devices) with the allowed ticket
--   categories and request types. Managed with settings.manage.
-- The staff app reads the published design before sign-in through
-- staff_app_config() (anon), signs employees in with a one-time code sent to
-- their company e-mail (accounts created by invite-user kind=employee), and
-- submits through the staff_* functions below, which check the published
-- services and fill the employee's branch.
create table if not exists staff_app_profiles (
  id                uuid primary key default gen_random_uuid(),
  app_name          text not null default 'خدمات تقنية المعلومات' check (length(app_name) between 2 and 40),
  company_name      text,                      -- shown under the app name; empty = organisation name
  tagline           text,
  logo_key          text,                      -- staff-app/<id>/logo.* in signed-forms (public read)
  primary_color     text not null default '#0F2942' check (primary_color ~ '^#[0-9A-Fa-f]{6}$'),
  accent_color      text not null default '#38BDF8' check (accent_color ~ '^#[0-9A-Fa-f]{6}$'),
  theme             text not null default 'light' check (theme in ('light','dark')),
  layout            text not null default 'grid' check (layout in ('grid','list')),
  corner_style      text not null default 'rounded' check (corner_style in ('rounded','square')),
  public_url        text,                      -- where employees open the web version (link + QR in the app)
  welcome_text      text,
  support_phone     text,
  support_whatsapp  text,
  support_email     text,
  services          text[] not null default array['tickets','requests','my_items','my_devices'],
  ticket_categories text[] not null default '{}',   -- empty = every active category
  request_types     text[] not null default array['new_device','accessory','phone','email_account','system_account','software','other'],
  allow_photo       boolean not null default true,
  allow_rating      boolean not null default true,
  is_published      boolean not null default false,
  published_at      timestamptz,
  published_version int not null default 0,
  updated_by_it_id  uuid references it_users(id) on delete set null,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz,
  row_version       int not null default 1,
  sync_xid          xid8 not null default pg_current_xact_id(),
  constraint ck_staff_services check (services <@ array['tickets','requests','my_items','my_devices','contact']),
  constraint ck_staff_request_types check (request_types <@ array['new_device','replacement','upgrade','accessory','phone',
                                                                  'email_account','system_account','software','other'])
);
create unique index if not exists uq_staff_app_single on staff_app_profiles ((true)) where deleted_at is null;

create or replace function fn_staff_app_stamp() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if me.id is not null then new.updated_by_it_id := me.id; end if;
  if new.is_published and (tg_op = 'INSERT' or new.published_version is distinct from old.published_version or not old.is_published) then
    new.published_at := now();
  end if;
  if tg_op = 'UPDATE' and new.published_version < old.published_version then
    new.published_version := old.published_version;
  end if;
  return new;
end $$;
create trigger trg_staff_app_stamp before insert or update on staff_app_profiles for each row execute function fn_staff_app_stamp();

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
    'card_templates','employee_cards','staff_app_profiles']
$$;

do $$
declare t text := 'staff_app_profiles';
begin
  execute format('create trigger trg_%1$s_sync before insert or update on %1$I for each row execute function fn_sync_row()', t);
  execute format('create trigger trg_%1$s_soft_delete before delete on %1$I for each row when (pg_trigger_depth() = 0) execute function fn_soft_delete()', t);
  execute format('create index idx_%1$s_sync on %1$I (sync_xid, id)', t);
  execute format('create trigger trg_%1$s_audit after insert or update on %1$I for each row execute function fn_audit_row()', t);
  execute format('alter table %I enable row level security', t);
  execute format('alter table %I force row level security', t);
  execute format('grant select, insert, update, delete on %I to authenticated', t);
  execute format('grant all on %I to service_role', t);
end $$;
create policy p_staff_app_read on staff_app_profiles for select to authenticated using (current_tier() is not null);
create policy p_staff_app_write on staff_app_profiles for all to authenticated
  using (has_perm('settings.manage')) with check (has_perm('settings.manage'));

-- ── What the staff app may call ─────────────────────────────────────────────

-- The published design, before sign-in. Nothing here is private.
create or replace function staff_app_config() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', p.id, 'version', p.published_version, 'app_name', p.app_name,
    'company_name', coalesce(nullif(p.company_name, ''), (select org_name from org_settings limit 1)),
    'tagline', p.tagline, 'logo_key', p.logo_key,
    'primary_color', p.primary_color, 'accent_color', p.accent_color, 'theme', p.theme,
    'layout', p.layout, 'corner_style', p.corner_style, 'welcome_text', p.welcome_text,
    'support_phone', p.support_phone, 'support_whatsapp', p.support_whatsapp, 'support_email', p.support_email,
    'services', to_jsonb(p.services), 'request_types', to_jsonb(p.request_types),
    'allow_photo', p.allow_photo, 'allow_rating', p.allow_rating,
    'ticket_categories', coalesce((
      select jsonb_agg(jsonb_build_object('code', l.code, 'label', l.label_ar) order by l.sort_order, l.label_ar)
        from lookups l
       where l.list_code = 'ticket_category' and l.is_active
         and (cardinality(p.ticket_categories) = 0 or l.code = any(p.ticket_categories))), '[]'::jsonb),
    'systems', coalesce((
      select jsonb_agg(jsonb_build_object('code', l.code, 'label', l.label_ar) order by l.sort_order)
        from lookups l where l.list_code = 'business_system' and l.is_active), '[]'::jsonb))
  from staff_app_profiles p
  where p.is_published and p.deleted_at is null
$$;

create or replace function staff_published() returns staff_app_profiles
language sql stable security definer set search_path = public as $$
  select * from staff_app_profiles where is_published and deleted_at is null
$$;

create or replace function staff_require(p_service text) returns employees
language plpgsql stable security definer set search_path = public as $$
declare e employees; p staff_app_profiles := staff_published();
begin
  select * into e from employees where id = current_employee_id();
  if e.id is null then raise exception 'not an employee account' using errcode = '42501'; end if;
  if p.id is null then raise exception 'the staff app is not published' using errcode = '42501'; end if;
  if p_service is not null and not (p_service = any(p.services)) then
    raise exception 'service % is turned off', p_service using errcode = '42501';
  end if;
  return e;
end $$;

-- The signed-in employee.
create or replace function staff_me() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', e.id, 'name', e.full_name_ar, 'code', e.emp_code, 'job_title', e.job_title,
                            'email', e.email, 'department', d.name_ar, 'site', s.name_ar)
    from employees e
    left join departments d on d.id = e.department_id
    left join sites s on s.id = e.site_id
   where e.id = current_employee_id()
$$;

create or replace function staff_submit_ticket(p_category text, p_title text, p_description text,
                                               p_photo_key text default null, p_asset_id uuid default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare e employees := staff_require('tickets'); p staff_app_profiles := staff_published(); t tickets;
begin
  if length(coalesce(trim(p_description), '')) < 3 then raise exception 'describe the problem' using errcode = '22023'; end if;
  if not exists (select 1 from lookups where list_code = 'ticket_category' and code = p_category and is_active)
     or (cardinality(p.ticket_categories) > 0 and not (p_category = any(p.ticket_categories))) then
    raise exception 'category % is not offered', p_category using errcode = '22023';
  end if;
  if p_photo_key is not null and (not p.allow_photo or p_photo_key not like 'staff-uploads/' || auth.uid() || '/%') then
    raise exception 'photo not allowed' using errcode = '42501';
  end if;
  if p_asset_id is not null and not exists (select 1 from assets where id = p_asset_id and assigned_employee_id = e.id) then
    raise exception 'not your device' using errcode = '42501';
  end if;
  insert into tickets (employee_id, site_id, asset_id, category, title, description, photo_object_key, source_channel)
  values (e.id, e.site_id, p_asset_id, p_category, nullif(trim(coalesce(p_title, '')), ''), trim(p_description), p_photo_key, 'staff_app')
  returning * into t;
  return jsonb_build_object('id', t.id, 'number', t.ticket_number);
end $$;

create or replace function staff_submit_request(p_type text, p_title text, p_details text,
                                                p_target_system text default null, p_quantity int default 1)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare e employees := staff_require('requests'); p staff_app_profiles := staff_published(); r it_requests;
begin
  if not (p_type = any(p.request_types)) then raise exception 'request type % is not offered', p_type using errcode = '22023'; end if;
  if length(coalesce(trim(p_title), '')) < 2 then raise exception 'title required' using errcode = '22023'; end if;
  insert into it_requests (employee_id, site_id, request_type, target_system, title, details, quantity, source_channel)
  values (e.id, e.site_id, p_type, p_target_system, trim(p_title), nullif(trim(coalesce(p_details, '')), ''),
          greatest(1, least(coalesce(p_quantity, 1), 50)), 'staff_app')
  returning * into r;
  return jsonb_build_object('id', r.id, 'number', r.request_number);
end $$;

-- The employee's tickets and requests, newest first.
create or replace function staff_my_items() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare e employees := staff_require(null);
begin
  return jsonb_build_object(
    'tickets', coalesce((select jsonb_agg(x order by x->>'created_at' desc) from (
        select jsonb_build_object('id', id, 'number', ticket_number, 'category', category, 'title', title,
                                  'description', description, 'status', status, 'created_at', created_at,
                                  'resolved_at', resolved_at, 'resolution_notes', resolution_notes,
                                  'rating', rating_stars) x
          from tickets where employee_id = e.id and deleted_at is null order by created_at desc limit 100) q), '[]'::jsonb),
    'requests', coalesce((select jsonb_agg(x order by x->>'created_at' desc) from (
        select jsonb_build_object('id', id, 'number', request_number, 'type', request_type, 'title', title,
                                  'status', status, 'created_at', created_at, 'decision_notes', decision_notes) x
          from it_requests where employee_id = e.id and deleted_at is null order by created_at desc limit 100) q), '[]'::jsonb));
end $$;

create or replace function staff_my_devices() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare e employees := staff_require('my_devices');
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'tag', a.asset_tag, 'category', coalesce(l.label_ar, a.category),
                                                       'brand', a.brand, 'model', a.model) order by a.category)
                     from assets a left join lookups l on l.list_code = 'asset_category' and l.code = a.category
                    where a.assigned_employee_id = e.id and a.deleted_at is null), '[]'::jsonb);
end $$;

create or replace function staff_rate_ticket(p_ticket uuid, p_stars int, p_comment text default null) returns void
language plpgsql security definer set search_path = public as $$
declare e employees := staff_require(null);
begin
  if not (staff_published()).allow_rating then raise exception 'rating is turned off' using errcode = '42501'; end if;
  if p_stars not between 1 and 5 then raise exception 'stars 1..5' using errcode = '22023'; end if;
  update tickets set rating_stars = p_stars, rating_comment = nullif(trim(coalesce(p_comment, '')), '')
   where id = p_ticket and employee_id = e.id and status in ('resolved','closed');
  if not found then raise exception 'only your resolved tickets can be rated' using errcode = '42501'; end if;
end $$;

revoke all on function staff_app_config(), staff_published(), staff_require(text), staff_me(),
  staff_submit_ticket(text, text, text, text, uuid), staff_submit_request(text, text, text, text, int),
  staff_my_items(), staff_my_devices(), staff_rate_ticket(uuid, int, text) from public;
grant execute on function staff_app_config() to anon, authenticated;
grant execute on function staff_me(), staff_submit_ticket(text, text, text, text, uuid), staff_submit_request(text, text, text, text, int),
  staff_my_items(), staff_my_devices(), staff_rate_ticket(uuid, int, text) to authenticated;

-- Files: the logo is public (shown before sign-in); employees upload ticket
-- photos only under their own folder; IT reads them with tickets.read.
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    execute $p$create policy itms_staff_app_logo_read on storage.objects for select to anon, authenticated
             using (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'staff-app')$p$;
    execute $p$create policy itms_staff_app_logo_write on storage.objects for insert to authenticated
             with check (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'staff-app' and public.has_perm('settings.manage'))$p$;
    execute $p$create policy itms_staff_uploads_write on storage.objects for insert to authenticated
             with check (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'staff-uploads'
                         and split_part(name, '/', 2) = auth.uid()::text and public.current_employee_id() is not null)$p$;
    execute $p$create policy itms_staff_uploads_read on storage.objects for select to authenticated
             using (bucket_id = 'signed-forms' and split_part(name, '/', 1) = 'staff-uploads'
                    and (split_part(name, '/', 2) = auth.uid()::text or public.has_perm('tickets.read')))$p$;
  end if;
end $$;
