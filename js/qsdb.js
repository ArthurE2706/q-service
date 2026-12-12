/* Kleine laag bovenop Supabase: documenten per tabel, met live updates.
   Biedt dezelfde simpele interface (collection/doc/onSnapshot/set/update/delete) als de app verwacht. */
function qsEqualJSON(a,b){
  if(a===b)return true;
  if(a==null||b==null||typeof a!==typeof b||typeof a!=='object')return false;
  if(Array.isArray(a)!==Array.isArray(b))return false;
  if(Array.isArray(a))return a.length===b.length&&a.every((x,i)=>qsEqualJSON(x,b[i]));
  const ak=Object.keys(a),bk=Object.keys(b);
  return ak.length===bk.length&&ak.every(k=>Object.hasOwn(b,k)&&qsEqualJSON(a[k],b[k]));
}
window.QSDB = {
  make(SB, uid) {
    const T = ['members', 'projects', 'items'], cache = {}, loadP = {}, L = {}, chans = [], loading = {}, channels = {}; let closed=false;
    T.forEach(t => { cache[t] = new Map(); L[t] = new Set(); });
    const snap = (t, f) => ({ docs: [...cache[t]].filter(([id, d]) => !f || d[f[0]] === f[1]).map(([id, d]) => ({ id, data: () => d })) });
    const emit = t => L[t].forEach(l => { try { l.cb(snap(t, l.f)); } catch (e) { console.error(e); } });
    const fail = (t, e) => L[t].forEach(l => l.err && l.err(e));
    const change=(t,id,value)=>{if(value===undefined)cache[t].delete(id);else cache[t].set(id,value);if(loading[t])loading[t].set(id,value);emit(t)};
    const load = t => loadP[t] || (loadP[t] = (async () => {
      loading[t]=new Map();
      try {
        if(!channels[t]){
          const ch = SB.channel('rt-' + t + '-' + uid + '-' + Date.now()).on('postgres_changes', { event: '*', schema: 'public', table: t }, p => {
            if(!closed)change(t,p.eventType==='DELETE'?p.old.id:p.new.id,p.eventType==='DELETE'?undefined:p.new.data);
          }).subscribe();
          channels[t]=ch;chans.push(ch);
        }
        const rows=new Map();let last=null;
        for(;;){
          let q=SB.from(t).select('id,data').order('id',{ascending:true}).limit(250);
          if(last!==null)q=q.gt('id',last);
          const {data,error}=await q;
          if(error||!Array.isArray(data))throw error||Error('Onvolledige gegevens');
          if(!data.length)break;
          data.forEach(r=>rows.set(r.id,r.data));
          const next=data[data.length-1].id;if(!next||next===last)throw Error('Onvolledige gegevens');last=next;
        }
        if(closed)return;
        loading[t].forEach((value,id)=>{if(value===undefined)rows.delete(id);else rows.set(id,value)});
        cache[t]=rows;emit(t);
      } catch(e){loadP[t]=null;if(!closed)fail(t,e)}
      finally{delete loading[t]}
    })());
    const col = (t, f) => ({
      where: (field, op, val) => col(t, [field, val]),
      onSnapshot(cb, err) {
        const l = { cb, err, f }; L[t].add(l);
        load(t).then(() => { if (L[t].has(l)) cb(snap(t, f)); });
        return () => L[t].delete(l);
      }
    });
    const doc = path => {
      const [t, id] = path.split('/');
      const undo = prev => change(t,id,prev);
      return {
        async set(o) {
          const prev = cache[t].get(id); change(t,id,o);
          try {
            const { error } = await SB.from(t).upsert({ id, data: o, updated_at: new Date().toISOString() });
            if (error) throw error;
          } catch (e) { if (cache[t].get(id) === o) undo(prev); throw e; }
        },
        async update(patch) {
          const prev = cache[t].get(id), optimistic = prev ? { ...prev, ...patch } : undefined;
          if (optimistic) change(t,id,optimistic);
          try {
            const { data, error } = await SB.rpc('patch_doc', { tbl: t, did: id, p: patch });
            if (error || !data) throw error || new Error('Geen toegang');
          } catch (e) { if (optimistic && cache[t].get(id) === optimistic) undo(prev); throw e; }
        },
        // Compare the planning state observed by the user, then atomically compare the
        // full server document when writing. No new RPC or database privilege needed.
        async guardedUpdate(expected,patch) {
          const {data:row,error}=await SB.from(t).select('id,data,updated_at').eq('id',id).maybeSingle();
          if(error)throw error;
          if(!row||!row.data||!row.updated_at)throw Error('Opdracht niet beschikbaar');
          const stale=Object.keys(expected).some(k=>!qsEqualJSON(row.data[k]??null,expected[k]??null));
          if(stale){change(t,id,row.data);throw Error('Opdracht intussen gewijzigd')}
          const next={...row.data,...patch};
          const before=cache[t].get(id);
          let guard=SB.from(t).update({data:next,updated_at:new Date().toISOString()}).eq('id',id).eq('updated_at',row.updated_at);
          guard=Number.isInteger(row.data.ilOrderRev)?guard.eq('data->>ilOrderRev',String(row.data.ilOrderRev)):guard.eq('data',JSON.stringify(row.data));
          const {data:written,error:writeError}=await guard.select('id,data');
          if(writeError)throw writeError;
          if(!written||written.length!==1)throw Error('Opdracht intussen gewijzigd; vernieuw het scherm');
          if(cache[t].get(id)===before)change(t,id,written[0].data);
          return written[0].data;
        },
        async delete() {
          const prev = cache[t].get(id); change(t,id,undefined);
          try {
            const { data, error } = await SB.from(t).delete().eq('id', id).select('id');
            if (error || !data || !data.length) throw error || new Error('Geen toegang');
          } catch (e) { if (!cache[t].has(id)) undo(prev); throw e; }
        }
      };
    };
    const names = {}; let namesAt = 0;
    const user = {
      id: async () => uid,
      isOwner: async () => false,
      profiles: async ids => {
        await load('members');
        const miss = ids.filter(i => !(cache.members.get(i) || {}).naam && !(i in names));
        if (miss.length && Date.now() - namesAt > 30000) {
          namesAt = Date.now();
          try { const { data, error } = await SB.rpc('member_names'); if (!error && data) data.forEach(r => { names[r.id] = r.naam || ''; }); } catch (e) {}
        }
        return Object.fromEntries(ids.map(i => [i, { name: (cache.members.get(i) || {}).naam || names[i] || '' }]));
      }
    };
    return { db: { collection: t => col(t), doc }, user, close() { closed=true;chans.forEach(c => { try { SB.removeChannel(c); } catch (e) {} }); } };
  }
};
