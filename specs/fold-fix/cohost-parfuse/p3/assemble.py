#!/usr/bin/env python3
"""P3 assembly (MEASURING AID, the twin-of-record convention): <core.vs> cut before its perf workloads, the one
`[clojure.string :as str]` vanilla's own ns form requires added to the core's :require, a timed STAGE row, then
vanilla_stream.vs's forms after its ns form, byte-identical. Nothing else is written.
usage: assemble.py <core.vs> <vanilla_stream.vs> <out.vs>"""
import sys
core, van, out = sys.argv[1:4]
c = open(core).read()
cut = c.find(";; ── the perf workloads")
if cut >= 0: c = c[:cut]
req = "(:require [cohost.hosts.vs] [cohost.boot] [cohost.shim] [cohost.adapter])"
if req in c:
    c = c.replace(req, req[:-1] + " [clojure.string :as str])", 1)
else:
    assert "(ns cohost.core)" in c
    c = c.replace("(ns cohost.core)", "(ns cohost.core (:require [clojure.string :as str]))", 1)
v = open(van).read()
body = v[v.find("(def args"):]
assert body.startswith("(def args")
open(out, "w").write(c + '\n(println "STAGE core booted" (System/nanoTime))\n' + body)
