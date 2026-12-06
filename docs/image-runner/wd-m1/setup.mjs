// M1 shared setup: writes the bytecode / closure trees into each module's memory; returns {name: {fib, sum}}
export const N_SUM = 1 << 20;
export function setup(inst) {
  const out = {};
  const fill = (mem) => { const a = new Int32Array(mem.buffer, 0, N_SUM); for (let i = 0; i < N_SUM; i++) a[i] = i & 1023; };
  { const e = inst.aot.exports; fill(e.memory); out.aot = { fib: n => e.fib(n), sum: n => e.sum(n) }; }
  { const e = inst.reg.exports; fill(e.memory); const w = new Int32Array(e.memory.buffer);
    const put = (base, prog) => prog.forEach((ins, k) => { for (let j = 0; j < 4; j++) w[base / 4 + k * 4 + j] = ins[j] ?? 0; });
    const F = 0x500000, S = 0x500100, at = (b, k) => b + 16 * k;
    // fib: r0 = n
    put(F, [[3, 0, 2, at(F, 7)], [2, 1, 0, 1], [4, 2, 1, F], [2, 1, 0, 2], [4, 3, 1, F], [1, 0, 2, 3], [5, 0], [5, 0]]);
    // sum: r0 = n, r1 = i, r2 = acc
    put(S, [[0, 1, 0], [0, 2, 0], [8, 1, 0, at(S, 4)], [5, 2], [6, 3, 1], [1, 2, 2, 3], [7, 1, 1, 1], [9, at(S, 2)]]);
    out.reg = { fib: n => e.fib(n), sum: n => e.sum(n) }; }
  { const e = inst.clo.exports; fill(e.memory); const w = new Int32Array(e.memory.buffer); let p = 0x500000;
    const H = { const: 0, get: 1, set: 2, add: 3, subi: 4, iflt: 5, callself: 6, seq: 7, whilelt: 8, load: 9 };
    const node = (h, a = 0, b = 0, c = 0) => { const at = p; w[at / 4] = H[h]; w[at / 4 + 1] = a; w[at / 4 + 2] = b; w[at / 4 + 3] = c; p += 16; return at; };
    const g0 = node('get', 0);
    const fibRoot = node('iflt', g0, 2, node('const', 0, g0, node('add', node('callself', node('subi', g0, 1)), node('callself', node('subi', g0, 2)))));
    // the pair node for iflt: [_, then, else] -> reuse a 'const' node's b/c fields as the pair (offset 4 = then, 8 = else)
    { const pair = w[fibRoot / 4 + 3]; w[pair / 4 + 1] = g0; w[pair / 4 + 2] = w[pair / 4 + 3]; }
    const sumRoot = node('seq', node('set', 1, node('const', 0)), node('seq', node('set', 2, node('const', 0)),
      node('seq', node('whilelt', 1, 0, node('seq', node('set', 2, node('add', node('get', 2), node('load', node('get', 1)))),
                                                    node('set', 1, node('add', node('get', 1), node('const', 1))))), node('get', 2))));
    out.clo = { fib: n => { e.setroot(fibRoot); return e.run(fibRoot, n); }, sum: n => e.run(sumRoot, n) }; }
  return out;
}
