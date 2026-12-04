#!/usr/bin/env python3
"""seal.py <out-dir> — CORRECTNESS.md §2's "sealed data read back across the flip": atoms sealed by a pre-flip builder,
each with the EDN of what was written, for a later builder to read back (read_back.py). One directory per kind:

  network-atom/atoms.edn   values written by VS's own network writer (vs.net.remote-atom/reset!: the VSNP root blob,
                           the walker's blocks, cas-root) through a broker and object-store stand-in — the network-atoms
                           work's G1 corpus (vs/test/vs/fixtures/vsv2-blocks.edn, a non-map value as {:v value}) and
                           ADAPTERS.md §5's four shapes, one process a row (a fresh slab: nothing an earlier row
                           sealed is taken for a block the store holds). A row: {:atom :value (EDN text) :root-key :root-blob (base64)
                           :blocks {key base64}}; a value the writer refuses is a comment naming the refusal.
  broker-state/atoms.edn   the script broker's state (script.broker.seed/demo-atoms: its users, org, repos and index,
                           the atoms test/script_broker's run seeds), written the same way, one network atom a broker atom.
  disk-domain/             eve_mmap_tiers.py C11's run-1 shape: a program's slab under vs-eve-host --cache-path, its
                           runtime atom reset! to a nested value, then exited. The slab directory is header.bin and 2,047
                           page.NNNN.bin files, most of them zero: pages.edn names every non-zero page and holds it
                           gzip+base64; value.edn is the EDN written. read_back.py rebuilds the directory and runs C11's run 2.

The builder is VALUESCRIPT_PATH when set, else the committed vs/src/vs/kernel/wasm/valuescript.wasm; MANIFEST.edn names
it by SHA-256, with the commit it was sealed at. Tooling (tooling is bash or Python); the programs are VS."""
import base64, gzip, hashlib, os, re, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.realpath(__file__))
VS = os.path.realpath(os.path.join(HERE, "..", "..", "..", ".."))
R = os.path.dirname(VS)
CORPUS = os.path.join(VS, "test", "vs", "fixtures", "vsv2-blocks.edn")
HOST = os.environ.get("EVE_MMAP_HOST") or os.path.join(VS, ".work", "eve-mmap", "vs-eve-host")
BUILDER = os.environ.get("VALUESCRIPT_PATH") or os.path.join(VS, "src", "vs", "kernel", "wasm", "valuescript.wasm")

# script.broker.seed/demo-atoms' ids, in its order (test/script_broker/seed_test.vs dataset-order-and-ids)
BROKER_IDS = ["user:alice", "user:bob", "org:acme", "repo:alice/demo", "repo:alice/secret", "repo:acme/api",
              "system:script-broker:index"]
SHAPES = ['{:v [{:x nil}]}', '{:v [(1 2)]}', '{:v [[1]]}', '{:big 4294967296}']

# the disk domain's value: every kind the kernel's slab holds a program value as (a map, a vector, a set, a list, a
# string, a keyword, an int32, a double, nested), sealed into the program's own pages
DISK_VALUE = ('{:n 42, :v [1 2 3 [4 5]], :m {"a" "b", :k :kw}, :s #{:x :y}, :l (1 2 3), :d 2.5, '
              ':nested {:deep {:deeper [{:x nil} "text"]}}, :big-vec ' + '[' + ' '.join(str(i) for i in range(100)) + ']}')

STANDIN = r'''
(def objects (atom {}))   ;; key -> base64 bytes, everything the writer PUT
(def rows (atom {}))      ;; atom id -> {:root-key :root-blob (base64) :epoch}
(defn- reply [status m] {:status status :headers {"content-type" "application/json"} :body (json/write-str m)})
;; the id sits in the path raw (vs.net.coordinator): everything between /atoms/ and the route, slashes included
(defn- atom-id [url] (second (re-find #"/atoms/(.+)/[^/]+$" url)))
(defn- broker [url init]
  (let [id (atom-id url)
        body (let [b (:body init)] (if (and (string? b) (pos? (count b))) (json/read-str b) {}))
        row (get @rows id)]
    (cond
      (str/ends-with? url "/deref")
      (reply 200 (cond-> {"root_key" (:root-key row) "epoch" (or (:epoch row) 0) "lease_id" (str "lease-" id) "lease_ttl" 60}
                   (:root-blob row) (assoc "root_blob" (:root-blob row))))
      (str/ends-with? url "/cas-root")
      (if (= (get body "old_key") (:root-key row))
        (let [e (inc (or (:epoch row) 0))]
          (swap! rows assoc id {:root-key (get body "new_key") :root-blob (get body "root_blob") :epoch e})
          (reply 200 {"status" "ok" "epoch" e}))
        (reply 409 {"status" "conflict" "current_key" (:root-key row) "current_epoch" (:epoch row)}))
      :else (reply 200 {"status" "ok"}))))
(def store
  {:presign (fn [mode shas] (into {} (map (fn [k] [k (str "https://store.example/bkt/" k)]) shas)))
   :fetch (fn [url init]
            (let [k (last (str/split (first (str/split url #"\?")) #"/"))
                  method (or (:method init) "GET")]
              (cond
                (= method "PUT") (do (swap! objects assoc k (:body init)) {:status 200 :headers {} :body ""})
                (= method "HEAD") {:status (if (contains? @objects k) 200 404) :headers {} :body ""}
                :else (let [o (get @objects k)] (if (nil? o) {:status 404 :headers {} :body ""} {:status 200 :headers {} :body o})))))})
(defn write-row
  "writes value v to network atom id through the stand-ins; prints the row (or a comment naming the refusal)"
  [id v]
  (reset! objects {})
  (let [a (ra/remote-atom {:endpoint "https://broker.example" :domain-id "d1" :atom-id id :api-key "k"
                           :fetch broker :store store})
        r (try (ra/reset! a v) nil (catch Exception e (str "the writer refuses it: " (ex-message e))))]
    (if r
      (println (str " ;; " id " " (pr-str (pr-str v)) " — " r))
      (let [row (get @rows id)]
        (println (str " {:atom " (pr-str id) " :value " (pr-str (pr-str v)) " :root-key " (pr-str (:root-key row))
                      " :root-blob " (pr-str (:root-blob row)) " :blocks " (pr-str (into (sorted-map) @objects)) "}"))))))
'''


def corpus_values():
    """the G1 corpus's (name, value text) rows, in its order (the :value strings, EDN in an EDN string)"""
    t = open(CORPUS).read()
    out = []
    for m in re.finditer(r':name "((?:[^"\\]|\\.)*)" :value "((?:[^"\\]|\\.)*)"', t):
        out.append((m.group(1), edn_unescape(m.group(2))))
    return out


def edn_unescape(s):
    """an EDN string literal's body read back: its escapes (\\\\ \\" \\n \\t \\r \\uXXXX) and every other character as is"""
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            if n == "u":
                out.append(chr(int(s[i + 2:i + 6], 16))); i += 6; continue
            out.append({"n": "\n", "t": "\t", "r": "\r"}.get(n, n)); i += 2; continue
        out.append(c); i += 1
    return "".join(out)


def edn_str(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n') + '"'


def run_prog(src, name, env=None, wd=None):
    wd = wd or tempfile.mkdtemp(prefix="seal-", dir=os.environ.get("TMPDIR"))
    p = os.path.join(wd, name + ".vs")
    open(p, "w").write(src)
    w = os.path.join(wd, name + ".wasm")
    e = dict(os.environ)
    e["VS_LIB_ROOTS"] = os.path.join(R, "src")
    c = subprocess.run([os.path.join(VS, "bin", "vs"), "compile", p, "-o", w], stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, env=e, timeout=900)
    if c.returncode != 0 or not os.path.exists(w):
        sys.exit("seal: compiling %s failed: %s" % (name, (c.stdout + c.stderr).decode("utf-8", "replace")[-800:]))
    return w


def run_wasm(w, timeout=600):
    r = subprocess.run(["wasmtime", "run", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y",
                        "-W", "max-wasm-stack=67108864", w], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
    return r.returncode, r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")


def run_rows(src, name, ids):
    """compiles src once and runs it once a row (SEAL_ROW=i): a fresh slab a row, so no block one row sealed is
    taken for one the stand-in store holds when the next row writes (the walker sends only what the store lacks)"""
    w = run_prog(src, name)
    lines = []
    for i in range(len(ids)):
        r = subprocess.run(["wasmtime", "run", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y",
                            "-W", "max-wasm-stack=67108864", "--env", "SEAL_ROW=%d" % i, w],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=600)
        o = r.stdout.decode("utf-8", "replace").strip()
        e = r.stderr.decode("utf-8", "replace")
        if r.returncode != 0 and not o:
            # the writer's process died (a trap): the row is a refusal naming it, as a throw's is
            t = re.search(r"wasm trap: [^\n]*", e)
            f = re.search(r"memory fault at wasm address (0x[0-9a-f]+) in linear memory of size (0x[0-9a-f]+)", e)
            lines.append(" ;; %s — the writer traps: %s%s" % (ids[i], t.group(0) if t else "rc %d" % r.returncode,
                         " (address %s, memory %s)" % f.groups() if f else ""))
            continue
        if r.returncode != 0 or not (o.startswith("{:atom") or o.startswith(";;")):
            sys.exit("seal: %s row %d failed (rc %d): %s %s" % (name, i, r.returncode, o[-300:], e[-600:]))
        lines.append(" " + o)
    return "[\n" + "\n".join(lines) + "\n]\n"


def seal_network(out):
    rows = corpus_values()
    vals = ["(as-map (edn/read-string %s))" % edn_str(v) for _, v in rows] + \
           ["(edn/read-string %s)" % edn_str(v) for v in SHAPES]
    ids = ["g1:" + n for n, _ in rows] + ["shape:%d" % (i + 1) for i in range(len(SHAPES))]
    src = ['(ns seal-network (:require [clojure.string :as str] [clojure.edn :as edn] [vs.cljs.json :as json]'
           ' [vs.net.remote-atom :as ra]))', STANDIN,
           '(defn as-map [v] (if (map? v) v {:v v}))',
           '(def ids [%s])' % " ".join(edn_str(i) for i in ids),
           '(def i (parse-long (System/getenv "SEAL_ROW")))',
           '(write-row (nth ids i) (case i %s))' % " ".join("%d %s" % (j, v) for j, v in enumerate(vals))]
    o = run_rows("\n".join(src), "seal_network", ids)
    d = os.path.join(out, "network-atom"); os.makedirs(d, exist_ok=True)
    open(os.path.join(d, "atoms.edn"), "w").write(o)
    return o


def seal_broker(out):
    src = ['(ns seal-broker (:require [clojure.string :as str] [vs.cljs.json :as json]'
           ' [vs.net.remote-atom :as ra] [script.broker.seed :as seed]))', STANDIN,
           '(let [[id v] (nth (seed/demo-atoms) (parse-long (System/getenv "SEAL_ROW")))] (write-row id v))']
    o = run_rows("\n".join(src), "seal_broker", BROKER_IDS)
    d = os.path.join(out, "broker-state"); os.makedirs(d, exist_ok=True)
    open(os.path.join(d, "atoms.edn"), "w").write(o)
    return o


DISK_PROG = '''(ns disk-domain (:require [clojure.edn :as edn]))
(def written %s)
(if (= "write" (System/getenv "PT_MODE"))
  (do (reset! (vs.core/runtime-atom) (edn/read-string written)) (println "wrote"))
  (let [v (deref (vs.core/runtime-atom))]
    (println (str "root:" (pr-str v)))
    (println (str "equal:" (= v (edn/read-string written))))))
''' % edn_str(DISK_VALUE)


def seal_disk(out):
    if not os.path.exists(HOST):
        sys.exit("seal: the eve-mmap host is not built (vs/hosts/eve-mmap/build): " + HOST)
    w = run_prog(DISK_PROG, "disk_domain")
    root = tempfile.mkdtemp(prefix="seal-disk-", dir=os.environ.get("TMPDIR"))
    sd = os.path.join(root, "slab")
    r = subprocess.run([HOST, "--eve-root", root, "--cache-path", sd, "--env", "PT_MODE=write", w],
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=600)
    o = r.stdout.decode("utf-8", "replace")
    if "wrote" not in o:
        sys.exit("seal: the disk-domain write failed: %s %s" % (o[-300:], r.stderr.decode("utf-8", "replace")[-600:]))
    d = os.path.join(out, "disk-domain"); os.makedirs(d, exist_ok=True)
    files = sorted(os.listdir(sd))
    rows = []
    for f in files:
        b = open(os.path.join(sd, f), "rb").read()
        if f == "header.bin" or any(b):
            rows.append(' {:file %s :size %d :sha256 "%s" :gz-b64 "%s"}' % (
                edn_str(f), len(b), hashlib.sha256(b).hexdigest(),
                base64.b64encode(gzip.compress(b, 9, mtime=0)).decode()))
    zero = [f for f in files if f != "header.bin" and f not in {x.split('"')[1] for x in rows}]
    sizes = sorted({os.path.getsize(os.path.join(sd, f)) for f in zero})
    with open(os.path.join(d, "pages.edn"), "w") as fh:
        fh.write(";; the slab directory vs-eve-host --cache-path wrote: every non-zero file, gzip then base64; every other\n")
        fh.write(";; file named in :zero is that many zero bytes\n")
        fh.write("{:files [\n%s\n]\n :zero {:size %s :files [%s]}}\n" % (
            "\n".join(rows), sizes[0] if len(sizes) == 1 else sizes, " ".join(edn_str(f) for f in zero)))
    open(os.path.join(d, "value.edn"), "w").write(DISK_VALUE + "\n")
    open(os.path.join(d, "disk_domain.vs"), "w").write(DISK_PROG)
    return len(rows), len(zero)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--kinds=")]
    kinds = ([a.split("=", 1)[1].split(",") for a in sys.argv[1:] if a.startswith("--kinds=")]
             or [["network-atom", "broker-state", "disk-domain"]])[0]
    out = args[0] if args else os.path.join(HERE, "landing-a")
    os.makedirs(out, exist_ok=True)
    if "network-atom" in kinds:
        seal_network(out)
    if "broker-state" in kinds:
        seal_broker(out)
    if "disk-domain" not in kinds:
        print("SEAL: DONE", out, kinds)
        return
    nz, z = seal_disk(out)
    head = subprocess.run(["git", "-C", R, "rev-parse", "HEAD"], stdout=subprocess.PIPE).stdout.decode().strip()
    sha = hashlib.sha256(open(BUILDER, "rb").read()).hexdigest()
    ksha = hashlib.sha256(open(os.path.join(VS, "src", "vs", "kernel", "wasm", "kernel.wasm"), "rb").read()).hexdigest()
    with open(os.path.join(out, "MANIFEST.edn"), "w") as fh:
        fh.write('{:sealed-at-commit "%s"\n :builder {:path %s :sha256 "%s" :bytes %d}\n :kernel {:sha256 "%s"}\n'
                 ' :sealer "vs/test-fixtures/eve-migration/sealed-pre-flip/seal.py"\n'
                 ' :kinds {:network-atom "network-atom/atoms.edn" :broker-state "broker-state/atoms.edn"'
                 ' :disk-domain "disk-domain/pages.edn + value.edn"}\n :disk-domain-files {:non-zero %d :zero %d}}\n' % (
                     head, edn_str(os.path.relpath(BUILDER, R)), sha, os.path.getsize(BUILDER), ksha, nz, z))
    print("SEAL: DONE", out)


if __name__ == "__main__":
    main()
