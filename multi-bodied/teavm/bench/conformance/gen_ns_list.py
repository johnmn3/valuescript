#!/usr/bin/env python3
"""Print the Clojure test-suite namespaces found under a test root, one per
line, with the official exclusions from Clojure's build.xml applied
(clojure.test-clojure.compilation.load-ns and
clojure.test-clojure.ns-libs-load-later are excluded by upstream's own
run_test.clj invocation; everything else found in test/ runs)."""
import re, sys, pathlib

EXCLUDE = {
    "clojure.test-clojure.compilation.load-ns",
    "clojure.test-clojure.ns-libs-load-later",
}

root = pathlib.Path(sys.argv[1])
found = []
for f in sorted(root.rglob("*.clj")):
    text = f.read_text(errors="replace")
    m = re.search(r"\(ns\s+(?:\^\{[^}]*\}\s+|\^\S+\s+)?([A-Za-z0-9_.\-]+)", text)
    if m and m.group(1) not in EXCLUDE:
        found.append(m.group(1))
for ns in sorted(set(found)):
    print(ns)
