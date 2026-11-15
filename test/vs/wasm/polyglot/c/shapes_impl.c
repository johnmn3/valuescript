// The polyglot fixture in C: shapes.wit's `api` interface over wit-bindgen's C bindings (gen/, `wit-bindgen c`).
// Returned strings and lists are malloc'd; the generated cabi_post_ functions free them.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gen/shapes.h"

static void set_str(shapes_string_t *ret, const char *s, size_t n) {
  ret->ptr = (uint8_t *)malloc(n ? n : 1);
  memcpy(ret->ptr, s, n);
  ret->len = n;
}

void exports_vs_shapes_api_upper(shapes_string_t *s, shapes_string_t *ret) {
  ret->ptr = (uint8_t *)malloc(s->len ? s->len : 1);
  for (size_t i = 0; i < s->len; i++) { uint8_t c = s->ptr[i]; ret->ptr[i] = (c >= 'a' && c <= 'z') ? c - 32 : c; }
  ret->len = s->len;
  shapes_string_free(s);
}
uint32_t exports_vs_shapes_api_count_bytes(shapes_string_t *s) { uint32_t n = s->len; shapes_string_free(s); return n; }
int64_t exports_vs_shapes_api_sum(shapes_list_s32_t *xs) {
  int64_t t = 0; for (size_t i = 0; i < xs->len; i++) t += xs->ptr[i]; shapes_list_s32_free(xs); return t;
}
void exports_vs_shapes_api_range(uint32_t n, shapes_list_u32_t *ret) {
  ret->ptr = (uint32_t *)malloc(n ? n * 4 : 4); ret->len = n; for (uint32_t i = 0; i < n; i++) ret->ptr[i] = i;
}
void exports_vs_shapes_api_midpoint(exports_vs_shapes_api_point_t *a, exports_vs_shapes_api_point_t *b,
                                    exports_vs_shapes_api_point_t *ret) {
  ret->x = (a->x + b->x) / 2.0; ret->y = (a->y + b->y) / 2.0;
}
void exports_vs_shapes_api_greet(exports_vs_shapes_api_person_t *p, shapes_string_t *ret) {
  char buf[512]; size_t n = 0;
  n += snprintf(buf + n, sizeof buf - n, "%.*s (%u) [", (int)p->name.len, (const char *)p->name.ptr, p->age);
  for (size_t i = 0; i < p->tags.len; i++)
    n += snprintf(buf + n, sizeof buf - n, "%s%.*s", i ? "," : "", (int)p->tags.ptr[i].len, (const char *)p->tags.ptr[i].ptr);
  n += snprintf(buf + n, sizeof buf - n, "]");
  set_str(ret, buf, n);
  exports_vs_shapes_api_person_free(p);
}
void exports_vs_shapes_api_people(uint32_t n, exports_vs_shapes_api_list_person_t *ret) {
  ret->ptr = (exports_vs_shapes_api_person_t *)malloc(n ? n * sizeof *ret->ptr : 1); ret->len = n;
  for (uint32_t i = 0; i < n; i++) {
    char buf[32]; int k = snprintf(buf, sizeof buf, "p%u", i);
    set_str(&ret->ptr[i].name, buf, k);
    ret->ptr[i].age = 20 + i;
    ret->ptr[i].tags.ptr = (shapes_string_t *)malloc(i ? i * sizeof(shapes_string_t) : 1);
    ret->ptr[i].tags.len = i;
    for (uint32_t j = 0; j < i; j++) { k = snprintf(buf, sizeof buf, "t%u", j); set_str(&ret->ptr[i].tags.ptr[j], buf, k); }
  }
}
double exports_vs_shapes_api_area(exports_vs_shapes_api_shape_t *s) {
  switch (s->tag) {
    case EXPORTS_VS_SHAPES_API_SHAPE_CIRCLE: return 3.0 * (double)s->val.circle * (double)s->val.circle;
    case EXPORTS_VS_SHAPES_API_SHAPE_RECT: return s->val.rect.x * s->val.rect.y;
    default: return 0.0;
  }
}
void exports_vs_shapes_api_grow(exports_vs_shapes_api_shape_t *s, float k, exports_vs_shapes_api_shape_t *ret) {
  ret->tag = s->tag;
  if (s->tag == EXPORTS_VS_SHAPES_API_SHAPE_CIRCLE) ret->val.circle = s->val.circle * k;
  if (s->tag == EXPORTS_VS_SHAPES_API_SHAPE_RECT) { ret->val.rect.x = s->val.rect.x * k; ret->val.rect.y = s->val.rect.y * k; }
}
exports_vs_shapes_api_color_t exports_vs_shapes_api_next_color(exports_vs_shapes_api_color_t c) { return (c + 1) % 3; }
exports_vs_shapes_api_perms_t exports_vs_shapes_api_toggle(exports_vs_shapes_api_perms_t p, exports_vs_shapes_api_perms_t f) { return p ^ f; }
bool exports_vs_shapes_api_find(shapes_list_string_t *xs, shapes_string_t *needle, uint32_t *ret) {
  bool found = false;
  for (size_t i = 0; i < xs->len && !found; i++)
    if (xs->ptr[i].len == needle->len && memcmp(xs->ptr[i].ptr, needle->ptr, needle->len) == 0) { *ret = i; found = true; }
  shapes_list_string_free(xs); shapes_string_free(needle);
  return found;
}
bool exports_vs_shapes_api_nickname(shapes_string_t *name, shapes_string_t *ret) {
  bool some = name->len > 3;
  if (some) set_str(ret, (const char *)name->ptr, 3);
  shapes_string_free(name);
  return some;
}
bool exports_vs_shapes_api_parse_u8(shapes_string_t *s, uint8_t *ret, shapes_string_t *err) {
  unsigned v = 0; bool ok = s->len > 0;
  for (size_t i = 0; i < s->len && ok; i++) { if (s->ptr[i] < '0' || s->ptr[i] > '9') ok = false; else v = v * 10 + (s->ptr[i] - '0'); if (v > 255) ok = false; }
  if (ok) *ret = (uint8_t)v;
  else { char buf[128]; int k = snprintf(buf, sizeof buf, "%.*s: invalid u8", (int)s->len, (const char *)s->ptr); set_str(err, buf, k); }
  shapes_string_free(s);
  return ok;
}
bool exports_vs_shapes_api_check(shapes_string_t *s, shapes_string_t *err) {
  bool ok = s->len > 0; if (!ok) set_str(err, "empty", 5); shapes_string_free(s); return ok;
}
void exports_vs_shapes_api_swap(shapes_tuple2_string_u64_t *t, shapes_tuple2_u64_string_t *ret) { ret->f0 = t->f1; ret->f1 = t->f0; }
uint64_t exports_vs_shapes_api_fib(uint32_t n) { uint64_t a = 0, b = 1; for (uint32_t i = 0; i < n; i++) { uint64_t t = a + b; a = b; b = t; } return a; }
int64_t exports_vs_shapes_api_negate(int64_t x) { return (int64_t)(0 - (uint64_t)x); }
void exports_vs_shapes_api_rev_chars(shapes_string_t *s, shapes_list_char32_t *ret) {
  uint32_t *cps = (uint32_t *)malloc(s->len ? s->len * 4 : 4); size_t n = 0;
  for (size_t i = 0; i < s->len;) {
    uint8_t c = s->ptr[i]; uint32_t cp; size_t w;
    if (c < 0x80) { cp = c; w = 1; } else if (c < 0xe0) { cp = c & 0x1f; w = 2; } else if (c < 0xf0) { cp = c & 0x0f; w = 3; } else { cp = c & 0x07; w = 4; }
    for (size_t k = 1; k < w; k++) cp = (cp << 6) | (s->ptr[i + k] & 0x3f);
    cps[n++] = cp; i += w;
  }
  for (size_t i = 0; i < n / 2; i++) { uint32_t t = cps[i]; cps[i] = cps[n - 1 - i]; cps[n - 1 - i] = t; }
  ret->ptr = cps; ret->len = n;
  shapes_string_free(s);
}
void exports_vs_shapes_api_describe(uint8_t a, int8_t b, uint16_t c, int16_t d, uint32_t e, int32_t f, uint64_t g, int64_t h,
                                    float i, double j, bool k, uint32_t l, shapes_string_t *ret) {
  char buf[256];
  int n = snprintf(buf, sizeof buf, "%u %d %u %d %u %d %llu %lld %g %g %s U+%04X", a, b, c, d, e, f,
                   (unsigned long long)g, (long long)h, (double)i, j, k ? "true" : "false", l);
  set_str(ret, buf, n);
}
uint32_t exports_vs_shapes_api_spill(uint32_t a, uint32_t b, uint32_t c, uint32_t d, uint32_t e, uint32_t f, uint32_t g, uint32_t h,
                                     uint32_t i, uint32_t j, uint32_t k, uint32_t l, uint32_t m, uint32_t n, uint32_t o, uint32_t p,
                                     uint32_t q) {
  return a + b + c + d + e + f + g + h + i + j + k + l + m + n + o + p + q;
}
uint32_t exports_vs_shapes_api_maybe_len(shapes_string_t *maybe_s) {
  uint32_t n = maybe_s ? (uint32_t)maybe_s->len : 0;
  if (maybe_s) shapes_string_free(maybe_s);
  return n;
}
uint32_t exports_vs_shapes_api_unwrap_or(exports_vs_shapes_api_result_u32_string_t *r, uint32_t fallback) {
  uint32_t v = r->is_err ? fallback : r->val.ok;
  exports_vs_shapes_api_result_u32_string_free(r);
  return v;
}
double exports_vs_shapes_api_total_area(exports_vs_shapes_api_list_shape_t *shapes) {
  double t = 0;
  for (size_t i = 0; i < shapes->len; i++) t += exports_vs_shapes_api_area(&shapes->ptr[i]);
  exports_vs_shapes_api_list_shape_free(shapes);
  return t;
}
uint32_t exports_vs_shapes_api_count_true(shapes_list_bool_t *xs) {
  uint32_t k = 0; for (size_t i = 0; i < xs->len; i++) if (xs->ptr[i]) k++;
  shapes_list_bool_free(xs);
  return k;
}
