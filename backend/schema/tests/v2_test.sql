\set ON_ERROR_STOP 0
\pset tuples_only on
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage on all sequences in schema public to authenticated;
revoke all on audit_logs from authenticated; grant select on audit_logs to authenticated;
revoke all on vault_secrets from authenticated;

insert into sites (id, code, name_ar) values ('a0000000-0000-0000-0000-00000000000a','A','فرع أ'),('b0000000-0000-0000-0000-00000000000b','B','فرع ب');
insert into lookups values ('sim_provider','op1','مشغل 1',null,1,true);
\echo '== 0 account e-mail outside company domain (expect ERROR)'
insert into it_users (email, role_id, username, full_name) values ('a@gmail.com',(select id from roles where code='it_manager'),'x','x');
update org_settings set allowed_email_domains = '{example.org}';
insert into it_users (auth_subject_id, role_id, username, full_name, allowed_site_ids, email) values
 ('11111111-1111-1111-1111-111111111111',(select id from roles where code='it_manager'),'mgr','المدير',null,'mgr@example.org'),
 ('22222222-2222-2222-2222-222222222222',(select id from roles where code='it_specialist'),'spec','الأخصائي',array['a0000000-0000-0000-0000-00000000000a'::uuid],'spec@example.org'),
 ('33333333-3333-3333-3333-333333333333',(select id from roles where code='it_help_desk'),'desk','الدعم',null,'desk@example.org');
insert into employees (id, full_name_ar, site_id, auth_subject_id, whatsapp_e164, email) values
 ('e0000000-0000-0000-0000-000000000001','موظف 1','a0000000-0000-0000-0000-00000000000a','44444444-4444-4444-4444-444444444444','+10000000001','emp1@example.org'),
 ('e0000000-0000-0000-0000-000000000002','موظف 2','b0000000-0000-0000-0000-00000000000b',null,null,null);
insert into assets (asset_tag, category, site_id) values ('T-A','laptop','a0000000-0000-0000-0000-00000000000a'),('T-B','laptop','b0000000-0000-0000-0000-00000000000b');
insert into tickets (employee_id, category, site_id, source_channel) values ('e0000000-0000-0000-0000-000000000001','printer','a0000000-0000-0000-0000-00000000000a','it_app'),('e0000000-0000-0000-0000-000000000002','network','b0000000-0000-0000-0000-00000000000b','it_app');
insert into vault_secrets (target_type,label,ciphertext,nonce,auth_tag,key_id) values ('general','x','\x00',decode(repeat('00',12),'hex'),decode(repeat('00',16),'hex'),'k1');

\echo '== 1 lookup FK rejects unknown SIM provider (expect ERROR)'
insert into sim_cards (provider) values ('zain');
\echo '== 2 asset assigned without employee (expect ERROR)'
insert into assets (category, status) values ('laptop','assigned');
\echo '== 3 ticket number + SLA assigned by server'
select ticket_number, sla_due_at is not null from tickets order by ticket_number;

set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
\echo '== 4 specialist (site A only) sees assets:'
select asset_tag from assets;
\echo '== 5 specialist sees vault meta (labels only) / table (expect ERROR):'
select label from vault_secrets_meta;
select * from vault_secrets;
\echo '== 6 specialist cannot delete (0 rows / no effect):'
delete from assets where asset_tag='T-A';
reset role; select 'deleted_at after spec delete: '||coalesce(deleted_at::text,'null') from assets where asset_tag='T-A'; set role authenticated;

select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
\echo '== 7 manager sees assets:'
select asset_tag from assets order by 1;
\echo '== 8 optimistic lock: stale version (expect sync_conflict ERROR), then correct version'
update assets set notes='x', row_version = 99 where asset_tag='T-A';
update assets set notes='x' where asset_tag='T-A' returning row_version;
\echo '== 9 manager delete becomes soft delete:'
delete from assets where asset_tag='T-B';
select asset_tag, deleted_at is not null from assets where asset_tag='T-B';
\echo '== 10 vault reveal: manager allowed'
select vault_authorize_reveal(id) from vault_secrets_meta;

select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
\echo '== 11 help desk reveal (expect f; no meta rows means id lookup via reset)'
reset role; select id as vid from vault_secrets \gset
set role authenticated;
select vault_authorize_reveal(:'vid');
\echo '== 12 help desk cannot write assets (expect ERROR)'
insert into assets (category, site_id) values ('laptop','a0000000-0000-0000-0000-00000000000a');
\echo '== 13 nobody can write audit directly (expect ERROR x3)'
insert into audit_logs (actor_label, action) values ('x','FAKE');
reset role;
update audit_logs set action='X';
truncate audit_logs;
select '   audit actions: '||string_agg(action, ', ' order by id) from audit_logs where action like 'VAULT%' or action like 'ASSETS_DELETE';

\echo '== 14 staff app: sees own tickets only, creates one, cannot change status, can rate'
set role authenticated;
select set_config('request.jwt.claim.sub','44444444-4444-4444-4444-444444444444',false);
select count(*) as own_tickets from tickets;
insert into tickets (employee_id, category, source_channel, description) values ('e0000000-0000-0000-0000-000000000001','hardware','staff_app','الشاشة لا تعمل') returning ticket_number;
insert into tickets (employee_id, category, source_channel) values ('e0000000-0000-0000-0000-000000000002','hardware','staff_app');
reset role; update tickets set status='resolved' where description='الشاشة لا تعمل'; set role authenticated;
select set_config('request.jwt.claim.sub','44444444-4444-4444-4444-444444444444',false);
update tickets set status='closed' where description='الشاشة لا تعمل';
update tickets set rating_stars=5 where description='الشاشة لا تعمل' returning rating_stars;
select count(*) as visible_assets from assets;
reset role;

\echo '== 15 WhatsApp: unknown sender ticket pending identity; duplicate message id rejected'
insert into tickets (reporter_phone, intake_status, category, source_channel) values ('+19999999999','pending_identity','other','whatsapp_bot');
insert into inbound_messages (provider_message_id, from_e164, msg_type) values ('wamid.1','+19999999999','text');
insert into inbound_messages (provider_message_id, from_e164, msg_type) values ('wamid.1','+19999999999','text');
\echo '== 16 sync pull: paging + cursor'
select jsonb_array_length(r->'rows'), r->>'has_more' from (select sync_pull('sites','0'::xid8,null,1) r) x;
select (sync_pull('sites','0'::xid8)->>'next_since') as cur \gset
select jsonb_array_length(sync_pull('sites', :'cur'::xid8)->'rows') as rows_after_cursor;
update sites set name_ar='فرع أ٢' where code='A';
select jsonb_array_length(sync_pull('sites', :'cur'::xid8)->'rows') as rows_after_edit;
select sync_pull('vault_secrets','0'::xid8);
\echo '== 17 import + rollback (edited row is kept)'
insert into import_batches (id, entity, file_name, status) values ('f0000000-0000-0000-0000-000000000001','employees','emp.xlsx','committed');
insert into employees (full_name_ar, import_batch_id) values ('مستورد 1','f0000000-0000-0000-0000-000000000001'),('مستورد 2','f0000000-0000-0000-0000-000000000001');
update employees set notes='edited' where full_name_ar='مستورد 2';
select import_rollback('f0000000-0000-0000-0000-000000000001') as rolled_back;
select full_name_ar, deleted_at is not null from employees where import_batch_id is not null order by 1;
\echo '== 18 clearance doc: number, approval needs signature+verify, locked after approve'
insert into clearance_docs (employee_id, doc_type) values ('e0000000-0000-0000-0000-000000000001','handover') returning doc_number;
update clearance_docs set status='approved', signed_file_key='k', signed_file_sha256=repeat('a',64);
update clearance_docs set status='uploaded', signed_file_key='k', signed_file_sha256=repeat('a',64);
update clearance_docs set status='approved', signature_detected=true, verified_at=now(), approved_at=now() returning status;
update clearance_docs set missing_items_notes='x';
\echo '== 19 licence computed status'
insert into licenses_contracts (title, category, expiry_date) values ('L1','software', current_date+10),('L2','software', current_date-1);
select title, computed_status from v_licenses order by 1;
select * from v_dashboard;

\echo '== 20 invitation links new auth user by company e-mail'
insert into it_users (role_id, username, full_name, email) values ((select id from roles where code='it_help_desk'),'new','جديد','new@example.org');
select link_account_by_email('55555555-5555-5555-5555-555555555555','new@example.org');
\echo '== 21 manager gives help desk "assets.write" personally; desk then can add asset; specialist loses sims.write'
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
insert into it_user_permissions (it_user_id, permission_id, effect) select u.id, p.id, 'grant' from it_users u, permissions p where u.username='desk' and p.action_code='assets.write';
insert into it_user_permissions (it_user_id, permission_id, effect) select u.id, p.id, 'revoke' from it_users u, permissions p where u.username='spec' and p.action_code='sims.write';
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
insert into assets (category, site_id) values ('laptop','a0000000-0000-0000-0000-00000000000a') returning 'desk inserted asset';
select count(*) as desk_perms from my_permissions();
\echo '   desk tries to grant himself (expect ERROR)'
insert into it_user_permissions (it_user_id, permission_id, effect) select u.id, p.id, 'grant' from it_users u, permissions p where u.username='desk' and p.action_code='vault.reveal';
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
select has_perm('sims.write','a0000000-0000-0000-0000-00000000000a') as spec_sims_write, has_perm('assets.write','a0000000-0000-0000-0000-00000000000a') as spec_assets_write;
reset role;
select action from audit_logs where action like 'USER_PERMISSION%';

\echo '== 22 sync_push: insert, update, conflict, soft delete, forbidden, server numbers kept'
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
select jsonb_path_query(sync_push('sites', '[{"id":"c0000000-0000-0000-0000-00000000000c","code":"C","name_ar":"فرع ج"}]'), '$[*].status');
select jsonb_path_query(sync_push('sites', '[{"id":"c0000000-0000-0000-0000-00000000000c","name_ar":"فرع ج ٢","row_version":1}]'), '$[*] ? (@.status=="ok").row.row_version');
select jsonb_path_query(sync_push('sites', '[{"id":"c0000000-0000-0000-0000-00000000000c","name_ar":"قديم","row_version":1}]'), '$[*].status');
select jsonb_path_query(sync_push('tickets', '[{"id":"d0000000-0000-0000-0000-00000000000d","category":"printer","employee_id":"e0000000-0000-0000-0000-000000000001","site_id":"a0000000-0000-0000-0000-00000000000a"}]'), '$[*].row.ticket_number');
select jsonb_path_query(sync_push('tickets', '[{"id":"d0000000-0000-0000-0000-00000000000d","ticket_number":null,"status":"in_progress","row_version":1}]'), '$[*].row ? (@.ticket_number > 0).status');
select jsonb_path_query(sync_push('sites', '[{"id":"c0000000-0000-0000-0000-00000000000c","deleted_at":"2026-12-17T00:00:00Z","row_version":2}]'), '$[*].row.deleted_at != null');
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
\echo '   help desk (granted assets.write in 21) adds an asset (ok), cannot delete it (error), adds a ticket (ok):'
select jsonb_path_query(sync_push('assets', '[{"id":"a1000000-0000-0000-0000-000000000001","category":"laptop","site_id":"a0000000-0000-0000-0000-00000000000a"}]'), '$[*].status');
select jsonb_path_query(sync_push('assets', '[{"id":"a1000000-0000-0000-0000-000000000001","deleted_at":"2026-12-17T00:00:00Z","row_version":1}]'), '$[*].status');
select jsonb_path_query(sync_push('tickets', '[{"id":"d0000000-0000-0000-0000-00000000000e","category":"network","site_id":"a0000000-0000-0000-0000-00000000000a","employee_id":"e0000000-0000-0000-0000-000000000001"}]'), '$[*].status');
select sync_push('vault_secrets', '[]');
select my_profile()->>'role', jsonb_array_length(my_profile()->'permissions') > 0;
reset role;

\echo '== 23 team guards'
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
select jsonb_array_length(team_list()) as team_size, team_list()->0->>'role' as first_role;
select (select x->'overrides' from jsonb_array_elements(team_list()) x where x->>'email'='desk@example.org') as desk_overrides;
\echo '   manager demotes himself (expect ERROR)'
update it_users set role_id = (select id from roles where code='it_help_desk') where username='mgr';
\echo '   manager deactivates help desk (ok), then re-activates'
update it_users set is_active = false where username='desk' returning username, is_active;
update it_users set is_active = true where username='desk' returning username, is_active;
\echo '   manager gives the specialist users.manage'
insert into it_user_permissions (it_user_id, permission_id, effect) select u.id, p.id, 'grant' from it_users u, permissions p where u.username='spec' and p.action_code='users.manage';
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
\echo '   specialist promotes help desk to manager (expect ERROR)'
update it_users set role_id = (select id from roles where code='it_manager') where username='desk';
\echo '   specialist edits the manager (expect ERROR)'
update it_users set full_name = 'x' where username='mgr';
\echo '   specialist grants vault.reveal he does not hold (expect ERROR)'
insert into it_user_permissions (it_user_id, permission_id, effect) select u.id, p.id, 'grant' from it_users u, permissions p where u.username='desk' and p.action_code='vault.reveal';
\echo '   specialist grants tickets.delete? he does not hold it (expect ERROR); grants export.run he holds (ok)'
insert into it_user_permissions (it_user_id, permission_id, effect) select u.id, p.id, 'grant' from it_users u, permissions p where u.username='desk' and p.action_code='tickets.delete';
insert into it_user_permissions (it_user_id, permission_id, effect) select u.id, p.id, 'revoke' from it_users u, permissions p where u.username='desk' and p.action_code='export.run' returning effect;
reset role;
select set_config('request.jwt.claim.sub','',false);
\echo '   removing the last active manager (expect ERROR)'
update it_users set is_active = false where username='mgr';
select count(*) as managers from it_users u join roles r on r.id=u.role_id where r.code='it_manager' and u.is_active;

\echo '== 24 custody form review'
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
insert into clearance_docs (id, employee_id, doc_type, status, signed_file_key, signed_file_sha256, signed_file_mime)
  values ('cd000000-0000-0000-0000-000000000024','e0000000-0000-0000-0000-000000000001','handover','uploaded','k24',repeat('b',64),'image/jpeg')
  returning status, uploaded_by_it_id = (select id from it_users where username='spec') as stamped;
\echo '   specialist inserts an already approved form (expect ERROR)'
insert into clearance_docs (employee_id, doc_type, status, signed_file_key, signed_file_sha256, signature_detected, verified_at, approved_at)
  values ('e0000000-0000-0000-0000-000000000001','handover','approved','k',repeat('c',64),true,now(),now());
update clearance_docs set status='extracted', extracted_json='{"assets":[]}', signature_detected=true where id='cd000000-0000-0000-0000-000000000024' returning status;
update clearance_docs set status='verified' where id='cd000000-0000-0000-0000-000000000024' returning status, verified_by_it_id is not null;
\echo '   specialist approves without custody.approve (expect ERROR)'
update clearance_docs set status='approved' where id='cd000000-0000-0000-0000-000000000024';
\echo '   signed file replaced after verification (expect ERROR)'
update clearance_docs set signed_file_sha256=repeat('d',64) where id='cd000000-0000-0000-0000-000000000024';
reset role;
select set_config('request.jwt.claim.sub','',false);
insert into it_user_permissions (it_user_id, permission_id, effect) select u.id, p.id, 'grant' from it_users u, permissions p where u.username='spec' and p.action_code='custody.approve';
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
set role authenticated;
\echo '   same specialist uploaded+verified, now approves alone (expect ERROR)'
update clearance_docs set status='approved' where id='cd000000-0000-0000-0000-000000000024';
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
update clearance_docs set status='approved' where id='cd000000-0000-0000-0000-000000000024'
  returning status, approved_by_it_id = (select id from it_users where username='mgr') as by_mgr, applied_at is not null as applied;
reset role;
select set_config('request.jwt.claim.sub','',false);

\echo '== 25 requests and purchases'
set role authenticated;
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
insert into it_requests (id, employee_id, site_id, title, item_category)
  values ('ee000000-0000-0000-0000-000000000025','e0000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-00000000000a','لابتوب جديد','laptop')
  returning request_number like 'REQ-%' as numbered, status;
\echo '   help desk approves (expect ERROR)'
update it_requests set status='approved' where id='ee000000-0000-0000-0000-000000000025';
\echo '   help desk creates a purchase (expect ERROR: read only)'
insert into purchases (title) values ('x');
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
\echo '   approve without a verified form and without a reason (expect ERROR)'
update it_requests set status='approved' where id='ee000000-0000-0000-0000-000000000025';
\echo '   reject without reason (expect ERROR)'
update it_requests set status='rejected' where id='ee000000-0000-0000-0000-000000000025';
update it_requests set status='approved', decision_notes='عاجل، الورقة لاحقاً' where id='ee000000-0000-0000-0000-000000000025' returning status, decided_by_it_id is not null as stamped;
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
insert into purchases (id, title, site_id, status, items) values ('ff000000-0000-0000-0000-000000000025','لابتوبات',
  'a0000000-0000-0000-0000-00000000000a','pending_approval',
  '[{"description":"Laptop i5","category":"laptop","quantity":2,"unit_price":650},{"description":"Bag","quantity":2,"unit_price":20}]')
  returning po_number like 'PO-%' as numbered, total_amount;
\echo '   specialist approves his purchase (expect ERROR)'
update purchases set status='approved' where id='ff000000-0000-0000-0000-000000000025';
\echo '   specialist inserts an approved purchase (expect ERROR)'
insert into purchases (title, site_id, status) values ('y','a0000000-0000-0000-0000-00000000000a','approved');
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
update purchases set status='approved' where id='ff000000-0000-0000-0000-000000000025' returning status, approved_at is not null;
\echo '   price change after approval (expect ERROR)'
update purchases set items='[{"description":"Laptop i5","category":"laptop","quantity":2,"unit_price":900}]' where id='ff000000-0000-0000-0000-000000000025';
\echo '   receive without the invoice (expect ERROR)'
update purchases set status='received' where id='ff000000-0000-0000-0000-000000000025';
update purchases set status='received', invoice_key='purchases/ff/invoice.pdf', invoice_number='INV-1',
       items = jsonb_set(items, '{0,received}', 'true') where id='ff000000-0000-0000-0000-000000000025'
  returning status, total_amount, received_by_it_id is not null as stamped, received_date is not null as dated;
\echo '   documented request: help desk attaches the HR form, cannot verify it'
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
insert into it_requests (id, employee_id, site_id, title, request_type, target_system, hr_form_key, hr_form_sha256, hr_verification)
  values ('ee000000-0000-0000-0000-000000000026','e0000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-00000000000a',
          'حساب مستخدم','system_account','odoo','requests/x/form.jpg','abc','pending') returning hr_verification;
\echo '   system account without a system (expect ERROR)'
insert into it_requests (employee_id, site_id, title, request_type)
  values ('e0000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-00000000000a','حساب','system_account');
\echo '   help desk marks it verified (expect ERROR)'
update it_requests set hr_verification='verified' where id='ee000000-0000-0000-0000-000000000026';
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
update it_requests set hr_verification='verified', hr_signer='مدير الموارد البشرية' where id='ee000000-0000-0000-0000-000000000026'
  returning hr_verification, hr_verified_by_it_id is not null as stamped;
\echo '   replacing the scan of a verified form (expect ERROR)'
update it_requests set hr_form_sha256='def' where id='ee000000-0000-0000-0000-000000000026';
update it_requests set status='approved' where id='ee000000-0000-0000-0000-000000000026' returning status;
\echo '== 26 vendor inquiries over WhatsApp'
reset role;
insert into vendors (id, name, vendor_type, whatsapp) values ('dd000000-0000-0000-0000-000000000026','مورد','hardware','+249912345678');
\echo '   bad WhatsApp number (expect ERROR)'
insert into vendors (name, vendor_type, whatsapp) values ('x','hardware','0912345678');
set role authenticated;
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
\echo '   help desk sends an inquiry (expect ERROR: read only)'
insert into vendor_inquiries (vendor_id, request_id, site_id, message_text)
  values ('dd000000-0000-0000-0000-000000000026','ee000000-0000-0000-0000-000000000025','a0000000-0000-0000-0000-00000000000a','هل يتوفر؟');
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
insert into vendor_inquiries (id, vendor_id, request_id, site_id, message_text)
  values ('cc000000-0000-0000-0000-000000000026','dd000000-0000-0000-0000-000000000026','ee000000-0000-0000-0000-000000000025',
          'a0000000-0000-0000-0000-00000000000a','هل يتوفر لابتوب Core i5؟') returning status, created_by_it_id is not null as stamped;
update vendor_inquiries set status='invoiced', payment_request_sent_at=now(), payment_request_to='accounts@example.com'
  where id='cc000000-0000-0000-0000-000000000026' returning payment_request_number like 'PR-%' as numbered;
select next_payment_request_number() like 'PR-%' as rpc_numbered;
\echo '== 27 shared devices, history and who may reveal their credentials'
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
insert into assets (id, asset_tag, category, site_id, usage_scope, status, specs_json)
  values ('ab000000-0000-0000-0000-000000000027','R-1','router','a0000000-0000-0000-0000-00000000000a','shared','deployed',
          '{"ssid":"Office-WiFi","admin_url":"http://192.168.1.1"}')
  returning usage_scope, created_by_it_id is not null as stamped;
\echo '   shared device in an employee custody (expect ERROR)'
update assets set assigned_employee_id='e0000000-0000-0000-0000-000000000001', status='assigned' where id='ab000000-0000-0000-0000-000000000027';
\echo '   client cannot change who registered it'
update assets set created_by_it_id=null where id='ab000000-0000-0000-0000-000000000027' returning created_by_it_id is not null as kept;
insert into asset_events (id, asset_id, event_type, summary, details)
  values ('ae000000-0000-0000-0000-000000000027','ab000000-0000-0000-0000-000000000027','upgraded','ترقية',
          '{"before":{"ram":"8GB"},"after":{"ram":"16GB"}}') returning by_it_id is not null as stamped;
update asset_events set summary='edited' where id='ae000000-0000-0000-0000-000000000027' returning summary;
reset role;
insert into vault_secrets (target_type,target_id,label,ciphertext,nonce,auth_tag,key_id)
  values ('asset','ab000000-0000-0000-0000-000000000027','admin_password','\x00',decode(repeat('00',12),'hex'),decode(repeat('00',16),'hex'),'k1')
  returning id as rid \gset
set role authenticated;
\echo '   registrant (specialist) may reveal: t'
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
select vault_authorize_reveal(:'rid');
\echo '   help desk may not: f'
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
select vault_authorize_reveal(:'rid');
\echo '   manager may: t'
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
select vault_authorize_reveal(:'rid');
\echo '== 28 employee file: company, phones, accounts (Odoo / e-mail) and who may reveal their passwords'
reset role;
insert into lookups (list_code, code, label_ar) values ('company','c1','الشركة الأولى');
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
update employees set company_code='c1', work_phone='0911000000', personal_phone='0122000000'
  where id='e0000000-0000-0000-0000-000000000001' returning company_code, work_phone, personal_phone;
insert into employee_accounts (id, employee_id, system_code, account_identifier, provisioned_at)
  values ('ac000000-0000-0000-0000-000000000028','e0000000-0000-0000-0000-000000000001','odoo','emp1','2026-01-01')
  returning system_code, created_by_it_id is not null as stamped;
\echo '   account without a system (expect ERROR)'
insert into employee_accounts (employee_id, account_identifier) values ('e0000000-0000-0000-0000-000000000001','x');
reset role;
insert into vault_secrets (target_type,target_id,label,ciphertext,nonce,auth_tag,key_id)
  values ('employee','e0000000-0000-0000-0000-000000000001','account:ac000000-0000-0000-0000-000000000028','\x00',
          decode(repeat('00',12),'hex'),decode(repeat('00',16),'hex'),'k1') returning id as aid \gset
set role authenticated;
\echo '   creator: t, help desk: f, manager: t'
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
select vault_authorize_reveal(:'aid');
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
select vault_authorize_reveal(:'aid');
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
select vault_authorize_reveal(:'aid');
reset role;
select set_config('request.jwt.claim.sub','',false);
\echo '== 29 strategy, plans, progress log and training'
set role authenticated;
\echo '   specialist cannot see or write strategies (expect ERROR)'
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
insert into strategies (title) values ('x');
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
\echo '   department scope without a department (expect ERROR)'
insert into strategies (title, scope) values ('x','department');
insert into strategies (id, title, scope, site_id, period_start, period_end)
  values ('5a000000-0000-0000-0000-000000000029','تحديث أجهزة الفرع','site','a0000000-0000-0000-0000-00000000000a','2026-01-01','2026-12-31')
  returning scope, created_by_it_id is not null as stamped;
insert into strategy_goals (id, strategy_id, title, kind, criteria, target_count, due_date)
  values ('5b000000-0000-0000-0000-000000000029','5a000000-0000-0000-0000-000000000029','ترقية الرام','device_upgrade',
          '{"device_type":"computer"}',10,'2026-06-30') returning kind, target_count;
insert into strategy_progress (goal_id, source, source_table, source_id, summary)
  values ('5b000000-0000-0000-0000-000000000029','auto','asset_events','ae000000-0000-0000-0000-000000000027','ترقية R-1')
  returning id as pid, by_it_id is not null as stamped \gset
\echo '   same source linked twice (expect ERROR)'
insert into strategy_progress (goal_id, source, source_table, source_id, summary)
  values ('5b000000-0000-0000-0000-000000000029','auto','asset_events','ae000000-0000-0000-0000-000000000027','dup');
\echo '   progress log is append-only'
update strategy_progress set amount=5, summary='x' where id=:'pid' returning amount, summary;
insert into training_lessons (id, title, level) values ('5c000000-0000-0000-0000-000000000029','أساسيات البريد','basic') returning level;
\echo '   specialist reads lessons, records a completion, cannot add lessons (expect ERROR)'
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
select count(*) as lessons from training_lessons;
insert into employee_training (employee_id, lesson_id) values ('e0000000-0000-0000-0000-000000000001','5c000000-0000-0000-0000-000000000029')
  returning trainer_it_id is not null as stamped;
insert into training_lessons (title) values ('x');
select count(*) as strategies_seen from strategies;
reset role;
select set_config('request.jwt.claim.sub','',false);
\echo '== 30 SIM types: GPS line with its company, package and monthly cost'
insert into sim_cards (provider, phone_number, sim_type, package_name, monthly_cost, currency, status)
  select code, '0990000030', 'gps', 'تتبع 1GB', 1500, 'SDG', 'active' from lookups where list_code='sim_provider' limit 1
  returning sim_type, package_name, monthly_cost;
\echo '== 31 monthly bills: checked needs an amount, payment request numbered once, paid stamped'
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
insert into telecom_bills (id, service, account_ref, site_id, period_month, source, file_sha256)
  values ('b1000000-0000-0000-0000-000000000031','internet','ACC-77','a0000000-0000-0000-0000-00000000000a','2026-11-01','whatsapp','abc')
  returning status, created_by_it_id is not null as stamped;
\echo '   checked without an amount (expect ERROR)'
update telecom_bills set status='checked' where id='b1000000-0000-0000-0000-000000000031';
\echo '   period not on the 1st (expect ERROR)'
update telecom_bills set period_month='2026-11-15' where id='b1000000-0000-0000-0000-000000000031';
update telecom_bills set status='checked', amount=250000, currency='SDG' where id='b1000000-0000-0000-0000-000000000031'
  returning status, checked_by_it_id is not null as checked_by;
update telecom_bills set status='payment_requested', source='upload' where id='b1000000-0000-0000-0000-000000000031'
  returning payment_request_number like 'PR-%' as numbered, payment_requested_at is not null as at, source;
update telecom_bills set payment_request_number='X', status='paid' where id='b1000000-0000-0000-0000-000000000031'
  returning payment_request_number like 'PR-%' as kept, paid_at is not null as paid;
\echo '   same file twice (expect ERROR)'
insert into telecom_bills (service, file_sha256) values ('sims','abc');
\echo '   help desk reads bills (sims.read): 1'
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
select count(*) from telecom_bills;
reset role;
select set_config('request.jwt.claim.sub','',false);
\echo '== 32 e-signatures: own saved signature only, placed signatures never change'
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
\echo '   saved signature outside own folder (expect ERROR)'
select set_my_signature('signatures/11111111-1111-1111-1111-111111111111/sig.png', repeat('a',64));
select set_my_signature('signatures/'||(current_it_user()).id||'/sig.png', repeat('a',64));
select signature_key like 'signatures/%' as saved from it_users where id=(current_it_user()).id;
insert into document_signatures (id, doc_type, doc_ref, signer_role, signer_name, it_user_id, method, image_key, image_sha256)
  values ('d5000000-0000-0000-0000-000000000032','custody','doc-1','it_staff','someone else','11111111-1111-1111-1111-111111111111',
          'saved','signatures/docs/x.png', repeat('b',64))
  returning it_user_id = (current_it_user()).id as owner_forced, created_by_it_id is not null as stamped;
update document_signatures set signer_name='changed', image_sha256=repeat('c',64) where id='d5000000-0000-0000-0000-000000000032'
  returning signer_name, image_sha256 = repeat('b',64) as unchanged;
\echo '   help desk cannot place a custody signature without custody.write (expect ERROR)'
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
insert into document_signatures (doc_type, doc_ref, signer_role, signer_name, method, image_key, image_sha256)
  values ('custody','doc-2','employee','x','live','signatures/docs/y.png', repeat('d',64));
reset role;
select set_config('request.jwt.claim.sub','',false);
\echo '== 33 device files: sensitive backups for the manager, uploader and registrant only; content never changes'
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
insert into asset_files (id, asset_id, kind, title, text_content)
  select 'f3300000-0000-0000-0000-000000000033', id, 'config', 'running-config', 'hostname R1' from assets where asset_tag='T-A'
  returning sensitive, created_by_it_id is not null as stamped;
insert into asset_files (asset_id, kind, title, text_content, sensitive)
  select id, 'document', 'مخطط التوصيل', 'rack diagram', false from assets where asset_tag='T-A';
update asset_files set text_content='hostname HACKED', title='running-config 2026' where id='f3300000-0000-0000-0000-000000000033'
  returning text_content, title;
\echo '   payload required (expect ERROR)'
insert into asset_files (asset_id, title) select id, 'empty' from assets where asset_tag='T-A';
\echo '   help desk sees only the non-sensitive file: 1'
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
select count(*) from asset_files;
\echo '   manager sees both: 2'
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
select count(*) from asset_files;
reset role;
select set_config('request.jwt.claim.sub','',false);
\echo '== 34 employee cards: numbered, printed data fixed, no reactivation'
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
insert into card_templates (id, name) values ('c7000000-0000-0000-0000-000000000034','بطاقة موظف') returning validity_months, show_qr;
insert into employee_cards (id, employee_id, template_id, expires_at)
  select 'c7100000-0000-0000-0000-000000000034', id, 'c7000000-0000-0000-0000-000000000034', current_date + 730 from employees limit 1
  returning card_number like 'CARD-%' as numbered, issued_by_it_id is not null as stamped;
update employee_cards set expires_at = current_date + 9999, status='lost', status_reason='فقدت'
  where id='c7100000-0000-0000-0000-000000000034' returning expires_at < current_date + 9999 as expiry_kept, status, status_at is not null as at;
\echo '   lost card back to active (expect ERROR)'
update employee_cards set status='active' where id='c7100000-0000-0000-0000-000000000034';
\echo '   help desk cannot edit templates (expect ERROR)'
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
insert into card_templates (name) values ('x');
reset role;
select set_config('request.jwt.claim.sub','',false);
\echo '== 35 staff app: manager designs and publishes, employees submit through it'
set role authenticated;
select set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',false);
\echo '   help desk cannot design it (expect ERROR)'
insert into staff_app_profiles (app_name) values ('x');
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
insert into staff_app_profiles (id, app_name, company_name, services, ticket_categories, request_types)
  values ('5a000000-0000-0000-0000-000000000035', 'دعم الموظفين', 'شركة مثال', array['tickets','my_items'], array['printer','network'], array['accessory'])
  returning is_published, updated_by_it_id is not null as stamped;
\echo '   a second design (expect ERROR)'
insert into staff_app_profiles (app_name) values ('ثانٍ');
reset role;
set role anon;
\echo '   not published yet: null'
select staff_app_config() is null as hidden;
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
update staff_app_profiles set is_published = true, published_version = 1 where id = '5a000000-0000-0000-0000-000000000035'
  returning published_at is not null as published;
reset role;
set role anon;
select c->>'app_name' as app, c->>'company_name' as company, jsonb_array_length(c->'ticket_categories') as categories
  from staff_app_config() c;
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','44444444-4444-4444-4444-444444444444',false);
select staff_me()->>'name' as me;
select (staff_submit_ticket('printer', 'الطابعة', 'الطابعة لا تطبع')->>'number') is not null as ticket_numbered;
\echo '   category not offered (expect ERROR)'
select staff_submit_ticket('hardware', null, 'الجهاز بطيء');
\echo '   requests turned off (expect ERROR)'
select staff_submit_request('accessory', 'ماوس', null);
\echo '   devices turned off (expect ERROR)'
select staff_my_devices();
select jsonb_array_length(staff_my_items()->'tickets') >= 1 as has_items;
\echo '   cannot read the design table directly: 0'
select count(*) from staff_app_profiles;
\echo '   an IT user is not an employee (expect ERROR)'
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
select staff_my_items();
reset role;
select set_config('request.jwt.claim.sub','',false);
