#!/bin/sh
# basilisp's console script (basilisp.cli:invoke_cli) under CPython-WASI: lpy.sh <basilisp args...>
exec /home/user/w/d1-lpy/run.sh -c 'import sys; from basilisp.cli import invoke_cli; sys.argv = ["basilisp"] + sys.argv[1:]; invoke_cli()' "$@"
