// W4-C jank-leg proof fixture (C++ through the rules_cc shape jank_library uses; wasm32-wasip1, wasi-sdk 24).
// Writes the wall-clock time to stdout: its Layer-2 proven set must sit inside the target's declared :caps.
#include <cstdio>
#include <ctime>

int main() {
  std::printf("%ld\n", static_cast<long>(std::time(nullptr)));
  return 0;
}
