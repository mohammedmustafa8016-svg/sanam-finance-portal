-- Replication changes must remain additive and retain authorization policies.
do $$
declare t text;
begin
 foreach t in array array['payments','bank_accounts','bank_reserve_movements','tasks','work_items','task_comments','task_extension_requests','task_notifications','monthly_close_tasks','imprest_funds','imprest_funding_requests','imprest_ledger_entries','imprest_settlements','imprest_refunds','reserve_restoration_allocations','adhoc_activities','finance_policies','finance_policy_acknowledgements','leave_delegations','finance_workday_sessions','team_capacity_settings','ownership_matrix'] loop
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=t) then raise exception 'MISSING_LIVE_TABLE: %',t;end if;
  if not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname=t and c.relrowsecurity) then raise exception 'RLS_DISABLED: %',t;end if;
 end loop;
end $$;
