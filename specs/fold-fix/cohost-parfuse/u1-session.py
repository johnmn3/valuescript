#!/usr/bin/env python3
"""u1-session.py <dev-image.wasm> <work-dir> — the U1 gate on THE FAST LOOP (procedure.md §1): one session in the :redef
dev image, A/B on the P1 probes.

  1. control  probe-c   heads clojure.core/reduce|map|range       want "500500 true"  (fold helper present)
  2. before   probe-q   heads cohost.core/reduce|map|range        want "500500 false" (today: compiled as written)
  3. the U1 forms of src/vs/analyzer.vs (THE CORE NAMESPACES), each sent as it stands in the file, each reached once by a
     session call (under `session exec lazy` a definition installs only when the session reaches it), the vs.analyzer
     siblings they name declared first (THE SESSION resolves only what it compiled; the image's member answers)
  4. after    probe-q2  as 2                                      want "500500 true"
  5. control  probe-c2  as 1                                      want "500500 true"

"fold helper present" = the session resolves <ns>/sw__line-fold1, the helper F1 emits for the site (probe-c.names in the
batch compile of P1). One line per step: U1 <step> answer <a> want <w> OK|BAD; then U1-GATE: GREEN|RED. Rows and the
embedder's stderr stay in <work-dir>. Tooling (Python), not product code.
"""
import os, re, subprocess, sys

IMG = os.path.abspath(sys.argv[1]); W = os.path.abspath(sys.argv[2])
VS = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
AN = os.path.join(VS, "src/vs/analyzer.vs")
EMBED = os.path.join(VS, "term/hosts/c/vs-embed")
SES = os.path.join(W, "ses"); os.makedirs(SES, exist_ok=True)
rows = open(os.path.join(W, "rows"), "w"); err = open(os.path.join(W, "err"), "w")
sha = subprocess.run(["sha256sum", IMG], capture_output=True, text=True).stdout[:16]
p = subprocess.Popen([EMBED, "--exec-load", "abi", "--cwasm", os.path.join(W, f"dev-{sha}.cwasm"), "--dir", SES + "::/",
                      IMG, "session", "exec", "lazy", "session.vs"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                     stderr=err)
rid = [1]

def send(op, i, text):
    b = text.encode()
    p.stdin.write(f"{op} {i} {len(b)}\n".encode() + b); p.stdin.flush()

def req(text):
    i = rid[0]; rid[0] += 2; ans = "-"; seen = []
    send("eval", i, text); send("stat", i + 1, "")
    while True:
        l = p.stdout.readline().decode(errors="replace")
        if not l:
            return "DEAD", seen
        l = l.rstrip("\n"); rows.write(l + "\n"); rows.flush(); seen.append(l)
        f = l.split(" ", 7)
        if l.startswith(f"R {i} "): ans = f[7] if len(f) > 7 else ""
        elif l.startswith(f"E {i} "): ans = "E:" + (f[7] if len(f) > 7 else l)
        elif l.startswith(f"S {i + 1} "): return ans, seen

def form_text(name):   # the defn as it stands in the file (balanced, strings and comments skipped)
    L = open(AN, encoding="utf-8").read().split("\n")
    i = next(k for k, l in enumerate(L) if l.startswith("(defn " + name + " "))
    d = 0; out = []
    while True:
        c = re.sub(r'"(\\.|[^"\\])*"', '""', L[i]); c = c.split(";")[0] if not c.lstrip().startswith(";") else ""
        d += c.count("(") - c.count(")"); out.append(L[i]); i += 1
        if d <= 0: return "\n".join(out)

U1 = ["f1-core-ns-name?", "f1-stock-ns", "f1-core-ns?", "f1-core-qnorm", "f1-core-head?", "f1-qname", "f1-step-body", "f6-hinted-head?",
      "f6-direct-head", "rd-text-def?"]
REACH = {"f1-core-ns-name?": '(str (f1-core-ns-name? "cohost.core"))',
         "f1-stock-ns": '(str (f1-stock-ns "cohost.string"))',
         "f1-core-qnorm": '(str (f1-core-qnorm "cohost.core/get"))',
         "f1-core-head?": '(str (f1-core-head? (vs.reader-host/sym "x" nil) "y" (f1-locals0) nil))',
         "f1-qname": '(str (f1-qname (vs.reader-host/sym "x" "js") nil))',
         "f1-step-body": '(str (f1-step-body 1 false nil))',
         "f6-hinted-head?": '(str (f6-hinted-head? 1))',
         "f6-direct-head": '(str (f6-direct-head 1))',
         "rd-text-def?": '(str (rd-text-def? 1 nil nil))'}
src = open(AN, encoding="utf-8").read()
defs = set(re.findall(r"^\(def(?:n|n-|macro)?\s+([^\s\[\]()]+)", src, re.M))
texts = {n: form_text(n) for n in U1}
sib = set()
for n, t in texts.items():
    for s in re.findall(r"[(\s\[]([a-z][a-z0-9*!?<>=+\-]*)", re.sub(r'"(\\.|[^"\\])*"', '""', t)):
        if s in defs and s not in U1: sib.add(s)
sib |= {"f1-locals0"}
verdict = []

def step(name, text, want):
    a, _ = req(text); ok = (a == want); verdict.append(ok)
    print(f"U1 {name} answer {a} want {want} {'OK' if ok else 'BAD'}", flush=True)

def probe(ns, q, extra=""):
    return (f"(ns {ns}{extra})\n(defn sw [n] ({q}/reduce + 0 ({q}/map inc ({q}/range n))))\n"
            f"(str (sw 1000) \" \" (some? (resolve (quote {ns}/sw__line-fold1))))")

print(f"u1-session: dev image {sha} · tree {subprocess.run(['git','-C',VS,'rev-parse','--short=9','HEAD'],capture_output=True,text=True).stdout.strip()} · U1 forms {len(U1)} · siblings declared {len(sib)}", flush=True)
step("control-before", probe("probe-c", "clojure.core"), "500500 true")
a, _ = req("(ns cohost.core (:refer-clojure :exclude [reduce map range]))\n(def reduce clojure.core/reduce)\n"
           "(def map clojure.core/map)\n(def range clojure.core/range)\n(str (reduce + 0 [1 2]))")
print(f"U1 stand-in cohost.core answer {a}", flush=True)
step("cohost-before", probe("probe-q", "cohost.core", " (:require [cohost.core])"), "500500 false")
req("(in-ns 'vs.analyzer)")
a, _ = req("(declare " + " ".join(sorted(sib)) + ")")
print(f"U1 declare {len(sib)} answer {a}", flush=True)
for n in U1:
    a, _ = req(texts[n] + ("\n" + REACH[n] if n in REACH else ""))
    print(f"U1 load {n} answer {a}", flush=True)
step("cohost-after", probe("probe-q2", "cohost.core", " (:require [cohost.core])"), "500500 true")
step("control-after", probe("probe-c2", "clojure.core"), "500500 true")
print(f"U1-GATE: {sum(verdict)}/{len(verdict)} -> {'GREEN' if all(verdict) else 'RED'}", flush=True)
p.stdin.close(); p.wait(timeout=60)
sys.exit(0 if all(verdict) else 1)
