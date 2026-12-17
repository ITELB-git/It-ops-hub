-- ITMS: the IT department's strategy.
--
-- strategies          : a strategy for one branch (site), one department, the
--                       whole IT department or the whole company (one company
--                       of the group, company_code), with its period.
-- strategy_goals      : its plans: what, by when (start/due), planned now or a
--                       future direction (horizon). kind says how the app
--                       measures progress:
--                         device_upgrade  : devices upgraded (asset_events 'upgraded')
--                         device_purchase : new devices registered / received
--                         device_transfer : devices handed over / transferred / moved
--                         training        : lessons completed by the employees in scope
--                         manual          : progress entered by hand
--                       criteria narrows it: {"department_id", "site_id", "device_type"}.
-- strategy_progress   : the progress log. The app links matching changes to
--                       the goal automatically (source 'auto', one row per
--                       goal and source record) and the manager can add
--                       manual entries.
-- training_lessons    : the technical lessons employees must be taught
--                       (basic lessons first), optionally per department.
-- employee_training   : which employee completed which lesson, when, taught
--                       by whom.
--
-- Strategies, goals and progress use the 'strategy' permissions: the IT
-- manager only by default (the dashboard chart is the manager's).
-- Lessons are readable by everyone who reads employees (they teach them);
-- completions are recorded with employees.write.

create table strategies (
  id             uuid primary key default gen_random_uuid(),
  title          text not null,
  description    text,
  scope          text not null default 'it_department'
                   check (scope in ('company','it_department','site','department')),
  site_id        uuid references sites(id) on delete set null,
  department_id  uuid references departments(id) on delete set null,
  company_code   text,
  period_start   date,
  period_end     date,
  status         text not null default 'active' check (status in ('draft','active','completed','archived')),
  created_by_it_id uuid references it_users(id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz,
  row_version    int not null default 1,
  sync_xid       xid8 not null default pg_current_xact_id(),
  constraint ck_strategies_scope check (
        (scope <> 'site' or site_id is not null)
    and (scope <> 'department' or department_id is not null)),
  constraint ck_strategies_period check (period_end is null or period_start is null or period_end >= period_start)
);

create table strategy_goals (
  id             uuid primary key default gen_random_uuid(),
  strategy_id    uuid not null references strategies(id) on delete cascade,
  title          text not null,
  description    text,
  horizon        text not null default 'plan' check (horizon in ('plan','future')),
  kind           text not null default 'manual'
                   check (kind in ('device_upgrade','device_purchase','device_transfer','training','manual')),
  criteria       jsonb not null default '{}'::jsonb,
  target_count   int check (target_count is null or target_count > 0),
  start_date     date,
  due_date       date,
  status         text not null default 'planned' check (status in ('planned','in_progress','done','cancelled')),
  sort_order     int not null default 0,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz,
  row_version    int not null default 1,
  sync_xid       xid8 not null default pg_current_xact_id(),
  constraint ck_goals_dates check (due_date is null or start_date is null or due_date >= start_date)
);
create index idx_strategy_goals_strategy on strategy_goals (strategy_id) where deleted_at is null;

create table strategy_progress (
  id             uuid primary key default gen_random_uuid(),
  goal_id        uuid not null references strategy_goals(id) on delete cascade,
  source         text not null default 'manual' check (source in ('auto','manual')),
  source_table   text check (source_table in ('asset_events','employee_training','purchases')),
  source_id      uuid,
  summary        text not null,
  amount         int not null default 1 check (amount > 0),
  occurred_at    timestamptz not null default now(),
  by_it_id       uuid references it_users(id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz,
  row_version    int not null default 1,
  sync_xid       xid8 not null default pg_current_xact_id(),
  constraint ck_progress_source check (source = 'manual' or (source_table is not null and source_id is not null))
);
-- One automatic link per goal and source record, whichever device made it.
create unique index uq_strategy_progress_link on strategy_progress (goal_id, source_table, source_id)
  where source = 'auto' and deleted_at is null;
create index idx_strategy_progress_goal on strategy_progress (goal_id, occurred_at desc) where deleted_at is null;

create table training_lessons (
  id             uuid primary key default gen_random_uuid(),
  strategy_id    uuid references strategies(id) on delete set null,
  title          text not null,
  content        text,
  level          text not null default 'basic' check (level in ('basic','intermediate','advanced')),
  required       boolean not null default true,
  department_id  uuid references departments(id) on delete set null,   -- null: every employee
  duration_minutes int check (duration_minutes is null or duration_minutes > 0),
  sort_order     int not null default 0,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz,
  row_version    int not null default 1,
  sync_xid       xid8 not null default pg_current_xact_id()
);

create table employee_training (
  id             uuid primary key default gen_random_uuid(),
  employee_id    uuid not null references employees(id) on delete cascade,
  lesson_id      uuid not null references training_lessons(id) on delete cascade,
  completed_at   timestamptz not null default now(),
  trainer_it_id  uuid references it_users(id) on delete set null,
  result         text check (result in ('passed','needs_review')),
  notes          text,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz,
  row_version    int not null default 1,
  sync_xid       xid8 not null default pg_current_xact_id()
);
create unique index uq_employee_training on employee_training (employee_id, lesson_id) where deleted_at is null;

-- Who created / recorded it is stamped by the server and never changed.
create or replace function fn_strategy_stamp() returns trigger
language plpgsql security definer set search_path = public as $$
declare me it_users := current_it_user();
begin
  if tg_table_name = 'strategies' then
    if tg_op = 'INSERT' then new.created_by_it_id := me.id; else new.created_by_it_id := old.created_by_it_id; end if;
  elsif tg_table_name = 'strategy_progress' then
    if tg_op = 'INSERT' then new.by_it_id := me.id;
    else  -- the log is append-only (it can only be withdrawn with strategy.delete)
      new.goal_id := old.goal_id; new.source := old.source; new.source_table := old.source_table;
      new.source_id := old.source_id; new.amount := old.amount; new.occurred_at := old.occurred_at;
      new.by_it_id := old.by_it_id; new.summary := old.summary;
    end if;
  elsif tg_table_name = 'employee_training' then
    if tg_op = 'INSERT' then new.trainer_it_id := coalesce(me.id, new.trainer_it_id);
    else new.trainer_it_id := old.trainer_it_id; end if;
  end if;
  return new;
end $$;
create trigger trg_strategies_stamp before insert or update on strategies for each row execute function fn_strategy_stamp();
create trigger trg_strategy_progress_stamp before insert or update on strategy_progress for each row execute function fn_strategy_stamp();
create trigger trg_employee_training_stamp before insert or update on employee_training for each row execute function fn_strategy_stamp();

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
    'strategies','strategy_goals','strategy_progress','training_lessons','employee_training']
$$;

do $$
declare t text;
begin
  foreach t in array array['strategies','strategy_goals','strategy_progress','training_lessons','employee_training'] loop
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

select apply_it_policies('strategies',        'strategy',  false);
select apply_it_policies('strategy_goals',    'strategy',  false);
select apply_it_policies('strategy_progress', 'strategy',  false);
select apply_it_policies('employee_training', 'employees', false);
create policy p_training_lessons_read on training_lessons for select to authenticated
  using (has_perm('employees.read') or has_perm('strategy.read'));
create policy p_training_lessons_ins on training_lessons for insert to authenticated
  with check (has_perm('strategy.write'));
create policy p_training_lessons_upd on training_lessons for update to authenticated
  using (has_perm('strategy.write'))
  with check (has_perm('strategy.write') and (deleted_at is null or has_perm('strategy.delete')));
create policy p_training_lessons_del on training_lessons for delete to authenticated
  using (has_perm('strategy.delete'));

update permissions set description_ar = case action_code
    when 'strategy.read'   then 'عرض الاستراتيجية والخطط والميزانية'
    when 'strategy.write'  then 'وضع الاستراتيجية والخطط والدروس'
    when 'strategy.delete' then 'حذف الاستراتيجية والخطط'
  end
 where action_code in ('strategy.read','strategy.write','strategy.delete');
