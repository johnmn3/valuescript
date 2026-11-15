"""BenchExec executor — the only measurement path this harness has.

Every measurement goes through BenchExec's runexec, which places the
measured command in its own cgroup and reads the cgroup peak register.
Peaks are NEVER taken from wait4/getrusage: a child's rusage peak
inherits its parent's memory at launch, which is exactly the failure
this harness exists to avoid (plan section 4.1).

Box configurations are explicit because the two campaign boxes differ:
- hatch: BenchExec is installed, but the box's cgroup v2 hierarchy has
  ZERO delegated controllers (cgroup.controllers is empty, no
  memory.peak exists), so no cgroup memory measurement is possible
  there at all. capability() reports this with evidence; the executor
  refuses rather than degrading to a sampled or rusage number.
- j-slaa-us: full controller set. Working invocation (found Phase 0):
  systemd-run --user --scope --slice=benchexec -p Delegate=yes
    -- runexec --no-container ...
  (--no-container because Ubuntu 24.04 restricts unprivileged user
  namespaces; cgroup accounting does not need the container.)
"""

from __future__ import annotations

import re
import shlex
import subprocess
import time
import uuid

from .classify import classify

_RUNEXEC_KEYS = {
    "returnvalue": re.compile(r"^returnvalue=(-?\d+)\s*$", re.M),
    "walltime": re.compile(r"^walltime=([0-9.]+)s\s*$", re.M),
    "cputime": re.compile(r"^cputime=([0-9.]+)s\s*$", re.M),
    "memory": re.compile(r"^memory=(\d+)B\s*$", re.M),
    "terminationreason": re.compile(r"^terminationreason=(\S+)\s*$", re.M),
}


class MeasurementUnavailable(RuntimeError):
    """The box cannot produce cgroup measurements; carries the evidence."""

    def __init__(self, box: str, diagnosis: str):
        super().__init__(f"[{box}] measurement unavailable: {diagnosis}")
        self.box = box
        self.diagnosis = diagnosis


class BoxConfig:
    def __init__(self, name, runexec, prefix=(), ssh=None, stage_root=None):
        self.name = name
        self.runexec = runexec
        self.prefix = list(prefix)
        self.ssh = ssh  # e.g. "john@j.slaa.us", or None for local
        self.stage_root = stage_root  # remote staging dir (ssh boxes)

    @classmethod
    def hatch(cls) -> "BoxConfig":
        return cls(name="hatch", runexec="/usr/local/bin/runexec")

    @classmethod
    def j_slaa_us(cls) -> "BoxConfig":
        return cls(
            name="j-slaa-us",
            runexec="/home/john/.local/bin/runexec",
            prefix=[
                "systemd-run", "--user", "--scope", "--slice=benchexec",
                "-p", "Delegate=yes", "--",
            ],
            ssh="john@j.slaa.us",
            stage_root="/home/john/membench-stage",
        )

    @classmethod
    def server_local(cls) -> "BoxConfig":
        """The server config when the harness itself runs ON the server
        (smokes): same runexec and delegation prefix, no ssh hop."""
        cfg = cls.j_slaa_us()
        cfg.ssh = None
        cfg.stage_root = None
        return cfg

    @classmethod
    def by_name(cls, name: str) -> "BoxConfig":
        return {"hatch": cls.hatch, "j-slaa-us": cls.j_slaa_us}[name]()


def _memlimit_arg(nbytes: int) -> str:
    # Always exact bytes. BenchExec reads the "MB" suffix decimally
    # (270MB == 270,000,000 B), so the original MiB-multiple shortcut
    # enforced a cap ~0.86% below the budget_bytes the record claims —
    # a record-integrity defect at MiB multiples, found by the pilot's
    # minimum-budget search (membench-pilot STATUS). Enforced limit
    # must equal recorded budget, byte for byte.
    return f"{nbytes}B"


def _parse_runexec_log(text: str) -> dict:
    out: dict = {}
    for key, rx in _RUNEXEC_KEYS.items():
        m = rx.search(text or "")
        if m:
            out[key] = m.group(1)
    return {
        "return_value": int(out["returnvalue"]) if "returnvalue" in out else None,
        "wall_s": float(out["walltime"]) if "walltime" in out else None,
        "cpu_s": float(out["cputime"]) if "cputime" in out else None,
        "peak_bytes": int(out["memory"]) if "memory" in out else None,
        "termination_reason": out.get("terminationreason"),
    }


class Executor:
    def __init__(self, box: BoxConfig):
        self.box = box
        self._capable: bool | None = None
        self._diagnosis: str = ""

    # -- capability ----------------------------------------------------
    def capability(self) -> bool:
        """Probe with a trivial run; cache the verdict and the evidence."""
        if self._capable is not None:
            return self._capable
        try:
            res = self._execute_once(
                ["/bin/true"], memlimit_bytes=64 * 1024 * 1024,
                timelimit_s=30, cwd=None, run_id="capability-probe",
            )
        except MeasurementUnavailable as exc:
            self._capable, self._diagnosis = False, exc.diagnosis
            return False
        if res["peak_bytes"] is None:
            self._capable = False
            self._diagnosis = (
                "runexec produced no memory= peak reading; log tail: "
                + res["raw_log"][-400:]
            )
            return False
        self._capable, self._diagnosis = True, ""
        return True

    def require_capable(self) -> None:
        if not self.capability():
            raise MeasurementUnavailable(self.box.name, self._diagnosis)

    # -- staging (ssh boxes) -------------------------------------------
    def stage_files(self, run_id: str, local_paths: list[str]) -> str:
        """Copy files into the remote stage dir; returns the remote dir."""
        remote_dir = f"{self.box.stage_root}/{run_id}"
        self._ssh(["mkdir", "-p", remote_dir], check=True)
        for path in local_paths:
            subprocess.run(
                ["scp", "-q", path, f"{self.box.ssh}:{remote_dir}/"],
                check=True, timeout=300,
            )
        return remote_dir

    def unstage(self, run_id: str) -> None:
        self._ssh(["rm", "-rf", f"{self.box.stage_root}/{run_id}"], check=False)

    def _ssh(self, remote_argv: list[str], check: bool) -> subprocess.CompletedProcess:
        return subprocess.run(
            ["ssh", "-o", "ConnectTimeout=30", self.box.ssh, shlex.join(remote_argv)],
            capture_output=True, text=True, timeout=300, check=check,
        )

    # -- execution ------------------------------------------------------
    def execute(self, command, *, memlimit_bytes, timelimit_s, cwd=None,
                run_id=None) -> dict:
        """Run one measured cell. Returns the normalized raw result dict
        with keys: return_value, wall_s, cpu_s, peak_bytes,
        termination_reason, termination (classified), stdout_text, raw_log.
        Raises MeasurementUnavailable if the box cannot measure."""
        self.require_capable()
        return self._execute_once(
            command, memlimit_bytes=memlimit_bytes, timelimit_s=timelimit_s,
            cwd=cwd, run_id=run_id or uuid.uuid4().hex[:12],
        )

    def _execute_once(self, command, *, memlimit_bytes, timelimit_s, cwd,
                      run_id) -> dict:
        if self.box.ssh:
            remote_dir = f"{self.box.stage_root}/{run_id}"
            self._ssh(["mkdir", "-p", remote_dir], check=True)
            out_remote = f"{remote_dir}/measured-output.txt"
            remote_cmd = self.box.prefix + [
                self.box.runexec, "--no-container",
                "--memlimit", _memlimit_arg(memlimit_bytes),
                "--timelimit", f"{int(timelimit_s)}s",
                "--output", out_remote, "--",
            ] + list(command)
            shell = "cd " + shlex.quote(cwd or remote_dir) + " && " + shlex.join(remote_cmd)
            proc = subprocess.run(
                ["ssh", "-o", "ConnectTimeout=30", self.box.ssh, shell],
                capture_output=True, text=True,
                timeout=timelimit_s + 180,
            )
            raw_log = (proc.stdout or "") + (proc.stderr or "")
            cat = self._ssh(["cat", out_remote], check=False)
            stdout_text = cat.stdout or ""
        else:
            import os
            import tempfile

            scratch = os.path.expanduser(
                "~/workspace/wt/membench-runner/.work")
            os.makedirs(scratch, exist_ok=True)
            fd, out_path = tempfile.mkstemp(
                prefix=f"membench-{run_id}-", suffix=".txt", dir=scratch,
            )
            os.close(fd)
            local_cmd = self.box.prefix + [
                self.box.runexec, "--no-container",
                "--memlimit", _memlimit_arg(memlimit_bytes),
                "--timelimit", f"{int(timelimit_s)}s",
                "--output", out_path, "--",
            ] + list(command)
            proc = subprocess.run(
                local_cmd, capture_output=True, text=True,
                cwd=cwd, timeout=timelimit_s + 180,
            )
            raw_log = (proc.stdout or "") + (proc.stderr or "")
            try:
                with open(out_path) as fh:
                    stdout_text = fh.read()
            except OSError:
                stdout_text = ""
            finally:
                try:
                    os.unlink(out_path)
                except OSError:
                    pass

        if "not able to use cgroups" in raw_log:
            raise MeasurementUnavailable(
                self.box.name,
                "BenchExec: 'was not able to use cgroups' — no delegated "
                "cgroup controllers on this box; see smokes evidence.",
            )
        parsed = _parse_runexec_log(raw_log)
        parsed["stdout_text"] = stdout_text
        parsed["raw_log"] = raw_log
        parsed["termination"] = classify(
            termination_reason=parsed["termination_reason"],
            return_value=parsed["return_value"],
            peak_bytes=parsed["peak_bytes"],
            memlimit_bytes=memlimit_bytes,
            output_tail=(stdout_text or "")[-4096:],
        )
        parsed["_started"] = time.time()
        return parsed
