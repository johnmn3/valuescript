"""Environment manifest generator (plan Phase 0).

Freezes everything about a box that could change a benchmark number:
kernel, cgroup mode and controller set, CPU/RAM/disk, and the version
of every runtime the campaign measures. The manifest's sha256 — taken
over the stable fields, excluding the generation timestamp — stamps
every benchmark record, so environment drift between runs is visible
in the data rather than argued about afterwards.

Modes:
  --collect-only            print this box's manifest JSON to stdout
                            (used over ssh: the file ships itself)
  --out FILE                collect THIS box and write FILE
  --ssh HOST --name NAME --out FILE
                            collect on HOST via `ssh HOST python3 -`,
                            name the box NAME, write FILE here
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import shlex
import shutil
import subprocess
import sys
from datetime import datetime, timezone

BASE_SHA = "ba2d3a041c1f03eb9c7030cf2623752d03f2c883"  # lane branch base

_TOOL_COMMANDS = {
    "java": ["java", "-version"],
    "go": ["go", "version"],
    "rustc": ["rustc", "--version"],
    "gcc": ["gcc", "--version"],
    "clang": ["clang", "--version"],
    "node": ["node", "--version"],
    "wasmtime": ["wasmtime", "--version"],
    "python3": ["python3", "--version"],
}


def _run(argv, timeout=20):
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=timeout)
        text = (p.stdout or "") + (p.stderr or "")
        lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
        return lines[0] if lines else ""
    except Exception:
        return ""


def _which(name):
    path = shutil.which(name)
    if path:
        return path
    candidate = os.path.expanduser(f"~/.local/bin/{name}")
    return candidate if os.path.exists(candidate) else None


def _cgroup_info():
    mode = "none"
    try:
        with open("/proc/mounts") as fh:
            for line in fh:
                parts = line.split()
                if len(parts) >= 3 and parts[1] == "/sys/fs/cgroup":
                    mode = {"cgroup2": "v2", "cgroup": "v1"}.get(parts[2], parts[2])
    except OSError:
        pass
    controllers = ""
    try:
        with open("/sys/fs/cgroup/cgroup.controllers") as fh:
            controllers = fh.read().strip()
    except OSError:
        pass
    return {
        "mode": mode,
        "controllers": controllers.split() if controllers else [],
        "memory_controller": "memory" in controllers.split(),
        "memory_peak_file_present": os.path.exists("/sys/fs/cgroup/memory.peak"),
        "memory_max_file_present": os.path.exists("/sys/fs/cgroup/memory.max"),
    }


def _os_release():
    try:
        with open("/etc/os-release") as fh:
            for line in fh:
                if line.startswith("PRETTY_NAME="):
                    return line.split("=", 1)[1].strip().strip('"')
    except OSError:
        pass
    return ""


def _cpu_model():
    try:
        with open("/proc/cpuinfo") as fh:
            for line in fh:
                if line.startswith("model name"):
                    return line.split(":", 1)[1].strip()
    except OSError:
        pass
    return platform.processor()


def _mem_total_bytes():
    try:
        with open("/proc/meminfo") as fh:
            for line in fh:
                if line.startswith("MemTotal:"):
                    return int(line.split()[1]) * 1024
    except OSError:
        pass
    return None


def collect(box_name: str) -> dict:
    tools = {}
    for name, argv in _TOOL_COMMANDS.items():
        path = _which(argv[0])
        tools[name] = {
            "path": path,
            "version": _run([path] + argv[1:]) if path else None,
        }
    runexec_path = _which("runexec")
    benchexec_version = None
    if runexec_path:
        v = _run([runexec_path, "--version"])
        benchexec_version = v.replace("runexec", "").strip() or v
    uname = platform.uname()
    manifest = {
        "box": box_name,
        "hostname": platform.node(),
        "os": _os_release(),
        "kernel": uname.release,
        "kernel_version": uname.version,
        "arch": uname.machine,
        "cpu": {"count": os.cpu_count(), "model": _cpu_model()},
        "ram_bytes": _mem_total_bytes(),
        "disk_root": {
            "total_bytes": shutil.disk_usage("/").total,
            "free_bytes": shutil.disk_usage("/").free,
        },
        "cgroup": _cgroup_info(),
        "python": {"executable": sys.executable, "version": platform.python_version()},
        "user": os.environ.get("USER") or os.environ.get("LOGNAME") or "",
        "uid": os.getuid() if hasattr(os, "getuid") else None,
        "tools": tools,
        "benchexec": {"path": runexec_path, "version": benchexec_version},
        "repo_base_sha": BASE_SHA,
        "generated_at_utc": datetime.now(timezone.utc).isoformat(),
    }
    return finalize(manifest)


def finalize(manifest: dict) -> dict:
    stable = {k: v for k, v in manifest.items()
              if k not in ("generated_at_utc", "manifest_sha256")}
    canonical = json.dumps(stable, sort_keys=True, separators=(",", ":"))
    manifest["manifest_sha256"] = hashlib.sha256(canonical.encode()).hexdigest()
    return manifest


def collect_remote(ssh_host: str, box_name: str) -> dict:
    with open(os.path.abspath(__file__), "rb") as fh:
        source = fh.read()
    proc = subprocess.run(
        ["ssh", "-o", "ConnectTimeout=30", ssh_host,
         "python3", "-", "--collect-only", "--name", box_name],
        input=source, capture_output=True, timeout=300,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"remote collection failed on {ssh_host}: "
            + proc.stderr.decode(errors="replace")[-500:]
        )
    return json.loads(proc.stdout.decode())


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--name", default=platform.node(), help="box label")
    ap.add_argument("--out", help="write manifest JSON here")
    ap.add_argument("--collect-only", action="store_true",
                    help="print manifest JSON to stdout and exit")
    ap.add_argument("--ssh", help="collect on this ssh host instead")
    args = ap.parse_args(argv)

    if args.collect_only:
        json.dump(collect(args.name), sys.stdout, indent=1, sort_keys=True)
        print()
        return 0
    manifest = collect_remote(args.ssh, args.name) if args.ssh else collect(args.name)
    text = json.dumps(manifest, indent=1, sort_keys=True)
    if args.out:
        with open(args.out, "w") as fh:
            fh.write(text + "\n")
    print(text)
    print(f"manifest_sha256={manifest['manifest_sha256']}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
