const assert=require('node:assert/strict');
const {chromium}=require(process.env.PLAYWRIGHT_PATH||'playwright');
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.CHROME_PATH||'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});
 const pages=[],errors=[];
 const payment={id:'50000000-0000-4000-8000-000000000001',company:'LOCAL LIVE SYNC',beneficiary:'Shared payment',amount:1250,
  operation_type:'Payment',due_date:new Date().toISOString().slice(0,10),status:'بانتظار اعتماد المشرف',supervisor_status:'معلق',cfo_status:'معلق',created_at:new Date().toISOString(),documents_status:'مكتمل'};
 try{
  for(const role of ['CFO','Supervisor']){
   const page=await browser.newPage({viewport:{width:1440,height:1000}});pages.push(page);
   page.on('pageerror',e=>errors.push(e.message));
   await page.exposeFunction('sharedPayments',()=>[structuredClone(payment)]);
   await page.exposeFunction('sharedApprove',async kind=>{
    if(kind==='supervisor_approve_payment'){payment.supervisor_status='موافق';payment.status='بانتظار اعتماد CFO';}
    if(kind==='execute_payment'){payment.status='منفذ';payment.executed_at=new Date().toISOString();}
    for(const other of pages)await other.evaluate(()=>{for(const entry of window.liveHandlers||[])if(entry.table==='payments')entry.fn();});
    return {data:null,error:null};
   });
   await page.addInitScript(()=>{
    window.liveHandlers=[];window.liveSubscriptions=[];window.paymentReads=0;
    Object.defineProperty(window,'supabase',{configurable:true,set(lib){
     const create=lib.createClient;lib.createClient=function(...args){
      const client=create.apply(this,args),from=client.from.bind(client),rpc=client.rpc.bind(client);
      client.from=function(table){if(table!=='payments')return from(table);
       const q={select(){return this},order(){return this},then(resolve,reject){window.paymentReads++;return window.sharedPayments().then(data=>({data,error:null})).then(resolve,reject);}};return q;};
      client.rpc=async function(name,args){if(['supervisor_approve_payment','execute_payment'].includes(name))return window.sharedApprove(name);return rpc(name,args);};
      client.channel=()=>{const handlers=[];const ch={on(type,filter,fn){const entry={...filter,fn};handlers.push(entry);window.liveHandlers.push(entry);return ch;},
       subscribe(fn){if(fn){window.liveSubscriptions.push(fn);setTimeout(()=>fn('SUBSCRIBED'),0);}return ch;},handlers};return ch;};
      client.removeChannel=ch=>{window.liveHandlers=window.liveHandlers.filter(x=>!ch.handlers.includes(x));};
      return client;
     };Object.defineProperty(window,'supabase',{value:lib,writable:true,configurable:true});
    }});
   });
   await page.route('**/*',route=>new URL(route.request().url()).hostname==='127.0.0.1'?route.continue():route.abort());
   await page.goto('http://127.0.0.1:4173');
   await page.waitForSelector('[data-work-item]');
   await page.evaluate(async role=>{await fixtureSetRole(role);applyAccess();openPage('payments','Payments');await reloadAll();},role);
  }
  const [cfo,supervisor]=pages;
  await cfo.waitForFunction(()=>document.getElementById('financeSyncStatus')?.dataset.state==='ready');
  await supervisor.locator('[onclick^="supervisorApprove("]').click();
  await cfo.waitForFunction(()=>payments[0]?.supervisor_status==='موافق');
  assert.equal(await cfo.locator('[onclick^="cfoApprove("]').count(),1,'CFO approval appears without a reload');
  assert.equal(await cfo.evaluate(()=>document.querySelector('.section.active').id),'payments');
  await cfo.evaluate(()=>showModal('Unsaved draft','<input id="liveDraft" value="Do not lose this draft">'));
  payment.status='منفذ';payment.executed_at=new Date().toISOString();
  await cfo.evaluate(()=>{for(const entry of liveHandlers)if(entry.table==='payments')entry.fn();});
  await cfo.waitForFunction(()=>document.getElementById('financeSyncStatus').dataset.state==='deferred');
  assert.equal(await cfo.locator('#liveDraft').inputValue(),'Do not lose this draft');
  assert.equal(await cfo.evaluate(()=>payments[0].status),'بانتظار اعتماد CFO','Open draft postpones re-render');
  await cfo.evaluate(()=>closeModal());
  await cfo.waitForFunction(()=>payments[0]?.status==='منفذ');
  assert.equal(await cfo.evaluate(()=>document.querySelector('.section.active').id),'payments');
  // A burst of related database events becomes one snapshot request.
  await cfo.waitForTimeout(3200);
  const reads=await cfo.evaluate(()=>paymentReads);
  await cfo.evaluate(()=>{for(let i=0;i<30;i++)for(const entry of liveHandlers)if(entry.table==='payments')entry.fn();});
  await cfo.waitForTimeout(2200);
  assert.ok((await cfo.evaluate(()=>paymentReads))-reads<=2,'Burst coalesced');
  // Catch up after a dropped connection, without navigating away.
  payment.amount=1500;
  await cfo.evaluate(()=>{for(const fn of liveSubscriptions){fn('CHANNEL_ERROR');fn('SUBSCRIBED');}});
  await cfo.waitForFunction(()=>payments[0]?.amount===1500);
  await cfo.evaluate(()=>{openPage('banks','Banks');financeLiveSync.request();});
  await cfo.waitForTimeout(3500);
  assert.equal(await cfo.evaluate(()=>document.querySelector('.section.active').id),'banks');
  await cfo.evaluate(()=>showAuth());
  assert.equal(await cfo.evaluate(()=>liveHandlers.length),0,'Logout removes subscriptions');
  assert.deepEqual(errors,[]);
  console.log('PASS: two independent users; Supervisor approval appears for CFO automatically; draft retained; event burst coalesced; reconnect catches up; page retained; logout cleanup.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
