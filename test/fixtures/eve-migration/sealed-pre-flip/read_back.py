#!/usr/bin/env python3
"""read_back.py [<fixture-dir>] — CORRECTNESS.md §2's read-back gate over a fixture seal.py wrote: every value read back
equal to the EDN recorded at sealing, every block's address verifying, nothing refused. The builder under test is
VALUESCRIPT_PATH when set, else the committed one (the same rule as seal.py and test/hosts/hostlib.py).

  network-atom, broker-state  every block's key is the SHA-256 of its bytes (a set root's: that XOR 0xEE..., the
                              kernel's and eve.net.codec's rule) and every root key the SHA-256 of its root blob —
                              checked here, with no builder; then each row is served to a FRESH reader (one process a
                              row: a reader's fault ends its program) through a broker and object-store stand-in holding
                              exactly the sealed bytes, and the reader's (vs.net.remote-atom/deref) value compared with
                              the EDN by = in the program; a row read back equal is then WRITTEN OVER by the builder's
                              writer (swap! assoc :read-back/written 1) and a fresh reader, holding no block, reads that
                              back from the store: a writer over data an older writer sealed uploads every block its
                              value names that the store does not hold (WRITE-OVER)
  disk-domain                 the slab directory rebuilt from pages.edn (every file's SHA-256 checked), then
                              disk_domain.vs, compiled by the builder under test, run in read mode under vs-eve-host
                              over it: the runtime atom's value = the EDN

Prints one line a row (PASS / FAIL with the reason) and READ-BACK: <kind> n/m (and WRITE-OVER: <kind> n/m); exits 0 only
when every row passes both."""
import base64, gzip, hashlib, os, re, subprocess, sys, tempfile

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import seal  # noqa: E402  (its stand-ins, its compile and its builder rule)

HERE = os.path.dirname(os.path.realpath(__file__))
VS = os.path.realpath(os.path.join(HERE, "..", "..", "..", ".."))
R = os.path.dirname(VS)
HOST = seal.HOST

READER = r'''(ns read-back (:require [clojure.string :as str] [clojure.edn :as edn] [vs.cljs.json :as json]
                                [vs.net.remote-atom :as ra]))
''' + seal.STANDIN + r'''
(def fixture (edn/read-string (slurp (System/getenv "RB_FILE"))))
(def row (nth fixture (parse-long (System/getenv "RB_ROW"))))
(reset! objects (:blocks row))
(reset! rows {(:atom row) {:root-key (:root-key row) :root-blob (:root-blob row) :epoch 1}})
(def cfg {:endpoint "https://broker.example" :domain-id "d1" :atom-id (:atom row) :api-key "k" :fetch broker :store store})
(let [a (ra/remote-atom cfg)
      v (try (ra/deref a) (catch Exception e (str "REFUSED " (ex-message e))))
      want (edn/read-string (:value row))]
  (println (str "RB " (:atom row) " " (if (= v want) "EQUAL" (str "DIFF got " (pr-str v)))))
  ;; the write over it: this builder's writer swap!s the sealed value, and a FRESH reader (no block held) reads the
  ;; result back from the store — every block the new value names is there, the sealed ones it shares included
  (when (= v want)
    (let [w (try (ra/swap! a assoc :read-back/written 1) nil (catch Exception e (str "REFUSED " (ex-message e))))
          v2 (or w (try (ra/deref (ra/remote-atom cfg)) (catch Exception e (str "REFUSED " (ex-message e)))))
          want2 (assoc want :read-back/written 1)]
      (println (str "RW " (:atom row) " " (if (= v2 want2) "EQUAL" (str "DIFF got " (pr-str v2))))))))
'''


def b64(s):
    return base64.b64decode(s)


def edn_rows(path):
    """the rows of an atoms.edn: (atom id, root key, root blob b64, {key: b64}) — read by pattern, the file's own
    printed shape (seal.py's write-row)"""
    out = []
    for line in open(path):
        a = re.match(r'\s*\{:atom "([^"]*)" :value "', line)
        if not a:
            continue
        # one row a line; past the value's EDN text (its own quotes escaped) the fields are hex and base64, which hold
        # no quote, so the LAST :root-key on the line is the row's
        i = line.rindex(' :root-key "')
        m = re.compile(r' :root-key "([0-9a-f]*)" :root-blob "([^"]*)" :blocks \{').match(line, i)
        if m:
            blocks = dict(re.findall(r'"([0-9a-f]{64})" "([^"]*)"', line[m.end():]))
            out.append((a.group(1), m.group(1), m.group(2), blocks))
    return out


def check_addresses(rows):
    bad = []
    ee = bytes([0xEE] * 32)
    for aid, rk, rb, blocks in rows:
        if hashlib.sha256(b64(rb)).hexdigest() != rk:
            bad.append((aid, "root key is not the SHA-256 of the root blob"))
        for k, v in blocks.items():
            h = hashlib.sha256(b64(v)).digest()
            if h.hex() != k and bytes(a ^ b for a, b in zip(h, ee)).hex() != k:
                bad.append((aid, "block %s is not addressed by its bytes" % k[:16]))
    return bad


def row_lines(path):
    """each row's own line of an atoms.edn, in order (edn_rows' rows)"""
    return [line for line in open(path) if re.match(r'\s*\{:atom "', line)]


def run_reader(w, path, i):
    # the reader is handed its row alone, one row's EDN: a compiled program frees only what an atom's write replaces,
    # and reading the whole fixture to take one row spent 26,528 of the slab's 32,768 pages before the row was read
    # (MEASURED 2026-10-19: a bare program starts at 833, the reader at 27,361; the write over g1:str-keys-300 then
    # ran the slab out)
    d = tempfile.mkdtemp(prefix="rb-row-", dir=os.environ.get("TMPDIR"))
    open(os.path.join(d, "row.edn"), "w").write("[\n" + row_lines(path)[i] + "]\n")
    r = subprocess.run(["wasmtime", "run", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y",
                        "-W", "max-wasm-stack=67108864", "--dir", d + "::/", "--env", "RB_FILE=row.edn",
                        "--env", "RB_ROW=0", w], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=600)
    o = r.stdout.decode("utf-8", "replace")
    trap = "TRAP rc %d %s" % (r.returncode, (r.stderr.decode("utf-8", "replace").strip().splitlines() or [""])[-1][:300])
    m = re.search(r"^RB (\S+) (.*)$", o, re.M)
    if not m:
        return trap, "not run"
    w = re.search(r"^RW (\S+) (.*)$", o, re.M)
    return m.group(2), (w.group(2) if w else ("not run" if m.group(2) != "EQUAL" else trap))


def kind_atoms(fx, kind, w):
    path = os.path.join(fx, kind, "atoms.edn")
    rows = edn_rows(path)
    assert len(rows) == len(row_lines(path)), "a row line edn_rows did not read"
    bad = check_addresses(rows)
    for aid, why in bad:
        print("  FAIL %s %s: %s" % (kind, aid, why))
    ok = wok = 0
    for i, (aid, _, _, blocks) in enumerate(rows):
        a, wr = run_reader(w, path, i)
        good = a == "EQUAL" and not any(b[0] == aid for b in bad)
        ok += good
        wok += wr == "EQUAL"
        print("  %s %s %s (%d blocks)%s" % ("PASS" if good else "FAIL", kind, aid, len(blocks), "" if good else ": " + a))
        if good:
            print("    %s write over it, read by a fresh reader%s" % ("PASS" if wr == "EQUAL" else "FAIL", "" if wr == "EQUAL" else ": " + wr))
    print("READ-BACK: %s %d/%d" % (kind, ok, len(rows)))
    print("WRITE-OVER: %s %d/%d" % (kind, wok, len(rows)))
    return ok == len(rows) and wok == len(rows) and len(rows) > 0


def disk(fx):
    d = os.path.join(fx, "disk-domain")
    t = open(os.path.join(d, "pages.edn")).read()
    root = tempfile.mkdtemp(prefix="rb-disk-", dir=os.environ.get("TMPDIR"))
    sd = os.path.join(root, "slab"); os.makedirs(sd)
    bad = 0
    for f, size, sha, gz in re.findall(r'\{:file "([^"]+)" :size (\d+) :sha256 "([0-9a-f]+)" :gz-b64 "([^"]*)"\}', t):
        b = gzip.decompress(base64.b64decode(gz))
        if len(b) != int(size) or hashlib.sha256(b).hexdigest() != sha:
            print("  FAIL disk-domain %s: its bytes do not match the recorded SHA-256" % f); bad += 1
        open(os.path.join(sd, f), "wb").write(b)
    zm = re.search(r':zero \{:size (\d+) :files \[(.*?)\]\}', t, re.S)
    for f in re.findall(r'"([^"]+)"', zm.group(2)):
        with open(os.path.join(sd, f), "wb") as fh:
            fh.truncate(int(zm.group(1)))
    w = seal.run_prog(open(os.path.join(d, "disk_domain.vs")).read(), "disk_domain")
    r = subprocess.run([HOST, "--eve-root", root, "--cache-path", sd, "--env", "PT_MODE=read", w],
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=600)
    o = r.stdout.decode("utf-8", "replace")
    good = "equal:true" in o and bad == 0
    print("  %s disk-domain the runtime atom%s" % ("PASS" if good else "FAIL", "" if good else ": " + (o[-300:] or r.stderr.decode("utf-8", "replace")[-300:])))
    print("READ-BACK: disk-domain %d/1" % good)
    return good


def main():
    fx = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "landing-a")
    print("READ-BACK: builder %s" % hashlib.sha256(open(seal.BUILDER, "rb").read()).hexdigest()[:16])
    w = seal.run_prog(READER, "read_back")
    ok = kind_atoms(fx, "network-atom", w)
    ok = kind_atoms(fx, "broker-state", w) and ok
    ok = disk(fx) and ok
    print("READ-BACK: %s" % ("PASS" if ok else "FAIL"))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
