"""Miniature Python dep (IMPL-PLAN §4.2): pathlib + time."""
from pathlib import Path
import time

def stamp(path: Path) -> str:
    path.write_text(str(time.time()), encoding="utf-8")
    return path.read_text(encoding="utf-8")
