/* <uchar.h> for macOS, which has none (Apple clang: "'uchar.h' file not found"): TeaVM 0.14.1's C runtime
 * (org/teavm/backend/c/uchar.h) includes <uchar.h> for char16_t, char32_t, c16rtomb and mbrtoc16 (string.c: Java
 * strings to and from C strings — argv, paths, the console). build-modc-native (and the no-java-newprog workflow) put
 * this directory on the include path on darwin only (-I spike/no-java-modc/darwin). UTF-8, as glibc's under a UTF-8
 * locale: a supplementary character is a surrogate pair (c16rtomb: the high one is kept in the state and 0 returned;
 * mbrtoc16: the high one returned with the sequence's length, then the low one with (size_t) -3). docs/bazel-lanes/
 * no-java-newprog/DESIGN.md §7. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <errno.h>
#include <wchar.h>

typedef uint_least16_t char16_t;
typedef uint_least32_t char32_t;

static inline uint32_t vs_uchar_get(const mbstate_t *ps) { uint32_t v; memcpy(&v, ps, sizeof v); return v; }
static inline void vs_uchar_set(mbstate_t *ps, uint32_t v) { memcpy(ps, &v, sizeof v); }

static inline size_t c16rtomb(char *s, char16_t c16, mbstate_t *ps) {
  static mbstate_t own;
  if (!ps) ps = &own;
  if (!s) { vs_uchar_set(ps, 0); return 1; }
  uint32_t hi = vs_uchar_get(ps), c = c16;
  if (c >= 0xD800 && c <= 0xDBFF) {
    if (hi) { errno = EILSEQ; return (size_t) -1; }
    vs_uchar_set(ps, c); return 0;
  }
  if (c >= 0xDC00 && c <= 0xDFFF) {
    if (!hi) { errno = EILSEQ; return (size_t) -1; }
    c = 0x10000 + ((hi - 0xD800) << 10) + (c - 0xDC00);
    vs_uchar_set(ps, 0);
  } else if (hi) { errno = EILSEQ; return (size_t) -1; }
  unsigned char *o = (unsigned char *) s;
  if (c < 0x80) { o[0] = (unsigned char) c; return 1; }
  if (c < 0x800) { o[0] = 0xC0 | (c >> 6); o[1] = 0x80 | (c & 0x3F); return 2; }
  if (c < 0x10000) { o[0] = 0xE0 | (c >> 12); o[1] = 0x80 | ((c >> 6) & 0x3F); o[2] = 0x80 | (c & 0x3F); return 3; }
  o[0] = 0xF0 | (c >> 18); o[1] = 0x80 | ((c >> 12) & 0x3F); o[2] = 0x80 | ((c >> 6) & 0x3F); o[3] = 0x80 | (c & 0x3F);
  return 4;
}

static inline size_t mbrtoc16(char16_t *pc16, const char *s, size_t n, mbstate_t *ps) {
  static mbstate_t own;
  if (!ps) ps = &own;
  uint32_t lo = vs_uchar_get(ps);
  if (lo) { if (pc16) *pc16 = (char16_t) lo; vs_uchar_set(ps, 0); return (size_t) -3; }
  if (!s) return 0;
  if (n == 0) return (size_t) -2;
  const unsigned char *u = (const unsigned char *) s;
  uint32_t c; size_t len;
  if (u[0] < 0x80) { c = u[0]; len = 1; }
  else if ((u[0] & 0xE0) == 0xC0) { c = u[0] & 0x1F; len = 2; }
  else if ((u[0] & 0xF0) == 0xE0) { c = u[0] & 0x0F; len = 3; }
  else if ((u[0] & 0xF8) == 0xF0) { c = u[0] & 0x07; len = 4; }
  else { errno = EILSEQ; return (size_t) -1; }
  if (n < len) return (size_t) -2;
  for (size_t i = 1; i < len; i++) {
    if ((u[i] & 0xC0) != 0x80) { errno = EILSEQ; return (size_t) -1; }
    c = (c << 6) | (u[i] & 0x3F);
  }
  if (c >= 0x10000) {
    c -= 0x10000;
    if (pc16) *pc16 = (char16_t) (0xD800 + (c >> 10));
    vs_uchar_set(ps, 0xDC00 + (c & 0x3FF));
  } else if (pc16) *pc16 = (char16_t) c;
  return c == 0 ? 0 : len;
}
