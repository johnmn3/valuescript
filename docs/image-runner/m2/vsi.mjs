// ModI IR (VSI2) reader: a JS port of vs-interp.c ir_read (format only; no new IR)
export function readVsi(buf) {
  const u8 = new Uint8Array(buf.buffer || buf, buf.byteOffset || 0, buf.byteLength), dv = new DataView(u8.buffer, u8.byteOffset, u8.byteLength);
  let p = 0; const dec = new TextDecoder('latin1');
  const r32 = () => { const v = dv.getUint32(p, true); p += 4; return v; };
  const r64 = () => { const lo = BigInt(r32()); return lo | (BigInt(r32()) << 32n); };
  const rbytes = () => { const n = r32(); const b = u8.subarray(p, p + n); p += (n + 3) & ~3; return b; };
  const rstr = () => dec.decode(rbytes());
  const cexpr = () => ({ kind: r32(), v: r64() });
  if (dec.decode(u8.subarray(0, 4)) !== 'VSI2') throw new Error('not VSI2'); p = 4;
  const M = {}; const nisa = r32(); M.isa = []; for (let k = 0; k < nisa; k++) M.isa.push(rstr());
  M.sigs = []; const ns = r32(); for (let k = 0; k < ns; k++) M.sigs.push(rstr());
  M.imports = []; const ni = r32(); for (let k = 0; k < ni; k++) M.imports.push({ module: rstr(), name: rstr(), kind: r32(), sig: rstr() });
  M.exports = []; const ne = r32(); for (let k = 0; k < ne; k++) M.exports.push({ name: rstr(), kind: r32(), index: r32() });
  M.nfi = r32(); M.nf = r32(); M.fsig = []; for (let f = 0; f < M.nf; f++) M.fsig.push(r32());
  M.ngi = r32(); M.ng = r32(); M.gletter = []; M.ginit = [];
  for (let g = M.ngi; g < M.ng; g++) { const w = r32(); M.gletter[g] = w & 0xff; M.ginit[g] = cexpr(); }
  M.ntabi = r32(); M.ntab = r32(); M.tabs = []; for (let t = 0; t < M.ntab; t++) M.tabs.push([r32(), r32()]);
  M.ntagi = r32(); M.ntag = r32(); M.tagl = []; for (let t = 0; t < M.ntag; t++) M.tagl.push(rstr());
  M.nmemi = r32(); M.nmem = r32(); M.mems = []; for (let m = 0; m < M.nmem; m++) M.mems.push({ init: r32(), max: r32(), shared: r32() });
  M.data = []; const nd = r32(); for (let s = 0; s < nd; s++) M.data.push({ active: r32(), mem: r32(), off: cexpr(), bytes: rbytes().slice() });
  M.elem = []; const nel = r32(); for (let e = 0; e < nel; e++) { const el = { kind: r32(), table: r32(), off: cexpr(), n: r32() }; el.items = new Int32Array(u8.slice(p, p + 4 * el.n).buffer); p += 4 * el.n; M.elem.push(el); }
  M.start = dv.getInt32(p, true); p += 4;
  const nfd = r32(); if (nfd !== M.nf - M.nfi) throw new Error('function count mismatch');
  M.F = [];
  for (let i = 0; i < nfd; i++) {
    const F = { fidx: M.nfi + i };
    if (r32() !== 0) { F.why = rstr(); M.F.push(F); continue; }
    F.nparams = r32(); F.nlocals = r32(); F.nslots = r32(); const ncs = r32(); F.callsigs = []; for (let k = 0; k < ncs; k++) F.callsigs.push(r32());
    const nc = r32(); F.code = new Uint32Array(u8.slice(p, p + 4 * nc).buffer); p += 4 * nc; M.F.push(F);
  }
  return M;
}
