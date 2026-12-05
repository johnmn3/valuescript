// The browser mesh's page (mesh.html, or a program's own page served with --mesh, whose dom.js tag serve.vs points
// here): the page host dom.js, unchanged, with one more vs.host family — `mesh`, the ES module mesh.js — and the mesh
// program (mesh.vs, /program.wasm on a mesh site) as dom.js's page program. dom.js serves the mesh program every family
// it serves any page program (evedom, timer, fetch, storage, random, worker); mesh.vs builds the threads through `mesh`
// and relays their vs.host ops and the page's events to them (NOTES.md §The browser mesh). Nothing is decided here.
//
// For a driver: window.__meshState 'running' | 'done' | 'error'; window.__meshResult {code, wallMs} once the mesh
// program exits (dom.js's window.exitCode), or {error}; window.__meshOut() the threads' output so far, as they wrote it
// (mesh.js shows it through window.__meshShow: on #out when the page has one, and the console); window.__meshLog()
// every line the page logged (the mesh program's own text — its `vs-mesh:` lines — is dom.js's console.log). Without
// cross-origin isolation there is no SharedArrayBuffer and no shared memory: the page fails, named, and dom.js is not
// started.
(() => {
  const here = document.currentScript.src, outEl = () => document.getElementById('out');
  let outText = '', logText = '';
  const t0 = performance.now(), log = console.log.bind(console);
  console.log = (...a) => { const s = a.map(String).join(' '); logText += s.endsWith('\n') ? s : s + '\n'; log(...a); };
  window.__meshShow = (s) => { outText += s; const el = outEl(); if (el) el.textContent += s; console.log(s); };
  window.__meshState = 'running';
  window.__meshResult = null;
  window.__meshOut = () => outText;
  window.__meshLog = () => logText;
  const end = (r) => { if (window.__meshState !== 'running') return; window.__meshResult = r;
    window.__meshState = r.error ? 'error' : 'done'; if (window.__meshStopAll) window.__meshStopAll();
    log('[mesh-end ' + JSON.stringify(r) + ']'); };
  if (typeof SharedArrayBuffer === 'undefined' || !window.crossOriginIsolated) {
    window.__meshShow('vs-mesh: crash: the page is not cross-origin isolated (COOP/COEP): no SharedArrayBuffer, no shared memory, no mesh\n');
    end({ error: 'not cross-origin isolated' });
    return;
  }
  // dom.js reports the page program's exit as window.exitCode = code
  let code;
  Object.defineProperty(window, 'exitCode', { configurable: true, get: () => code,
    set: (c) => { code = c; end({ code: c, wallMs: Math.round(performance.now() - t0) }); } });
  window.vsHostModules = { ...(window.vsHostModules || {}), mesh: new URL('mesh.js', here).href };
  const s = document.createElement('script');
  s.src = new URL('dom.js', here).href;
  s.onerror = () => end({ error: 'the page host dom.js did not load' });
  document.head.appendChild(s);
})();
