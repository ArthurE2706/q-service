/* Kleine laag bovenop Supabase: documenten per tabel, met live updates.
   Biedt dezelfde simpele interface (collection/doc/onSnapshot/set/update/delete) als de app verwacht. */
window.QSDB = {
  make(SB, uid) {
    const T = ['members', 'projects', 'items'], cache = {}, loadP = {}, L = {}, chans = [];
    T.forEach(t => { cache[t] = new Map(); L[t] = new Set(); });
    const snap = (t, f) => ({ docs: [...cache[t]].filter(([id, d]) => !f || d[f[0]] === f[1]).map(([id, d]) => ({ id, data: () => d })) });
    const emit = t => L[t].forEach(l => { try { l.cb(snap(t, l.f)); } catch (e) { console.error(e); } });
    const fail = (t, e) => L[t].forEach(l => l.err && l.err(e));
    const load = t => loadP[t] || (loadP[t] = (async () => {
      try {
        const ch = SB.channel('rt-' + t + '-' + uid + '-' + Date.now()).on('postgres_changes', { event: '*', schema: 'public', table: t }, p => {
          if (p.eventType === 'DELETE') cache[t].delete(p.old.id); else cache[t].set(p.new.id, p.new.data);
          emit(t);
        }).subscribe();
        chans.push(ch);
        const { data, error } = await SB.from(t).select('id,data');
        if (error) throw error;
        cache[t] = new Map(data.map(r => [r.id, r.data]));
        emit(t);
      } catch (e) { loadP[t] = null; fail(t, e); }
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
      const undo = prev => { prev ? cache[t].set(id, prev) : cache[t].delete(id); emit(t); };
      return {
        async set(o) {
          const prev = cache[t].get(id); cache[t].set(id, o); emit(t);
          try {
            const { error } = await SB.from(t).upsert({ id, data: o, updated_at: new Date().toISOString() });
            if (error) throw error;
          } catch (e) { if (cache[t].get(id) === o) undo(prev); throw e; }
        },
        async update(patch) {
          const prev = cache[t].get(id), optimistic = prev ? { ...prev, ...patch } : undefined;
          if (optimistic) { cache[t].set(id, optimistic); emit(t); }
          try {
            const { data, error } = await SB.rpc('patch_doc', { tbl: t, did: id, p: patch });
            if (error || !data) throw error || new Error('Geen toegang');
          } catch (e) { if (optimistic && cache[t].get(id) === optimistic) undo(prev); throw e; }
        },
        async delete() {
          const prev = cache[t].get(id); cache[t].delete(id); emit(t);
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
    return { db: { collection: t => col(t), doc }, user, close() { chans.forEach(c => { try { SB.removeChannel(c); } catch (e) {} }); } };
  }
};
