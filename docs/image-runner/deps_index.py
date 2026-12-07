#!/usr/bin/env python3
"""image-runner spike (REPORT §2g, lazy boot): the dependency index written into an image jar at freeze.
  deps_index.py build <jar> <manifest|-> <out-index>   (manifest '-' = the jar's META-INF/vs/image.manifest)
Index text, one line per manifest record, in manifest order:  <line> <offset> <len> <dep line>...
  offset/len: the module's bytes inside the STORE jar (local header skipped), so a loader reads it with one pread;
  deps: the manifest lines whose record name a leaf of this module imports (`l.<name>` globals in its import
  section, the leaf text = a Var / record name). Names no manifest record defines (image-resident Vars,
  mmap/*, keywords) are not edges: the image already holds them.
Also prints the build time, size and edge count. Only the import section is read (no code section)."""
import sys, zipfile, struct, time

def uleb(b, o):
    r = s = 0
    while True:
        x = b[o]; o += 1; r |= (x & 0x7f) << s; s += 7
        if x < 128: return r, o

def leaf_imports(b):
    o = 8; out = []
    while o < len(b):
        sid = b[o]; sz, o2 = uleb(b, o + 1); end = o2 + sz
        if sid == 2:
            n, p = uleb(b, o2)
            for _ in range(n):
                l, p = uleb(b, p); mod = b[p:p + l]; p += l
                l, p = uleb(b, p); nm = b[p:p + l]; p += l
                k = b[p]; p += 1
                if k == 0: _, p = uleb(b, p)
                elif k == 1: p += 1; f, p = uleb(b, p); _, p = uleb(b, p); p = uleb(b, p)[1] if f & 1 else p
                elif k == 2: f, p = uleb(b, p); _, p = uleb(b, p); p = uleb(b, p)[1] if f & 1 else p
                elif k == 3: p += 2
                elif k == 4: p += 1; _, p = uleb(b, p)
                if k == 3 and mod == b'l': out.append(nm.decode('utf-8'))
            return out
        if sid > 2 and sid != 0: return out
        o = end
    return out

def build(jar, man, out):
    t0 = time.perf_counter()
    z = zipfile.ZipFile(jar)
    raw = open(jar, 'rb').read()
    if man == '-': lines = z.read('META-INF/vs/image.manifest').decode().splitlines()
    else: lines = open(man).read().splitlines()
    recs = [(i, l.split(' ')) for i, l in enumerate(lines) if l.strip()]
    byname = {}
    for i, f in recs:
        if len(f) >= 3: byname.setdefault(f[2], i)
    info = {zi.filename: zi for zi in z.infolist()}
    rows = []; edges = 0; t1 = time.perf_counter()
    for i, f in recs:
        zi = info[f[0]]
        assert zi.compress_type == 0, 'STORE jar only'
        nl, xl = struct.unpack('<HH', raw[zi.header_offset + 26:zi.header_offset + 30])
        off = zi.header_offset + 30 + nl + xl; ln = zi.file_size
        deps = sorted({byname[n] for n in leaf_imports(raw[off:off + ln]) if n in byname and byname[n] != i})
        edges += len(deps)
        rows.append('%d %d %d%s' % (i, off, ln, ''.join(' %d' % d for d in deps)))
    txt = '\n'.join(rows) + '\n'
    open(out, 'w').write(txt)
    t2 = time.perf_counter()
    print('DEPS-INDEX records %d edges %d bytes %d · build %.0f ms (open+manifest %.0f, scan %.0f) · %s'
          % (len(rows), edges, len(txt), (t2 - t0) * 1e3, (t1 - t0) * 1e3, (t2 - t1) * 1e3, out))

if __name__ == '__main__':
    build(*sys.argv[2:5])
