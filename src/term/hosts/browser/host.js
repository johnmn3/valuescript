// The browser host of the VS terminal layer: xterm.js is the terminal — raw is its natural state, and onData hands
// over exactly the bytes a terminal sends. This thread pumps them into a SharedArrayBuffer ring, delivers a resize as
// ESC [ 8 ; rows ; cols t in-band, and writes the guest's output. The guest (worker.js) is the unchanged program.
// Served by serve.py (cross-origin isolation). JavaScript by necessity: vs/term/SCOPE-DECISIONS.md records why.
const term = new Terminal({ cols: 80, rows: 24, convertEol: true });   // convertEol: ONLCR parity
term.open(document.getElementById('t'));
window.term = term;
const SIZE = 1 << 16, sab = new SharedArrayBuffer(16 + SIZE);
const ctl = new Int32Array(sab, 0, 4), data = new Uint8Array(sab, 16), enc = new TextEncoder();
function push(bytes) {
  let wi = Atomics.load(ctl, 0);
  for (const b of bytes) { data[wi % SIZE] = b; wi = (wi + 1) | 0; }
  Atomics.store(ctl, 0, wi); Atomics.notify(ctl, 0);
}
const env = ['VS_TERM=raw', 'COLUMNS=' + term.cols, 'LINES=' + term.rows];
const w = new Worker('worker.js');
w.onmessage = (e) => {
  if (e.data.out) term.write(e.data.out);
  if ('exit' in e.data) { term.write('\r\n[exit ' + e.data.exit + ']\r\n'); window.exitCode = e.data.exit; }
};
w.postMessage({ sab, env, url: 'program.wasm' });
term.onData((s) => push(enc.encode(s)));
term.onResize(({ cols, rows }) => push(enc.encode(`\x1b[8;${rows};${cols}t`)));
term.focus();
