-- ITMS: safety rules for managing the IT team from the app.
--
-- RLS already limits changes to people holding users.manage. These triggers
-- add the rules RLS cannot express:
--   * nobody changes their own role, branches, active flag or deletes themselves;
--   * nobody gives a role above their own, or edits someone ranked above them;
--   * nobody grants a permission they do not hold themselves;
--   * the organization always keeps at least one active IT manager.
-- Calls without a signed-in user (SQL editor, service role) are not limited,
-- except for the last-manager rule.

create or replace function fn_it_users_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  me     it_users := current_it_user();
  my_tier smallint := current_tier();
  old_tier smallint;
  new_tier smallint;
begin
  if auth.uid() is not null and me.id is not null then
    if tg_op = 'UPDATE' and old.id = me.id and (
         new.role_id is distinct from old.role_id
      or new.is_active is distinct from old.is_active
      or new.allowed_site_ids is distinct from old.allowed_site_ids
      or new.deleted_at is distinct from old.deleted_at) then
      raise exception 'you cannot change your own role, branches or account status';
    end if;
    if tg_op = 'UPDATE' then
      select tier_level into old_tier from roles where id = old.role_id;
      if old_tier > my_tier then raise exception 'you cannot edit a user ranked above you'; end if;
    end if;
    select tier_level into new_tier from roles where id = new.role_id;
    if new_tier > my_tier then raise exception 'you cannot give a role above your own'; end if;
  end if;
  return new;
end $$;

create trigger trg_it_users_guard before insert or update on it_users
  for each row execute function fn_it_users_guard();

-- Runs after the change so it sees the final state of the table.
create or replace function fn_keep_one_manager() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from it_users u join roles r on r.id = u.role_id
                  where r.code = 'it_manager' and u.is_active and u.deleted_at is null)
     and exists (select 1 from it_users) then
    raise exception 'at least one active IT manager must remain';
  end if;
  return null;
end $$;

create trigger trg_it_users_keep_manager after update or delete on it_users
  for each row execute function fn_keep_one_manager();

create or replace function fn_user_perm_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  target_tier smallint;
  code text;
  r it_user_permissions := case when tg_op = 'DELETE' then old else new end;
begin
  if auth.uid() is null then return r; end if;
  select ro.tier_level into target_tier from it_users u join roles ro on ro.id = u.role_id where u.id = r.it_user_id;
  if target_tier > coalesce(current_tier(), 0) then
    raise exception 'you cannot change permissions of a user ranked above you';
  end if;
  if tg_op <> 'DELETE' and new.effect = 'grant' then
    select action_code into code from permissions where id = new.permission_id;
    if not has_perm(code) then raise exception 'you cannot grant a permission you do not hold (%)', code; end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  new.set_by_it_id := (current_it_user()).id;
  new.set_at := now();
  return new;
end $$;

create trigger trg_user_perm_guard before insert or update or delete on it_user_permissions
  for each row execute function fn_user_perm_guard();

-- Team list for the manager's screen: each person with role, state and
-- personal overrides in one call (RLS still applies to the tables read).
create or replace function team_list() returns jsonb
language sql stable security invoker set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', u.id, 'full_name', u.full_name, 'email', u.email, 'role', r.code,
           'allowed_site_ids', u.allowed_site_ids, 'is_active', u.is_active,
           'accepted', u.auth_subject_id is not null, 'last_login_at', u.last_login_at,
           'row_version', u.row_version,
           'overrides', (select coalesce(jsonb_object_agg(p.action_code, o.effect = 'grant'), '{}'::jsonb)
                           from it_user_permissions o join permissions p on p.id = o.permission_id
                          where o.it_user_id = u.id))
         order by r.tier_level desc, u.full_name), '[]'::jsonb)
    from it_users u join roles r on r.id = u.role_id
   where u.deleted_at is null
$$;

grant execute on function team_list() to authenticated;
