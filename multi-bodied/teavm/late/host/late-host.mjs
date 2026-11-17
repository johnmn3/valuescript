// Host side of the 3a late-module path (C2 item 6).
//
// Per-backend compile knobs: the wasmtime C host (wasmtime_host.c / late_host.c
// and compile-probe.sh) defaults to official-API Cranelift opt-level=s and
// single-pass regalloc. This Node / V8 host does not take those flags;
// TurboFan compilation is unchanged.
//
// The in-image compiler (spike.late.LateCompiler, running inside the TeaVM
// Wasm GC image) emits a "late object": the bridge imports it needs, its static
// globals, and one Wasm function body per JVM method. This file links it:
// the module is given the frozen base's own type definitions (the closure of
// rec groups the bridges touch, re-indexed, byte-for-byte the same shapes) so
// its (ref null $java.lang.Object) IS the base's type, imports the bridges
// straight from the base instance's exports, and is instantiated synchronously.
//
//   const late = lateHost(wasmPath);
//   TeaVM.wasmGC.load(wasmPath, { installImports(o) { late.install(o); ... } })
//   late.attach(teavm)            // after load, before the first eval
import fs from 'node:fs';

function readBase(u8) {
  let p = 8;
  const uleb = () => { let r = 0, s = 0, b; do { b = u8[p++]; r += (b & 0x7f) * 2 ** s; s += 7; } while (b & 0x80); return r; };
  const sleb = () => { let r = 0, s = 0, b; do { b = u8[p++]; r |= (b & 0x7f) << s; s += 7; } while (b & 0x80); if (s < 32 && (b & 0x40)) r |= (~0 << s); return r; };
  const name = () => { const n = uleb(); const s = new TextDecoder().decode(u8.subarray(p, p + n)); p += n; return s; };
  const valtype = () => { const b = u8[p]; if (b === 0x63 || b === 0x64) { p++; return { ref: b, ht: sleb() }; } p++; return { prim: b }; };
  const storage = () => { const b = u8[p]; if (b === 0x78 || b === 0x77) { p++; return { prim: b }; } return valtype(); };
  const comptype = () => {
    const k = u8[p++];
    if (k === 0x60) { const ps = []; for (let i = uleb(); i > 0; i--) ps.push(valtype()); const rs = []; for (let i = uleb(); i > 0; i--) rs.push(valtype()); return { k, ps, rs }; }
    if (k === 0x5f) { const fs = []; for (let i = uleb(); i > 0; i--) { const t = storage(); fs.push({ t, mut: u8[p++] }); } return { k, fs }; }
    if (k === 0x5e) { const t = storage(); return { k, t, mut: u8[p++] }; }
    throw new Error('late-host: comptype 0x' + k.toString(16));
  };
  const subtype = () => {
    const b = u8[p];
    if (b === 0x50 || b === 0x4f) { p++; const sup = []; for (let i = uleb(); i > 0; i--) sup.push(uleb()); return { sub: b, sup, c: comptype() }; }
    return { sub: 0, sup: [], c: comptype() };
  };
  const out = { groups: [], typeGroup: [], types: [], funcTypes: [], exports: new Map(), tags: [], importedFuncs: 0 };
  while (p < u8.length) {
    const id = u8[p++]; const size = uleb(); const end = p + size;
    if (id === 1) {
      let idx = 0;
      for (let g = uleb(); g > 0; g--) {
        const grp = { first: idx, rec: false, members: [] };
        if (u8[p] === 0x4e) { p++; grp.rec = true; for (let m = uleb(); m > 0; m--) grp.members.push(subtype()); }
        else grp.members.push(subtype());
        for (const m of grp.members) { out.types[idx] = m; out.typeGroup[idx] = out.groups.length; idx++; }
        out.groups.push(grp);
      }
    } else if (id === 2) {
      for (let n = uleb(); n > 0; n--) {
        name(); name(); const kind = u8[p++];
        if (kind === 0) { out.funcTypes.push(uleb()); out.importedFuncs++; }
        else if (kind === 1) { valtype(); const f = u8[p++]; uleb(); if (f & 1) uleb(); }
        else if (kind === 2) { const f = u8[p++]; uleb(); if (f & 1) uleb(); }
        else if (kind === 3) { valtype(); p++; }
        else if (kind === 4) { p++; out.tags.push(uleb()); }
      }
    } else if (id === 3) { for (let n = uleb(); n > 0; n--) out.funcTypes.push(uleb()); }
    else if (id === 13) { for (let n = uleb(); n > 0; n--) { p++; out.tags.push(uleb()); } }
    else if (id === 7) { for (let n = uleb(); n > 0; n--) { const nm = name(); const kind = u8[p++]; out.exports.set(nm, { kind, idx: uleb() }); } }
    p = end;
  }
  return out;
}

const uleb = (n, a) => { do { let b = n & 0x7f; n = Math.floor(n / 128); if (n) b |= 0x80; a.push(b); } while (n); return a; };
const sleb = (n, a) => { for (;;) { const b = n & 0x7f; n >>= 7; if ((n === 0 && !(b & 0x40)) || (n === -1 && (b & 0x40))) { a.push(b); return a; } a.push(b | 0x80); } };
const str = (s, a) => { const b = new TextEncoder().encode(s); uleb(b.length, a); for (const x of b) a.push(x); return a; };
const sec = (id, body, a) => { a.push(id); uleb(body.length, a); for (const x of body) a.push(x); };

function contractOf(base) {
  const fnType = (nm) => { const e = base.exports.get(nm); if (!e || e.kind !== 0) throw new Error('late-host: base export missing ' + nm); return base.funcTypes[e.idx]; };
  const objT = base.types[fnType('lr_gf')].c.ps[0].ht;
  const tagE = base.exports.get('teavm.javaException');
  if (!tagE) throw new Error('late-host: base exports no teavm.javaException tag');
  const tagT = base.tags[tagE.idx];
  const thrT = base.types[tagT].c.ps[0].ht;
  // rec-group closure of everything the late modules can name
  const want = new Set();
  const need = (ti) => {
    if (ti < 0) return;
    const g = base.typeGroup[ti];
    if (want.has(g)) return;
    want.add(g);
    for (const m of base.groups[g].members) {
      for (const s of m.sup) need(s);
      const c = m.c;
      const vt = (v) => { if (v.ref) need(v.ht); };
      if (c.k === 0x60) { c.ps.forEach(vt); c.rs.forEach(vt); }
      else if (c.k === 0x5f) c.fs.forEach((f) => vt(f.t));
      else vt(c.t);
    }
  };
  need(objT); need(thrT); need(tagT);
  const bridgeTypes = new Map();
  for (const [nm, e] of base.exports) {
    if (e.kind === 0 && (nm.startsWith('lb') || nm.startsWith('lr_'))) { const t = base.funcTypes[e.idx]; need(t); bridgeTypes.set(nm, t); }
  }
  const groups = [...want].sort((a, b) => a - b);
  const remap = new Map();
  let n = 0;
  for (const g of groups) for (let i = 0; i < base.groups[g].members.length; i++) remap.set(base.groups[g].first + i, n++);
  const R = (ti) => { const r = remap.get(ti); if (r === undefined) throw new Error('late-host: type ' + ti + ' outside the closure'); return r; };
  const encV = (v, a) => { if (v.ref) { a.push(v.ref); sleb(v.ht < 0 ? v.ht : R(v.ht), a); } else a.push(v.prim); };
  const encSub = (m, a) => {
    if (m.sub) { a.push(m.sub); uleb(m.sup.length, a); for (const s of m.sup) uleb(R(s), a); }
    const c = m.c; a.push(c.k);
    if (c.k === 0x60) { uleb(c.ps.length, a); c.ps.forEach((v) => encV(v, a)); uleb(c.rs.length, a); c.rs.forEach((v) => encV(v, a)); }
    else if (c.k === 0x5f) { uleb(c.fs.length, a); for (const f of c.fs) { encV(f.t, a); a.push(f.mut); } }
    else { encV(c.t, a); a.push(c.mut); }
  };
  const payload = [];
  for (const g of groups) {
    const grp = base.groups[g];
    if (grp.rec) { payload.push(0x4e); uleb(grp.members.length, payload); }
    for (const m of grp.members) encSub(m, payload);
  }
  const imp = new Map();
  for (const [nm, t] of bridgeTypes) imp.set(nm, R(t));
  return { nGroups: groups.length, nTypes: n, payload, objIdx: R(objT), thrIdx: R(thrT), tagType: R(tagT), imp };
}

export function lateHost(wasmPath, opts = {}) {
  const bytes = opts.bytes || new Uint8Array(fs.readFileSync(wasmPath));
  let contract = null, baseExports = null;
  const L = [];
  let buf = new Uint8Array(1 << 16), bn = 0;
  const stats = { modules: 0, bytes: 0, linkMs: 0 };
  const aotFns = new Map();
  let partsLoaded = 0;
  const C = () => { if (!contract) { const t0 = performance.now(); contract = contractOf(readBase(bytes)); stats.contractMs = performance.now() - t0; stats.contractTypes = contract.nTypes; } return contract; };

  function link(cls) {
    const c = C();
    const { m, nf } = assemble(buf.subarray(0, bn), c);
    const t0 = performance.now();
    const mod = new WebAssembly.Module(new Uint8Array(m));
    const inst = new WebAssembly.Instance(mod, { b: baseExports, late: dyn });
    stats.linkMs += performance.now() - t0;
    stats.modules++; stats.bytes += m.length;
    if (stats.modules === 1) console.log(`LATE-CONTRACT types=${c.nTypes} groups=${c.nGroups} payload-bytes=${c.payload.length} bridges=${c.imp.size} contract-ms=${stats.contractMs.toFixed(1)} first-link-ms=${(performance.now() - t0).toFixed(2)}`);
    if (opts.memEvery && stats.modules % opts.memEvery === 0) {
      const mu = process.memoryUsage();
      console.log(`LATE-MEM modules=${stats.modules} rss-mb=${(mu.rss / 1048576).toFixed(1)} heap-mb=${(mu.heapUsed / 1048576).toFixed(1)} ext-mb=${(mu.external / 1048576).toFixed(1)} link-ms-total=${stats.linkMs.toFixed(0)}`);
    }
    const fns = []; for (let k = 0; k < nf; k++) fns.push(inst.exports['f' + k]);
    L[cls] = fns;
    if (opts.dump) fs.writeFileSync(`${opts.dump}/late-${cls}.wasm`, new Uint8Array(m));
  }

  /** late object (blob) -> module bytes against contract c */
  function assemble(u8, c) {
    let p = 0;
    const ru = () => { let r = 0, s = 0, b; do { b = u8[p++]; r += (b & 0x7f) * 2 ** s; s += 7; } while (b & 0x80); return r; };
    const rs = () => { const n = ru(); const s = new TextDecoder().decode(u8.subarray(p, p + n)); p += n; return s; };
    const imports = []; for (let n = ru(); n > 0; n--) imports.push(rs());
    const globals = []; for (let n = ru(); n > 0; n--) globals.push(u8[p++]);
    const funcs = [];
    for (let n = ru(); n > 0; n--) { const sig = rs(); const len = ru(); funcs.push({ sig, body: u8.subarray(p, p + len) }); p += len; }
    const vt = (ch, a) => {
      if (ch === 'O') { a.push(0x63); sleb(c.objIdx, a); }
      else a.push({ I: 0x7f, J: 0x7e, F: 0x7d, D: 0x7c }[ch]);
    };
    const own = new Map();
    const ownTypes = [];
    const ownType = (sig) => { if (!own.has(sig)) { own.set(sig, c.nTypes + ownTypes.length); ownTypes.push(sig); } return own.get(sig); };
    for (const f of funcs) ownType(f.sig);
    // open world: "late:<field>:<sig>" imports come from the host's dynamic-dispatch functions, typed by their own signature
    for (const nm of imports) if (nm.startsWith('late:')) ownType(nm.slice(nm.indexOf(':', 5) + 1));
    const ts = [];
    uleb(c.nGroups + ownTypes.length, ts);
    for (const x of c.payload) ts.push(x);
    for (const sig of ownTypes) {
      const [ps, rs2] = sig.split('>');
      ts.push(0x60); uleb(ps.length, ts); for (const ch of ps) vt(ch, ts);
      uleb(rs2.length, ts); for (const ch of rs2) vt(ch, ts);
    }
    const m = [0, 0x61, 0x73, 0x6d, 1, 0, 0, 0];
    sec(1, ts, m);
    const ib = []; uleb(imports.length + 1, ib);
    for (const nm of imports) {
      if (nm.startsWith('late:')) {
        const k = nm.indexOf(':', 5);
        str('late', ib); str(nm.slice(5, k), ib); ib.push(0); uleb(own.get(nm.slice(k + 1)), ib);
        continue;
      }
      const t = c.imp.get(nm);
      if (t === undefined) throw new Error('late-host: base has no export ' + nm);
      str('b', ib); str(nm, ib); ib.push(0); uleb(t, ib);
    }
    str('b', ib); str('teavm.javaException', ib); ib.push(4, 0); uleb(c.tagType, ib);
    sec(2, ib, m);
    const fb = []; uleb(funcs.length, fb); for (const f of funcs) uleb(own.get(f.sig), fb); sec(3, fb, m);
    if (globals.length) {
      const gb = []; uleb(globals.length, gb);
      for (const k of globals) {
        if (k === 0) { gb.push(0x63); sleb(c.objIdx, gb); gb.push(1, 0xd0); sleb(c.objIdx, gb); }
        else if (k === 1) gb.push(0x7f, 1, 0x41, 0);
        else if (k === 2) gb.push(0x7e, 1, 0x42, 0);
        else if (k === 3) gb.push(0x7d, 1, 0x43, 0, 0, 0, 0);
        else gb.push(0x7c, 1, 0x44, 0, 0, 0, 0, 0, 0, 0, 0);
        gb.push(0x0b);
      }
      sec(6, gb, m);
    }
    const eb = []; uleb(funcs.length, eb);
    funcs.forEach((f, k) => { str('f' + k, eb); eb.push(0); uleb(imports.length + k, eb); });
    sec(7, eb, m);
    const cb = []; uleb(funcs.length, cb);
    for (const f of funcs) { uleb(f.body.length, cb); for (const x of f.body) cb.push(x); }
    sec(10, cb, m);
    return { m, nf: funcs.length };
  }

  const late = {
    put: (b) => { if (bn === buf.length) { const nb = new Uint8Array(buf.length * 2); nb.set(buf); buf = nb; } buf[bn++] = b; },
    objIdx: () => C().objIdx,
    thrIdx: () => C().thrIdx,
    link: (cls) => {
      try { link(cls); return 0; }
      catch (e) { console.log('LATE-LINK-FAIL class ' + cls + ' ' + (e && e.message)); if (opts.dump) fs.writeFileSync(`${opts.dump}/late-fail-${cls}.bin`, buf.slice(0, bn)); return 1; }
      finally { bn = 0; }
    },
    s0: (c, m) => { L[c][m](); },
  };
  // open world (G2.4): calls through run-time interfaces / to run-time statics, from late modules
  const dyn = {
    d: (...xs) => { const k = xs.pop(), c = xs.pop(); const v = baseExports.lr_vt(xs[0], c, k); return L[v >>> 16][v & 0xffff](...xs); },
    s: (...xs) => { const m = xs.pop(), c = xs.pop(); return L[c][m](...xs); },
  };
  // host shape methods (spike.late.Hosts.t<sig>): (class, function, self, args...) into the late module
  const tramp = (c, m, ...xs) => L[c][m](...xs);
  const lateImports = new Proxy(late, { get(t, k) {
    if (k in t) return t[k];
    if (typeof k === 'string' && k.startsWith('x:')) {
      return (...args) => {
        const fn = aotFns.get(k);
        if (!fn) throw new Error('late-host: unbound AOT import ' + k);
        try {
          const r = fn(...args);
          return r;
        } catch (e) {
          console.error('LATE-AOT-CALL-FAIL ' + k + ' nargs=' + args.length + ' ' + e);
          throw e;
        }
      };
    }
    if (typeof k === 'string' && k[0] === 't' && k.includes('>')) return tramp;
    return undefined;
  } });
  for (let k = 0; k <= 21; k++) {
    const as = Array.from({ length: k }, (_, i) => 'a' + i);
    late['c' + k] = new Function('L', `return (c, m, s${as.map((a) => ', ' + a).join('')}) => L[c][m](s${as.map((a) => ', ' + a).join('')});`)(L);
  }
  return {
    install(importObj) { importObj.late = lateImports; },
    attach(teavm) { baseExports = teavm.instance.exports; },
    assembleModule(blob) { return new Uint8Array(assemble(blob, C()).m); },
    loadPartitions(dir) {
      if (!baseExports) throw new Error('late-host: attach() before loadPartitions');
      // kept sync for host simplicity
      const man = JSON.parse(fs.readFileSync(dir.replace(/\/+$/,'') + '/manifest.json', 'utf8'));
      for (const p of man) {
        if (!p.methods || !p.methods.length) continue;
        let file = p.file;
        if (!fs.existsSync(file)) {
          const base = dir.replace(/\/+$/,'') + '/' + (file.split('/').pop());
          file = base;
        }
        const bytes = new Uint8Array(fs.readFileSync(file));
        const inst = new WebAssembly.Instance(new WebAssembly.Module(bytes), { b: baseExports, late: dyn });
        partsLoaded++;
        for (const m of p.methods) {
          const fn = inst.exports[m.export];
          if (typeof fn !== 'function') throw new Error('late-host: missing export ' + m.export + ' for ' + m.xname);
          aotFns.set(m.xname, fn);
        }
      }
      console.log('LATE-AOT modules=' + partsLoaded + ' imports-bound=' + aotFns.size);
      stats.aotModules = partsLoaded; stats.aotImports = aotFns.size;
    },
    contractIdx() { const c = C(); return [c.objIdx, c.thrIdx]; },
    /** compile-only check of a late object against this base (no instance needed): null or the error */
    validate(blob) { try { new WebAssembly.Module(new Uint8Array(assemble(blob, C()).m)); return null; } catch (e) { return String(e && e.message); } },
    stats,
  };
}
