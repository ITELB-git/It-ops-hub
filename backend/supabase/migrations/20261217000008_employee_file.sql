-- ITMS: the full employee file.
--
-- employees.company_code     : company of the group the employee works for
--                              (lookup 'company', edited in Settings).
-- employees.work_phone       : line the company gave the employee (when it is
--                              not a SIM recorded in sim_cards).
-- employees.personal_phone   : the employee's own phone.
-- employee_accounts          : e-mail and system user names (Odoo, SAP...):
--                              system_code (lookup business_system, or 'email'),
--                              since when (provisioned_at), who created it.
--                              The password is in vault_secrets
--                              (target 'employee', label 'account:<id>'),
--                              revealed to the manager and its creator.

alter table lookups drop constraint if exists lookups_list_code_check;
alter table lookups add constraint lookups_list_code_check check (list_code in (
  'sim_provider', 'ticket_category', 'license_category',
  'asset_category', 'vendor_type', 'accessory_type',
  'system_category', 'budget_category', 'incident_category', 'business_system', 'company'));

alter table employees add column if not exists company_code text;
alter table employees add column if not exists work_phone text;
alter table employees add column if not exists personal_phone text;

alter table employee_accounts alter column system_id drop not null;
alter table employee_accounts add column if not exists system_code text;
alter table employee_accounts add column if not exists notes text;
alter table employee_accounts add column if not exists created_by_it_id uuid references it_users(id) on delete set null;
alter table employee_accounts add constraint ck_employee_accounts_system check (system_id is not null or system_code is not null);
create index if not exists idx_employee_accounts_employee on employee_accounts (employee_id) where deleted_at is null;

create or replace function fn_account_stamp_creator() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if tg_op = 'INSERT' then
    if me.id is not null then new.created_by_it_id := me.id; end if;
  else
    new.created_by_it_id := old.created_by_it_id;
  end if;
  return new;
end $$;
create trigger trg_employee_accounts_stamp before insert or update on employee_accounts
  for each row execute function fn_account_stamp_creator();

-- Account passwords: the manager, or the IT member who created the account.
create or replace function vault_authorize_reveal(p_secret uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare ok boolean; s vault_secrets; me it_users := current_it_user(); creator uuid;
begin
  select * into s from vault_secrets where id = p_secret and deleted_at is null;
  if s.target_type = 'asset' then
    select created_by_it_id into creator from assets where id = s.target_id;
  elsif s.target_type = 'employee' and s.label like 'account:%' then
    select created_by_it_id into creator from employee_accounts
     where id::text = substr(s.label, 9) and employee_id = s.target_id;
  end if;
  ok := coalesce(s.id is not null and me.id is not null and (
          (has_perm('vault.reveal') and coalesce(current_tier(), 0) >= s.min_role_tier)
       or (has_perm('assets.read') and (s.created_by_it_id = me.id or creator = me.id))), false);
  perform audit_write(case when ok then 'VAULT_REVEAL' else 'VAULT_REVEAL_DENIED' end,
                      'vault_secrets', p_secret::text, jsonb_build_object('label', s.label));
  return ok;
end $$;
