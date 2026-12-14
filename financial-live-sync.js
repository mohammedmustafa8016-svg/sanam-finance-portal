/* Refresh authorized snapshots across the portal; events never supply display data. */
(() => {
 'use strict';
 const tables = ['payments','bank_accounts','bank_reserve_movements','tasks','work_items',
  'task_comments','task_extension_requests','task_notifications','monthly_close_tasks',
  'imprest_funds','imprest_funding_requests','imprest_ledger_entries','imprest_settlements',
  'imprest_refunds','reserve_restoration_allocations','adhoc_activities','finance_policies',
  'finance_policy_acknowledgements','leave_delegations','finance_workday_sessions',
  'team_capacity_settings','ownership_matrix'];
 let owner=null,channel=null,timer=null,poll=null,pending=false,online=false;
 let refreshing=false,background=false,stopped=false,queued=Promise.resolve(),reads=0;
 let generation=0,lastAttempt=0,lastSuccess=Date.now();
 const originalReload=reloadAll;
 const originalRender=renderAll;
 const text=(ar,en)=>currentLang==='en'?en:ar;
 const appVisible=()=>!!profile?.id && !document.getElementById('app')?.classList.contains('hidden');
 function status(kind) {
  let el=document.getElementById('financeSyncStatus');
  if(!el){const host=document.getElementById('userRole')?.parentElement;if(!host)return;
   el=document.createElement('span');el.id='financeSyncStatus';el.className='muted';
   el.style.cssText='display:block;font-size:11px';el.setAttribute('role','status');
   el.setAttribute('aria-live','polite');host.appendChild(el);}
  const messages={
   ready:text('التحديث المباشر متصل','Live updates connected'),
   updating:text('جارٍ تحديث البيانات…','Updating data…'),
   deferred:text('توجد تحديثات؛ ستظهر بعد إغلاق النافذة الحالية','Updates pending; they will appear after this dialog closes'),
   retry:text('إعادة الاتصال؛ التحديث التلقائي مستمر','Reconnecting; automatic refresh remains active'),
   offline:text('لا يوجد اتصال؛ سيُستكمل التحديث عند عودته','Offline; updates will resume when connected')
  };
  el.textContent=messages[kind]||'';el.hidden=!appVisible();el.dataset.state=kind;
 }
 function blocked() {
  return !!document.querySelector('.modal-bg.show,#wcDetailShell,[role="dialog"][aria-modal="true"],.filter-popover') ||
   (typeof wcV5!=='undefined' && wcV5.busy);
 }
 function snapshotUI() {
  const root=document.querySelector('.section.active'),focus=document.activeElement;
  return {page:root?.id,content:document.querySelector('.main .content')?.scrollTop,
   fields:[...(root?.querySelectorAll('input,select,textarea')||[])].map((node,index)=>({
    node,index,id:node.id,value:node.value,checked:node.checked,focus:node===focus,
    start:node.selectionStart,end:node.selectionEnd
   })),
   scrolls:[...(root?.querySelectorAll('.table-wrap,.wc-table-scroll')||[])].map(node=>({node,left:node.scrollLeft,top:node.scrollTop}))};
 }
 function restoreUI(saved) {
  const root=document.querySelector('.section.active');if(root?.id!==saved.page)return;
  const fields=[...root.querySelectorAll('input,select,textarea')];
  for(const item of saved.fields){
   const node=item.node.isConnected?item.node:item.id?document.getElementById(item.id):fields[item.index];
   if(!node||!root.contains(node)||node.type==='file')continue;
   if(node.tagName!=='SELECT'||[...node.options].some(x=>x.value===item.value))node.value=item.value;
   if(['checkbox','radio'].includes(node.type))node.checked=item.checked;
   if(item.focus){node.focus({preventScroll:true});if(typeof item.start==='number'&&typeof node.setSelectionRange==='function'){try{node.setSelectionRange(item.start,item.end)}catch{}}}
  }
  const content=document.querySelector('.main .content');if(content)content.scrollTop=saved.content||0;
  for(const item of saved.scrolls)if(item.node.isConnected){item.node.scrollLeft=item.left;item.node.scrollTop=item.top;}
 }
 renderAll=function(...args){
  if(!background)return originalRender.apply(this,args);
  const saved=snapshotUI();const result=originalRender.apply(this,args);restoreUI(saved);return result;
 };
 function enqueue(args,automatic) {
  const user=profile?.id,epoch=generation;
  const run=queued.catch(()=>{}).then(async()=>{
   if(!user||profile?.id!==user||epoch!==generation)return false;
   if(automatic&&(document.hidden||blocked()||navigator.onLine===false)){pending=true;return false;}
   reads++;
   try{
    background=automatic;
    await originalReload(...args);
    if(automatic && epoch===generation && profile?.id===user){
     const page=document.querySelector('.section.active')?.id;
     if(page==='workflow'&&typeof loadWorkflowCenter==='function')await loadWorkflowCenter(workflowScope);
     if(page==='reservev2'&&typeof loadReserveReconciliationV2Shadow==='function')await loadReserveReconciliationV2Shadow();
    }
    lastSuccess=Date.now();return true;
   }finally{background=false;reads--;}
  });
  queued=run;return run;
 }
 reloadAll=function(...args){return enqueue(args,false);};
 async function flush() {
  timer=null;
  if(!pending||refreshing||!appVisible()||document.hidden)return;
  if(navigator.onLine===false){status('offline');return;}
  if(blocked()){status('deferred');return;}
  if(reads){schedule(500);return;}
  const wait=3000-(Date.now()-lastAttempt);if(wait>0){schedule(wait);return;}
  const epoch=generation;
  refreshing=true;pending=false;lastAttempt=Date.now();status('updating');
  try{
   const done=await enqueue([],true);
   if(epoch===generation)status(done?(online?'ready':'retry'):'deferred');
  }catch(error){
   if(epoch===generation){pending=true;status(navigator.onLine===false?'offline':'retry');}
   console.warn('Portal automatic refresh failed',error?.message||'Refresh failed');
  }finally{
   if(epoch===generation){refreshing=false;if(pending)schedule(3000);}
  }
 }
 function schedule(delay=650) {
  if(timer!==null||!owner)return;
  timer=setTimeout(()=>void flush(),delay);
 }
 function request() {if(!owner)return;pending=true;schedule();}
 function stop() {
  generation++;owner=null;online=false;pending=false;refreshing=false;
  clearTimeout(timer);clearInterval(poll);timer=null;poll=null;
  const old=channel;channel=null;if(old)void sb.removeChannel(old);
  status('');
 }
 function start() {
  if(!appVisible())return;
  if(owner===profile.id){if(pending)schedule();return;}
  stop();owner=profile.id;stopped=false;const epoch=generation;
  // Retire Work Center's page-only listener; this channel updates every page.
  if(typeof wcV5!=='undefined'){
   if(wcV5.channel){void sb.removeChannel(wcV5.channel);wcV5.channel=null;}
   if(wcV5.poll){clearInterval(wcV5.poll);wcV5.poll=null;}
   clearTimeout(wcV5.refreshTimer);
  }
  try{
   let next=sb.channel('finance-portal-'+owner);
   for(const table of tables)next=next.on('postgres_changes',{event:'*',schema:'public',table},()=>{if(epoch!==generation)return;if(table==='leave_delegations'&&typeof refreshLeaveDelegationAccess==='function'){void Promise.resolve().then(()=>refreshLeaveDelegationAccess()).catch(()=>{}).finally(request);}else request();});
   channel=next;
   next.subscribe(state=>{
    if(epoch!==generation)return;
    online=state==='SUBSCRIBED';
    status(online?'ready':navigator.onLine===false?'offline':'retry');
    if(online)request(); // Recover changes made before subscribing or while disconnected.
   });
  }catch{status('retry');}
  poll=setInterval(()=>{
   if(!appVisible()||document.hidden)return;
   if(pending){schedule();return;}
   if(Date.now()-lastSuccess>=(online?60000:15000))request();
  },2000);
 }
 window.financeLiveSync={request,start,stop};
 for(const name of ['applyAccess','openPage']){
  const previous=window[name];window[name]=function(...args){const result=previous.apply(this,args);start();return result;};
 }
 const previousAuth=showAuth;
 showAuth=function(...args){stop();return previousAuth.apply(this,args);};
 const previousLanguage=applyLanguage;
 applyLanguage=function(...args){const result=previousLanguage.apply(this,args);if(owner)status(pending&&blocked()?'deferred':online?'ready':'retry');return result;};
 for(const name of ['closeModal','closeWorkCenterDetail']){
  const previous=window[name];if(typeof previous!=='function')continue;
  window[name]=function(...args){const result=previous.apply(this,args);if(pending)schedule(0);return result;};
 }
 document.addEventListener('visibilitychange',()=>{if(!document.hidden){start();request();}});
 window.addEventListener('online',()=>{start();request();});
 window.addEventListener('offline',()=>status('offline'));
 window.addEventListener('focus',()=>{start();request();});
 start();
})();
