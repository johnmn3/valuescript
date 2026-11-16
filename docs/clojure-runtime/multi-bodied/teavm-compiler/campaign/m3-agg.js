// M3 aggregator: read a V8 .cpuprofile, print top nodes by self time.
const fs = require('fs');
const prof = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const nodes = new Map(prof.nodes.map(n => [n.id, n]));
const self = new Map();
let total = 0;
for (let i = 0; i < prof.samples.length; i++) {
  const dt = (prof.timeDeltas && prof.timeDeltas[i]) || 1000;
  const id = prof.samples[i];
  self.set(id, (self.get(id) || 0) + dt);
  total += dt;
}
const rows = [...self.entries()].map(([id, us]) => {
  const n = nodes.get(id);
  const cf = n.callFrame;
  const name = cf.functionName || '(anon)';
  const url = (cf.url || '').split('/').pop();
  return { name: `${name}${url ? ' @' + url + ':' + (cf.lineNumber + 1) : ''}`, us };
}).sort((a, b) => b.us - a.us);
// merge same-name
const merged = new Map();
for (const r of rows) merged.set(r.name, (merged.get(r.name) || 0) + r.us);
console.log(`TOTAL ${(total / 1000).toFixed(1)} ms samples=${prof.samples.length}`);
[...merged.entries()].sort((a, b) => b[1] - a[1]).slice(0, 30)
  .forEach(([name, us]) => console.log(`${(100 * us / total).toFixed(1)}% ${(us / 1000).toFixed(1)}ms ${name}`));
