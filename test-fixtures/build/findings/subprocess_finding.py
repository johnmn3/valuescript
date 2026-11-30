"""Finding fixture (IMPL-PLAN §3.6 + §4.1 negative gate): calling subprocess
is a finding, not a capability tag. Process-spawn is not in vs.cap/capabilities,
so tagging it would mint a grant the runtime cannot honor."""
import subprocess

def run_echo(msg: str) -> str:
    return subprocess.run(["echo", msg], capture_output=True, text=True).stdout
