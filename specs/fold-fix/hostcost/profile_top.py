#!/usr/bin/env python3
"""profile_top.py — a VS_MESH_PROFILE profile, by function.

    profile_top.py <profile.json> <module.threads.wasm> [--names <file>] [--top N] [--tree PCT] [--under NAME]

term/hosts/c/vs-mesh writes the engine's guest profile (the Firefox profiler's JSON) when VS_MESH_PROFILE names a
file. The engine names a frame `<wasm function K>`, K counted from the module's first DEFINED function; this reads the
module's import section for the count of imported functions, so K + that count is the function index `vs compile`'s
names file is keyed by (`<stem>.names` beside the module by default: `<funcidx>\\t<name>` lines, an index's last line
naming it). A function the names file does not know is named from the module's exports, else left `f<index>` (the
thread transform's own functions are the last ones).

Prints the functions by SELF time (the function on top of the stack) and by INCLUSIVE time (anywhere on it), each
sample weighing the time since the one before it. `--tree PCT` prints the call tree, every node at or above PCT
percent of the run. `--under NAME` keeps only the samples with NAME on the stack and reports within them (the tree
then starts at NAME).

Python 3 standard library.
"""
import json
import os
import re
import sys


def leb(b, i):
    r = s = 0
    while True:
        c = b[i]
        i += 1
        r |= (c & 0x7F) << s
        s += 7
        if not c & 0x80:
            return r, i


def wasm_names(path):
    """(count of imported functions, {function index: export name})"""
    with open(path, "rb") as f:
        b = f.read()
    i, nimp, exports = 8, 0, {}
    while i < len(b):
        sec = b[i]
        size, i = leb(b, i + 1)
        end = i + size
        if sec == 2:
            n, j = leb(b, i)
            for _ in range(n):
                for _ in range(2):
                    ln, j = leb(b, j)
                    j += ln
                kind = b[j]
                j += 1
                if kind == 0:
                    nimp += 1
                    _, j = leb(b, j)
                elif kind == 1:
                    j += 1
                    fl, j = leb(b, j)
                    _, j = leb(b, j)
                    if fl & 1:
                        _, j = leb(b, j)
                elif kind == 2:
                    fl, j = leb(b, j)
                    _, j = leb(b, j)
                    if fl & 1:
                        _, j = leb(b, j)
                elif kind == 3:
                    j += 2
                elif kind == 4:
                    j += 1
                    _, j = leb(b, j)
        elif sec == 7:
            n, j = leb(b, i)
            for _ in range(n):
                ln, j = leb(b, j)
                name = b[j:j + ln].decode("utf-8", "replace")
                j += ln
                kind = b[j]
                idx, j = leb(b, j + 1)
                if kind == 0:
                    exports[idx] = name
        i = end
    return nimp, exports


def main():
    args = sys.argv[1:]
    if len(args) < 2:
        sys.exit(__doc__)
    prof, wasm = args[0], args[1]
    names_path, top, tree, under = None, 30, None, None
    rest = args[2:]
    while rest:
        a = rest.pop(0)
        if a == "--names":
            names_path = rest.pop(0)
        elif a == "--top":
            top = int(rest.pop(0))
        elif a == "--tree":
            tree = float(rest.pop(0))
        elif a == "--under":
            under = rest.pop(0)
        else:
            sys.exit(__doc__)
    if names_path is None:
        names_path = re.sub(r"(\.threads)?\.wasm$", "", wasm) + ".names"
    nimp, named = wasm_names(wasm)
    if os.path.exists(names_path):
        with open(names_path, encoding="utf-8", errors="replace") as f:
            for ln in f:
                idx, _, name = ln.rstrip("\n").partition("\t")
                if idx.isdigit() and name:
                    named[int(idx)] = name

    with open(prof) as f:
        p = json.load(f)
    t = p["threads"][0]
    strings = t["stringArray"]

    def label(func):
        s = strings[t["funcTable"]["name"][func]]
        m = re.match(r"<wasm function (\d+)>$", s)
        if not m:
            return s
        idx = int(m.group(1)) + nimp
        return named.get(idx, "f%d" % idx)

    frame_func = t["frameTable"]["func"]
    st_prefix, st_frame = t["stackTable"]["prefix"], t["stackTable"]["frame"]
    cache = {}

    def stack(s):
        """outermost first"""
        if s is None:
            return ()
        if s not in cache:
            cache[s] = stack(st_prefix[s]) + (label(frame_func[st_frame[s]]),)
        return cache[s]

    smp = t["samples"]
    total = 0.0
    self_ms, incl_ms, root = {}, {}, {}
    for i in range(smp["length"]):
        w = smp["timeDeltas"][i] if i else 0.0
        frames = stack(smp["stack"][i])
        if under is not None:
            if under not in frames:
                continue
            frames = frames[frames.index(under):]
        total += w
        if not frames:
            continue
        self_ms[frames[-1]] = self_ms.get(frames[-1], 0.0) + w
        for fn in set(frames):
            incl_ms[fn] = incl_ms.get(fn, 0.0) + w
        node = root
        for fn in frames:
            ent = node.setdefault(fn, [0.0, {}])
            ent[0] += w
            node = ent[1]
    if total <= 0:
        sys.exit("profile_top: no samples" + (f" under {under}" if under else ""))
    print(f"{prof}: {smp['length']} samples, {total:.1f} ms" + (f" under {under}" if under else "")
          + f"; {nimp} imported functions; names {names_path}")
    for title, table in (("SELF", self_ms), ("INCLUSIVE", incl_ms)):
        print(f"\n{title}  ms      %   function")
        for fn, ms in sorted(table.items(), key=lambda kv: -kv[1])[:top]:
            print(f"   {ms:7.2f} {100 * ms / total:6.1f}   {fn}")
    if tree is not None:
        print(f"\nTREE (nodes at or above {tree:g}% of {total:.1f} ms)")

        def walk(node, depth):
            for fn, (ms, kids) in sorted(node.items(), key=lambda kv: -kv[1][0]):
                if 100 * ms / total < tree:
                    continue
                print(f"   {ms:7.2f} {100 * ms / total:6.1f}   {'  ' * depth}{fn}")
                walk(kids, depth + 1)

        walk(root, 0)


if __name__ == "__main__":
    main()
