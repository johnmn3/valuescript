#!/usr/bin/env bash
#
# Install ValueScript benchmarks into a bddicken/languages checkout.
#
# Usage:
#   cd valuescript
#   bash bench/languages/setup.sh /path/to/languages
#
# Prerequisites:
#   - `valuescript` must be on PATH (run `npm link` from valuescript/)
#   - bddicken/languages repo must be cloned at the target path
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LANGUAGES_DIR="${1:?Usage: $0 /path/to/languages}"

if [ ! -f "$LANGUAGES_DIR/languages.sh" ]; then
  echo "Error: $LANGUAGES_DIR does not look like a bddicken/languages checkout"
  exit 1
fi

echo "Installing ValueScript benchmarks into $LANGUAGES_DIR"

# --- Loops ---
mkdir -p "$LANGUAGES_DIR/loops/valuescript"
cp "$SCRIPT_DIR/loops.clj" "$LANGUAGES_DIR/loops/valuescript/run.clj"

# --- Fibonacci ---
mkdir -p "$LANGUAGES_DIR/fibonacci/valuescript"
cp "$SCRIPT_DIR/fibonacci.clj" "$LANGUAGES_DIR/fibonacci/valuescript/run.clj"

# --- Levenshtein ---
mkdir -p "$LANGUAGES_DIR/levenshtein/valuescript"
cp "$SCRIPT_DIR/levenshtein.clj" "$LANGUAGES_DIR/levenshtein/valuescript/run.clj"

# --- Hello World ---
mkdir -p "$LANGUAGES_DIR/hello-world/valuescript"
cp "$SCRIPT_DIR/hello_world.clj" "$LANGUAGES_DIR/hello-world/valuescript/run.clj"

# --- Register in languages.sh (if not already) ---
if ! grep -q 'ValueScript' "$LANGUAGES_DIR/languages.sh"; then
  sed -i "/run 'Rust'/a\\  run 'ValueScript' 'valuescript/run.clj' 'valuescript run valuescript/run.clj'" \
    "$LANGUAGES_DIR/languages.sh"
  echo "Registered ValueScript in languages.sh"
else
  echo "ValueScript already registered in languages.sh"
fi

# --- Verify ---
echo ""
echo "Verifying installation..."
if command -v valuescript &>/dev/null; then
  echo "  valuescript: $(valuescript -e '(println "ok")' 2>&1)"
else
  echo "  WARNING: 'valuescript' not on PATH. Run 'npm link' from valuescript/"
fi

echo ""
echo "Done. Run benchmarks with:"
echo "  cd $LANGUAGES_DIR && ./run.sh -l ValueScript"
echo ""
echo "Or run a single benchmark:"
echo "  cd $LANGUAGES_DIR/fibonacci && ../run.sh -l ValueScript"
