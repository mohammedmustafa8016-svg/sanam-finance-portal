-- Add replication membership only. No row, role, balance or RLS policy is changed.
do $$
declare table_name text;
begin
 if not exists(select 1 from pg_publication where pubname='supabase_realtime') then
  create publication supabase_realtime;
 end if;
 foreach table_name in array array['payments','bank_accounts','bank_reserve_movements','tasks','work_items','task_comments','task_extension_requests','task_notifications','monthly_close_tasks','imprest_funds','imprest_funding_requests','imprest_ledger_entries','imprest_settlements','imprest_refunds','reserve_restoration_allocations','adhoc_activities','finance_policies','finance_policy_acknowledgements','leave_delegations','finance_workday_sessions','team_capacity_settings','ownership_matrix'] loop
  if not exists(select 1 from pg_publication_tables p
   where p.pubname='supabase_realtime' and p.schemaname='public' and p.tablename=table_name) then
   execute format('alter publication supabase_realtime add table public.%I',table_name);
  end if;
 end loop;
end $$;
