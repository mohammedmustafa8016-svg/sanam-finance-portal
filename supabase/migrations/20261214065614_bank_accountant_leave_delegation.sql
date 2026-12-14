-- Temporary bank duties are resolved from the active leave record, without copying roles or permissions.
create function private.active_bank_delegations()
returns table(id uuid,absent_user_id uuid,substitute_user_id uuid,full_name text,date_from date,date_to date)
language sql stable security definer set search_path='' as $$
 select ld.id,ld.absent_user_id,ld.substitute_user_id,a.full_name,ld.date_from,ld.date_to
 from public.leave_delegations ld
 join public.profiles a on a.id=ld.absent_user_id and a.active and a.finance_team and a.role='BankAccountant'
 join public.profiles s on s.id=ld.substitute_user_id and s.active and s.finance_team
 where ld.substitute_user_id=auth.uid() and ld.absent_user_id<>auth.uid() and ld.active
  and s.role in ('Supervisor','BankAccountant','GLAccountant','ARAccountant','APAccountant')
  and (now() at time zone 'Asia/Riyadh')::date between ld.date_from and ld.date_to
 order by ld.created_at desc,ld.id
$$;
revoke all on function private.active_bank_delegations() from public,anon,authenticated;
create function private.is_bank_delegate()
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from private.active_bank_delegations())
$$;
revoke all on function private.is_bank_delegate() from public,anon;
grant execute on function private.is_bank_delegate() to authenticated;
CREATE OR REPLACE FUNCTION private."current_role"()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select case when exists(
   select 1 from private.active_bank_delegations() d
   where d.id::text=current_setting('sanam.bank_delegation',true)
 ) then 'BankAccountant' when exists(
   select 1 from private.active_supervisor_delegations() d
   where d.id::text=current_setting('sanam.supervisor_delegation',true)
 ) then 'Supervisor' else p.role end
 from public.profiles p where p.id=auth.uid() and p.active
$function$
;
CREATE OR REPLACE FUNCTION private.effective_supervisor_role()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select case when p.role not in ('CFO','Supervisor')
     and exists(select 1 from private.active_supervisor_delegations()) then 'Supervisor'
   when p.role not in ('CFO','Supervisor') and private.is_bank_delegate() then 'BankAccountant'
   else p.role end
 from public.profiles p where p.id=auth.uid() and p.active
$function$
;
CREATE OR REPLACE FUNCTION public.has_user_permission(p_key text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists(select 1 from public.profiles p where p.id=auth.uid() and p.active)
 and (
   coalesce((select up.allowed from public.user_permissions up where up.user_id=auth.uid() and up.permission_key=p_key),
     private.default_permission_for_role((select role from public.profiles where id=auth.uid() and active),p_key),false)
   or exists(
    select 1 from private.active_supervisor_delegations() d
    where coalesce((select up.allowed from public.user_permissions up where up.user_id=d.absent_user_id and up.permission_key=p_key),
      private.default_permission_for_role('Supervisor',p_key),false)
      and coalesce(private.default_permission_for_role('Supervisor',p_key),false)
   )
   or exists(select 1 from private.active_bank_delegations() d
    where coalesce((select up.allowed from public.user_permissions up where up.user_id=d.absent_user_id and up.permission_key=p_key),private.default_permission_for_role('BankAccountant',p_key),false)
      and coalesce(private.default_permission_for_role('BankAccountant',p_key),false))
 )
$function$
;
create or replace function public.get_my_leave_delegation_context()
returns jsonb language sql stable security definer set search_path='' as $$
 with delegations as (
  select to_jsonb(d)||jsonb_build_object('role','Supervisor','expires_at',(d.date_to+1)::timestamp at time zone 'Asia/Riyadh') value from private.active_supervisor_delegations() d
  union all
  select to_jsonb(d)||jsonb_build_object('role','BankAccountant','expires_at',(d.date_to+1)::timestamp at time zone 'Asia/Riyadh') from private.active_bank_delegations() d
 )
 select jsonb_build_object('user_id',auth.uid(),
  'roles',coalesce((select jsonb_agg(distinct value->>'role') from delegations),'[]'::jsonb),
  'delegations',coalesce((select jsonb_agg(value) from delegations where value->>'role'='Supervisor'),'[]'::jsonb),
  'bank_delegations',coalesce((select jsonb_agg(value) from delegations where value->>'role'='BankAccountant'),'[]'::jsonb),
  'functions',jsonb_build_array('get_supervisor_control_center','get_workload_capacity','get_escalation_center','get_workcenter_dashboard_v5','get_workcenter_detail_v5','get_workflow_timeline','get_payment_accounting_queue','get_finance_team_performance','get_finance_team_kpi_report','get_employee_performance_report_v4','get_adhoc_activities','get_visible_bank_liquidity','get_bank_account_directory','get_reserve_account_monitor','get_reserve_account_movement_report_v2','get_imprest_fund_summary','get_imprest_settlement_register','get_imprest_funding_overview','get_imprest_funding_requests','get_imprest_ledger_entries','get_recoverable_reserve_uses','get_task_thread','supervisor_approve_payment','approve_payment_supervisor','supervisor_finalize_registered_payment','create_finance_task_v2','create_finance_task_template','update_finance_task_v2','update_finance_task_management','reassign_finance_task','review_finance_task','review_finance_task_scored','request_task_justification','decide_task_extension','set_team_capacity','save_manual_daily_plan','save_flexible_daily_plan','save_enhanced_daily_plan','supervisor_open_daily_plan','approve_adhoc_activity','approve_all_adhoc_activities_today','delete_requested_payment','delete_bank_account','create_imprest_fund_v2','update_imprest_fund','delete_imprest_fund','request_imprest_funding','open_imprest_settlement_task','record_imprest_refund','update_unapproved_payment','resume_pending_payment','update_pending_payment_followup','mark_payment_pending','start_finance_task','submit_finance_task_result','add_task_comment','request_task_extension','mark_task_blocker','submit_task_justification','clear_task_blocker','try_perform_work_item_action_v5'),
  'bank_functions',jsonb_build_array('get_workcenter_dashboard_v5','get_workcenter_detail_v5','get_workflow_timeline','get_task_thread','get_finance_team_performance','get_finance_team_kpi_report','get_visible_bank_liquidity','get_bank_account_directory','get_reserve_account_monitor','get_reserve_account_movement_report','get_reserve_account_movement_report_v2','get_imprest_fund_summary','get_imprest_settlement_register','get_imprest_funding_overview','get_imprest_funding_requests','get_imprest_ledger_entries','get_recoverable_reserve_uses','get_pending_payment_history','get_bc_control_records','get_readiness_policies','get_payment_readiness_assessment','get_adhoc_activities','execute_payment','record_reserve_movement','record_reserve_restoration_v3','record_reserve_restoration_v4','request_imprest_funding','create_imprest_fund_v2','record_imprest_refund','open_imprest_settlement_task','request_payment_from_bc','import_bc_control_file','check_payment_readiness','request_work_delay_attribution','delete_requested_payment','delete_bank_account','update_unapproved_payment','mark_payment_pending','update_pending_payment_followup','resume_pending_payment','start_finance_task','submit_finance_task_result','add_task_comment','request_task_extension','mark_task_blocker','submit_task_justification','clear_task_blocker','try_perform_work_item_action_v5','review_finance_task','review_finance_task_scored'))
$$;
CREATE OR REPLACE FUNCTION public.perform_bank_delegated_rpc(p_function text, p_arguments jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 delegation record;
 target record;
 argument record;
 arguments_sql text:='';
 result jsonb;
 old_context text:=current_setting('sanam.bank_delegation',true);
 payment_id uuid;
 v_delegated_task_id uuid;
 work_item record;
begin
 if auth.uid() is null then raise exception 'AUTHENTICATION_REQUIRED';end if;
 select * into delegation from private.active_bank_delegations() limit 1;
 if not found then raise exception 'BANK_DELEGATION_INACTIVE';end if;
 if p_function is null or p_function<>all(array['get_workcenter_dashboard_v5','get_workcenter_detail_v5','get_workflow_timeline','get_task_thread','get_finance_team_performance','get_finance_team_kpi_report','get_visible_bank_liquidity','get_bank_account_directory','get_reserve_account_monitor','get_reserve_account_movement_report','get_reserve_account_movement_report_v2','get_imprest_fund_summary','get_imprest_settlement_register','get_imprest_funding_overview','get_imprest_funding_requests','get_imprest_ledger_entries','get_recoverable_reserve_uses','get_pending_payment_history','get_bc_control_records','get_readiness_policies','get_payment_readiness_assessment','get_adhoc_activities','execute_payment','record_reserve_movement','record_reserve_restoration_v3','record_reserve_restoration_v4','request_imprest_funding','create_imprest_fund_v2','record_imprest_refund','open_imprest_settlement_task','request_payment_from_bc','import_bc_control_file','check_payment_readiness','request_work_delay_attribution','delete_requested_payment','delete_bank_account','update_unapproved_payment','mark_payment_pending','update_pending_payment_followup','resume_pending_payment','start_finance_task','submit_finance_task_result','add_task_comment','request_task_extension','mark_task_blocker','submit_task_justification','clear_task_blocker','try_perform_work_item_action_v5','review_finance_task','review_finance_task_scored']) then
   raise exception 'DELEGATED_FUNCTION_NOT_ALLOWED';
 end if;
 if jsonb_typeof(p_arguments) is distinct from 'object' or octet_length(p_arguments::text)>524288 then
   raise exception 'DELEGATED_ARGUMENTS_INVALID';
 end if;
 select p.* into target from pg_catalog.pg_proc p
 where p.pronamespace='public'::regnamespace and p.proname=p_function
   and p.prokind='f' and p.provariadic=0
   and pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
   and not exists(select 1 from jsonb_object_keys(p_arguments) k where k<>all(coalesce(p.proargnames,'{}')))
   and not exists(
     select 1 from generate_series(0,p.pronargs-p.pronargdefaults-1) i
     where not p_arguments ? p.proargnames[i+1]
   );
 if not found then raise exception 'DELEGATED_ARGUMENTS_INVALID';end if;

 -- Resolve only named, typed arguments of an explicitly allowed function.
 for argument in
   select target.proargnames[i+1] as name,pg_catalog.format_type(target.proargtypes[i],null) as type,
      (select typcategory='A' from pg_catalog.pg_type where oid=target.proargtypes[i]) as is_array
   from generate_series(0,target.pronargs-1) i
 loop
   if p_arguments ? argument.name then
    if arguments_sql<>'' then arguments_sql:=arguments_sql||',';end if;
    if argument.is_array and jsonb_typeof(p_arguments->argument.name)='array' then
      arguments_sql:=arguments_sql||format('%I => ARRAY(select jsonb_array_elements_text(%L::jsonb))::%s',argument.name,(p_arguments->argument.name)::text,argument.type);
    else
      arguments_sql:=arguments_sql||format('%I => %L::%s',argument.name,p_arguments->>argument.name,argument.type);
    end if;
   end if;
 end loop;

 payment_id:=nullif(p_arguments->>'p_payment_id','')::uuid;
 v_delegated_task_id:=nullif(p_arguments->>'p_task_id','')::uuid;
 perform set_config('sanam.bank_delegation',delegation.id::text,true);
 if target.proretset then
   execute format('select coalesce(jsonb_agg(to_jsonb(r)),''[]''::jsonb) from public.%I(%s) r',p_function,arguments_sql) into result;
 else
   execute format('select to_jsonb(public.%I(%s))',p_function,arguments_sql) into result;
 end if;
 if p_function not in ('get_workcenter_dashboard_v5','get_workcenter_detail_v5','get_workflow_timeline','get_task_thread','get_finance_team_performance','get_finance_team_kpi_report','get_visible_bank_liquidity','get_bank_account_directory','get_reserve_account_monitor','get_reserve_account_movement_report','get_reserve_account_movement_report_v2','get_imprest_fund_summary','get_imprest_settlement_register','get_imprest_funding_overview','get_imprest_funding_requests','get_imprest_ledger_entries','get_recoverable_reserve_uses','get_pending_payment_history','get_bc_control_records','get_readiness_policies','get_payment_readiness_assessment','get_adhoc_activities') then
   insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
   values(auth.uid(),'BANK_DELEGATED_ACTION','leave_delegation',delegation.id::text,
    jsonb_build_object('delegation_id',delegation.id,'absent_user_id',delegation.absent_user_id,
      'actor_id',auth.uid(),'actor_original_role',(select role from public.profiles where id=auth.uid()),
      'acting_role','BankAccountant','function',p_function,
      'task_id',v_delegated_task_id,'payment_id',payment_id,'work_item_id',p_arguments->>'p_work_item_id'));
 end if;
 perform set_config('sanam.bank_delegation',coalesce(old_context,''),true);
 return result;
end $function$
;
revoke all on function public.perform_bank_delegated_rpc(text,jsonb) from public,anon;
grant execute on function public.perform_bank_delegated_rpc(text,jsonb) to authenticated;
CREATE OR REPLACE FUNCTION private.audit_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
begin
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),tg_op,lower(tg_table_name),coalesce(new.id,old.id)::text,
         jsonb_build_object('delegation',coalesce((select to_jsonb(d)||jsonb_build_object('role','Supervisor') from private.active_supervisor_delegations() d limit 1),(select to_jsonb(d)||jsonb_build_object('role','BankAccountant') from private.active_bank_delegations() d limit 1)),'actor_original_role',(select role from public.profiles where id=auth.uid()),'old',case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) else null end,'new',case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) else null end));
  return coalesce(new,old);
end $function$
;
CREATE OR REPLACE FUNCTION public.get_daily_payment_mail_preview(p_report_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare payload jsonb;items jsonb;sender public.profiles%rowtype;configuration jsonb;
begin
 if coalesce(private.effective_supervisor_role(),'') not in ('Supervisor','BankAccountant') or not coalesce(public.has_user_permission('page.payments'),false) then raise exception 'MAIL_SENDER_ROLE_REQUIRED';end if;
 if p_report_date is null or p_report_date>(now() at time zone 'Asia/Riyadh')::date then raise exception 'MAIL_REPORT_DATE_INVALID';end if;
 select * into sender from public.profiles where id=auth.uid() and active;
 configuration:=public.get_daily_payment_mail_config();
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'due_date',p.due_date,'company',p.company,'beneficiary',p.beneficiary,'amount',p.amount,
  'bank_account',concat_ws(' — ',b.bank_name,b.account_name),'purpose',p.purpose,'executed_at',p.executed_at) order by p.executed_at,p.id),'[]') into items
 from public.payments p left join public.bank_accounts b on b.id=p.bank_account_id
 where p.operation_type='Payment' and (p.executed_at at time zone 'Asia/Riyadh')::date=p_report_date and p.supervisor_status='موافق' and p.cfo_status='موافق';
 payload:=jsonb_build_object('date',p_report_date,'subject','التحويلات البنكية المنفذة خلال اليوم '||p_report_date::text,
  'sender',jsonb_build_object('id',sender.id,'name',sender.full_name,'email',sender.email,'role',case when private.is_supervisor_or_delegate() then 'Supervisor' when private.is_bank_delegate() then 'BankAccountant' else sender.role end),
  'to',configuration->'to','cc',configuration->'cc','items',items,'total',(select coalesce(sum((x->>'amount')::numeric),0) from jsonb_array_elements(items) x));
 if jsonb_typeof(configuration->'template')='object' then
  payload:=payload||jsonb_build_object(
    'template',configuration->'template',
    'subject',replace(configuration->'template'->>'subject','{{date}}',p_report_date::text)
  );
 end if;
 return payload||jsonb_build_object(
   'snapshot_hash',encode(extensions.digest(payload::text,'sha256'),'hex'),
   'already_accepted',private.find_accepted_daily_payment_report(p_report_date,payload) is not null
 );
end$function$
;
create or replace function private.is_delegated_supervisor_for(p_user_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from private.active_supervisor_delegations() where absent_user_id=p_user_id)
 or exists(select 1 from private.active_bank_delegations() where absent_user_id=p_user_id)
$$;
alter policy "payment_bank_balance_effects_read" on public."payment_bank_balance_effects" using (((private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text, 'BankAccountant'::text]))) or private.is_bank_delegate());
alter policy "reserve_movements_manage" on public."bank_reserve_movements" using (((private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text, 'BankAccountant'::text]))) or private.is_bank_delegate()) with check (((private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text, 'BankAccountant'::text]))) or private.is_bank_delegate());
alter policy "imprest_insert" on public."imprest_funds" with check ((((private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text, 'BankAccountant'::text, 'APAccountant'::text])) OR (private.effective_supervisor_role() = 'Supervisor'::text))) or private.is_bank_delegate());
alter policy "bank_accounts_manage" on public."bank_accounts" using ((((private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text, 'BankAccountant'::text])) OR (private.effective_supervisor_role() = 'Supervisor'::text))) or private.is_bank_delegate()) with check ((((private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text, 'BankAccountant'::text])) OR (private.effective_supervisor_role() = 'Supervisor'::text))) or private.is_bank_delegate());
alter policy "reserve_recovery_read" on public."reserve_recovery_allocations_v3" using (((has_user_permission('data.bank_balances'::text) AND (private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text, 'BankAccountant'::text])))) or private.is_bank_delegate());
alter policy "payments_insert" on public."payments" with check ((((private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text, 'BankAccountant'::text, 'APAccountant'::text])) OR (private.effective_supervisor_role() = 'Supervisor'::text))) or private.is_bank_delegate());
alter policy "payments_read" on public."payments" using ((((private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text, 'BankAccountant'::text, 'GLAccountant'::text, 'APAccountant'::text])) OR (private.effective_supervisor_role() = 'Supervisor'::text))) or private.is_bank_delegate());
alter policy "payments_update" on public."payments" using ((((private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text, 'BankAccountant'::text, 'GLAccountant'::text, 'APAccountant'::text])) OR private.is_supervisor_or_delegate() OR (private.effective_supervisor_role() = 'Supervisor'::text))) or private.is_bank_delegate()) with check ((((private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text, 'BankAccountant'::text, 'GLAccountant'::text, 'APAccountant'::text])) OR private.is_supervisor_or_delegate() OR (private.effective_supervisor_role() = 'Supervisor'::text))) or private.is_bank_delegate());
CREATE OR REPLACE FUNCTION public.get_workcenter_dashboard_v5(p_scope text DEFAULT 'mine'::text, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare
  uid uuid:=auth.uid();
  actor_role text:=private.current_role();
  actor_family text;
  engine_enabled boolean;
  c private.workcenter_cycles%rowtype;
  items jsonb;
  people jsonb;
  stats jsonb;
  date_from date;
  date_to date;
begin
  if uid is null or actor_role is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_scope not in ('mine','team') then raise exception 'INVALID_SCOPE'; end if;
  if p_scope='team' and actor_role not in ('CFO','Supervisor') then raise exception 'TEAM_SCOPE_NOT_ALLOWED'; end if;

  actor_family:=private.workcenter_role_family(actor_role);
  engine_enabled:=private.workcenter_rule_engine_enabled();

  select * into c from private.workcenter_cycles where active;
  if not found then
    return jsonb_build_object('cycle',null,'items','[]'::jsonb,'team','[]'::jsonb,'summary','{}'::jsonb);
  end if;

  date_from:=coalesce(nullif(p_filters->>'from','')::date,(c.started_at at time zone 'Asia/Riyadh')::date);
  date_to:=coalesce(nullif(p_filters->>'to','')::date,(now() at time zone 'Asia/Riyadh')::date);
  if date_from>date_to then raise exception 'INVALID_DATE_RANGE'; end if;

  with base as materialized (
    select
      w.*,
      m.entered_at,
      pa.full_name assignee_name,
      pr.full_name reviewer_name,
      case when w.status='Completed' then w.completed_by else w.assignee_id end owner_id,
      coalesce(t.assigned_at,m.entered_at) assigned_at,
      t.result_description,
      t.quality_score,
      t.rework_count,
      t.blocker_note,
      t.review_requested_at,
      t.original_due_date,
      t.original_due_time,
      t.output task_description,
      t.source_entity_type task_source_type,
      w.status='Completed' is_completed,
      (
        w.status in ('Pending Review','Extension Requested')
        or (
          w.item_type in ('PAYMENT_SUPERVISOR_APPROVAL','PAYMENT_CFO_APPROVAL')
          and w.status in ('Ready','Assigned')
        )
      ) is_review,
      private.task_effective_due_at(w.due_at) effective_due_at
    from private.workcenter_cycle_items m
    join public.work_items w on w.id=m.work_item_id
    left join public.tasks t on w.source_entity_type='task' and t.id::text=w.source_entity_id
    left join public.profiles pa on pa.id=w.assignee_id
    left join public.profiles pr on pr.id=w.reviewer_id
    where m.cycle_id=c.id
      and private.close_work_in_scope(w.source_entity_type,w.source_entity_id)
      and w.performance_credit
      and w.status not in ('Waiting','Cancelled','Closed')
      and (
        actor_role in ('CFO','Supervisor')
        or (w.assignee_id=uid or private.is_delegated_supervisor_for(w.assignee_id))
        or (w.reviewer_id=uid or private.is_delegated_supervisor_for(w.reviewer_id))
        or w.completed_by=uid
      )
      and (
        p_scope='team'
        or case
          when w.status='Completed' then w.completed_by=uid
          else (w.assignee_id=uid or private.is_delegated_supervisor_for(w.assignee_id))
            or ((w.reviewer_id=uid or private.is_delegated_supervisor_for(w.reviewer_id)) and w.status in ('Pending Review','Extension Requested'))
        end
      )
      and (
        nullif(p_filters->>'employee_id','') is null
        or (case when w.status='Completed' then w.completed_by else w.assignee_id end)::text=p_filters->>'employee_id'
      )
      and (nullif(p_filters->>'item_type','') is null or w.item_type=p_filters->>'item_type')
      and (nullif(p_filters->>'priority','') is null or w.priority=p_filters->>'priority')
      and (nullif(p_filters->>'search','') is null or w.title ilike '%'||(p_filters->>'search')||'%')
      and (
        w.status<>'Completed'
        or (w.completed_at at time zone 'Asia/Riyadh')::date between date_from and date_to
      )
  ),
  classified as materialized (
    select
      b.*,
      (b.effective_due_at<now() and b.status not in ('Completed','Closed','Cancelled','Waiting')) is_overdue,
      case
        when is_completed then 'completed'
        when is_review then 'reviews'
        when status in ('Blocked','Paused','Returned for Rework') then 'attention'
        else 'execution'
      end bucket,
      (
        coalesce(b.effective_due_at<now() and b.status not in ('Completed','Closed','Cancelled','Waiting'),false)
        or b.status in ('Blocked','Paused','Returned for Rework')
      ) is_attention,
      case
        when is_completed and b.effective_due_at is not null
          then coalesce(review_requested_at,completed_at)<=b.effective_due_at
        else null
      end on_time
    from base b
  ),
  action_keys as materialized (
    select distinct action_key
    from public.workcenter_action_rules
    where active and handler_key<>'SOURCE_GUARDED'
  ),
  ranked_rules as (
    select
      b.id work_item_id,
      ar.rule_id,
      ar.action_key,
      ar.next_status,
      ar.audit_event,
      ar.handler_key,
      ar.effect,
      ar.authorization_scope,
      ar.role_key,
      row_number() over (
        partition by b.id,ak.action_key
        order by
          case
            when ar.role_key=actor_role then 0
            when ar.role_key=actor_family then 1
            when ar.role_key='Supervisor' and actor_role='CFO' then 2
            else 3
          end,
          case when ar.status_key=b.status then 0 else 1 end,
          case when ar.item_type_key=b.item_type then 0 else 1 end,
          case when ar.effect='DENY' then 0 else 1 end,
          ar.sort_order
      ) rn,
      b.status,
      b.item_type,
      b.source_entity_type,
      b.assignee_id,
      b.reviewer_id,
      b.effective_due_at,
      b.metadata
    from classified b
    cross join action_keys ak
    join public.workcenter_action_rules ar
      on ar.active
     and ar.action_key=ak.action_key
     and ar.status_key in (b.status,'*')
     and ar.item_type_key in (b.item_type,'*')
     and ar.role_key in (
       actor_role,
       actor_family,
       case when actor_role='CFO' then 'Supervisor' end,
       case when actor_role in ('CFO','Supervisor') then 'Employee' end
     )
    where actor_role in ('CFO','Supervisor')
       or (b.assignee_id=uid or private.is_delegated_supervisor_for(b.assignee_id))
       or (b.reviewer_id=uid or private.is_delegated_supervisor_for(b.reviewer_id))
  ),
  allowed_actions as (
    select r.*
    from ranked_rules r
    where r.rn=1
      and engine_enabled
      and r.handler_key<>'SOURCE_GUARDED'
      and r.effect<>'DENY'
      and not (r.authorization_scope='EXACT_ROLE' and r.role_key<>actor_role)
      and private.workcenter_scope_allowed(
        r.authorization_scope,uid,actor_role,r.assignee_id,r.reviewer_id
      )
      and private.workcenter_source_guard_allowed(
        r.handler_key,r.source_entity_type,r.item_type
      )
      and not (
        r.action_key='APPROVE_COMPLETION'
        and uid=r.assignee_id
        and coalesce((r.metadata->>'allow_self_review')::boolean,false)=false
      )
      and (
        r.action_key<>'REQUEST_JUSTIFICATION'
        or r.status='Blocked'
        or (
          r.effective_due_at is not null
          and r.effective_due_at<now()
          and r.status not in ('Completed','Closed','Cancelled')
        )
        or coalesce((r.metadata->>'sla_breach')::boolean,false)
      )
  ),
  action_sets as (
    select
      work_item_id,
      jsonb_agg(
        jsonb_build_object('action',action_key,'next_status',next_status)
        order by action_key
      ) actions,
      bool_or(
        action_key in (
          'APPROVE_COMPLETION',
          'RETURN_REWORK',
          'APPROVE_EXTENSION',
          'REJECT_EXTENSION',
          'REQUEST_EXTENSION_INFO',
          'APPROVE_PAYMENT_SUPERVISOR',
          'APPROVE_PAYMENT_CFO'
        )
      ) my_decision
    from allowed_actions
    group by work_item_id
  ),
  enriched as (
    select
      b.*,
      coalesce(a.actions,'[]'::jsonb) actions,
      coalesce(a.my_decision,false) requires_my_decision
    from classified b
    left join action_sets a on a.work_item_id=b.id
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'work_item_id',id,
        'source_type',source_entity_type,
        'source_id',source_entity_id,
        'item_type',item_type,
        'title',title,
        'assignee_id',assignee_id,
        'owner_id',owner_id,
        'assignee_name',assignee_name,
        'reviewer_id',reviewer_id,
        'reviewer_name',reviewer_name,
        'status',status,
        'priority',priority,
        'bucket',bucket,
        'is_overdue',coalesce(is_overdue,false),
        'is_attention',is_attention,
        'is_review',is_review,
        'requires_my_decision',requires_my_decision,
        'assigned_at',assigned_at,
        'entered_at',entered_at,
        'due_at',due_at,
        'started_at',started_at,
        'completed_at',completed_at,
        'completed_by',completed_by,
        'quality_score',quality_score,
        'on_time',on_time,
        'rework_count',coalesce(rework_count,0),
        'result_description',result_description,
        'blocker_note',blocker_note,
        'task_description',task_description,
        'task_source_type',task_source_type,
        'available_actions',actions,
        'remaining_minutes',
          case
            when effective_due_at is null or is_completed then null
            else private.task_business_minutes_between(now(),effective_due_at)
          end
      )
      order by is_attention desc,due_at nulls last,entered_at
    ),
    '[]'::jsonb
  )
  into items
  from enriched;

  select jsonb_build_object(
    'total',count(*),
    'execution',count(*) filter(where x->>'bucket'='execution'),
    'reviews',count(*) filter(where (x->>'is_review')::boolean),
    'attention',count(*) filter(where (x->>'is_attention')::boolean),
    'completed',count(*) filter(where x->>'bucket'='completed'),
    'ready',count(*) filter(where x->>'status' in ('Ready','Assigned') and x->>'bucket'='execution'),
    'in_progress',count(*) filter(where x->>'status' in ('Started','In Progress') and x->>'bucket'='execution'),
    'overdue',count(*) filter(where (x->>'is_overdue')::boolean),
    'my_decisions',count(*) filter(
      where (x->>'is_review')::boolean and (x->>'requires_my_decision')::boolean
    )
  )
  into stats
  from jsonb_array_elements(items) x;

  if actor_role in ('CFO','Supervisor') and p_scope='team' then
    select coalesce(jsonb_agg(z order by z->>'full_name'),'[]'::jsonb)
    into people
    from (
      select jsonb_build_object(
        'user_id',p.id,
        'full_name',p.full_name,
        'role',p.role,
        'ready',count(x) filter(where x->>'bucket'='execution' and x->>'status' in ('Assigned','Ready')),
        'in_progress',count(x) filter(where x->>'bucket'='execution' and x->>'status' in ('Started','In Progress')),
        'reviews',count(x) filter(where (x->>'is_review')::boolean),
        'attention',count(x) filter(where (x->>'is_attention')::boolean),
        'overdue',count(x) filter(where (x->>'is_overdue')::boolean),
        'completed',count(x) filter(where x->>'bucket'='completed'),
        'total',count(x),
        'quality_avg',round(avg((x->>'quality_score')::numeric) filter(where x->>'bucket'='completed'),1),
        'quality_count',count(x->>'quality_score') filter(where x->>'bucket'='completed'),
        'on_time_count',count(x) filter(where (x->>'on_time')::boolean),
        'timed_count',count(x->>'on_time'),
        'on_time_rate',
          round(
            100.0*count(x) filter(where (x->>'on_time')::boolean)
            /nullif(count(x->>'on_time'),0),
            1
          )
      ) z
      from public.profiles p
      left join jsonb_array_elements(items) x on x->>'owner_id'=p.id::text
      where p.active
        and p.role in ('CFO','Supervisor','BankAccountant','GLAccountant','ARAccountant','APAccountant')
        and (
          nullif(p_filters->>'employee_id','') is null
          or p.id::text=p_filters->>'employee_id'
        )
      group by p.id,p.full_name,p.role
    ) q;
  else
    people:='[]'::jsonb;
  end if;

  return jsonb_build_object(
    'cycle',jsonb_build_object('id',c.id,'label',c.label,'started_at',c.started_at),
    'as_of',now(),
    'from',date_from,
    'to',date_to,
    'scope',p_scope,
    'items',items,
    'summary',stats,
    'team',people
  );
end
$function$
;
CREATE OR REPLACE FUNCTION private.workflow_can_view_instance(p_instance_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
  select private.effective_supervisor_role() in ('CFO','Supervisor')
    or exists(select 1 from public.work_items w where w.workflow_instance_id=p_instance_id and ((w.assignee_id=auth.uid() or private.is_delegated_supervisor_for(w.assignee_id)) or (w.reviewer_id=auth.uid() or private.is_delegated_supervisor_for(w.reviewer_id))));
$function$
;
CREATE OR REPLACE FUNCTION private.can_access_task(p_task tasks)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$ select (auth.uid()=p_task.owner_id or private.is_delegated_supervisor_for(p_task.owner_id)) or (auth.uid()=p_task.reviewer_id or private.is_delegated_supervisor_for(p_task.reviewer_id)) or private.current_role() in ('CFO','Supervisor'); $function$
;
alter policy work_items_select on public.work_items using (
 private.current_role() in ('CFO','Supervisor') or private.effective_supervisor_role()='Supervisor'
 or assignee_id=auth.uid() or reviewer_id=auth.uid()
 or private.is_delegated_supervisor_for(assignee_id) or private.is_delegated_supervisor_for(reviewer_id)
);
alter policy work_item_events_select on public.work_item_events using (exists(
 select 1 from public.work_items w where w.id=work_item_events.work_item_id
 and (private.current_role() in ('CFO','Supervisor') or private.effective_supervisor_role()='Supervisor'
 or w.assignee_id=auth.uid() or w.reviewer_id=auth.uid()
 or private.is_delegated_supervisor_for(w.assignee_id) or private.is_delegated_supervisor_for(w.reviewer_id))
));

CREATE OR REPLACE FUNCTION public.get_workcenter_detail_v5(p_work_item_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare w public.work_items%rowtype; actor_role text:=private.current_role(); events jsonb; comments jsonb; extensions jsonb;
begin
 if auth.uid() is null or actor_role is null then raise exception 'NOT_AUTHORIZED'; end if;
 select * into w from public.work_items where id=p_work_item_id;
 if not found then raise exception 'WORK_ITEM_NOT_FOUND'; end if;
 if actor_role not in ('CFO','Supervisor') and auth.uid() is distinct from w.assignee_id and auth.uid() is distinct from w.reviewer_id and auth.uid() is distinct from w.completed_by and not private.is_delegated_supervisor_for(w.assignee_id) and not private.is_delegated_supervisor_for(w.reviewer_id) then raise exception 'NOT_AUTHORIZED'; end if;
 select coalesce(jsonb_agg(e order by e->>'created_at' desc),'[]'::jsonb) into events from (
   select jsonb_build_object('created_at',e.created_at,'event_type',e.event_type,'actor_name',p.full_name,'details',e.details) e
   from public.work_item_events e left join public.profiles p on p.id=e.actor_id where e.work_item_id=w.id
   union all
   select jsonb_build_object('created_at',e.created_at,'event_type',e.event_type,'actor_name',p.full_name,'details',e.details)
   from public.task_activity_events e left join public.profiles p on p.id=e.actor_id where w.source_entity_type='task' and e.task_id::text=w.source_entity_id
 ) a;
 select coalesce(jsonb_agg(jsonb_build_object('body',t.body,'author',p.full_name,'created_at',t.created_at) order by t.created_at desc),'[]'::jsonb) into comments
 from public.task_comments t left join public.profiles p on p.id=t.author_id where w.source_entity_type='task' and t.task_id::text=w.source_entity_id;
 select coalesce(jsonb_agg(jsonb_build_object('status',status,'created_at',created_at,'due_date',requested_due_date,'due_time',requested_due_time,'reason',justification,'note',supervisor_note) order by created_at desc),'[]'::jsonb) into extensions
 from public.task_extension_requests where w.source_entity_type='task' and task_id::text=w.source_entity_id;
 return jsonb_build_object('events',events,'comments',comments,'extensions',extensions);
end $function$
;

CREATE OR REPLACE FUNCTION public.review_finance_task_scored(p_task_id uuid, p_approve boolean, p_quality_score numeric DEFAULT NULL::numeric, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare v_task public.tasks%rowtype; v_role text:=private.current_role(); v_score numeric;
begin
 select * into v_task from public.tasks where id=p_task_id for update; if not found then raise exception 'Task not found'; end if;
 if v_task.status<>'بانتظار المراجعة' then raise exception 'Task is not awaiting review'; end if;
 if (private.is_bank_delegate() and v_task.owner_id=auth.uid()) or (v_task.owner_id is distinct from auth.uid() and (
   select e.actor_id=auth.uid() from public.task_activity_events e
   where e.task_id=p_task_id and e.event_type='TASK_SUBMITTED_FOR_REVIEW'
   order by e.created_at desc,e.id desc limit 1
 )) then raise exception 'DELEGATED_SELF_REVIEW_DENIED';end if; 
 if not (auth.uid()=v_task.reviewer_id or private.is_delegated_supervisor_for(v_task.reviewer_id) or v_role='CFO' or (v_role='Supervisor' and v_task.owner_id<>auth.uid())) then raise exception 'Not authorized to review this task'; end if;
 if p_approve then
   v_score:=p_quality_score; if v_score is null or v_score<0 or v_score>100 then raise exception 'QUALITY_SCORE_REQUIRED_0_100'; end if;
   update public.tasks set status='مكتمل',completed_at=now(),reviewed_at=now(),reviewed_by=auth.uid(),review_note=nullif(trim(coalesce(p_note,'')),''),quality_score=v_score,evaluation_note=nullif(trim(coalesce(p_note,'')),''),evaluated_by=auth.uid(),evaluated_at=now(),updated_at=now() where id=p_task_id;
 else
   update public.tasks set status='قيد التنفيذ',review_requested_at=null,reviewed_at=now(),reviewed_by=auth.uid(),review_note=nullif(trim(coalesce(p_note,'')),''),completed_at=null,quality_score=null,evaluation_note=null,evaluated_by=null,evaluated_at=null,rework_count=coalesce(rework_count,0)+1,updated_at=now() where id=p_task_id;
 end if;
 insert into public.task_activity_events(task_id,actor_id,event_type,details) values(p_task_id,auth.uid(),case when p_approve then 'TASK_APPROVED_SCORED' else 'TASK_RETURNED_FOR_REWORK' end,jsonb_build_object('note',nullif(trim(coalesce(p_note,'')),''),'quality_score',case when p_approve then v_score else null end));
 perform private.notify_task_participants_v4(p_task_id,auth.uid(),case when p_approve then 'TASK_APPROVED' else 'TASK_REWORK' end,case when p_approve then 'تم اعتماد المهمة' else 'تمت إعادة المهمة للعمل' end,v_task.name,'V4:REVIEW:'||p_task_id::text||':'||extract(epoch from now())::bigint::text);
 insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(auth.uid(),case when p_approve then 'APPROVE_TASK_WITH_SCORE' else 'RETURN_TASK_REVIEW' end,'task',p_task_id::text,jsonb_build_object('note',nullif(trim(coalesce(p_note,'')),''),'quality_score',case when p_approve then v_score else null end));
end $function$
;
CREATE OR REPLACE FUNCTION public.review_finance_task(p_task_id uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$ declare v_task public.tasks%rowtype; v_role text:=private.current_role(); begin select * into v_task from public.tasks where id=p_task_id for update; if not found then raise exception 'Task not found'; end if; if v_task.status<>'بانتظار المراجعة' then raise exception 'Task is not awaiting review'; end if; if (private.is_bank_delegate() and v_task.owner_id=auth.uid()) or (v_task.owner_id is distinct from auth.uid() and (
   select e.actor_id=auth.uid() from public.task_activity_events e
   where e.task_id=p_task_id and e.event_type='TASK_SUBMITTED_FOR_REVIEW'
   order by e.created_at desc,e.id desc limit 1
 )) then raise exception 'DELEGATED_SELF_REVIEW_DENIED';end if;  if not (auth.uid()=v_task.reviewer_id or private.is_delegated_supervisor_for(v_task.reviewer_id) or v_role='CFO' or (v_role='Supervisor' and v_task.owner_id<>auth.uid())) then raise exception 'Not authorized to review this task'; end if; if p_approve then update public.tasks set status='مكتمل',completed_at=now(),reviewed_at=now(),reviewed_by=auth.uid(),review_note=nullif(trim(coalesce(p_note,'')),''),updated_at=now() where id=p_task_id; else update public.tasks set status='قيد التنفيذ',review_requested_at=null,reviewed_at=now(),reviewed_by=auth.uid(),review_note=nullif(trim(coalesce(p_note,'')),''),completed_at=null,rework_count=coalesce(rework_count,0)+1,updated_at=now() where id=p_task_id; end if; insert into public.task_activity_events(task_id,actor_id,event_type,details) values(p_task_id,auth.uid(),case when p_approve then 'TASK_APPROVED' else 'TASK_RETURNED_FOR_REWORK' end,jsonb_build_object('note',nullif(trim(coalesce(p_note,'')),''))); insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(auth.uid(),case when p_approve then 'APPROVE_TASK_REVIEW' else 'RETURN_TASK_REVIEW' end,'task',p_task_id::text,jsonb_build_object('note',nullif(trim(coalesce(p_note,'')),''))); end $function$
;
CREATE OR REPLACE FUNCTION public.decide_task_extension(p_request_id uuid, p_decision text, p_note text DEFAULT NULL::text, p_due_date date DEFAULT NULL::date, p_due_time time without time zone DEFAULT NULL::time without time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare v_req public.task_extension_requests%rowtype; v_task public.tasks%rowtype; v_status text; v_date date; v_time time;
begin
 if private.current_role() not in ('CFO','Supervisor') then raise exception 'Only CFO or Supervisor can decide extension requests'; end if;
 select * into v_req from public.task_extension_requests where id=p_request_id for update; if not found then raise exception 'Extension request not found'; end if;
 if v_req.status<>'Pending' then raise exception 'Extension request is already decided'; end if;
 select * into v_task from public.tasks where id=v_req.task_id for update;
 if v_req.requested_by=auth.uid() and v_task.owner_id is distinct from auth.uid() then raise exception 'DELEGATED_SELF_REVIEW_DENIED';end if;
 if p_decision not in ('Approved','Rejected','Needs Clarification') then raise exception 'Invalid decision'; end if;
 v_status:=p_decision;
 if v_status='Approved' then
   v_date:=coalesce(p_due_date,v_req.requested_due_date); v_time:=coalesce(p_due_time,v_req.requested_due_time);
   if private.task_deadline(v_date,v_time)<=now() then raise exception 'Approved deadline must be in the future'; end if;
   update public.tasks set original_due_date=coalesce(original_due_date,due_date),original_due_time=coalesce(original_due_time,due_time),due_date=v_date,due_time=v_time,updated_at=now() where id=v_task.id;
 end if;
 update public.task_extension_requests set status=v_status,supervisor_note=nullif(trim(coalesce(p_note,'')),''),decided_by=auth.uid(),decided_at=now(),updated_at=now() where id=p_request_id;
 insert into public.task_activity_events(task_id,actor_id,event_type,details)
 values(v_task.id,auth.uid(),'EXTENSION_'||upper(replace(v_status,' ', '_')),jsonb_build_object('request_id',p_request_id,'decision',v_status,'note',nullif(trim(coalesce(p_note,'')),''),'approved_due_date',v_date,'approved_due_time',v_time));
 perform private.notify_task_participants_v4(v_task.id,auth.uid(),'EXTENSION_DECIDED','قرار طلب التمديد',v_task.name||' — '||v_status,'V4:EXTENSION_DECISION:'||p_request_id::text||':'||v_status);
 insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
 values(auth.uid(),'DECIDE_TASK_EXTENSION','task',v_task.id::text,jsonb_build_object('request_id',p_request_id,'decision',v_status));
end $function$
;

alter policy tasks_read on public.tasks using ((((owner_id = auth.uid()) OR (reviewer_id = auth.uid()) OR (private."current_role"() = ANY (ARRAY['CFO'::text, 'Supervisor'::text])) OR (EXISTS ( SELECT 1
   FROM leave_delegations ld
  WHERE ((ld.substitute_user_id = auth.uid()) AND (ld.absent_user_id = tasks.owner_id) AND (ld.active = true) AND ((CURRENT_DATE >= ld.date_from) AND (CURRENT_DATE <= ld.date_to))))) OR (private.effective_supervisor_role() = 'Supervisor'::text))) or private.is_delegated_supervisor_for(reviewer_id));
