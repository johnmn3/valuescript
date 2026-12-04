#!/usr/bin/env python3
"""L14 C9 / C10 / C11 (G1, G2) — red-first, under the eve-mmap host (vs/hosts/eve-mmap, `build` it first: it writes
vs/.work/eve-mmap/vs-eve-host). Tooling, not product code: the programs are inline below, written to a temporary .vs and
compiled by `vs compile` (test/hosts/hostlib.py) — this directory holds no program the suite would discover.

C11  the program's own slab persists across runs as per-page files (VSv1's cachePath — vs-eve-host --cache-path DIR —
     per-page mmap files; plan C11): run 1 `(reset! (vs.core/runtime-atom) {:n 42})` (VSv1's runtime atom) and exits;
     run 2 — the same program, PT_MODE=read, the same DIR — reads {:n 42}; a run killed after its write leaves the next
     run reading the written value, never a torn one.
C9   a slab bounded to N pages (VSv1's heapCapacity: VS_HEAP_CAPACITY = 64 MiB, `(vs.tier/working-set!)`) evicts pages to
     their files and reloads them on access: a 1,000,000-element vector sums right twice and (vs.tier/tier-stats)
     reports evictions > 0 and reloads > 0.
C10  eviction flushes dirty pages and promotes on hit: an old version held by an atom, assoc'd after eviction, reads the
     new value; tier-stats reloads (VSv1's promotions) > 0.
The knobs keep VSv1's names; vs.tier/tier-stats is the work's.
C12  the disk tier is not bounded by the 2 GiB window (G3): a slab directory of 3,072 page files (3 GiB; 1,025 past slot
     2046, sparse): the 1,025 past the slab are read page by page through (vs.mmap/page-window!) — VS_EVE_WINDOW_MB = 64
     regions — the host remapping it over one file after another ((vs.mmap/map-page! addr k)); every file's marker reads
     right, the remap count (vs.mmap/tier-counts) is 1,025 and the resident file-backed bytes grow by less than the
     window while 256 MiB are read; the window is mapped back over its own files before exit. Uses vs.mmap only (a library: it runs on the committed builder). The host-direct twin is
     eve_mmap_host/c12_window. C10's churn is small: a compiled program frees only what an
atom's write replaces (vs/docs/architecture.md, Memory) — measured 2026-10-13, 20 throw-away 100,000-element vectors
exhaust the slab (`out of memory: no memory left in the slab, building a vector`).

C9P  (L14 unit 7) the SHIPPED vs.tier policy, not the hand-WAT probe: a compiled program sets the bound
     (vs.tier/bound!, VS_HEAP_CAPACITY = 64 MiB) and runs (vs.tier/run-policy!) itself every 16,384 elements while it
     builds a C9P_N-element vector (a transient; default the plan's 1,000,000 — 1,514 regions, 23x the bound) and sums it
     twice — the :file policy (vs.mmap residency + EVICT) on the native host, through vs.mmap rows a builder already carries;
     C9's hook leg (the read rows run the policy: vs.core/rt-tier-policy!) waits on a builder with the rows. The bound is
     asserted as a MEASURED quantity at EVERY policy run (unit 7 rounds 2 and 3, the audits' M2): the program takes the host's
     mincore pages before each run and after it and counts the runs that break the allowance stated in its text (the slack
     scales with the claimed regions: 32 header pages each); the vector's region count is stated and must exceed 4x the
     bound. THE BOUND IS ON DATA PAGES, NOT ON THE RESIDENT SLAB (the round-3 audit's N-K): the END allowance is 64 x 256 +
     32 x claimed pages — at 1,000,000 elements, 1,922 claimed regions, 77,888 pages = 304 MiB (4.75x the 64 MiB bound;
     measured max END 75,451 = 295 MiB), at 300,000 the auditor measured a max END of 32,999 pages = 129 MiB against the
     bound's 16,384 — because alloc.vs's page walk keeps 32 header pages of every claimed region resident (handed to L02,
     work doc §6). The pages the host reports in memory at a run's start are NOT the policy's to bound: the allocator's page walk and
     one row (`persistent!` of a vector transient: rt-accvec builds the whole kernel vector; under the read-row hook the policy ticks inside it, accvec_tick.py, but this program drives the policy by explicit calls on a builder without the guards) touch what they touch between runs (probes/peak_trace.vs). History: d50c9ae ran 300,000 (1,000,000 trapped: the slab's 2,047 regions ran out, ~15 KB of slab per
     eviction); round 2 attributed that garbage (scratch gp*.vs: the evicted SET ~14 KB, the [r s] answer vector ~2.2 KB, the
     victims vector, the reload filter, a keyword lookup per region) and removed it from vs.mmap / vs.tier — 1,000,000
     sums right twice in 1,872 regions.
C11K (M3) a compiled program whose installed policy hangs (PT_HANG=1: the read rows enter it, PR_TIER_BUSY_OFF 172 = 1) is
     SIGKILLed; the next run on the same slab directory installs a policy that counts its runs: > 0 (the host clears the
     run-scoped cells when it adopts the slab).
C12V (L14 unit 7, C12 values past 2 GiB) run 1 writes a map of vectors and prints its root slot and its pages' CIDs; the
     driver copies those page files to page.3000+k.bin of a FRESH slab directory; run 2 installs vs.tier/window-tier over
     them (8 slots, PRIVATE remaps) and reads the map back key by key, unpinned (a held value reads its own bytes with
     no program pin: ruling 2026-10-13, master plan §8), the slots recycled between reads under the epoch gate:
     equal, remaps > 8.

DOORBELL (the L14 unit-7-round-2 audit's nit N-d, 2026-10-13) vs.mmap's request! runs a caller's `answer` fn (resident-scan's f)
     with the doorbell page still claimed: a throw out of it must release the page, or every later request waits in claim!
     for ever. The program throws out of a resident-scan, catches it, and makes a second request: it must answer (the run is
     killed at 60 s otherwise — the old request! left the page claimed and the second request spun).

C7   slab encryption at rest (L14 C7, G11; Decided 2026-10-13: default ON for network atoms, default OFF for
     local atoms): a map with a known string is written to the runtime atom of a mapped slab; the host reads the
     backing page files' bytes — under the eve host the network markers are always present (the host sets
     VS_EVE_DOORBELL and VS_CACHE_PATH itself), so the string must NOT appear, and run 2 (whose boot must recover
     run 1's GAK from the key ring's stored record) reads the value back. VS_SLAB_ENCRYPT=0 is the explicit switch:
     the string DOES appear. VS_SLAB_ENCRYPT=1 answers the same as the default here. The local half — no eve host,
     no markers — runs c7flag under plain wasmtime: off by default, on with VS_SLAB_ENCRYPT=1 (boot-init's
     enc-policy!, boot.vs). Red until a bake carries the K1 kernel (KERNEL_KEYSTREAM=1) and the boot wiring.

usage: eve_mmap_tiers.py [c11] [c9] [c10] [c12] [c9p] [c9pc] [c11k] [c12v] [doorbell] [c7]     (default all nine; c9pc, C9P's
control, on request)"""
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.realpath(__file__))
VSROOT = os.path.realpath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, os.path.join(VSROOT, "test", "hosts"))
import hostlib  # noqa: E402

HOST = os.path.join(VSROOT, ".work", "eve-mmap", "vs-eve-host")
C = hostlib.Checks("eve-mmap")

PROGS = {
    "c11": '''(ns c11)
(if (= "write" (System/getenv "PT_MODE"))
  (do (reset! (vs.core/runtime-atom) {:n 42}) (println "wrote")
      (when (= "1" (System/getenv "PT_HANG")) (loop [] (recur))))
  (println (str "root:" (pr-str (deref (vs.core/runtime-atom))))))''',
    "c9": '''(ns c9 (:require [vs.tier :as tier]))
(tier/working-set!)
(let [v (vec (range 1000000)) s (reduce + v) t (reduce + v)] (println (str "sum:" s ":" t)))
(let [k (tier/tier-stats)] (println (str "tier:" (:evictions k) ":" (:reloads k))))''',
    "c10": '''(ns c10 (:require [vs.tier :as tier]))
(tier/working-set!)
(def a (atom (zipmap (range 5000) (range 5000))))
(dotimes [_ 5] (count (vec (range 20000))))
(swap! a assoc 7 :changed)
(dotimes [_ 5] (count (vec (range 20000))))
(println (str "v:" (get (deref a) 7)))
(println (str "promotions:" (:reloads (tier/tier-stats))))''',
    "c9p": '''(ns c9p (:require [vs.tier :as tier]))
(def n (parse-long (or (System/getenv "C9P_N") "1000000")))
(def bound-regions (quot (parse-long (System/getenv "VS_HEAP_CAPACITY")) 1048576))
(tier/bound! (parse-long (System/getenv "VS_HEAP_CAPACITY")))
(def interval 16384)
;; THE BOUND, MEASURED AT EVERY POLICY RUN (L14 unit 7 round 3, the round-2 audit's M2): the host's mincore pages before the
;; run (its START) and after it (its END), compared with what may be in memory then. END <= the bound's own pages (256 per
;; region) + 32 header pages per claimed region (the allocator's page walk leaves exactly 32 pages resident in a region
;; it only read: probes/peak_regions.vs). START <= the previous END + the pages the program's own operations touched since
;; + the same 32 per claimed region: an element read or written touches at most 2 pages (its leaf slot, its box), so
;; `touch` is 2 per element of an interval; `persistent!` is ONE row (rt-accvec: the builder's items conj'd into a fresh
;; kernel vector) and this program's EXPLICIT policy calls cannot run inside it (under the read-row hook the policy ticks
;; inside it: accvec_tick.py) (probes/peak_trace.vs: 14,825 -> 123,017 pages at 300,000 elements), so the run after it may
;; start with the build's regions x 256 more.
(def chk (atom [0 0 0 0 0 (vs.mmap/resident-scan (vs.mmap/claimed-regions) (fn [_ _ p _] p))]))   ; runs vs ve max-start max-end prev-end
(defn- pages [] (vs.mmap/resident-scan (vs.mmap/claimed-regions) (fn [_ _ p _] p)))
(defn- run! [touch]
  (let [s (pages) c (vs.mmap/claimed-regions)]
    (tier/run-policy!)
    (let [e (pages) hdr (* 32 c) k (deref chk)]
      (reset! chk [(inc (nth k 0))
                   (if (> s (+ (nth k 5) touch hdr)) (inc (nth k 1)) (nth k 1))
                   (if (> e (+ (* 256 bound-regions) hdr)) (inc (nth k 2)) (nth k 2))
                   (max (nth k 3) s) (max (nth k 4) e) e]))))
(defn- build [n]
  (loop [i 0 t (transient [])]
    (if (< i n)
      (do (when (zero? (rem i interval)) (run! (* 2 interval))) (recur (inc i) (conj! t i)))
      (persistent! t))))
(defn- total [v]
  (loop [i 0 acc 0]
    (if (< i (count v))
      (do (when (zero? (rem i interval)) (run! (* 2 interval))) (recur (inc i) (+ acc (nth v i))))
      acc)))
(let [c0 (vs.mmap/claimed-regions) v (build n) c1 (vs.mmap/claimed-regions)]
  (run! (if (= "1" (System/getenv "C9P_CONTROL")) 0 (* 256 (- c1 c0))))   ; the control: no allowance for persistent!
  (let [s (total v) t (total v)]
    (println (str "sum:" s ":" t))
    (println (str "vec:" (- c1 c0)))))
(run! 0)
(let [m (vs.mmap/claimed-regions) r (vs.mmap/resident-scan m (fn [c _ p _] (str c ":" p))) h (vs.mmap/tier-counts) k (tier/tier-stats)
      x (deref chk)]
  (println (str "res:" r ":" (:peak-pages k) ":" (:rss-file h)))
  (println (str "chk:" (nth x 0) ":" (nth x 1) ":" (nth x 2) ":" (nth x 3) ":" (nth x 4)))
  (println (str "tier:" (:evictions k) ":" (:reloads k) ":" (:runs k) ":" (:bound k) ":" m ":" (:header-evictions k))))''',
    "c11k": '''(ns c11k)
(def runs (atom 0))
(vs.core/rt-tier-policy! (fn [] (swap! runs inc)
                           (when (= "1" (System/getenv "PT_HANG")) (println "policy-hung") (loop [] (recur)))))
(let [v (vec (range 70))] (dotimes [i 20000] (nth v (rem i 70))))
(println (str "policy-runs:" (deref runs)))''',
    "c7": '''(ns c7)
;; the known string is built at run time from fragments, never a literal: a literal would sit in the
;; program's own data segments, the host formats the slab directory from the instantiated memory, and
;; the host-side scan would find the image's bytes whether or not the slab encrypts (measured
;; 2026-10-14: the needle is in the compiled .wasm). Only a run-time-built string leaf is evidence.
(if (= "write" (System/getenv "PT_MODE"))
  (do (reset! (vs.core/runtime-atom) {:secret (str "slab-encryption-known-" "plaintext-7f3a" "9c1e")}) (println "wrote"))
  (println (str "secret:" (get (deref (vs.core/runtime-atom)) :secret))))''',
    "c7flag": '''(ns c7flag)
(println (str "enabled:" (js/kr.ks_enabled)))''',
    "doorbell": '''(ns doorbell (:require [vs.mmap :as m]))
(println (str "first:" (try (m/resident-scan 8 (fn [c r? p d?] (throw (ex-info "the answer fn throws" {:c c}))))
                            (catch :default e "thrown"))))
(println (str "second:" (m/resident-scan 8 (fn [c r? p d?] c))))''',
    "c12v": '''(ns c12v (:require [vs.tier :as tier]))
(defn- want [i] (vec (map (fn [j] (str "v" i "." j)) (range 40))))
(if (= "write" (System/getenv "PT_MODE"))
  (let [m (zipmap (range 600) (map want (range 600)))]
    (println (str "root " (tier/root-text m)))
    (doseq [k (range (vs.mmap/claimed-regions))]
      (when-let [c (vs.core/rt-page-cid-at k)] (println (str "page " c " " k)))))
  (let [idx (into {} (map (fn [[_ c k]] [c (parse-long k)]) (re-seq #"([0-9a-f]{32})=([0-9]+)" (System/getenv "PT_INDEX"))))
        root (System/getenv "PT_ROOT")
        t0 (vs.mmap/tier-counts)]
    (tier/install! (tier/window-tier idx 8))
    (let [bad (reduce (fn [bad i]
                        (let [ok (= (want i) (get (tier/root-value root) i))]
                          (tier/run-policy!)
                          (if ok bad (inc bad))))
                      0 (range 600))
          t1 (vs.mmap/tier-counts)]
      (println (str "c12v:" bad ":" (- (:remaps t1) (:remaps t0)) ":" (:reloads (tier/kstat-tier)))))))''',
    "c12": '''(ns c12 (:require [vs.mmap :as m]))
(if (= "format" (System/getenv "PT_MODE"))
  (println "formatted")
  (let [slots (m/page-window!)
        w (count slots)
        t0 (m/tier-counts)
        n (:page-files t0)
        bad (reduce (fn [bad k]
                      (let [a (nth slots (rem k w))]
                        (m/map-page! a k)
                        (let [ok (= k (mmap/i32 (+ a 100)))]
                          (dotimes [j 64] (mmap/i32 (+ a (* j 4096))))
                          (if ok bad (inc bad)))))
                    0 (range 2047 n))
        t1 (m/tier-counts)]
    (dotimes [i w] (m/map-page! (nth slots i) (quot (- (nth slots i) 65536) 1048576)))
    (println (str "c12:" w ":" n ":" bad ":" (- (:remaps t1) (:remaps t0)) ":" (- (:rss-file t1) (:rss-file t0))))))''',
}


_compiled = {}


def compile_prog(name):
    """each program compiled ONCE per driver run: the slab directory's image.id is the program's bytes, and a compile
    embeds the source's path, so two compiles of one program from two temporary paths are two programs to the host"""
    if name not in _compiled:
        d = tempfile.mkdtemp()
        src = os.path.join(d, name + ".vs")
        open(src, "w").write(PROGS[name])
        _compiled[name] = hostlib.compile_vs(src)
    return _compiled[name]


def run_until(name, env, root, cache, marker, timeout=120):
    """runs the program until a stdout line contains marker, then SIGKILLs it: (stdout so far, saw marker)"""
    import select, signal, time
    wasm = compile_prog(name)
    cmd = [HOST, "--eve-root", root, "--cache-path", cache]
    for k, v in env.items():
        cmd += ["--env", "%s=%s" % (k, v)]
    p = subprocess.Popen(cmd + [wasm], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    out, end, seen = b"", time.time() + timeout, False
    while time.time() < end and p.poll() is None and not seen:
        r, _, _ = select.select([p.stdout], [], [], 0.5)
        if r:
            chunk = os.read(p.stdout.fileno(), 65536)
            out += chunk
            seen = marker.encode() in out
    if p.poll() is None:
        p.send_signal(signal.SIGKILL)
    p.wait()
    err = p.stderr.read()
    return out.decode("utf-8", "replace") + err.decode("utf-8", "replace")[-300:], seen


def run(name, env, root, cache, kill_after=None):
    try:
        wasm = compile_prog(name)
    except Exception as e:
        return "", "compile: " + str(e)[-300:]
    cmd = [HOST, "--eve-root", root, "--cache-path", cache]
    for k, v in env.items():
        cmd += ["--env", "%s=%s" % (k, v)]
    p = subprocess.Popen(cmd + [wasm], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        o, e = p.communicate(timeout=kill_after or 600)
    except subprocess.TimeoutExpired:
        p.kill()
        o, e = p.communicate()
    return o.decode("utf-8", "replace"), e.decode("utf-8", "replace")


def main():
    which = sys.argv[1:] or ["c11", "c9", "c10", "c12", "c9p", "c11k", "c12v", "doorbell", "c7"]
    if not os.path.exists(HOST):
        C.check("the eve-mmap host is built (vs/hosts/eve-mmap/build)", False, HOST)
        C.done()
    root = tempfile.mkdtemp()
    import atexit, shutil
    # the slab directories are real bytes (a C9P run writes ~1 GiB of pages): removed at exit, whatever the outcome
    # (L14 unit 7: runs that kept them filled the box's disk)
    atexit.register(shutil.rmtree, root, True)
    cap = {"VS_HEAP_CAPACITY": str(64 * 1048576)}
    if "c11" in which:
        sd = os.path.join(root, "c11")
        o1, e1 = run("c11", {"PT_MODE": "write"}, root, sd)
        C.check("C11 run 1 writes the runtime atom", "wrote" in o1, (o1[-200:], e1[-300:]))
        C.check("C11 the slab directory is per-page files (header.bin + page.NNNN.bin)", os.path.isdir(sd) and
                len([f for f in os.listdir(sd) if f.startswith("page.")]) == 2047, os.listdir(sd)[:4] if os.path.isdir(sd) else "none")
        o2, e2 = run("c11", {"PT_MODE": "read"}, root, sd)
        C.check("C11 run 2 with the same directory reads {:n 42}", "root:{:n 42}" in o2, (o2[-200:], e2[-300:]))
        sk = os.path.join(root, "c11k")
        ok, ek = run("c11", {"PT_MODE": "write", "PT_HANG": "1"}, root, sk, kill_after=60)
        o3, e3 = run("c11", {"PT_MODE": "read"}, root, sk)
        C.check("C11 a run killed after its write: the next reads the written root, never a torn one",
                "root:{:n 42}" in o3, (ok[-100:], o3[-200:], e3[-300:]))
    if "c9" in which:
        o, e = run("c9", cap, root, os.path.join(root, "c9"))
        want = "sum:%d:%d" % (sum(range(1000000)), sum(range(1000000)))
        C.check("C9 a 1M-element vector sums right twice under a 64 MiB working set", want in o, (o[-200:], e[-300:]))
        t = [l for l in o.splitlines() if l.startswith("tier:")]
        C.check("C9 tier-stats: evictions > 0 and reloads > 0", bool(t) and all(x.isdigit() and int(x) > 0 for x in t[0].split(":")[1:]), (t, e[-300:]))
    if "c10" in which:
        o, e = run("c10", cap, root, os.path.join(root, "c10"))
        C.check("C10 an evicted page's version, assoc'd, reads the new value", "v::changed" in o, (o[-200:], e[-300:]))
        p = [l for l in o.splitlines() if l.startswith("promotions:")]
        C.check("C10 a hit on an evicted page reloads it (tier-stats :reloads > 0)", bool(p) and p[0].split(":")[1].isdigit()
                and int(p[0].split(":")[1]) > 0, (p, e[-300:]))
    if "c12" in which:
        sd = os.path.join(root, "c12")
        win = {"VS_EVE_WINDOW_MB": "64"}
        o0, e0 = run("c12", dict(win, PT_MODE="format"), root, sd)
        C.check("C12 run 1 formats the slab directory", "formatted" in o0, (o0[-200:], e0[-300:]))
        if os.path.isdir(sd):
            import struct
            for k in range(2047, 3072):         # the files past the slab: the slab's own files are its live pages
                f = os.path.join(sd, "page.%04d.bin" % k)
                open(f, "ab").close(); os.truncate(f, 1048576)
                fd = os.open(f, os.O_RDWR)
                os.pwrite(fd, struct.pack("<i", k), 100); os.fsync(fd); os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED); os.close(fd)
        o, e = run("c12", win, root, sd)
        ln = [l for l in o.splitlines() if l.startswith("c12:")]
        f = [int(x) for x in ln[0].split(":")[1:]] if ln else []
        print("  receipt: %s (window slots : page files : bad markers : remaps : RssFile growth B)" % (ln[0] if ln else "none"))
        C.check("C12 the directory holds 3,072 page files; the 1,025 past slot 2046 read page by page through a 64-region "
                "window, every marker right", f[:3] == [64, 3072, 0], (ln, o[-200:], e[-300:]))
        C.check("C12 the host remapped the window 1,025 times (vs.mmap/tier-counts)", len(f) > 3 and f[3] == 1025, ln)
        C.check("C12 the resident file-backed bytes grew less than the window (64 slots x 256 KiB touched + 8 MiB) while "
                "256 MiB were read", len(f) > 4 and f[4] < 64 * 262144 + 8 * 1048576, ln)
    if "c9p" in which:
        n9 = int(os.environ.get("C9P_N", "1000000"))
        o, e = run("c9p", dict(cap, C9P_N=str(n9)), root, os.path.join(root, "c9p"))
        want = "sum:%d:%d" % (sum(range(n9)), sum(range(n9)))
        t = [l for l in o.splitlines() if l.startswith("tier:")]
        print("  receipt: %s (DATA evictions : DATA reloads : policy runs : bound : regions claimed : header-only evictions)"
              % (t[0] if t else "none"))
        C.check("C9P the shipped vs.tier policy (run by the program): a %d-element vector sums right twice under the 64-region "
                "(64 MiB of data pages) bound" % n9,
                want in o, (o[-200:], e[-300:]))
        f = t[0].split(":")[1:] if t else []
        C.check("C9P tier-stats: DATA-region evictions > 0 and reloads > 0 (a region with more than the allocator's 32 header "
                "pages in memory; a header-only region is counted apart), the bound 64 regions",
                len(f) == 6 and all(x.isdigit() for x in f) and int(f[0]) > 0 and int(f[1]) > 0 and f[3] == "64", (t, e[-300:]))
        # M2 (the unit-7 audits, rounds 1 and 2): the bound as a MEASURED quantity at EVERY policy run, not once after the last.
        # The program takes the host's mincore pages before each run (its START) and after it (its END), checks both against
        # what may be in memory then, and counts the runs that break it (the program text states the allowance and its basis:
        # END <= 256 pages per bound region + 32 header pages per claimed region; START <= the previous END + 2 pages per
        # element touched in the interval + the same header pages, + the build's regions x 256 for the run after `persistent!`).
        # The slack therefore SCALES with the claimed regions — 32 pages (128 KiB) each, measured (probes/peak_regions.vs: 391
        # of 511 regions at exactly 32) — instead of the fixed 4 MiB of round 2 (2.0 MiB measured margin at 1,000,000).
        v = [l for l in o.splitlines() if l.startswith("vec:")]
        rs = [l for l in o.splitlines() if l.startswith("res:")]
        ck = [l for l in o.splitlines() if l.startswith("chk:")]
        vr = int(v[0].split(":")[1]) if v and v[0].split(":")[1].isdigit() else -1
        rr = [int(x) for x in rs[0].split(":")[1:] if x.lstrip("-").isdigit()] if rs else []
        cc = [int(x) for x in ck[0].split(":")[1:] if x.isdigit()] if ck else []
        print("  receipt: %s (regions the build claimed: the vector and its loop's garbage) %s (after the last run: regions with a "
              "page in memory : 4 KiB pages in memory · the most pages in memory when a run began · host RssFile B)"
              % (v[0] if v else "none", rs[0] if rs else "none"))
        print("  receipt: %s (policy runs measured : runs whose START broke its allowance : runs whose END broke it : the most pages in "
              "memory when a run began : the most when one ended; the bound is %d pages)" % (ck[0] if ck else "none", 64 * 256))
        C.check("C9P the vector spans more than 4x the bound (%d regions claimed by its build)" % vr, vr > 4 * 64, (v, e[-300:]))
        C.check("C9P the bound is measured at EVERY policy run (%s runs): no run ends with more than 64 regions' pages + 32 header "
                "pages per claimed region in memory" % (cc[0] if len(cc) == 5 else "?"),
                len(cc) == 5 and cc[0] > 10 and cc[2] == 0, (ck, e[-300:]))
        C.check("C9P ... and no run STARTS with more than the previous end + the pages its interval's operations touched (2 per "
                "element; the build's regions x 256 once, after `persistent!`) + 32 header pages per claimed region",
                len(cc) == 5 and cc[0] > 10 and cc[1] == 0, (ck, e[-300:]))
        C.check("C9P the last run's end, measured: <= 64 MiB + 128 KiB per claimed region of the slab in memory (mincore over all "
                "%s claimed regions: %s pages = %.1f MiB)" % (f[4] if len(f) == 6 else "?",
                rr[1] if len(rr) == 4 else "?", rr[1] * 4096 / 1048576 if len(rr) == 4 else -1),
                len(rr) == 4 and len(f) == 6 and f[4].isdigit() and rr[1] <= 64 * 256 + 32 * int(f[4]), (rs, e[-300:]))
    if "c9pc" in which:
        # the control for C9P's per-run START check: the same program with NO allowance for `persistent!`'s excursion (the run
        # after it): the check must see it — at 300,000 elements the run after `persistent!` starts with ~123,000 pages in memory
        # against the previous end + 2 x 16,384 + 32 x claimed (probes/peak_trace.vs) — so this leg is red on purpose by the
        # check it proves: it PASSES when the run is flagged.
        n9 = int(os.environ.get("C9PC_N", "300000"))
        o, e = run("c9p", dict(cap, C9P_N=str(n9), C9P_CONTROL="1"), root, os.path.join(root, "c9pc"))
        ck = [l for l in o.splitlines() if l.startswith("chk:")]
        cc = [int(x) for x in ck[0].split(":")[1:] if x.isdigit()] if ck else []
        print("  receipt: %s (runs : START breaks : END breaks : max START pages : max END pages)" % (ck[0] if ck else "none"))
        C.check("C9P control: with no allowance for `persistent!`'s one-operation excursion, the per-run START check flags the run "
                "after it (%d elements)" % n9, len(cc) == 5 and cc[1] >= 1 and cc[2] == 0, (ck, o[-200:], e[-300:]))
    if "c11k" in which:
        sk = os.path.join(root, "c11kp")   # not "c11k": C11's own kill leg uses that directory (another program's slab)
        o1, seen = run_until("c11k", {"PT_HANG": "1"}, root, sk, "policy-hung")
        C.check("C11K run 1: the read rows entered the installed policy, which hangs (BUSY 172 = 1) — then SIGKILL", seen, o1[-300:])
        o2, e2 = run("c11k", {}, root, sk)
        p = [l for l in o2.splitlines() if l.startswith("policy-runs:")]
        C.check("C11K M3: the next run on the killed run's slab runs its policy (policy-runs > 0: 172 was cleared on adopt)",
                bool(p) and p[0].split(":")[1].isdigit() and int(p[0].split(":")[1]) > 0, (p, o2[-200:], e2[-300:]))
    if "c12v" in which:
        import shutil
        s1, s2 = os.path.join(root, "c12v1"), os.path.join(root, "c12v2")
        o1, e1 = run("c12v", {"PT_MODE": "write"}, root, s1)
        roots = [l.split(" ", 1)[1] for l in o1.splitlines() if l.startswith("root ")]
        pages = [l.split(" ")[1:] for l in o1.splitlines() if l.startswith("page ")]
        C.check("C12V run 1 writes the map and names its root and its pages", bool(roots) and len(pages) > 1, (o1[-300:], e1[-300:]))
        idx, o2, e2 = [], "", ""
        if roots and pages:
            os.makedirs(s2, exist_ok=True)
            for cid, k in pages:
                dst = 3000 + int(k)
                shutil.copyfile(os.path.join(s1, "page.%04d.bin" % int(k)), os.path.join(s2, "page.%04d.bin" % dst))
                idx.append("%s=%d" % (cid, dst))
            o2, e2 = run("c12v", {"PT_INDEX": " ".join(idx), "PT_ROOT": roots[0]}, root, s2)
        ln = [l for l in o2.splitlines() if l.startswith("c12v:")]
        f = [int(x) for x in ln[0].split(":")[1:]] if ln else []
        print("  receipt: %s (wrong reads : window remaps : table reloads)" % (ln[0] if ln else "none"))
        C.check("C12V run 2 reads the map back key by key from page files past slot 2046 through an 8-slot PRIVATE value window, "
                "every read equal, the slots remapped under the epoch gate (remaps > 8)", len(f) == 3 and f[0] == 0 and f[1] > 8,
                (ln, o2[-300:], e2[-300:]))
    if "doorbell" in which:
        o, e = run("doorbell", {}, root, os.path.join(root, "doorbell"), kill_after=60)
        C.check("DOORBELL a throw out of request!'s answer fn (resident-scan's f) releases the doorbell: the program catches it and "
                "its next request answers", "first:thrown" in o and any(l.startswith("second:") for l in o.splitlines()),
                (o[-300:], e[-300:]))
    if "c7" in which:
        needle = b"slab-encryption-known-plaintext-7f3a9c1e"

        def files_contain(sd):
            """the needle over every page file's bytes, streamed (the files are sparse; never whole in memory)"""
            if not os.path.isdir(sd):
                return False
            for f in sorted(os.listdir(sd)):
                if not f.startswith("page."):
                    continue
                tail = b""
                with open(os.path.join(sd, f), "rb") as fh:
                    while True:
                        chunk = fh.read(1 << 20)
                        if not chunk:
                            break
                        if needle in tail + chunk:
                            return True
                        tail = (tail + chunk)[-len(needle):]
            return False

        for tag, env, want_in in (("default", {}, False),
                                  ("off", {"VS_SLAB_ENCRYPT": "0"}, True),
                                  ("on", {"VS_SLAB_ENCRYPT": "1"}, False)):
            sd = os.path.join(root, "c7" + tag)
            o1, e1 = run("c7", dict(env, PT_MODE="write"), root, sd)
            C.check("C7 (%s) run 1 writes a map with a known string to the mapped slab" % tag,
                    "wrote" in o1, (o1[-200:], e1[-300:]))
            C.check("C7 (%s) the known string %s in the backing page files" % (tag, "appears" if want_in else "does not appear"),
                    files_contain(sd) == want_in, sd)
            o2, e2 = run("c7", dict(env, PT_MODE="read"), root, sd)
            C.check("C7 (%s) run 2 reads the value back through the program" % tag,
                    "secret:slab-encryption-known-plaintext-7f3a9c1e" in o2, (o2[-200:], e2[-300:]))
        # the local half: no eve host, no network markers — plain wasmtime, the boot's own environ
        try:
            c7flag_wasm = compile_prog("c7flag")
        except Exception as ex:
            c7flag_wasm = None
            C.check("C7 c7flag compiles", False, str(ex)[-300:])
        if c7flag_wasm:
            def flag(env):
                cmd = ["wasmtime", "run", "-W", "exceptions=y", "-W", "shared-memory=y"]
                for k, v in env.items():
                    cmd += ["--env", "%s=%s" % (k, v)]
                p = subprocess.run(cmd + [c7flag_wasm], capture_output=True, text=True, timeout=120)
                return p.stdout + p.stderr
            C.check("C7 local default (no markers, no switch): the boot leaves the keystream off",
                    "enabled:0" in flag({}), flag({})[-300:])
            C.check("C7 VS_SLAB_ENCRYPT=1 overrides the local default: the boot turns the keystream on",
                    "enabled:1" in flag({"VS_SLAB_ENCRYPT": "1"}), flag({"VS_SLAB_ENCRYPT": "1"})[-300:])
            C.check("C7 VS_SLAB_ENCRYPT=0: the boot leaves the keystream off",
                    "enabled:0" in flag({"VS_SLAB_ENCRYPT": "0"}), flag({"VS_SLAB_ENCRYPT": "0"})[-300:])
    C.done()


main()
