#!/usr/bin/env python3
"""profsum.py — summarize a wasmtime guest profile (`wasmtime run --profile=guest=<file.json>`, the Firefox
processed-profile format) as self-time and inclusive-time tables by wasm function name (the module's name section:
compile with `vs compile --debug` so the program's .names are attached).

  profsum.py <profile.json> [--top N] [--names <prog.names>]
Python 3 standard library only.
"""
import collections
import json
import sys


def main():
    args = sys.argv[1:]
    top = 40
    names = None
    path = None
    i = 0
    while i < len(args):
        if args[i] == "--top":
            top = int(args[i + 1]); i += 2
        elif args[i] == "--names":
            names = args[i + 1]; i += 2
        else:
            path = args[i]; i += 1
    prof = json.load(open(path))
    nm = {}
    if names:
        for ln in open(names):
            p = ln.rstrip("\n").split("\t")
            if len(p) >= 2:
                nm[int(p[0])] = p[1]
    total = 0
    self_t = collections.Counter()
    incl_t = collections.Counter()
    for th in prof.get("threads", []):
        strings = th.get("stringTable") or th.get("stringArray") or []
        ft = th["funcTable"]
        fnames = ft["name"]
        frames = th["frameTable"]["func"]
        st = th["stackTable"]
        s_frame, s_prefix = st["frame"], st["prefix"]
        samples = th["samples"]
        stacks = samples["stack"]
        weights = samples.get("weight") or [1] * len(stacks)
        def fname(fi):
            s = fnames[fi]
            s = strings[s] if isinstance(s, int) else s
            # wasmtime names a function "wasm[0]::function[N]" when unnamed, or by its name-section name
            if s.startswith("wasm[0]::function[") and nm:
                try:
                    idx = int(s[len("wasm[0]::function["):-1])
                    return nm.get(idx, s)
                except ValueError:
                    return s
            return s
        for sidx, w in zip(stacks, weights):
            if sidx is None:
                continue
            total += w
            seen = set()
            cur = sidx
            first = True
            while cur is not None:
                f = fname(frames[s_frame[cur]])
                if first:
                    self_t[f] += w
                    first = False
                if f not in seen:
                    incl_t[f] += w
                    seen.add(f)
                cur = s_prefix[cur]
    print(f"samples (weighted): {total}")
    print("\n== self time ==")
    for f, c in self_t.most_common(top):
        print(f"{100.0 * c / total:6.2f}%  {c:8d}  {f}")
    print("\n== inclusive ==")
    for f, c in incl_t.most_common(top):
        print(f"{100.0 * c / total:6.2f}%  {c:8d}  {f}")


if __name__ == "__main__":
    main()
