#!/usr/bin/env bash
# membench Phase 0 setup — idempotent BenchExec installation.
#   setup.sh hatch      install on this box if missing
#   setup.sh j-slaa-us  install on the build server (over ssh) if missing
#   setup.sh all        both (default)
# Installation is the only job here; manifests are generated separately
# (membench/env_manifest.py) so a setup re-run never rewrites evidence.
set -euo pipefail

target="${1:-all}"

setup_hatch() {
  if command -v runexec >/dev/null 2>&1; then
    echo "hatch: BenchExec already installed: $(runexec --version 2>&1 | head -1)"
  else
    echo "hatch: installing BenchExec via pip..."
    pip3 install --break-system-packages benchexec \
      || python3 -m pip install --break-system-packages benchexec
    echo "hatch: installed: $(runexec --version 2>&1 | head -1)"
  fi
}

setup_server() {
  # pip exists on the server only as a module (no pip3 script on PATH);
  # user-site install keeps the footprint to john's ~/.local.
  ssh -o ConnectTimeout=30 john@j.slaa.us '
    if [ -x ~/.local/bin/runexec ]; then
      echo "j-slaa-us: BenchExec already installed: $(~/.local/bin/runexec --version 2>&1 | head -1)"
    else
      echo "j-slaa-us: installing BenchExec via pip (user site)..."
      python3 -m pip install --user --break-system-packages benchexec
      echo "j-slaa-us: installed: $(~/.local/bin/runexec --version 2>&1 | head -1)"
    fi
    df -h / | tail -1'
}

case "$target" in
  hatch) setup_hatch ;;
  j-slaa-us) setup_server ;;
  all) setup_hatch; setup_server ;;
  *) echo "usage: setup.sh hatch|j-slaa-us|all" >&2; exit 2 ;;
esac
