#!/usr/bin/env python3
"""session-start.py — THE startup path for a resident session that needs core: records installed, not recompiled.

A builder session (`valuescript.wasm session`) that will compile against vs.core otherwise pays the source
price: ~119.7 s of per-form compilation on a quiet box (the acceleration measurement, Oct 22 2026:
compile-from-source 119.7 s · install records 10.3 s · install records with a precompiled builder 0.71 s).
This driver makes the records posture the default — no opt-in flag:

  1. PARTITION the startup set (every record of the core namespace, by default vs.core) against the current
     sources, with records.py's own rules: a definition is installable iff its record exists, its span digest
     is found among its source file's current top-level forms, none of its `built/` stamps mismatch the
     dependency's current record digest, and it is not `link drop-hc` (the template's member serves those —
     the builder's built-in core, exactly as `records.py bundle` treats them). Everything else is stale.
     Invalidation beyond that is the session's own business, done its own way (below) — a host-side
     reverse-dependency closure would overstate it: dependents reached only through kind-0 rows (runtime
     name references) correctly do not recompile (L1's proof: 27 of a 33-name closure recompiled).
  2. CACHES, per-host, digest-keyed, never in the repo tree ($XDG_CACHE_HOME/vs-session or ~/.cache/vs-session):
     the install bundle for the fresh set (keyed by a digest over the set's name+record digests and this
     toolchain's bundle code — record modules never cross wasmtime, the guest interns and links them in
     ses_install, so the bundle is the precompiled form records are consumed in), and the builder's own
     `.cwasm` — THE IMAGE (scripts/wasm-image: one per-host cache, ${XDG_CACHE_HOME:-~/.cache}/vs-session/images unless VS_IMAGE_CACHE, keyed by
     the builder's sha256 and the host, written by the landing, read by vs-wasm-leg too; built here once only when no
     landing wrote it; a refused image falls back to the .wasm, named as image_refused in the START report).
     Invalidation is the key, nothing else: a changed record is a different key.
  3. START the session on the cached builder, `inst` the fresh bundle, then re-present each stale file's
     forms (deps-first, in file order, one `eval` per form — the measurement's leg-2 shape), skipping the
     forms that define drop-hc names (never installed, never recompiled here; the built-in serves them).
     The session's per-definition cache answers C for every form whose entry still stands and compiles
     exactly its own stale closure — the 27-of-33 behaviour L1 proved — because validity is checked at
     presentation, by the session, not guessed by the host. A file whose forms answer an error falls back
     to a whole-file `load` (reported in the START line). Only then serve.

Modes:
  session-start.py [opts] exec <cmd>...   batch-drive the started session (ses.py's verbs: eval, evalfile,
                                          forms, load, stat, dump, quit); rows on stdout, a START line and
                                          the SES summary as ses.py prints them
  session-start.py [opts] serve           proxy stdin/stdout to the started session (the START line goes to
                                          stderr; the protocol stream is untouched)
  session-start.py [opts] prepare         partition + build the caches, print the plan as JSON, start nothing
  session-start.py [opts] harvest <path>=<logical>…
                                          THE LANE LOOP (U4.4-S3, FAST PATH step 4): the session writes the records a file
                                          mint would. Per edited file: its ns form, then a `load` of the file (every
                                          unchanged form answers C — its records stand, its name bound, boot.vs THE CACHE —
                                          and every edited form compiles), then `dump`, then records.py `write` (the
                                          load mapped, a file mint's semantics: a removed form's record is deleted),
                                          `stamps` and `check` over --records. Refuses on any E row (a mint requires 0).

Options: --builder <wasm> (default the tree's shipped builder) · --records <root> (default vs/records) ·
--ns <ns> (repeatable; default vs.core) · --cache <dir> · --work <dir> · --keep-work · --word <w>
(repeatable session posture words, e.g. --word exec --word lazy) · --wt <args> (extra wasmtime arguments) ·
--quiet (exec: only E/D/S rows, as ses.py's SES_QUIET). Env: VS_SESSION_CACHE for the cache dir.

Python 3 standard library only. The START report (partition counts, cache hits, per-phase seconds) is JSON
on stderr in every mode; `prepare` prints it on stdout.
"""
import hashlib
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time

sys.dont_write_bytecode = True   # loaded by path like the other toolchain tools: leave no __pycache__

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, '..', '..'))
WFLAGS = ['-W', 'exceptions=y', '-W', 'shared-memory=y', '-W', 'threads=y', '-W', 'max-wasm-stack=67108864']
FORMAT = 'session-start 1'

def load_records_tool():
    spec = importlib.util.spec_from_file_location('vs_records_tool', os.path.join(HERE, 'records.py'))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m

R = load_records_tool()

# ── the partition ─────────────────────────────────────────────────────────────────────────────────────────

class SourceForms:
    """the top-level form digests of a source file (records.py's own scanner), computed once per file and
    cached on disk keyed by the file's sha256 — the scan is a pure function of the file's bytes"""
    def __init__(self, cache):
        self.cache = cache
        self.mem = {}

    def digests(self, source_rel):
        if source_rel not in self.mem:
            p = os.path.join(REPO, 'vs', source_rel)
            if not os.path.exists(p):
                self.mem[source_rel] = None
            else:
                data = open(p, 'rb').read()
                key = os.path.join(self.cache, 'forms-' + R.sha(data) + '.digests')
                if os.path.exists(key):
                    self.mem[source_rel] = set(open(key).read().split())
                else:
                    dig = {R.sha(f) for f in R.split_forms(data)}
                    tmp = key + f'.tmp-{os.getpid()}'
                    open(tmp, 'w').write('\n'.join(sorted(dig)))
                    os.rename(tmp, key)
                    self.mem[source_rel] = dig
        return self.mem[source_rel]

def read_record_header(raw):
    """the partition's view of a record: name/source/span/link, scanned from the header lines only
    (records.py's read_record parses every module/leaf line — 0.25 s over core's 2,526 records,
    against ~0.04 s for the freshness checks themselves; the header is all freshness needs)"""
    r = {'name': None, 'source': None, 'span': None, 'link': None}
    for line in raw.decode('utf-8', 'replace').splitlines():
        if line[0] in 'ml' and (line.startswith('module ') or line.startswith('leaf ')):
            continue  # the bulk of the file; only the four header keys are wanted (link comes last)
        parts = line.split(' ')
        if len(parts) >= 2 and parts[0] in r:
            r[parts[0]] = parts[1]
    return r

def collect(root, namespaces):
    """{name: {dir, record, record_sha}} for every record under the given namespaces"""
    infos = {}
    for ns in namespaces:
        nd = os.path.join(root, R.esc(ns))
        if not os.path.isdir(nd):
            continue
        for sub in sorted(os.listdir(nd)):
            d = os.path.join(nd, sub)
            rp = os.path.join(d, 'record')
            if not os.path.exists(rp):
                continue
            raw = open(rp, 'rb').read()
            r = read_record_header(raw)
            infos[r['name']] = dict(dir=d, record=r, record_sha=R.record_digest(raw))
    return infos

def dep_record_sha12(root, dep, cache):
    if dep not in cache:   # records.py's stamp rule (record_digest; a vs.macros definition: its closure's, THE MACRO EDGE)
        cache[dep] = R.stamp_digest(root, dep, cache)
    return cache[dep]

def partition(root, namespaces, cache, closure=False):
    """-> (infos, fresh, stale, builtin, stale_files, why): the startup set split by records.py's freshness rules.
    builtin = drop-hc (served by the template's member, never installed, never presented by this driver);
    stale = not installable; stale_files = their source files, deps-first."""
    infos = collect(root, namespaces)
    forms = SourceForms(cache)
    sha12 = {n: i['record_sha'][:12] for n, i in infos.items() if not n.startswith('vs.macros/')}
    why = {}
    seeds = set()
    builtin = set()
    for name, info in infos.items():
        r = info['record']
        if r.get('link') == 'drop-hc':
            builtin.add(name)
            why[name] = 'drop-hc'
            continue
        bad = None
        if r['span'] is not None:
            dig = forms.digests(r['source'])
            if dig is None:
                bad = 'source file gone'
            elif r['span'].split(':', 1)[1] not in dig:
                bad = 'span not in source (source moved)'
        if bad is None:
            bd = os.path.join(info['dir'], 'built')
            if os.path.isdir(bd):
                for f in os.listdir(bd):
                    dep, dig12 = f.rsplit('@', 1)
                    dep = R.unesc(dep)
                    cur = dep_record_sha12(root, dep, sha12)
                    if cur is None:
                        bad = f'stamp: {dep} deleted'
                        break
                    if cur != dig12:
                        bad = f'stamp: built against an older {dep}'
                        break
        if bad is not None:
            seeds.add(name)
            why[name] = bad
    if closure:
        # HARVEST'S CLOSURE: a caller built against a stale definition is stale too, transitively over the `built/`
        # stamps (the compile-time dependencies an inlined body or a macro is). The session's own per-definition cache
        # does not invalidate a caller installed from its record: MEASURED (2026-11-18, prog-h-jview edited in core.vs):
        # the harvest answered C for prog--seq, whose fn.wasm still held the old inlined jview body (" vs-jview"), and
        # records.py stamps then re-stamped it to the new jview — a stale record that read clean. It overstates (a
        # by-name dependent recompiles too): correct records first, the cost is a few more forms.
        rdeps = {}
        for name, info in infos.items():
            bd = os.path.join(info['dir'], 'built')
            if os.path.isdir(bd):
                for f in os.listdir(bd):
                    rdeps.setdefault(R.unesc(f.rsplit('@', 1)[0]), set()).add(name)
        work = list(seeds)
        while work:
            n = work.pop()
            for c in rdeps.get(n, ()):
                if c not in seeds and c not in builtin:
                    seeds.add(c)
                    why[c] = f'closure: built against {n}, which recompiles'
                    work.append(c)
    stale = seeds
    fresh = sorted(n for n in infos if n not in stale and n not in builtin)
    stale = sorted(stale)
    # deps-first across files: order the stale defs, then take their files in that order
    seen = []
    for n in R.order_defs(root, stale):
        s = infos[n]['record']['source']
        if s not in seen:
            seen.append(s)
    return infos, fresh, stale, sorted(builtin), seen, why

# ── the caches ────────────────────────────────────────────────────────────────────────────────────────────

def cache_dir(arg):
    d = arg or os.environ.get('VS_SESSION_CACHE') or \
        os.path.join(os.environ.get('XDG_CACHE_HOME', os.path.expanduser('~/.cache')), 'vs-session')
    os.makedirs(d, exist_ok=True)
    return d

def sha_file(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()

WASM_IMAGE = os.path.join(REPO, 'vs', 'scripts', 'wasm-image')

def image_path(builder, wasmtime):
    """(image or None, refusal or None) — THE IMAGE of the builder (scripts/wasm-image path: the one per-host cache
    the landing writes and vs-wasm-leg reads; its key, check and memo are that script's, not repeated here)"""
    r = subprocess.run(['bash', WASM_IMAGE, 'path', builder], capture_output=True, text=True,
                       env=dict(os.environ, WASMTIME=wasmtime))
    if r.returncode == 0 and r.stdout.strip():
        return r.stdout.strip(), None
    return None, (r.stderr.strip() or None) if r.returncode == 2 else None

def ensure_builder_cwasm(cache, builder, wasmtime):
    """(path, built?, refusal) — the builder's precompiled form from THE IMAGE cache, keyed by its sha256 and the
    host. A landing writes it (byform-land); absent, it is built here once (`wasm-image make`), as before. Refused
    (corrupt, another wasmtime or CPU) or unbuildable: the builder's .wasm, the refusal named in the START report."""
    img, why = image_path(builder, wasmtime)
    if img:
        return img, False, None
    if why is None:
        r = subprocess.run(['bash', WASM_IMAGE, 'make', builder, sha_file(builder)], capture_output=True, text=True,
                           env=dict(os.environ, WASMTIME=wasmtime))
        if r.returncode == 0:
            img, why = image_path(builder, wasmtime)
            if img:
                return img, True, None
        else:
            why = 'IMAGE-UNBUILT: ' + (r.stderr.strip().splitlines() or ['wasmtime compile failed'])[-1]
    return builder, False, why

def bundle_key(infos, fresh):
    h = hashlib.sha256()
    h.update(FORMAT.encode())
    h.update(sha_file(os.path.join(HERE, 'records.py')).encode())
    for n in fresh:
        h.update(n.encode())
        h.update(b'\0')
        h.update(infos[n]['record_sha'].encode())
        h.update(b'\n')
    return h.hexdigest()

def builder_templates(builder):
    """does this builder's boot read the bundle's tag 9 (THE TEMPLATE INPUT, boot.vs ses_tmpl)? Its .names sidecar lists
    the function program/iltmpl — an older boot answers an unknown tag with an E row, so the tag is sent only then"""
    names = os.path.splitext(builder)[0] + '.names'
    if not os.path.exists(names): return False
    with open(names, encoding='latin1') as f:
        return any(l.rstrip('\n').endswith('\tprogram/iltmpl') for l in f)

def ensure_bundle(cache, root, infos, fresh, templates=False):
    """(path, built?) — the install bundle for exactly the fresh set, keyed by its digest (and whether it carries tag 9)"""
    key = bundle_key(infos, fresh) + ('-t' if templates else '')
    out = os.path.join(cache, f'bundle-{key}.vsrb')
    if os.path.exists(out):
        return out, False
    tmp = out + f'.tmp-{os.getpid()}'
    R.cmd_bundle(root, tmp, fresh, templates=templates)
    os.rename(tmp, out)
    return out, True

# ── the stale forms ───────────────────────────────────────────────────────────────────────────────────────

import re
_HEAD = re.compile(rb'^\(\s*(def|defn|defn-|defmacro|defonce|defmulti|defrecord|deftype|defprotocol)\s+'
                   rb'(?:\^(?:\{[^{}]*\}|\S+)\s+)*([^\s\(\)\[\]{}]+)')

def form_def_name(form):
    """the name a top-level form defines (its head symbol after the def keyword and any metadata), or None"""
    m = _HEAD.match(form.lstrip())
    if not m:
        return None
    n = m.group(2).decode('latin1')
    return n

def present_plan(stale_files, builtin):
    """-> [(source_rel, [form bytes in file order])]: a stale file's forms for re-presentation —
    every top-level form except the ones defining a drop-hc name (served by the built-in core)"""
    plan = []
    for src in stale_files:
        forms = R.split_forms(open(os.path.join(REPO, 'vs', src), 'rb').read())
        ns = None
        for f in forms:
            if f.lstrip().startswith(b'(ns '):
                m = re.match(rb'\(ns\s+([^\s\)]+)', f.lstrip())
                if m:
                    ns = m.group(1).decode('latin1')
                break
        picked = []
        for f in forms:
            head = form_def_name(f)
            if head is not None:
                qualified = head if '/' in head else (f'{ns}/{head}' if ns else head)
                if qualified in builtin:
                    continue
            picked.append(f)
        plan.append((src, picked))
    return plan

def find_wasmtime():
    w = shutil.which('wasmtime')
    if w:
        return w
    cand = os.path.expanduser('~/.local/bin/wasmtime')
    return cand if os.path.exists(cand) else 'wasmtime'

# ── the session ───────────────────────────────────────────────────────────────────────────────────────────

TERM = {'stat': 'S', 'inst': 'IE', 'eval': 'D', 'load': 'D', 'quit': 'D', 'dump': 'D'}

class Session:
    def __init__(self, proc):
        self.p = proc
        self.rid = 0
        self.counts = {}

    def request(self, op, payload=b'', on_row=None):
        """-> the rows of one request; raises on a refused install or a dead session"""
        if isinstance(payload, str):
            payload = payload.encode()
        self.rid += 1
        rid = self.rid
        self.p.stdin.write((f'{op} {rid} {len(payload)}\n').encode() + payload)
        self.p.stdin.flush()
        rows = []
        while True:
            line = self.p.stdout.readline()
            if not line:
                if op == 'quit':
                    return rows
                raise SystemExit(f'session ended during {op} {rid} (rc={self.p.wait()})')
            s = line.decode('latin1').rstrip('\n')
            rows.append(s)
            if s:
                self.counts[s[0]] = self.counts.get(s[0], 0) + 1
            if on_row:
                on_row(s)
            if s[:1] and s[:1] in TERM[op] and len(s.split(' ')) > 1 and s.split(' ')[1] == str(rid):
                return rows

def start_session(opts, report, skip=(), closure=False):
    """partition, caches, spawn, inst, load the stale files — returns (Session, workdir) with core ready.
    skip: source files (vs-relative) NOT re-presented here — harvest's own files, which its `load` compiles"""
    t0 = time.time()
    root = opts.records
    cache = cache_dir(opts.cache)
    infos, fresh, stale, builtin, stale_files, why = partition(root, opts.ns, cache, closure)
    report.update(fresh=len(fresh), stale=len(stale), builtin=len(builtin),
                  stale_names=stale, stale_files=stale_files)
    report['partition_s'] = round(time.time() - t0, 3)
    plan = present_plan(stale_files, set(builtin)) if stale else []
    # harvest: its files' stale forms must compile in its `load` request, the one its dump is mapped from. Re-presented
    # here, they compiled first, the load answered C for every form and records.py write mapped none of them — MEASURED
    # (2026-11-18, core.vs with prog-h-lzcat2 edited): `RECORDS-WRITE: units 10 · records changed 0`, then
    # `RECORDS-STALE vs.core/prog-h-lzcat2`, HARVEST stale 1
    plan = [(src, forms) for src, forms in plan if src not in set(skip)]

    t = time.time()
    bundle, bundle_built = ensure_bundle(cache, root, infos, fresh, builder_templates(opts.builder))
    report['bundle'] = bundle
    report['bundle_built'] = bundle_built
    report['bundle_s'] = round(time.time() - t, 3)

    wasmtime = find_wasmtime()
    t = time.time()
    builder_path, builder_built, refused = opts.builder, False, None
    if not opts.no_cwasm:
        builder_path, builder_built, refused = ensure_builder_cwasm(cache, opts.builder, wasmtime)
    report['builder'] = builder_path
    report['builder_built'] = builder_built
    if refused:
        report['image_refused'] = refused
    report['builder_s'] = round(time.time() - t, 3)

    if opts.work:
        work = opts.work
    else:
        wroot = os.path.join(cache, 'work')
        os.makedirs(wroot, exist_ok=True)
        work = tempfile.mkdtemp(prefix='work-', dir=wroot)
    os.makedirs(work, exist_ok=True)
    try:
        os.link(bundle, os.path.join(work, 'bundle.vsrb'))
    except OSError:
        shutil.copyfile(bundle, os.path.join(work, 'bundle.vsrb'))

    cmd = [wasmtime, 'run'] + WFLAGS + (['--allow-precompiled'] if builder_path != opts.builder else []) \
        + ['--dir', work + '::/'] + opts.wt.split() + [builder_path, 'session'] + opts.word + ['session.vs']
    report['cmd'] = ' '.join(cmd)
    err = open(os.path.join(work, 'session.err'), 'wb')
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=err)
    ses = Session(proc)

    t = time.time()
    rows = ses.request('inst', 'bundle.vsrb')
    irow = [r for r in rows if r[:1] == 'I']
    erow = [r for r in rows if r[:1] == 'E']
    if erow or not irow:
        raise SystemExit(f'inst refused: {rows!r} (session stderr in {work}/session.err)')
    report['inst_row'] = irow[0]
    report['inst_s'] = round(time.time() - t, 3)

    t = time.time()
    compile_counts = {}
    compiled = []
    n_presented = 0
    fallback_files = []
    def tally(rows):
        for r in rows:
            if r:
                compile_counts[r[0]] = compile_counts.get(r[0], 0) + 1
                if r[0] == 'V':
                    parts = r.split(None, 7)
                    if len(parts) == 8 and parts[7].startswith("#'"):
                        compiled.append(parts[7][2:])
        return [r for r in rows if r[:1] == 'E']
    for src, forms in plan:
        failed = False
        for f in forms:
            es = tally(ses.request('eval', f))
            n_presented += 1
            if es:
                failed = True
                break
        if failed:  # the session refused a form-by-form pass over this file: its own whole-file path decides
            dst = os.path.join(work, src)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copyfile(os.path.join(REPO, 'vs', src), dst)
            es = tally(ses.request('load', src))
            if es:
                raise SystemExit(f'load of {src} answered errors at startup: {es!r}')
            fallback_files.append(src)
    report['compile_counts'] = compile_counts
    report['compiled'] = compiled
    report['presented'] = n_presented
    report['load_fallback_files'] = fallback_files
    report['load_s'] = round(time.time() - t, 3)
    report['startup_total_s'] = round(time.time() - t0, 3)
    report['work'] = work
    return ses, work

# ── modes ─────────────────────────────────────────────────────────────────────────────────────────────────

def split_forms_text(text):
    """ses.py's lossless top-level split (the reader rules its `forms` verb uses)"""
    forms, i, n, depth, start, in_str, in_cmt = [], 0, len(text), 0, None, False, False
    while i < n:
        c = text[i]
        if in_cmt:
            if c == '\n':
                in_cmt = False
            i += 1
            continue
        if in_str:
            if c == '\\':
                i += 2
                continue
            if c == '"':
                in_str = False
            i += 1
            continue
        if c == ';':
            in_cmt = True
            i += 1
            continue
        if c == '"':
            if start is None:
                start = i
            in_str = True
            i += 1
            continue
        if c == '\\':
            if start is None:
                start = i
            i += 2
            while i < n and text[i].isalnum():
                i += 1
            if depth == 0:
                forms.append(text[start:i])
                start = None
            continue
        if c in '([{':
            if start is None:
                start = i
            depth += 1
            i += 1
            continue
        if c in ')]}':
            depth -= 1
            i += 1
            if depth == 0 and start is not None:
                forms.append(text[start:i])
                start = None
            continue
        if c.isspace() or c == ',':
            if depth == 0 and start is not None:
                forms.append(text[start:i])
                start = None
            i += 1
            continue
        if start is None:
            start = i
        i += 1
    if start is not None:
        forms.append(text[start:])
    return forms

def mode_exec(opts, cmds):
    report = {}
    ses, work = start_session(opts, report)
    print('START ' + json.dumps(report), file=sys.stderr, flush=True)
    t0 = time.time()
    stats = {'requests': 0, 'V': 0, 'N': 0, 'E': 0, 'C': 0}
    def show(s):
        tag = s[:1]
        if tag in stats:
            stats[tag] += 1
        if not opts.quiet or tag in 'EDS':
            print(s, flush=True)
    i = 0
    ok = True
    while ok and i < len(cmds):
        c = cmds[i]
        if c == 'eval':
            ses.request('eval', cmds[i + 1].encode(), show)
            i += 2
        elif c == 'evalfile':
            ses.request('eval', open(cmds[i + 1], 'rb').read(), show)
            i += 2
        elif c == 'forms':
            forms = split_forms_text(open(cmds[i + 1]).read())
            n = len(forms)
            if i + 2 < len(cmds) and cmds[i + 2].isdigit():
                n = min(n, int(cmds[i + 2]))
                i += 1
            for f in forms[:n]:
                ses.request('eval', f.encode(), show)
            i += 2
        elif c == 'load':
            ses.request('load', cmds[i + 1].encode(), show)
            i += 2
        elif c in ('stat', 'dump', 'quit'):
            ses.request(c, b'', show)
            i += 1
        else:
            print('unknown command ' + c, file=sys.stderr)
            return 2
        stats['requests'] += 1
    try:
        ses.p.stdin.close()
    except Exception:
        pass
    rc = ses.p.wait()
    print(f"SES: requests={stats['requests']} V={stats['V']} N={stats['N']} E={stats['E']} C={stats['C']} "
          f"wall={time.time() - t0:.1f}s rc={rc}", flush=True)
    if not opts.keep_work and not opts.work:
        shutil.rmtree(work, ignore_errors=True)
    return 0 if rc == 0 else 1

# a metadata prefix is `^tag`, `^:kw` or a `^{…}` map (one level of braces): MEASURED 2026-11-22, `\^\S+` stopped a map at
# its first space, so two `(defn ^{:private true} …)` forms read as one name `true}` and the harvest refused the file
DEF_HEAD = re.compile(r'\s*\((defn-?|def|defmacro|defonce|defmulti|deftype|defrecord|defprotocol)\s+'
                      r'(?:\^(?:\{[^{}]*\}|\S+)\s+)*([^\s()\[\]{}]+)')

def duplicate_defs(forms):
    """[(name, [form indices])] for every name two top-level forms define (empty when none)"""
    seen = {}
    for i, f in enumerate(forms):
        m = DEF_HEAD.match(f)
        if m:
            seen.setdefault(m.group(2), []).append(i)
    return [(nm, ix) for nm, ix in seen.items() if len(ix) > 1]

def mode_harvest(opts, specs):
    """THE LANE LOOP: <path>=<logical> per edited file — the records a file mint of it would write, by the session"""
    report = {}
    # eve's family is minted by toolchain/eve-mint only: THE SESSION here runs without the macros posture, so it writes
    # every fn module in the LINK flavor (no invoke.d0-d3: backend.vs invoke-defns), and the ABI loader gives such a record
    # no row — its Var never publishes and every by-name call throws its name. MEASURED 2026-11-23: vs.interop's
    # register-class! harvested so (a2ba00de61) threw at all 97 of eve's install statements calling it (547 traps, each a
    # name loaded without a row), and an eve install's E row named only the stream's LAST module (vs-embed)
    eve = {l.strip() for l in open(os.path.join(HERE, 'eve-closure.txt')) if l.strip()}
    bad = [sp.split('=', 1)[1] for sp in specs if sp.split('=', 1)[1] in eve]
    if bad:
        raise SystemExit(f'harvest: {", ".join(bad)} — eve-closure sources; mint them with toolchain/eve-mint (the whole '
                         'closure, on the dev image), which writes the loader flavor the install needs')
    # every file the closure reaches is harvested too: a caller left out would keep its old record and be re-stamped
    _, _, _, _, closure_files, _ = partition(opts.records, opts.ns, cache_dir(opts.cache), True)
    named = [sp.split('=', 1)[1] for sp in specs]
    for src in closure_files:
        if src not in named:
            specs = list(specs) + [f'{os.path.join(REPO, "vs", src)}={src}']
            named.append(src)
            print(f'HARVEST-CLOSURE: {src} added (a definition there was built against one that recompiles)',
                  file=sys.stderr, flush=True)
    ses, work = start_session(opts, report, skip=named, closure=True)
    print('START ' + json.dumps({k: report[k] for k in ('fresh', 'stale', 'builtin', 'partition_s', 'bundle_s')}),
          file=sys.stderr, flush=True)
    rows, mapping, errs = [], [], []
    keep = lambda r: rows.append(r) or (errs.append(r) if r[:2] == 'E ' else None)
    for spec in specs:
        path, logical = spec.split('=', 1)
        base = os.path.basename(path)
        shutil.copy(path, os.path.join(work, base))
        forms = split_forms_text(open(path, encoding='utf-8').read())
        dup = duplicate_defs(forms)
        if dup:
            # a file's records are one per name: a second top-level form of one name is silently one record (the other
            # form's body under a hashed export) and every call site of the name binds to neither. MEASURED 2026-11-22:
            # jit_wasm.vs's w5-emit-bit-operand defined twice harvested stale 0, and the link read `UNRESOLVED x6`
            raise SystemExit(f'harvest: {path} defines a name twice — ' +
                             '; '.join(f'{nm} at forms {", ".join(map(str, ix))}' for nm, ix in dup))
        ns = next((f for f in forms if f.lstrip().startswith('(ns ')), None)
        if ns is None:
            raise SystemExit(f'harvest: {path} has no (ns …) form')
        ses.request('eval', ns.encode(), keep)                 # its D row: where the load's records begin (units_of)
        ses.request('load', base.encode(), keep)
        mapping.append(f'{ses.rid}={logical}:{base}')
    ses.request('dump', b'', keep)
    try:
        ses.p.stdin.close()
    except Exception:
        pass
    ses.p.wait()
    out = os.path.join(work, 'harvest.rows')
    open(out, 'w', encoding='latin1').write('\n'.join(rows) + '\n')
    if errs:
        for r in errs[:10]:
            print(r, flush=True)
        print(f'HARVEST: REFUSED · {len(errs)} E rows (a mint requires 0) · rows {out}', flush=True)
        return 1
    R = load_records_tool()
    minter = sha_file(opts.builder)
    R.cmd_write(work, out, opts.records, mapping + [f'--minter={minter}'])
    R.cmd_stamps(opts.records)
    st, db = R.cmd_check(opts.records)
    print(f'HARVEST: {" ".join(s.split("=", 1)[1] for s in specs)} · minter {minter[:16]} · '
          f'{"stale 0" if not st and not db else f"stale {len(st)} doubled {len(db)}"}', flush=True)
    if not opts.keep_work and not opts.work:
        shutil.rmtree(work, ignore_errors=True)
    return 0 if not st and not db else 1

def mode_serve(opts):
    report = {}
    ses, work = start_session(opts, report)
    print('START ' + json.dumps(report), file=sys.stderr, flush=True)
    def pump(src, dst):
        try:
            while True:
                b = src.read(65536)
                if not b:
                    break
                dst.write(b)
                dst.flush()
        except Exception:
            pass
    t_in = threading.Thread(target=pump, args=(sys.stdin.buffer, ses.p.stdin), daemon=True)
    t_out = threading.Thread(target=pump, args=(ses.p.stdout, sys.stdout.buffer), daemon=True)
    t_in.start()
    t_out.start()
    rc = ses.p.wait()
    t_out.join(timeout=5)
    if not opts.keep_work and not opts.work:
        shutil.rmtree(work, ignore_errors=True)
    return rc

def mode_prepare(opts):
    t0 = time.time()
    root = opts.records
    cache = cache_dir(opts.cache)
    infos, fresh, stale, builtin, stale_files, why = partition(root, opts.ns, cache)
    bundle, bundle_built = ensure_bundle(cache, root, infos, fresh, builder_templates(opts.builder))
    wasmtime = find_wasmtime()
    builder_path, builder_built, refused = opts.builder, False, None
    if not opts.no_cwasm:
        builder_path, builder_built, refused = ensure_builder_cwasm(cache, opts.builder, wasmtime)
    print(json.dumps(dict(image_refused=refused, fresh=len(fresh), stale=len(stale), builtin=len(builtin),
                          stale_names=stale, stale_files=stale_files,
                          stale_why={n: why[n] for n in stale},
                          bundle=bundle, bundle_built=bundle_built,
                          builder=builder_path, builder_built=builder_built,
                          total_s=round(time.time() - t0, 3)), indent=1))
    return 0

def main():
    import argparse
    ap = argparse.ArgumentParser(description='start a resident session with core installed from records')
    ap.add_argument('--builder', default=os.path.join(REPO, 'vs', 'src', 'vs', 'kernel', 'wasm', 'valuescript.wasm'))
    ap.add_argument('--records', default=os.path.join(REPO, 'vs', 'records'))
    ap.add_argument('--ns', action='append', default=None)
    ap.add_argument('--cache', default=None)
    ap.add_argument('--work', default=None)
    ap.add_argument('--keep-work', action='store_true')
    ap.add_argument('--word', action='append', default=[])
    ap.add_argument('--wt', default='')
    ap.add_argument('--no-cwasm', action='store_true')
    ap.add_argument('--quiet', action='store_true')
    ap.add_argument('mode', choices=['exec', 'serve', 'prepare', 'harvest'])
    ap.add_argument('cmds', nargs='*')
    opts = ap.parse_args()
    opts.ns = opts.ns or ['vs.core']
    if opts.mode == 'exec':
        return mode_exec(opts, opts.cmds)
    if opts.mode == 'harvest':
        return mode_harvest(opts, opts.cmds)
    if opts.mode == 'serve':
        return mode_serve(opts)
    return mode_prepare(opts)

if __name__ == '__main__':
    sys.exit(main())
