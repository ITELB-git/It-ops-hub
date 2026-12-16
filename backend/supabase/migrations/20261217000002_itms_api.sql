-- =============================================================================
-- ITMS — client API: grants, sync push, storage buckets.
-- The app talks to the database only through:
--   * PostgREST reads of tables/views (RLS applies)
--   * RPCs: sync_pull, sync_push, my_profile, my_permissions, audit_write,
--           import_rollback
--   * Edge Functions: vault (encrypt / reveal passwords), invite-user
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1. Grants: nothing for anonymous users; RLS decides for signed-in users.
-- ---------------------------------------------------------------------------
do $$ begin create role anon; exception when duplicate_object then null; end $$;
do $$ begin create role service_role bypassrls; exception when duplicate_object then null; end $$;

revoke all on all tables    in schema public from anon;
revoke all on all sequences in schema public from anon;
revoke all on all functions in schema public from anon, public;

grant usage on schema public to authenticated, service_role;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage on all sequences in schema public to authenticated;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;

-- Never directly reachable by apps.
revoke all on vault_secrets from authenticated;
revoke insert, update, delete, truncate on audit_logs from authenticated;
revoke insert, update, delete on roles, permissions, kpi_snapshots, uptime_logs from authenticated;

-- Functions the apps may call.
grant execute on function sync_pull(text, xid8, uuid, int)        to authenticated;
grant execute on function my_permissions()                         to authenticated;
grant execute on function audit_write(text, text, text, jsonb)     to authenticated;
grant execute on function import_rollback(uuid)                    to authenticated;
grant execute on function vault_authorize_reveal(uuid)             to authenticated;
-- Used inside RLS policies, so the caller needs EXECUTE.
grant execute on function has_perm(text, uuid), current_it_user(), current_employee_id(), current_tier(),
                          email_domain_allowed(text), ticket_sla_breached(tickets), synced_tables() to authenticated;
-- Service role only (Edge Functions).
grant execute on all functions in schema public to service_role;

-- ---------------------------------------------------------------------------
-- 2. Who am I (one call after sign-in).
-- ---------------------------------------------------------------------------
create or replace function my_profile() returns jsonb
language sql stable security definer set search_path = public as $$
  select case
    when u.id is not null then jsonb_build_object(
      'kind', 'it_user', 'id', u.id, 'full_name', u.full_name, 'email', u.email,
      'role', r.code, 'tier', r.tier_level, 'allowed_site_ids', to_jsonb(u.allowed_site_ids),
      'permissions', (select coalesce(jsonb_agg(action_code), '[]'::jsonb) from my_permissions()))
    when e.id is not null then jsonb_build_object('kind', 'employee', 'id', e.id, 'full_name', e.full_name_ar, 'email', e.email)
    else null end
  from (select 1) one
  left join it_users u on u.auth_subject_id = auth.uid() and u.is_active and u.deleted_at is null
  left join roles r on r.id = u.role_id
  left join employees e on e.auth_subject_id = auth.uid() and e.deleted_at is null and u.id is null
$$;
grant execute on function my_profile() to authenticated;

-- ---------------------------------------------------------------------------
-- 3. sync_push: upload rows edited offline, one result per row.
--    {id, status: ok|conflict|error, row?, message?}
--    * new id      -> INSERT (RLS insert policy)
--    * existing id -> UPDATE of the columns sent; must carry the row_version
--                     the client edited, else "conflict" + current server row
--    * a row with deleted_at set is a soft delete (needs <module>.delete)
--    Each row runs in its own sub-transaction: one bad row never blocks others.
-- ---------------------------------------------------------------------------
create or replace function sync_push(p_table text, p_rows jsonb)
returns jsonb language plpgsql volatile security invoker set search_path = public as $$
declare
  r jsonb; cols text[]; col_list text; out jsonb := '[]'::jsonb; res jsonb; current jsonb;
  writable text[];
begin
  if not (p_table = any(synced_tables())) or p_table in ('vault_secrets', 'it_users') then
    raise exception 'table % is not writable through sync', p_table;
  end if;
  -- Columns a client may write: real (non-generated) columns minus server-managed ones.
  select array_agg(attname::text) into writable
    from pg_attribute
   where attrelid = p_table::regclass and attnum > 0 and not attisdropped and attgenerated = ''
     and attname not in ('sync_xid', 'updated_at', 'row_version');

  for r in select * from jsonb_array_elements(p_rows) loop
    begin
      select array_agg(k) into cols
        from jsonb_object_keys(r) k
       where k = any(writable) and k <> 'id'
         -- numbers assigned by the server are never overwritten with NULL
         and not (k in ('ticket_number', 'doc_number', 'sla_due_at', 'sla_policy_id') and r->k = 'null'::jsonb);
      if cols is null then cols := array[]::text[]; end if;

      execute format('select to_jsonb(t) from %I t where id = ($1->>''id'')::uuid', p_table) into current using r;
      if current is null then
        col_list := array_to_string(array(select quote_ident(c) from unnest(cols || array['id']) c), ', ');
        execute format('insert into %I (%s) select %s from jsonb_populate_record(null::%I, $1) returning to_jsonb(%I)',
                       p_table, col_list, col_list, p_table, p_table)
          into res using r;
      else
        if not r ? 'row_version' then
          raise exception 'row_version is required to update % %', p_table, r->>'id' using errcode = '40001';
        end if;
        col_list := array_to_string(array(select quote_ident(c) from unnest(cols) c), ', ');
        execute format('update %I t set (%s, row_version) = (select %s, ($1->>''row_version'')::int from jsonb_populate_record(null::%I, $1) x)
                         where id = ($1->>''id'')::uuid returning to_jsonb(t)',
                       p_table, col_list, array_to_string(array(select 'x.' || quote_ident(c) from unnest(cols) c), ', '), p_table)
          into res using r;
        if res is null then
          raise exception 'not allowed to change % %', p_table, r->>'id' using errcode = '42501';
        end if;
      end if;
      out := out || jsonb_build_object('id', r->>'id', 'status', 'ok', 'row', res - 'sync_xid');
    exception
      when serialization_failure then
        execute format('select to_jsonb(t) - ''sync_xid'' from %I t where id = ($1->>''id'')::uuid', p_table) into current using r;
        out := out || jsonb_build_object('id', r->>'id', 'status', 'conflict', 'row', current, 'message', sqlerrm);
      when others then
        out := out || jsonb_build_object('id', r->>'id', 'status', 'error', 'message', sqlerrm, 'code', sqlstate);
    end;
  end loop;
  return out;
end $$;
grant execute on function sync_push(text, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Storage (Supabase): private buckets, path = <bucket>/<table>/<row id>/<file>
-- ---------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage')
     and exists (select 1 from pg_class where relname = 'buckets' and relnamespace = 'storage'::regnamespace) then
    insert into storage.buckets (id, name, public) values
      ('signed-forms', 'signed-forms', false),
      ('attachments',  'attachments',  false),
      ('imports',      'imports',      false)
    on conflict do nothing;

    execute $p$create policy itms_signed_forms_read on storage.objects for select to authenticated
             using (bucket_id = 'signed-forms' and public.has_perm('custody.read'))$p$;
    execute $p$create policy itms_signed_forms_write on storage.objects for insert to authenticated
             with check (bucket_id = 'signed-forms' and public.has_perm('custody.write'))$p$;
    execute $p$create policy itms_attachments_read on storage.objects for select to authenticated
             using (bucket_id = 'attachments' and (public.has_perm('tickets.read') or owner = auth.uid()))$p$;
    execute $p$create policy itms_attachments_write on storage.objects for insert to authenticated
             with check (bucket_id = 'attachments')$p$;
    execute $p$create policy itms_imports_rw on storage.objects for all to authenticated
             using (bucket_id = 'imports' and public.has_perm('import.write'))
             with check (bucket_id = 'imports' and public.has_perm('import.write'))$p$;
  end if;
end $$;
