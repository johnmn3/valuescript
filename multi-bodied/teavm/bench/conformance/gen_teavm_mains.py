#!/usr/bin/env python3
"""Generate per-chunk TeaVM main namespaces (gen-class), v2 dynamic design.

v1 statically required the chunk's test namespaces, so a single
load-time death on the body (e.g. a reflective #= constant construction
in data_structures__init) killed the whole chunk program inside
main<clinit>, before conformance.runner/run! could catch anything.

v2: the main requires only conformance.runner and calls run! with the
chunk's ns list. run! requires each namespace inside try/catch, so a
load death becomes that namespace's LOADFAIL line and the rest of the
chunk still runs. The test namespaces reach the program as AOT-compiled
classes (precompile step in run-teavm-chunked.sh, fed to build.sh via
its PREBUILT hook) and are linked through spike.NsTable, whose
forName answers by name regardless of how the caller built the string.

Usage: gen_teavm_mains.py <chunks-dir> <out-src-dir>
"""
import os, sys

chunks_dir, out_dir = sys.argv[1:3]
os.makedirs(out_dir, exist_ok=True)
for chunk in ["01", "02", "03", "04", "05", "06", "07"]:
    names = [l.strip() for l in open(os.path.join(chunks_dir, f"chunk-{chunk}-namespaces.txt")) if l.strip()]
    quoted = " ".join(names)
    src = f"""(ns conformance.main{chunk}
  "TeaVM body main for conformance chunk {chunk} (dynamic design): calls
   conformance.runner/run! over the chunk's namespace list; each
   namespace is required at runtime inside run!'s try/catch, so a
   load-time failure on the body is that namespace's LOADFAIL, not a
   whole-program death. Test namespaces are AOT-compiled separately
   (see run-teavm-chunked.sh) and linked via spike.NsTable."
  (:gen-class)
  (:require [conformance.runner :as runner]))

(defn -main [& _]
  (runner/run! '({quoted}))
  (shutdown-agents))
"""
    with open(os.path.join(out_dir, f"main{chunk}.clj"), "w") as fh:
        fh.write(src)
    print(f"main{chunk}: {len(names)} ns (dynamic)")
