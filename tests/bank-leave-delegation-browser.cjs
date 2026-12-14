const assert=require('node:assert/strict');const {chromium}=require(process.env.PLAYWRIGHT_PATH||'playwright');
(async()=>{const b=await chromium.launch({executablePath:process.env.CHROME_PATH||'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});try{
 const p=await b.newPage({viewport:{width:1440,height:1000}}),errors=[];p.on('pageerror',e=>errors.push(e.message));
 await p.addInitScript(()=>{window.bankDelegate=true;window.delegatedCalls=[];
 Object.defineProperty(window,'supabase',{configurable:true,set(lib){const make=lib.createClient;lib.createClient=function(...args){const c=make.apply(this,args),rpc=c.rpc.bind(c);
 c.rpc=async(name,args={})=>{
 if(name==='get_my_leave_delegation_context')return {data:{user_id:profile?.id,roles:window.bankDelegate?['BankAccountant']:[],delegations:[],bank_delegations:window.bankDelegate?[{role:'BankAccountant',full_name:'Absent Bank Accountant',absent_user_id:'00000000-0000-0000-0000-000000000003',date_from:'2026-12-14',date_to:'2026-12-14',expires_at:new Date(Date.now()+3600000).toISOString()}]:[],functions:[],bank_functions:['execute_payment','record_reserve_movement','record_reserve_restoration_v3','get_workcenter_dashboard_v5','get_visible_bank_liquidity','get_bank_account_directory','get_finance_team_performance']}};
 if(name==='get_my_permissions')return {data:[{permission_key:'page.banks',allowed:window.bankDelegate},{permission_key:'data.bank_balances',allowed:window.bankDelegate}]};
 if(name==='perform_bank_delegated_rpc'){window.delegatedCalls.push(args);return rpc(args.p_function,args.p_arguments);}
 return rpc(name,args);};return c;};Object.defineProperty(window,'supabase',{value:lib,writable:true,configurable:true});}});});
 await p.route('**/*',r=>new URL(r.request().url()).hostname==='127.0.0.1'?r.continue():r.abort());await p.goto('http://127.0.0.1:4173');await p.waitForSelector('[data-work-item]');
 await p.evaluate(async()=>{profile={...profile,role:'ARAccountant',finance_team:true};window.fixtureRole='ARAccountant';await loadMyPermissions();applyAccess();});
 assert.equal(await p.evaluate(()=>profile.role),'ARAccountant');
 assert.equal(await p.evaluate(()=>hasFinanceRole('BankAccountant')),true);
 assert.equal(await p.evaluate(()=>hasFinanceRole('ARAccountant')),true);
 assert.equal(await p.evaluate(()=>hasFinanceRole('Supervisor')),false);
 assert.equal(await p.evaluate(()=>hasFinanceRole('CFO')),false);
 assert.equal(await p.evaluate(()=>canPage('banks')&&canBankBalances()),true);
 assert.equal(await p.locator('#wcDailyPlanBtn').isVisible(),false);
 const actions=await p.evaluate(()=>paymentActions({id:'synthetic',operation_type:'Payment',supervisor_status:'موافق',cfo_status:'موافق',status:'معتمد للدفع'}));
 assert.ok(actions.includes('executePayment'));assert.ok(!actions.includes('supervisorApprove'));assert.ok(!actions.includes('cfoApprove'));
 await p.evaluate(()=>sb.rpc('execute_payment',{p_payment_id:'synthetic'}));
 assert.equal(await p.evaluate(()=>delegatedCalls.at(-1).p_function),'execute_payment');
 assert.ok((await p.locator('#leaveDelegationNotice').textContent()).includes('محاسب البنوك'));
 await p.evaluate(async()=>{window.bankDelegate=false;await refreshLeaveDelegationAccess();});
 assert.equal(await p.evaluate(()=>hasFinanceRole('BankAccountant')),false);
 assert.equal(await p.evaluate(()=>canPage('banks')||canBankBalances()),false);
 assert.equal(await p.evaluate(()=>profile.role),'ARAccountant');
 assert.deepEqual(errors,[]);
 console.log('PASS: automatic Bank Accountant duties, original AR role retained, execution button/RPC, no Supervisor/CFO escalation, banner and revocation without manual permission edits.');
}finally{await b.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
