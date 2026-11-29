// W4-C jank-leg OVER-DECLARED-IMPORT fixture: the same program plus getentropy(), whose random_get import
// proves wasi:random/random — a capability the target did NOT declare. The jank leg's proof must fail naming
// that capability and the import that proved it (wasi_snapshot_preview1/random_get).
#include <cstdio>
#include <ctime>
#include <unistd.h>

int main() {
  unsigned char b[8];
  if (getentropy(b, sizeof b) != 0) return 1;
  std::printf("%ld %u\n", static_cast<long>(std::time(nullptr)), static_cast<unsigned>(b[0]));
  return 0;
}
