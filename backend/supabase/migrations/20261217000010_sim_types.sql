-- ITMS: SIM types as the IT department speaks of them: calls ('voice'),
-- data / internet ('data'), GPS trackers ('gps') or both ('hybrid').
-- The telecom company is sim_cards.provider (lookup sim_provider), the
-- package package_name with its monthly_cost / currency.
alter table sim_cards drop constraint if exists sim_cards_sim_type_check;
update sim_cards set sim_type = 'gps' where sim_type = 'iot';
alter table sim_cards add constraint sim_cards_sim_type_check
  check (sim_type in ('voice','data','gps','hybrid','b2b','short_number','iot'));
