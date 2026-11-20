#!/bin/bash
# c-speed Unit 2 recipe (brief U2.0 item 0): u0's recipe with in-repo paths, over a data directory given as the argument,
# whose files must match u2/data/data.sha256 first (the sha256s of the generated v1k / v500k / m5 and cfast's ref-* outputs
# measured by Unit 1; `node vs/bench/1brc/generate.js --rows N --output <dir>/<set>.txt` regenerates DIFFERENT rows — the
# generator is unseeded — so a new data set re-records its sha256s with `u1/measure.sh`, which writes them on its first part).
#   u2/run.sh <data-dir> <bin-dir> <part>...      parts as u1/measure.sh: build why v1k v500k m5 mmap static scaling summ
# Every cell of the brief's §0 table is one of measure.sh's rows; one 500k/1w vanilla cell is `run.sh <data> <bin> build v500k`.
set -u -o pipefail
U2=$(cd "$(dirname "$0")" && pwd); DATA=$(cd "$1" && pwd)
( cd "$DATA" && sha256sum -c --quiet "$U2/data/data.sha256" ) || { echo "run.sh: $DATA does not match u2/data/data.sha256 (regenerated data: re-record with u1/measure.sh and commit the new sha256s)" >&2; exit 2; }
exec bash "$U2/../u1/measure.sh" "$@"
