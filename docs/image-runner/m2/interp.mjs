// A JS interpreter of ModI's IR (the existing ISA, vs-interp.c's semantics), for hosts that cannot compile wasm at run time
// (workerd handlers). It reads the .vsi that `vs-aot --ir` writes; it adds no IR. Ops outside the subset throw "unsupported op".
import { readVsi } from './vsi.mjs';
const M32 = 0xffffffff;
export class Trap extends Error {}
export function instantiate(buf, { imports, memory, globals }) {
  const M = readVsi(buf); const NAME = M.isa; const mem = memory; const ISA = {}; NAME.forEach((n, i) => (ISA[n] = i));
  const gv = []; // imported globals: WebAssembly.Global objects; defined: {value}
  let gi = 0; for (let g = 0; g < M.ngi; g++) gv[g] = globals[g];
  const ceval = (c) => (c.kind === 0 ? c.v : c.kind === 1 ? BigInt(gv[Number(c.v)].value >>> 0) : 0n);
  for (let g = M.ngi; g < M.ng; g++) gv[g] = { value: Number(BigInt.asIntN(32, ceval(M.ginit[g]))) };
  const hostFns = []; for (const im of M.imports) if (im.kind === 0) hostFns.push(imports[im.module][im.name]);
  const dvOf = () => new DataView(mem.buffer);
  const fn = (fidx, args) => { // args: JS numbers (i32 as signed)
    if (fidx < M.nfi) return hostFns[fidx](...args);
    const F = M.F[fidx - M.nfi]; if (!F.code) throw new Error('function not interpretable: ' + F.why);
    const buf = new ArrayBuffer(8 * F.nslots), I = new Int32Array(buf), U = new Uint32Array(buf), D = new Float64Array(buf);
    for (let k = 0; k < args.length; k++) { if (typeof args[k] === 'number' && Number.isInteger(args[k])) { I[2 * k] = args[k]; I[2 * k + 1] = 0; } else D[k] = args[k]; }
    return exec(F, I, U, D);
  };
  const exec = (F, I, U, D) => {
    const code = F.code; let pc = 0; let dv = dvOf();
    const si = (k) => I[2 * code[pc + k]], su = (k) => U[2 * code[pc + k]];
    const wi = (k, x) => { const s = 2 * code[pc + k]; I[s] = x | 0; I[s + 1] = 0; };
    const ea = (a, off) => { const x = U[2 * code[pc + a]] + code[pc + off]; return x; };
    const chk = (x, n) => { if (x + n > mem.buffer.byteLength) throw new Trap('out of bounds memory access'); };
    for (;;) {
      const op = NAME[code[pc]];
      switch (op) {
        case 'UNREACHABLE': throw new Trap('unreachable');
        case 'BR': pc = code[pc + 1]; continue;
        case 'BRIF': pc = si(1) ? code[pc + 2] : pc + 3; continue;
        case 'BRIFNOT': pc = si(1) ? pc + 3 : code[pc + 2]; continue;
        case 'BRTABLE': { const i = su(1), n = code[pc + 2]; pc = code[pc + 3 + (i < n ? i : n)]; continue; }
        case 'RET': return I[2 * code[pc + 1]];
        case 'RET0': return undefined;
        case 'LOOP': pc += 1; continue;
        case 'CALL': {
          const f = code[pc + 2], n = code[pc + 3], args = [];
          const sg = M.sigs[M.fsig[f]], pr = sg.split(':')[0], res = sg.split(':')[1];
          for (let k = 0; k < n; k++) args.push(pr[k] === 'd' ? D[code[pc + 4 + k]] : I[2 * code[pc + 4 + k]]);
          const r = fn(f, args);
          if (res === 'i') wi(1, r); else if (res === 'd') D[code[pc + 1]] = r;
          pc += 4 + n; continue;
        }
        case 'MOV': { const a = code[pc + 1], b = code[pc + 2]; I[2 * a] = I[2 * b]; I[2 * a + 1] = I[2 * b + 1]; pc += 3; continue; }
        case 'CONST32': wi(1, code[pc + 2]); pc += 3; continue;
        case 'SELECT': { const a = code[pc + 1], b = si(4) ? code[pc + 2] : code[pc + 3]; I[2 * a] = I[2 * b]; I[2 * a + 1] = I[2 * b + 1]; pc += 5; continue; }
        case 'GGET': wi(1, gv[code[pc + 2]].value); pc += 3; continue;
        case 'GSET': gv[code[pc + 1]].value = si(2); pc += 3; continue;
        case 'LD32': { const a = ea(2, 3); chk(a, 4); wi(1, dv.getInt32(a, true)); pc += 4; continue; }
        case 'LD8U': { const a = ea(2, 3); chk(a, 1); wi(1, dv.getUint8(a)); pc += 4; continue; }
        case 'LD8S32': { const a = ea(2, 3); chk(a, 1); wi(1, dv.getInt8(a)); pc += 4; continue; }
        case 'LD16U': { const a = ea(2, 3); chk(a, 2); wi(1, dv.getUint16(a, true)); pc += 4; continue; }
        case 'LD16S32': { const a = ea(2, 3); chk(a, 2); wi(1, dv.getInt16(a, true)); pc += 4; continue; }
        case 'ST8': { const a = ea(1, 3); chk(a, 1); dv.setUint8(a, si(2) & 0xff); pc += 4; continue; }
        case 'ST16': { const a = ea(1, 3); chk(a, 2); dv.setUint16(a, si(2) & 0xffff, true); pc += 4; continue; }
        case 'ST32': { const a = ea(1, 3); chk(a, 4); dv.setInt32(a, si(2), true); pc += 4; continue; }
        case 'MSIZE': wi(1, mem.buffer.byteLength / 65536); pc += 2; continue;
        case 'MGROW': { let r; try { r = mem.grow(su(2)); } catch (e) { r = -1; } dv = dvOf(); wi(1, r); pc += 3; continue; }
        case 'MFILL': { const d = su(1), n = su(3); chk(d, n); new Uint8Array(mem.buffer).fill(si(2) & 0xff, d, d + n); pc += 4; continue; }
        case 'MCOPY': { const d = su(1), s2 = su(2), n = su(3); chk(s2, n); chk(d, n); new Uint8Array(mem.buffer).copyWithin(d, s2, s2 + n); pc += 4; continue; }
        case 'I32_EQZ': wi(1, si(2) === 0); pc += 3; continue;
        case 'I32_EQ': wi(1, si(2) === si(3)); pc += 4; continue;
        case 'I32_NE': wi(1, si(2) !== si(3)); pc += 4; continue;
        case 'I32_LT_S': wi(1, si(2) < si(3)); pc += 4; continue;
        case 'I32_LT_U': wi(1, su(2) < su(3)); pc += 4; continue;
        case 'I32_GT_S': wi(1, si(2) > si(3)); pc += 4; continue;
        case 'I32_GT_U': wi(1, su(2) > su(3)); pc += 4; continue;
        case 'I32_LE_S': wi(1, si(2) <= si(3)); pc += 4; continue;
        case 'I32_LE_U': wi(1, su(2) <= su(3)); pc += 4; continue;
        case 'I32_GE_S': wi(1, si(2) >= si(3)); pc += 4; continue;
        case 'I32_GE_U': wi(1, su(2) >= su(3)); pc += 4; continue;
        case 'I32_ADD': wi(1, (si(2) + si(3)) | 0); pc += 4; continue;
        case 'I32_SUB': wi(1, (si(2) - si(3)) | 0); pc += 4; continue;
        case 'I32_MUL': wi(1, Math.imul(si(2), si(3))); pc += 4; continue;
        case 'I32_AND': wi(1, si(2) & si(3)); pc += 4; continue;
        case 'I32_OR': wi(1, si(2) | si(3)); pc += 4; continue;
        case 'I32_XOR': wi(1, si(2) ^ si(3)); pc += 4; continue;
        case 'I32_SHL': wi(1, si(2) << (si(3) & 31)); pc += 4; continue;
        case 'I32_SHR_S': wi(1, si(2) >> (si(3) & 31)); pc += 4; continue;
        case 'I32_SHR_U': wi(1, si(2) >>> (si(3) & 31)); pc += 4; continue;
        case 'I32_DIV_S': { const b = si(3); if (!b) throw new Trap('integer divide by zero'); if (si(2) === -2147483648 && b === -1) throw new Trap('integer overflow'); wi(1, (si(2) / b) | 0); pc += 4; continue; }
        case 'I32_DIV_U': { const b = su(3); if (!b) throw new Trap('integer divide by zero'); wi(1, Math.floor(su(2) / b) | 0); pc += 4; continue; }
        case 'I32_REM_S': { const b = si(3); if (!b) throw new Trap('integer divide by zero'); wi(1, b === -1 ? 0 : si(2) % b); pc += 4; continue; }
        case 'I32_REM_U': { const b = su(3); if (!b) throw new Trap('integer divide by zero'); wi(1, (su(2) % b) | 0); pc += 4; continue; }
        case 'I32_ADD_I': wi(1, (si(2) + (code[pc + 3] | 0)) | 0); pc += 4; continue;
        case 'I32_MUL_I': wi(1, Math.imul(si(2), code[pc + 3] | 0)); pc += 4; continue;
        case 'I32_AND_I': wi(1, si(2) & code[pc + 3]); pc += 4; continue;
        case 'I32_OR_I': wi(1, si(2) | code[pc + 3]); pc += 4; continue;
        case 'I32_XOR_I': wi(1, si(2) ^ code[pc + 3]); pc += 4; continue;
        case 'I32_SHL_I': wi(1, si(2) << (code[pc + 3] & 31)); pc += 4; continue;
        case 'I32_SHR_S_I': wi(1, si(2) >> (code[pc + 3] & 31)); pc += 4; continue;
        case 'I32_SHR_U_I': wi(1, si(2) >>> (code[pc + 3] & 31)); pc += 4; continue;
        case 'I32_EQ_I': wi(1, si(2) === (code[pc + 3] | 0)); pc += 4; continue;
        case 'I32_NE_I': wi(1, si(2) !== (code[pc + 3] | 0)); pc += 4; continue;
        case 'I32_LT_S_I': wi(1, si(2) < (code[pc + 3] | 0)); pc += 4; continue;
        case 'I32_LT_U_I': wi(1, su(2) < code[pc + 3]); pc += 4; continue;
        case 'I32_GT_S_I': wi(1, si(2) > (code[pc + 3] | 0)); pc += 4; continue;
        case 'I32_GT_U_I': wi(1, su(2) > code[pc + 3]); pc += 4; continue;
        case 'I32_LE_S_I': wi(1, si(2) <= (code[pc + 3] | 0)); pc += 4; continue;
        case 'I32_LE_U_I': wi(1, su(2) <= code[pc + 3]); pc += 4; continue;
        case 'I32_GE_S_I': wi(1, si(2) >= (code[pc + 3] | 0)); pc += 4; continue;
        case 'I32_GE_U_I': wi(1, su(2) >= code[pc + 3]); pc += 4; continue;
        case 'BR_EQ': pc = si(1) === si(2) ? code[pc + 3] : pc + 4; continue;
        case 'BR_NE': pc = si(1) !== si(2) ? code[pc + 3] : pc + 4; continue;
        case 'BR_LT_S': pc = si(1) < si(2) ? code[pc + 3] : pc + 4; continue;
        case 'BR_LT_U': pc = su(1) < su(2) ? code[pc + 3] : pc + 4; continue;
        case 'BR_GT_S': pc = si(1) > si(2) ? code[pc + 3] : pc + 4; continue;
        case 'BR_GT_U': pc = su(1) > su(2) ? code[pc + 3] : pc + 4; continue;
        case 'BR_LE_S': pc = si(1) <= si(2) ? code[pc + 3] : pc + 4; continue;
        case 'BR_LE_U': pc = su(1) <= su(2) ? code[pc + 3] : pc + 4; continue;
        case 'BR_GE_S': pc = si(1) >= si(2) ? code[pc + 3] : pc + 4; continue;
        case 'BR_GE_U': pc = su(1) >= su(2) ? code[pc + 3] : pc + 4; continue;
        case 'BR_EQ_I': pc = si(1) === (code[pc + 2] | 0) ? code[pc + 3] : pc + 4; continue;
        case 'BR_NE_I': pc = si(1) !== (code[pc + 2] | 0) ? code[pc + 3] : pc + 4; continue;
        case 'BR_LT_S_I': pc = si(1) < (code[pc + 2] | 0) ? code[pc + 3] : pc + 4; continue;
        case 'BR_LT_U_I': pc = su(1) < code[pc + 2] ? code[pc + 3] : pc + 4; continue;
        case 'BR_GT_S_I': pc = si(1) > (code[pc + 2] | 0) ? code[pc + 3] : pc + 4; continue;
        case 'BR_GT_U_I': pc = su(1) > code[pc + 2] ? code[pc + 3] : pc + 4; continue;
        case 'BR_LE_S_I': pc = si(1) <= (code[pc + 2] | 0) ? code[pc + 3] : pc + 4; continue;
        case 'BR_LE_U_I': pc = su(1) <= code[pc + 2] ? code[pc + 3] : pc + 4; continue;
        case 'BR_GE_S_I': pc = si(1) >= (code[pc + 2] | 0) ? code[pc + 3] : pc + 4; continue;
        case 'BR_GE_U_I': pc = su(1) >= code[pc + 2] ? code[pc + 3] : pc + 4; continue;
        case 'BRG': pc = gv[code[pc + 1]].value ? code[pc + 2] : pc + 3; continue;
        case 'BRGNOT': pc = gv[code[pc + 1]].value ? pc + 3 : code[pc + 2]; continue;
        default: throw new Error('unsupported op ' + op + ' at ' + pc + ' in function ' + F.fidx);
      }
    }
  };
  const exps = {}; for (const e of M.exports) if (e.kind === 0) exps[e.name] = (...a) => fn(e.index, a);
  return { exports: exps, M };
}
