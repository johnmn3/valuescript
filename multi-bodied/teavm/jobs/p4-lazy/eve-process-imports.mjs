// Satisfies the eve.process import group over the Node host: the real
// fs (the same filesystem the eve.journal imports serve), the OS's
// entropy, and fd 0. The name bytes are this instance's scratch.
import fs from 'node:fs';
import crypto from 'node:crypto';

export function bindProcess() {
  const name = [];
  let entropy = Buffer.alloc(0);
  const waitSab = new Int32Array(new SharedArrayBuffer(4));
  const one = Buffer.alloc(1);
  const pushed = () => Buffer.from(name).toString('utf8');
  return {
    install(importObj) {
      importObj['eve.process'] = {
        name_reset: () => { name.length = 0; },
        name_byte: (b) => { if (name.length < 4096) name.push(b & 255); },
        file_exists: () => (fs.existsSync(pushed()) ? 1 : 0),
        file_create_exclusive: () => {
          try {
            const fd = fs.openSync(pushed(), 'wx');
            fs.closeSync(fd);
            return 1;
          } catch (e) {
            return e && e.code === 'EEXIST' ? 0 : -1;
          }
        },
        file_mkdirs: () => {
          try { fs.mkdirSync(pushed(), { recursive: true }); return 1; }
          catch (e) { return -1; }
        },
        entropy_fill: (n) => { entropy = crypto.randomBytes(n); },
        entropy_byte_at: (i) => entropy[i],
        stdin_byte: () => {
          for (;;) {
            try {
              const n = fs.readSync(0, one, 0, 1, null);
              return n === 0 ? -1 : one[0];
            } catch (e) {
              if (e && e.code === 'EAGAIN') { Atomics.wait(waitSab, 0, 0, 5); continue; }
              return -1;
            }
          }
        },
      };
    },
  };
}

export function freshProcess() {
  return bindProcess();
}
