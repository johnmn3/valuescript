#!/usr/bin/env python3
"""Fetch basilisp 0.5.1 and its runtime dependencies from PyPI — the official source (operator, 2026-11-23: "Yes, use
the official sources.") — each file's sha256 checked against the digest PyPI's JSON API publishes for it, and every
URL + sha256 written to <out>/MANIFEST. Pure-Python files only: the WASI CPython loads no compiled extension, so a
package that ships C (immutables) is taken as its sdist, whose pure-Python fallback (immutables/map.py) is used.

  python3 -I fetch-official.py <out dir>
"""
import hashlib
import json
import os
import sys
import urllib.request

# basilisp 0.5.1's requires_dist (PyPI JSON): attrs>=22.2.0, immutables<1.0.0,>=0.20, prompt-toolkit<4.0.0,>=3.0.0,
# pyrsistent<1.0.0,>=0.18.0, typing-extensions<5.0.0,>=4.7.0; prompt-toolkit's own: wcwidth. Pinned here to the
# versions fetched on 2026-11-23, so a re-fetch is the same bytes.
PINS = [
    ("basilisp", "0.5.1", "wheel"),
    ("attrs", "26.1.0", "wheel"),
    ("immutables", "0.21", "sdist"),
    ("prompt-toolkit", "3.0.53", "wheel"),
    ("pyrsistent", "0.20.0", "wheel"),
    ("typing-extensions", "4.16.0", "wheel"),
    ("wcwidth", "0.9.5", "wheel"),
]


def main(out):
    os.makedirs(out, exist_ok=True)
    lines = []
    for name, version, kind in PINS:
        meta = json.load(urllib.request.urlopen("https://pypi.org/pypi/%s/%s/json" % (name, version)))
        files = [f for f in meta["urls"]
                 if (kind == "wheel" and f["packagetype"] == "bdist_wheel" and f["filename"].endswith("-py3-none-any.whl"))
                 or (kind == "sdist" and f["packagetype"] == "sdist")]
        if len(files) != 1:
            raise SystemExit("%s %s: %d candidate %s files on PyPI" % (name, version, len(files), kind))
        f = files[0]
        data = urllib.request.urlopen(f["url"]).read()
        got = hashlib.sha256(data).hexdigest()
        if got != f["digests"]["sha256"]:
            raise SystemExit("%s: sha256 %s, PyPI publishes %s" % (f["filename"], got, f["digests"]["sha256"]))
        open(os.path.join(out, f["filename"]), "wb").write(data)
        lines.append("%s  %s  %s" % (got, f["filename"], f["url"]))
        print("VERIFIED", got, f["filename"])
    open(os.path.join(out, "MANIFEST"), "w").write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv[1])
