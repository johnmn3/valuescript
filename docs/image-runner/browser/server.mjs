// image-runner spike (REPORT §2j): static server with cross-origin isolation (SharedArrayBuffer for the image's shared memory)
// node server.mjs <port> <jar> <delta-jar> <manifest> <stdin> ; POST /result prints the worker's result line and exits
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path';
const [port, jar, delta, manifest, stdin] = process.argv.slice(2); const here = path.dirname(new URL(import.meta.url).pathname);
const files = { '/': [here + '/index.html', 'text/html'], '/index.html': [here + '/index.html', 'text/html'], '/worker.mjs': [here + '/worker.mjs', 'text/javascript'],
  '/image.jar': [jar, 'application/zip'], '/delta.jar': [delta, 'application/zip'], '/manifest': [manifest, 'text/plain'], '/stdin': [stdin, 'text/plain'] };
http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x'); const h = { 'Cross-Origin-Opener-Policy': 'same-origin', 'Cross-Origin-Embedder-Policy': 'require-corp', 'Cross-Origin-Resource-Policy': 'same-origin', 'Cache-Control': 'no-store' };
  if (req.method === 'POST' && u.pathname === '/result') { let b = ''; req.on('data', (c) => b += c); req.on('end', () => { res.writeHead(200, h); res.end('ok'); console.log('BROWSER-RESULT ' + b); setTimeout(() => process.exit(0), 50); }); return; }
  const f = files[u.pathname]; if (!f) { res.writeHead(404, h); res.end(); return; }
  res.writeHead(200, { ...h, 'Content-Type': f[1], 'Content-Length': fs.statSync(f[0]).size }); fs.createReadStream(f[0]).pipe(res);
}).listen(+port, '127.0.0.1');
