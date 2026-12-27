/* aot/vs-lift.h: A RECORD'S MODULE WITH ITS LEAF ADDRESSES OPEN.
 *
 * The session writes a record's module (m<k>.wasm) with the address of every leaf it names as a constant (boot.vs ses_put5:
 * an i32.const of five bytes), and it decides those addresses anew each time. So the same definition's module had other
 * bytes in every session, and its native code was never found again. MEASURED before
 * (2026-12-27, an engine pack, a program of two lines): 2,171 modules of VS's own layer compiled in 900 s, 56 of them
 * bytes the pack could have known.
 *
 * vs_lift makes of the module the one its content is: each constant of five bytes becomes a global it imports, `k.<n>` for the
 * n-th value met, and the values are handed out beside it. (A number of 2^27 or more is written as long: it is opened too, for
 * nothing in the module says which is which, and its value is as true from the global.) Its bytes are the definition's alone; they key its native code, in the
 * cache and in the pack (<aot>/prebuilt/session/<HOST>). Nothing else of the module changes.
 * -> the lifted module (malloc'd, *on bytes; *vals its *nv values), or NULL when this reader does not know the module (it is
 * then built as it stands) or it has none of these constants (*nv = 0, *vals NULL). */
#ifndef VS_LIFT_H
#define VS_LIFT_H
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { const uint8_t *p, *e; int bad; } lift_in;
typedef struct { uint8_t *b; size_t n, cap; } lift_out;

static uint64_t li_leb(lift_in *r) {   /* an unsigned LEB, or the bytes of a signed one passed over */
  uint64_t v = 0;
  for (int s = 0;; s += 7) {
    if (r->p >= r->e || s > 63) { r->bad = 1; return 0; }
    uint8_t x = *r->p++;
    v |= (uint64_t) (x & 127) << s;
    if (x < 128) return v;
  }
}
static void li_skip(lift_in *r, uint64_t n) { if (n > (uint64_t) (r->e - r->p)) r->bad = 1; else r->p += n; }
static void lo_put(lift_out *o, const void *b, size_t n) {
  if (o->n + n > o->cap) {
    o->cap = (o->n + n) * 2 + 64;
    o->b = realloc(o->b, o->cap);
    if (!o->b) { fprintf(stderr, "vs-lift: out of memory\n"); exit(71); }
  }
  memcpy(o->b + o->n, b, n);
  o->n += n;
}
static void lo_leb(lift_out *o, uint64_t v) {
  do { uint8_t x = v & 127; v >>= 7; if (v) x |= 128; lo_put(o, &x, 1); } while (v);
}
static void li_memarg(lift_in *r) { uint64_t a = li_leb(r); if (a & 64) li_leb(r); li_leb(r); }
static void li_blocktype(lift_in *r) { li_leb(r); }
/* one instruction passed over; -> its opcode */
static int li_op(lift_in *r) {
  if (r->p >= r->e) { r->bad = 1; return 0; }
  int op = *r->p++;
  switch (op) {
    case 0x02: case 0x03: case 0x04: case 0x06: li_blocktype(r); break;
    case 0x07: case 0x08: case 0x09: case 0x0c: case 0x0d: case 0x10: case 0x12: case 0x18:
    case 0x20: case 0x21: case 0x22: case 0x23: case 0x24: case 0x25: case 0x26: case 0x41: case 0x42:
    case 0xd0: case 0xd2: case 0x3f: case 0x40: li_leb(r); break;
    case 0x0e: { uint64_t n = li_leb(r); while (!r->bad && n--) li_leb(r); li_leb(r); break; }
    case 0x11: case 0x13: li_leb(r); li_leb(r); break;
    case 0x1c: { uint64_t n = li_leb(r); while (!r->bad && n--) li_leb(r); break; }
    case 0x1f: {
      li_blocktype(r);
      uint64_t n = li_leb(r);
      while (!r->bad && n--) { int k = r->p < r->e ? *r->p++ : 9; if (k > 3) r->bad = 1; if (k < 2) li_leb(r); li_leb(r); }
      break;
    }
    case 0x43: li_skip(r, 4); break;
    case 0x44: li_skip(r, 8); break;
    case 0xfc: {
      uint64_t k = li_leb(r);
      if (k <= 7) break;
      if (k == 8 || k == 10 || k == 12 || k == 14) { li_leb(r); li_leb(r); }
      else if (k <= 17) li_leb(r);
      else r->bad = 1;
      break;
    }
    case 0xfe: if (li_leb(r) == 3) li_skip(r, 1); else li_memarg(r); break;
    default:
      if (op >= 0x28 && op <= 0x3e) { li_memarg(r); break; }
      if (op <= 0x01 || op == 0x05 || op == 0x0a || op == 0x0b || op == 0x0f || op == 0x19 || op == 0x1a || op == 0x1b ||
          (op >= 0x45 && op <= 0xc4) || op == 0xd1) break;
      r->bad = 1;
  }
  return op;
}

static uint8_t *vs_lift(const uint8_t *b, size_t n, size_t *on, int32_t **vals, int *nv) {
  lift_in r = {b + 8, b + n, 0};
  lift_out code = {0}, imp = {0}, o = {0};
  const uint8_t *imp_at = NULL, *imp_end = NULL, *code_at = NULL, *code_end = NULL;
  uint64_t nimp = 0, gimp = 0;
  int cap = 0;
  *vals = NULL;
  *nv = 0;
  if (n < 8 || memcmp(b, "\0asm\1\0\0\0", 8)) return NULL;
  while (r.p < r.e && !r.bad) {
    const uint8_t *at = r.p;
    int id = *r.p++;
    uint64_t len = li_leb(&r);
    if (r.bad || len > (uint64_t) (r.e - r.p)) { r.bad = 1; break; }
    lift_in s = {r.p, r.p + len, 0};
    r.p += len;
    if (id == 2) {
      imp_at = at;
      imp_end = r.p;
      nimp = li_leb(&s);
      const uint8_t *body = s.p;
      for (uint64_t i = 0; i < nimp && !s.bad; i++) {
        uint64_t k = li_leb(&s);
        li_skip(&s, k);
        k = li_leb(&s);
        li_skip(&s, k);
        int kd = !s.bad && s.p < s.e ? *s.p++ : 9;
        if (kd == 0) li_leb(&s);
        else if (kd == 1) { li_leb(&s); uint64_t f = li_leb(&s); li_leb(&s); if (f & 1) li_leb(&s); }
        else if (kd == 2) { uint64_t f = li_leb(&s); li_leb(&s); if (f & 1) li_leb(&s); }
        else if (kd == 3) { li_leb(&s); li_skip(&s, 1); gimp++; }
        else if (kd == 4) { li_skip(&s, 1); li_leb(&s); }
        else s.bad = 1;
      }
      if (s.bad || s.p != s.e) r.bad = 1;
      else lo_put(&imp, body, (size_t) (s.e - body));
    } else if (id == 6 && li_leb(&s) != 0) r.bad = 1;   /* a global of its own would move its number */
    else if (id == 10) {
      code_at = at;
      code_end = r.p;
      uint64_t nf = li_leb(&s);
      lo_leb(&code, nf);
      while (nf-- && !s.bad) {
        uint64_t bl = li_leb(&s);
        if (s.bad || bl > (uint64_t) (s.e - s.p)) { s.bad = 1; break; }
        lift_in f = {s.p, s.p + bl, 0};
        lift_out fo = {0};
        s.p += bl;
        const uint8_t *from = f.p;
        uint64_t nl = li_leb(&f);
        while (nl-- && !f.bad) { li_leb(&f); li_leb(&f); }
        while (f.p < f.e && !f.bad) {
          const uint8_t *q = f.p;
          int op = li_op(&f);
          if (op == 0x41 && f.p - q == 6) {
            uint32_t v = 0;
            for (int i = 0; i < 5; i++) v |= (uint32_t) (q[1 + i] & 127) << (7 * i);
            int g = 0;
            while (g < *nv && (*vals)[g] != (int32_t) v) g++;
            if (g == *nv && *nv == cap && !(*vals = realloc(*vals, sizeof **vals * (size_t) (cap = cap * 2 + 16)))) { fprintf(stderr, "vs-lift: out of memory\n"); exit(71); }
            lo_put(&fo, from, (size_t) (q - from));
            uint8_t gg = 0x23;
            lo_put(&fo, &gg, 1);
            lo_leb(&fo, gimp + (uint64_t) g);
            if (g == *nv) (*vals)[(*nv)++] = (int32_t) v;
            from = f.p;
          }
        }
        if (f.bad) s.bad = 1;
        else {
          lo_put(&fo, from, (size_t) (f.e - from));
          lo_leb(&code, fo.n);
          lo_put(&code, fo.b, fo.n);
        }
        free(fo.b);
      }
      if (s.bad || s.p != s.e) r.bad = 1;
    }
  }
  if (r.bad || !*nv || !imp_at || !code_at || imp_at > code_at) {
    if (r.bad) { free(*vals); *vals = NULL; *nv = -1; }
    free(code.b);
    free(imp.b);
    return NULL;
  }
  lift_out is = {0};
  lo_leb(&is, nimp + (uint64_t) *nv);
  lo_put(&is, imp.b, imp.n);
  for (int i = 0; i < *nv; i++) {
    char nm[24];
    int l = snprintf(nm, sizeof nm, "%d", i);
    lo_put(&is, "\1k", 2);
    lo_leb(&is, (uint64_t) l);
    lo_put(&is, nm, (size_t) l);
    lo_put(&is, "\3\x7f\0", 3);   /* an i32 global, never set */
  }
  lo_put(&o, b, (size_t) (imp_at - b));
  lo_put(&o, "\2", 1);
  lo_leb(&o, is.n);
  lo_put(&o, is.b, is.n);
  lo_put(&o, imp_end, (size_t) (code_at - imp_end));
  lo_put(&o, "\12", 1);
  lo_leb(&o, code.n);
  lo_put(&o, code.b, code.n);
  lo_put(&o, code_end, (size_t) (b + n - code_end));
  free(is.b);
  free(imp.b);
  free(code.b);
  *on = o.n;
  return o.b;
}
#endif
