#!/usr/bin/env python3
"""Compile .py / .lpy sources under wasm CPython (the lpy sister).

Guest program for basilisp_library and the box determinism harness.
Runs inside python.wasm (or a host CPython 3.13 for dry checks). Not a
pipeline tool — it is the sister's compile step.

Usage:
  lpy_compile.py --out DIR --label LABEL --ns NS --unit UNIT
                 [--unit-digest PATH] [--action-key PATH]
                 [--out-artifact-manifest PATH] [--out-caps-manifest PATH]
                 [--src FILE ...] [--src-path LOGICAL ...]
                 [--dep-unit FILE ...]

SOURCE_DATE_EPOCH and PYTHONHASHSEED should be 0 in the environment.
.pyc files are written with hash-based invalidation so the 16-byte header
is a function of the source bytes, not mtime. .lpyc files get mtime 0 in
their Basilisp header; the unit digest is sha256 of the marshal payload
(bytes after the 12-byte header) so a leftover timestamp cannot split it.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import py_compile
import sys
from pathlib import Path


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _stable_pyc_digest(blob: bytes) -> str:
    # PEP 552: 16-byte header (magic, flags, source hash) then marshal.
    # Hash the whole file: hash-based pycs are deterministic for equal source.
    return _sha256(blob)


def _stable_lpyc_digest(blob: bytes) -> str:
    # Basilisp header is MAGIC(4) + mtime(4) + size(4) + marshal.
    # Digest the payload only so mtime cannot split the unit.
    if len(blob) < 12:
        raise SystemExit(f"lpyc too short: {len(blob)} bytes")
    return _sha256(blob[12:])


def _compile_py(src: Path, dest: Path) -> bytes:
    dest.parent.mkdir(parents=True, exist_ok=True)
    mode = py_compile.PycInvalidationMode.CHECKED_HASH
    py_compile.compile(
        str(src),
        cfile=str(dest),
        doraise=True,
        optimize=0,
        invalidation_mode=mode,
    )
    return dest.read_bytes()


def _compile_lpy(src: Path, dest: Path, ns: str) -> bytes:
    # Import basilisp only when an .lpy/.cljc is present.
    import types

    import basilisp.importer as importer
    import basilisp.main as bl_main
    from basilisp.lang import compiler as compiler
    from basilisp.lang import reader, runtime

    bl_main.init()
    module = runtime._new_module(ns)
    all_bytecode: list[types.CodeType] = []
    forms = reader.read_file(str(src), resolver=runtime.resolve_alias)
    compiler.compile_module(
        forms,
        compiler.CompilerContext(
            filename=str(src), opts=runtime.get_compiler_opts()
        ),
        module,
        collect_bytecode=all_bytecode.append,
    )
    # Zero mtime for a stable header; the unit digest hashes the payload only.
    source_size = src.stat().st_size
    blob = bytes(importer._basilisp_bytecode(0, source_size, all_bytecode))
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(blob)
    return blob


def _artifact_name(logical: str) -> str:
    p = Path(logical)
    suf = p.suffix.lower()
    if suf == ".py":
        return str(p.with_suffix(".pyc"))
    if suf in (".lpy", ".cljc"):
        return str(p.with_suffix(".lpyc"))
    return str(p) + ".out"


def _edn_str(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _edn_set(items) -> str:
    return "#{" + " ".join(_edn_str(x) for x in items) + "}"


def main(argv=None) -> int:
    os.environ.setdefault("SOURCE_DATE_EPOCH", "0")
    os.environ.setdefault("PYTHONHASHSEED", "0")
    os.environ.setdefault("PYTHONDONTWRITEBYTECODE", "1")

    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--label", required=True)
    ap.add_argument("--ns", required=True)
    ap.add_argument("--unit", default="ns")
    ap.add_argument("--unit-digest")
    ap.add_argument("--action-key")
    ap.add_argument("--out-artifact-manifest")
    ap.add_argument("--out-artifact")
    ap.add_argument("--out-caps-manifest")
    ap.add_argument("--src", action="append", default=[])
    ap.add_argument("--src-path", action="append", default=[])
    ap.add_argument("--dep-unit", action="append", default=[])
    ap.add_argument("--digests-out", help="write a line-oriented digest table")
    args = ap.parse_args(argv)

    if args.src_path and len(args.src_path) != len(args.src):
        raise SystemExit("--src-path count must match --src")
    logicals = args.src_path or [s.replace("\\", "/") for s in args.src]

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    records = []
    for src_s, logical in zip(args.src, logicals):
        src = Path(src_s)
        if not src.is_file():
            raise SystemExit(f"missing source: {src}")
        # Freeze source mtime so any leftover timestamp-based path is still stable.
        os.utime(src, (0, 0))
        dest = out / _artifact_name(logical)
        suf = src.suffix.lower()
        if suf == ".py":
            blob = _compile_py(src, dest)
            digest = _stable_pyc_digest(blob)
        elif suf in (".lpy", ".cljc"):
            blob = _compile_lpy(src, dest, args.ns)
            digest = _stable_lpyc_digest(blob)
        else:
            raise SystemExit(f"unsupported source suffix: {src}")
        records.append(
            {
                "logical": logical.replace("\\", "/"),
                "dest": str(dest),
                "digest": digest,
                "size": len(blob),
            }
        )

    # Unit digest: sorted (logical, artifact-digest) plus dep unit digest bytes.
    parts = []
    for rec in sorted(records, key=lambda r: r["logical"]):
        parts.append(f"{rec['logical']} {rec['digest']}\n".encode())
    for dep in sorted(args.dep_unit):
        parts.append(Path(dep).read_bytes() + b"\n")
    unit = _sha256(b"".join(parts))

    unit_path = Path(args.unit_digest) if args.unit_digest else out / "unit.digest"
    unit_path.parent.mkdir(parents=True, exist_ok=True)
    unit_path.write_text(unit + "\n", encoding="utf-8")

    key_path = Path(args.action_key) if args.action_key else out / "action.key.edn"
    src_vec = " ".join(_edn_str(p) for p in logicals)
    key = (
        "{:label "
        + _edn_str(args.label)
        + " :leg :lpy :unit "
        + _edn_str(args.unit)
        + " :ns "
        + _edn_str(args.ns)
        + " :cmd [\"lpy-compile\""
        + (f" {src_vec}" if src_vec else "")
        + "] :env {} :unit-digest "
        + _edn_str(unit)
        + "}\n"
    )
    key_path.parent.mkdir(parents=True, exist_ok=True)
    key_path.write_text(key, encoding="utf-8")

    art_man = (
        Path(args.out_artifact_manifest)
        if args.out_artifact_manifest
        else out / "artifact.edn"
    )
    art_lines = [
        "{:label " + _edn_str(args.label),
        " :leg :lpy",
        " :ns " + _edn_str(args.ns),
        " :unit " + _edn_str(args.unit),
        " :unit-digest " + _edn_str(unit),
        " :artifacts [",
    ]
    for rec in records:
        art_lines.append(
            "  {:path "
            + _edn_str(rec["logical"])
            + " :digest "
            + _edn_str(rec["digest"])
            + " :size "
            + str(rec["size"])
            + "}"
        )
    art_lines.append("]}\n")
    art_man.parent.mkdir(parents=True, exist_ok=True)
    art_man.write_text("".join(art_lines), encoding="utf-8")

    caps_man = (
        Path(args.out_caps_manifest)
        if args.out_caps_manifest
        else out / "caps.edn"
    )
    # Caps are filled by the Layer-1 tagger at the rule/harness layer; the
    # compile action leaves an empty-but-present per-sister map.
    caps_man.parent.mkdir(parents=True, exist_ok=True)
    caps_man.write_text("{:caps {:lpy #{}} :note :pending-tagger-merge}\n", encoding="utf-8")

    if args.digests_out:
        p = Path(args.digests_out)
        p.parent.mkdir(parents=True, exist_ok=True)
        lines = [f"UNIT {unit}\n"]
        for rec in sorted(records, key=lambda r: r["logical"]):
            lines.append(f"FILE {rec['logical']} {rec['digest']} {rec['size']}\n")
        p.write_text("".join(lines), encoding="utf-8")


    if getattr(args, "out_artifact", None):
        art = Path(args.out_artifact)
        art.parent.mkdir(parents=True, exist_ok=True)
        lines = [f"unit {unit}\n"]
        for rec in records:
            lines.append(f"{rec['logical']} {rec['digest']} {rec['size']}\n")
        art.write_text("".join(lines), encoding="utf-8")

    sys.stdout.write(f"unit {unit}\n")
    for rec in records:
        sys.stdout.write(f"file {rec['logical']} {rec['digest']}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
