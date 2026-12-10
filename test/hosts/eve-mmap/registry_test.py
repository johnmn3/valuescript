#!/usr/bin/env python3
"""FORMAT-DECISIONS §12 (L24, 2026-10-24) — 10,000 named atoms in one domain, past the 256 its .root header holds; since
§13 (2026-12-02) each a block of the slab, so no slot is claimed and the slot table stays 256 (§12's growth by doubling
was the bound §13 removed). Under the wasmtime embedder of the cross-process mmap tier (vs/hosts/eve-mmap, built by its
`build` on first use). `vs test` serves no embedder, so this check runs here, not as a deftest. Program:
test/hosts/eve-mmap/progs/registry_10k.vs.
"""
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("eve-mmap")
HOST = os.path.join(hostlib.VSROOT, ".work", "eve-mmap", "vs-eve-host")


def main():
    if not os.path.exists(HOST):
        subprocess.run(["bash", os.path.join(hostlib.VSROOT, "src", "hosts", "eve-mmap", "build")], check=True)
    wasm = hostlib.compile_vs(os.path.join(hostlib.progs("eve-mmap"), "registry_10k.vs"))
    d = tempfile.mkdtemp(prefix="eve-registry-")
    try:
        r = subprocess.run([HOST, "--env", "EVE_BASE=%s/dom" % d, "--eve-root", d, wasm],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=1500)
        out = r.stdout.decode("utf-8", "replace")
        facts = dict(l.split(" ", 1) for l in out.splitlines() if " " in l)
        tail = (out + r.stderr.decode("utf-8", "replace"))[-600:]
        C.check("the program ran to its end (rc 0)", r.returncode == 0, tail)
        C.check("10,000 named atoms claimed", facts.get("claimed", "").startswith("10000 "), facts.get("claimed"))
        cap = int(facts.get("capacity", "0") or 0)
        C.check("no slot was claimed: the slot table is the header's 256 (FORMAT-DECISIONS §13)", cap == 256, cap)
        C.check("every atom its own loc", facts.get("distinct-slots") == "10000", facts.get("distinct-slots"))
        C.check("every atom a block of the slab", facts.get("blocks") == "10000", facts.get("blocks"))
        C.check("every block reads as an atom (kind 0x21)", facts.get("block-kind") == "10000", facts.get("block-kind"))
        C.check("every value reads back distinct", facts.get("distinct-values") == "10000", facts.get("distinct-values"))
        C.check("a named lookup finds its atom's value", facts.get("a9999") == "v9999", facts.get("a9999"))
        C.check("the reopened domain's slot table is still 256", facts.get("reopened-capacity") == "256", facts.get("reopened-capacity"))
        C.check("the reopened domain finds a value by name", facts.get("reopened-a4242") == "v4242", facts.get("reopened-a4242"))
        C.check("the reopened domain names every atom's same loc", facts.get("reopened-distinct-slots") == "10000",
                facts.get("reopened-distinct-slots"))
    finally:
        shutil.rmtree(d, ignore_errors=True)
    C.done()


main()
