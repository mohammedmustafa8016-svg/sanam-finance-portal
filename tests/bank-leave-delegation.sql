-- Disposable local fixtures only; the harness rolls this transaction back.
do $$
declare cfo uuid; banker uuid; sub uuid; viewer uuid; lease uuid; account uuid; reserve_account uuid;
 payment_key uuid; task_key uuid; cycle uuid; kind text; expected numeric:=10000; d jsonb;
 today date:=(now() at time zone 'Asia/Riyadh')::date;
begin
 if exists(select 1 from public.profiles where email not like '%@local.invalid') then raise exception 'LOCAL_FIXTURE_REQUIRED';end if;
 select id into strict cfo from public.profiles where role='CFO' limit 1;
 select id into strict banker from public.profiles where role='BankAccountant' limit 1;
 select id into strict sub from public.profiles where role='ARAccountant' limit 1;
 select id into strict viewer from public.profiles where role='Viewer' limit 1;
 perform set_config('request.jwt.claim.sub',cfo::text,true);
 insert into public.user_permissions(user_id,permission_key,allowed) values(sub,'page.banks',false),(sub,'data.bank_balances',false) on conflict(user_id,permission_key) do update set allowed=false;
 insert into public.user_permissions(user_id,permission_key,allowed) values(banker,'page.ownership',true),(sub,'page.ownership',false) on conflict(user_id,permission_key) do update set allowed=excluded.allowed;
 insert into public.leave_delegations(absent_user_id,substitute_user_id,date_from,date_to,created_by)
 values(banker,sub,today,today,cfo) returning id into lease;
 insert into public.bank_accounts(company,bank_name,account_name,balance,account_type)
 values('LOCAL-BANK-DELEGATION','Bank','Operating',expected,'Operational') returning id into account;
 insert into public.bank_accounts(company,bank_name,account_name,balance,account_type)
 values('LOCAL-BANK-DELEGATION','Bank','Protected',100,'Working Capital Reserve') returning id into reserve_account;
 update private.workcenter_cycles set active=false where active;
 insert into private.workcenter_cycles(label,started_at,active) values('LOCAL BANK LEAVE',now()-interval '1 second',true) returning id into cycle;
 insert into public.tasks(name,owner_id,reviewer_id,due_date,due_time,status,priority,created_by,assigned_at,opened_at,opened_by)
 values('LOCAL BANK ASSIGNED TASK',banker,cfo,today+1,'17:00','لم يبدأ','عادي',cfo,now(),now(),cfo) returning id into task_key;
 perform private.ensure_task_workflow_v3(task_key);
 perform set_config('request.jwt.claim.sub',sub::text,true);
 d:=public.get_my_leave_delegation_context();
 if not d->'roles' ? 'BankAccountant' or d->'roles' ? 'Supervisor' then raise exception 'INCORRECT_DELEGATED_ROLE: %',d;end if;
 if jsonb_array_length(d->'delegations')<>0 or jsonb_array_length(d->'bank_delegations')<>1 then raise exception 'SUPERVISOR_CONTEXT_COMPATIBILITY_BROKEN';end if;
 if private.current_role()<>'ARAccountant' then raise exception 'BASE_ROLE_REPLACED';end if;
 if not public.has_user_permission('page.ownership') then raise exception 'CUSTOM_BANK_PERMISSION_NOT_INHERITED';end if;
 if not public.has_user_permission('page.banks') or not public.has_user_permission('data.bank_balances') then raise exception 'BANK_VISIBILITY_NOT_INHERITED';end if;
 if public.has_user_permission('page.permissions') or private.is_supervisor_or_delegate() then raise exception 'BANK_DELEGATE_GOT_ADMIN_OR_SUPERVISOR';end if;
 if not exists(select 1 from public.get_visible_bank_liquidity() where id=account) then raise exception 'BANK_BALANCE_HIDDEN';end if;
 foreach kind in array array['Payment','Bank Action','Refund'] loop
  insert into public.payments(company,beneficiary,amount,due_date,bank_account_id,supervisor_status,cfo_status,status,requested_by,operation_type)
  values('LOCAL-BANK-DELEGATION','Synthetic delegated operation',case when kind='Bank Action' then 0 else 25 end,today,account,'موافق','موافق','معتمد للدفع',cfo,kind) returning id into payment_key;
  perform public.perform_bank_delegated_rpc('execute_payment',jsonb_build_object('p_payment_id',payment_key));
  expected:=expected+case kind when 'Payment' then -25 when 'Refund' then 25 else 0 end;
  if (select balance from public.bank_accounts where id=account) is distinct from expected then raise exception 'DELEGATED_BANK_EFFECT_INVALID: %',kind;end if;
  if not exists(select 1 from public.payments where id=payment_key and executed_by=sub and status='منفذ') then raise exception 'EXECUTOR_NOT_RECORDED';end if;
  if private.current_role()<>'ARAccountant' then raise exception 'BANK_CONTEXT_LEAKED';end if;
 end loop;
 d:=public.perform_bank_delegated_rpc('get_workcenter_dashboard_v5','{"p_scope":"mine","p_filters":{}}');
 if not exists(select 1 from jsonb_array_elements(d->'items') item where item->>'source_id'=task_key::text) then raise exception 'ABSENT_BANKER_TASK_NOT_VISIBLE';end if;
 perform public.perform_bank_delegated_rpc('start_finance_task',jsonb_build_object('p_task_id',task_key));
 perform public.perform_bank_delegated_rpc('submit_finance_task_result',jsonb_build_object('p_task_id',task_key,'p_result_description','Delegated bank task result'));
 if not exists(select 1 from public.tasks where id=task_key and owner_id=banker and status='بانتظار المراجعة') then raise exception 'DELEGATED_TASK_NOT_SUBMITTED';end if;
 perform set_config('request.jwt.claim.sub',cfo::text,true);
 insert into public.tasks(name,owner_id,reviewer_id,due_date,due_time,status,priority,created_by)
 values('LOCAL BANK REVIEW ASSIGNMENT',cfo,banker,today+1,'17:00','بانتظار المراجعة','عادي',cfo) returning id into task_key;
 perform set_config('request.jwt.claim.sub',sub::text,true);
 perform public.perform_bank_delegated_rpc('review_finance_task_scored',jsonb_build_object('p_task_id',task_key,'p_approve',true,'p_quality_score',93));
 if not exists(select 1 from public.tasks where id=task_key and reviewed_by=sub and status='مكتمل') then raise exception 'BANK_REVIEW_ASSIGNMENT_NOT_DELEGATED';end if;
 perform set_config('request.jwt.claim.sub',cfo::text,true);
 insert into public.tasks(name,owner_id,reviewer_id,due_date,due_time,status,priority,created_by)
 values('LOCAL BANK REVIEW SELF DENIAL',sub,banker,today+1,'17:00','بانتظار المراجعة','عادي',cfo) returning id into task_key;
 perform set_config('request.jwt.claim.sub',sub::text,true);
 begin
  perform public.perform_bank_delegated_rpc('review_finance_task_scored',jsonb_build_object('p_task_id',task_key,'p_approve',true,'p_quality_score',93));raise exception 'BANK_DELEGATED_REVIEW_ALLOWED_SELF';
 exception when others then if sqlerrm<>'DELEGATED_SELF_REVIEW_DENIED' then raise;end if;end;
 if not exists(select 1 from public.audit_log where actor_id=sub and action='BANK_DELEGATED_ACTION' and details->>'delegation_id'=lease::text and details->>'absent_user_id'=banker::text) then raise exception 'BANK_DELEGATION_AUDIT_MISSING';end if;
 begin
  perform public.perform_bank_delegated_rpc('supervisor_approve_payment',jsonb_build_object('p_payment_id',payment_key));raise exception 'SUPERVISOR_PRIVILEGE_LEAK';
 exception when others then if sqlerrm<>'DELEGATED_FUNCTION_NOT_ALLOWED' then raise;end if;end;
 begin
  perform public.perform_bank_delegated_rpc('cfo_correct_executed_payment_amount','{}');raise exception 'CFO_PRIVILEGE_LEAK';
 exception when others then if sqlerrm<>'DELEGATED_FUNCTION_NOT_ALLOWED' then raise;end if;end;
 begin
  update public.bank_accounts set balance=90 where id=reserve_account;raise exception 'RESERVE_CFO_GUARD_LOST';
 exception when others then if sqlerrm<>'RESERVE_BALANCE_CFO_ONLY' then raise;end if;end;
 update public.leave_delegations set active=false where id=lease;
 if public.has_user_permission('page.banks') or public.has_user_permission('data.bank_balances') or public.has_user_permission('page.ownership') then raise exception 'CANCELLED_VISIBILITY_RETAINED';end if;
 begin
  perform public.perform_bank_delegated_rpc('execute_payment',jsonb_build_object('p_payment_id',payment_key));raise exception 'CANCELLED_BANK_ROLE_RETAINED';
 exception when others then if sqlerrm<>'BANK_DELEGATION_INACTIVE' then raise;end if;end;
 update public.leave_delegations set active=true,date_from=today-1,date_to=today-1 where id=lease;
 if private.is_bank_delegate() then raise exception 'EXPIRED_BANK_DELEGATION_ACTIVE';end if;
 update public.leave_delegations set date_from=today+1,date_to=today+1 where id=lease;
 if private.is_bank_delegate() then raise exception 'FUTURE_BANK_DELEGATION_ACTIVE';end if;
 update public.leave_delegations set date_from=today,date_to=today,substitute_user_id=viewer where id=lease;
 perform set_config('request.jwt.claim.sub',viewer::text,true);
 if private.is_bank_delegate() then raise exception 'VIEWER_ESCALATED';end if;
 if (select role from public.profiles where id=sub)<>'ARAccountant' or (select role from public.profiles where id=banker)<>'BankAccountant' then raise exception 'STORED_PROFILE_ROLE_CHANGED';end if;
end $$;

-- A Supervisor covering bank tasks retains their own role but cannot review their own delegated work.
do $$
declare cfo uuid; banker uuid; sup uuid; task_key uuid; lease uuid; extension_key uuid; r jsonb;
 today date:=(now() at time zone 'Asia/Riyadh')::date;
begin
 select id into strict cfo from public.profiles where role='CFO' limit 1;
 select id into strict banker from public.profiles where role='BankAccountant' limit 1;
 select id into strict sup from public.profiles where role='Supervisor' limit 1;
 perform set_config('request.jwt.claim.sub',cfo::text,true);
 insert into public.leave_delegations(absent_user_id,substitute_user_id,date_from,date_to,created_by)
 values(banker,sup,today,today,cfo) returning id into lease;
 insert into public.tasks(name,owner_id,reviewer_id,due_date,due_time,status,priority,created_by,assigned_at,opened_at,opened_by)
 values('LOCAL SUPERVISOR COVERING BANK',banker,sup,today+1,'17:00','لم يبدأ','عادي',cfo,now(),now(),cfo) returning id into task_key;
 perform set_config('request.jwt.claim.sub',sup::text,true);
 perform public.perform_bank_delegated_rpc('start_finance_task',jsonb_build_object('p_task_id',task_key));
 r:=public.perform_bank_delegated_rpc('request_task_extension',jsonb_build_object('p_task_id',task_key,'p_requested_due_date',today+2,'p_requested_due_time','17:00','p_justification','Synthetic source delay'));
 extension_key:=(r#>>'{}')::uuid;
 begin perform public.decide_task_extension(extension_key,'Approved');raise exception 'SUPERVISOR_APPROVED_OWN_DELEGATED_EXTENSION';
 exception when others then if sqlerrm<>'DELEGATED_SELF_REVIEW_DENIED' then raise;end if;end;
 perform public.perform_bank_delegated_rpc('submit_finance_task_result',jsonb_build_object('p_task_id',task_key,'p_result_description','Synthetic delegated result'));
 begin perform public.review_finance_task_scored(task_key,true,90);raise exception 'SUPERVISOR_APPROVED_OWN_DELEGATED_RESULT';
 exception when others then if sqlerrm<>'DELEGATED_SELF_REVIEW_DENIED' then raise;end if;end;
 begin perform public.review_finance_task(task_key,true);raise exception 'LEGACY_REVIEW_BYPASSED_DELEGATION_SOD';
 exception when others then if sqlerrm<>'DELEGATED_SELF_REVIEW_DENIED' then raise;end if;end;
 if private.current_role()<>'Supervisor' then raise exception 'SUPERVISOR_ORIGINAL_ROLE_LOST';end if;
 perform set_config('request.jwt.claim.sub',cfo::text,true);
 perform public.review_finance_task_scored(task_key,true,90);
end $$;
