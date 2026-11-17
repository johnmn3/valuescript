import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
// no asm dep: parse class methods ourselves
function methodsOf(buf) {
  const u16 = (p) => (buf[p] << 8) | buf[p+1];
  const u32 = (p) => (u16(p)<<16)|u16(p+2);
  let p = 8;
  const ncp = u16(p); p += 2;
  const cp = new Array(ncp);
  for (let i = 1; i < ncp; i++) {
    const t = buf[p++];
    if (t === 1) { const l = u16(p); p += 2; cp[i] = buf.toString('utf8', p, p+l); p += l; }
    else if (t === 5 || t === 6) { p += 8; i++; }
    else if (t === 7 || t === 8 || t === 16 || t === 19 || t === 20) p += 2;
    else if (t === 15) p += 3;
    else p += 4;
  }
  p += 6; // acc, this, super
  const ni = u16(p); p += 2 + 2*ni;
  const nf = u16(p); p += 2;
  for (let i = 0; i < nf; i++) {
    p += 6;
    const na = u16(p); p += 2;
    for (let a = 0; a < na; a++) { const l = u32(p+2); p += 6+l; }
  }
  const nm = u16(p); p += 2;
  const out = [];
  for (let i = 0; i < nm; i++) {
    const acc = u16(p); const name = cp[u16(p+2)]; const desc = cp[u16(p+4)]; p += 6;
    const na = u16(p); p += 2;
    for (let a = 0; a < na; a++) { const l = u32(p+2); p += 6+l; }
    const ACC_ABSTRACT = 0x0400, ACC_NATIVE = 0x0100;
    if (acc & ACC_ABSTRACT) continue;
    if (acc & ACC_NATIVE) continue;
    if (name === '<init>') continue;
    out.push({ name, desc, key: name + desc });
  }
  return out;
}
export { methodsOf };
