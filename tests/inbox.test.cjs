const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const src=fs.readFileSync(path.join(__dirname,'../js/il-work-sheets.js'),'utf8'),html=fs.readFileSync(path.join(__dirname,'../index.html'),'utf8'),sql=fs.readFileSync(path.join(__dirname,'../supabase/il-inbox-3.3.26.sql'),'utf8');
test('personal inbox unread filter and category',()=>{const f=new Function('setInterval',src+';return {filter:ilInboxFilter,kind:ilInboxKind}')(()=>{});assert.equal(f.filter([{read_at:null},{read_at:'now'}],'unread').length,1);assert.equal(f.kind('planning_week'),'Weekplanning')});
test('single inbox navigation and recipient-specific planning notifications',()=>{assert.ok(html.includes("const NAV=ilNavigation(AUTH.role,PL,"));assert.ok(html.includes("inbox:['✉','Inbox']"));assert.ok(html.includes("inbox:vInbox"));assert.ok(!html.includes("?ilNoticePanel():"));assert.ok(sql.includes('public.il_work_recipients(p)'));assert.ok(sql.includes('on conflict(recipient,event_key)'));assert.ok(sql.includes('revoke all on function public.il_inbox_event()'))});

test('personal inbox management uses recipient-scoped RPCs and keeps history',()=>{
 const migration=fs.readFileSync(path.join(__dirname,'../supabase/il-inbox-management.sql'),'utf8');
 for(const rpc of ['il_notice_seen_all','il_notice_clear','il_notice_dismiss','il_notice_restore']){
  assert.ok(src.includes("'"+rpc+"'"));assert.ok(migration.includes('function public.'+rpc+'('));
 }
 assert.match(migration,/recipient=auth\.uid\(\)::text and dismissed_at is null/);
 assert.match(migration,/set dismissed_at=coalesce\(dismissed_at,now\(\)\)/);
 assert.ok(!/delete\s+from\s+public\.il_notices/i.test(migration));
 assert.ok(src.includes("pointercancel"));assert.ok(src.includes("Ongedaan maken"));
});

test('swipe reveals a dedicated action underneath the notification surface',()=>{assert.ok(src.includes('il-inbox-surface'));assert.ok(src.includes('il-inbox-swipe-action'));assert.ok(src.includes('IL_INBOX_REVEAL=88'));assert.ok(src.includes('ilInboxSetReveal'));assert.ok(src.includes('il-inbox-row-delete'));assert.ok(!src.includes("g.row.style.transform="))});
