/* Wasmtime host for a TeaVM Wasm GC image.
 * Supplies env.memory and the teavmJso / wasm:js-string / teavm* imports,
 * then calls the exported main funcref (TeaVM stores it in an externref global).
 *
 *   cc -O2 -I$WASMTIME/include -o wasmtime_host wasmtime_host.c \
 *      -L$WASMTIME/lib -lwasmtime -lm -ldl -pthread
 *   LD_LIBRARY_PATH=$WASMTIME/lib ./wasmtime_host classes.wasm [args...]
 */
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <pthread.h>
#include <math.h>
#include <wasmtime.h>
#include <wasmtime/async.h>
#include "late_host.h"

typedef struct Obj Obj;

typedef struct {
    wasmtime_func_t func;
    int nparams;
    uint8_t param_kind[8];
    int nresults;
    uint8_t result_kind;
} HostFn;

struct Obj {
    int tag; /* STR NUM BOOL ARR FN UNDEF NULL PARTIAL OTHER */
    int id;
    int n;
    char *utf8;
    uint32_t *codes;
    double num;
    Obj **items;
    HostFn fn;
    Obj *body;
    Obj *bound;
    wasmtime_anyref_t held; /* TAG_WEAK: the interned wasm string */
    wasmtime_anyref_t wrapper; /* JSWrapper created for this host object */
    int has_wrapper;
};

enum { TAG_STR = 1, TAG_NUM, TAG_BOOL, TAG_ARR, TAG_FN, TAG_UNDEF, TAG_NULL, TAG_PARTIAL, TAG_OTHER, TAG_WEAK, TAG_STACK };

static int next_id = 1;
static char call_ring[24][80];
static int call_ring_n;
static _Thread_local wasmtime_instance_t g_instance;
static _Thread_local int g_have_instance;
static pthread_mutex_t obj_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t out_lock = PTHREAD_MUTEX_INITIALIZER;

static void note_call(const char *mod, const char *name) {
    snprintf(call_ring[call_ring_n % 24], sizeof call_ring[0], "%s::%s", mod, name);
    call_ring_n++;
}

static void dump_ring(void) {
    int n = call_ring_n < 24 ? call_ring_n : 24;
    int start = call_ring_n - n;
    fprintf(stderr, "last imports (%d):\n", n);
    for (int i = 0; i < n; i++) fprintf(stderr, "  %s\n", call_ring[(start + i) % 24]);
}
static char stdout_buf[1 << 20];
static size_t stdout_len;
static int trace;

static Obj *obj_new(int tag) {
    pthread_mutex_lock(&obj_lock);
    Obj *o = calloc(1, sizeof(Obj));
    o->tag = tag;
    o->id = next_id++;
    pthread_mutex_unlock(&obj_lock);
    return o;
}

static void utf8_push(char **buf, size_t *len, size_t *cap, uint32_t u) {
    char tmp[4];
    int n;
    if (u < 0x80) { tmp[0] = (char)u; n = 1; }
    else if (u < 0x800) { tmp[0] = (char)(0xc0 | (u >> 6)); tmp[1] = (char)(0x80 | (u & 0x3f)); n = 2; }
    else if (u < 0x10000) {
        tmp[0] = (char)(0xe0 | (u >> 12));
        tmp[1] = (char)(0x80 | ((u >> 6) & 0x3f));
        tmp[2] = (char)(0x80 | (u & 0x3f));
        n = 3;
    } else {
        tmp[0] = (char)(0xf0 | (u >> 18));
        tmp[1] = (char)(0x80 | ((u >> 12) & 0x3f));
        tmp[2] = (char)(0x80 | ((u >> 6) & 0x3f));
        tmp[3] = (char)(0x80 | (u & 0x3f));
        n = 4;
    }
    if (*len + (size_t)n + 1 > *cap) {
        *cap = (*cap + (size_t)n + 16) * 2;
        *buf = realloc(*buf, *cap);
    }
    memcpy(*buf + *len, tmp, (size_t)n);
    *len += (size_t)n;
    (*buf)[*len] = 0;
}

static Obj *obj_str_codes(const uint32_t *codes, int n) {
    Obj *o = obj_new(TAG_STR);
    o->n = n;
    o->codes = malloc((size_t)(n > 0 ? n : 1) * sizeof(uint32_t));
    if (n > 0) memcpy(o->codes, codes, (size_t)n * sizeof(uint32_t));
    size_t len = 0, cap = 16;
    o->utf8 = malloc(cap);
    o->utf8[0] = 0;
    for (int i = 0; i < n; i++) utf8_push(&o->utf8, &len, &cap, codes[i]);
    return o;
}

static Obj *obj_str_utf8(const char *s, size_t n) {
    uint32_t *codes = malloc((n + 1) * sizeof(uint32_t));
    int nc = 0;
    for (size_t i = 0; i < n; i++) codes[nc++] = (unsigned char)s[i];
    Obj *o = obj_str_codes(codes, nc);
    free(codes);
    return o;
}

static Obj *obj_from_extern(wasmtime_context_t *cx, const wasmtime_externref_t *r) {
    if (wasmtime_externref_is_null(r)) return NULL;
    return wasmtime_externref_data(cx, r);
}

static void set_obj(wasmtime_context_t *cx, wasmtime_val_t *out, Obj *o) {
    out->kind = WASMTIME_EXTERNREF;
    if (!o) {
        wasmtime_externref_set_null(&out->of.externref);
        return;
    }
    if (!wasmtime_externref_new(cx, o, NULL, &out->of.externref)) {
        fprintf(stderr, "externref_new failed\n");
        wasmtime_externref_set_null(&out->of.externref);
    }
}

static volatile int saw_ready;

static void flush_out(void) {
    if (stdout_len) {
        for (size_t i = 0; i + 5 <= stdout_len; i++)
            if (memcmp(stdout_buf + i, "READY", 5) == 0) saw_ready = 1;
        fwrite(stdout_buf, 1, stdout_len, stdout);
        fputc('\n', stdout);
        fflush(stdout);
        stdout_len = 0;
    }
}

static void putchar_buf(int c) {
    pthread_mutex_lock(&out_lock);
    if (c == 10) flush_out();
    else if (stdout_len + 1 < sizeof stdout_buf) stdout_buf[stdout_len++] = (char)c;
    pthread_mutex_unlock(&out_lock);
}

static int read_array_codes(wasmtime_context_t *cx, const wasmtime_anyref_t *any,
                            int start, int end, uint32_t **out) {
    wasmtime_arrayref_t arr;
    if (!wasmtime_anyref_as_array(cx, any, &arr)) return -1;
    uint32_t len = 0;
    wasmtime_error_t *err = wasmtime_arrayref_len(cx, &arr, &len);
    if (err) { wasmtime_error_delete(err); wasmtime_arrayref_unroot(&arr); return -1; }
    if (start < 0) start = 0;
    if (end > (int)len) end = (int)len;
    if (end < start) end = start;
    int n = end - start;
    uint32_t *codes = malloc((size_t)(n > 0 ? n : 1) * sizeof(uint32_t));
    for (int i = 0; i < n; i++) {
        wasmtime_val_t el;
        memset(&el, 0, sizeof el);
        err = wasmtime_arrayref_get(cx, &arr, (uint32_t)(start + i), &el);
        if (err) { wasmtime_error_delete(err); codes[i] = 0; continue; }
        if (el.kind == WASMTIME_I32) codes[i] = (uint32_t)el.of.i32;
        else if (el.kind == WASMTIME_I64) codes[i] = (uint32_t)el.of.i64;
        else codes[i] = 0;
    }
    wasmtime_arrayref_unroot(&arr);
    *out = codes;
    return n;
}

static void record_fn(wasmtime_context_t *cx, HostFn *fn, const wasmtime_func_t *src) {
    fn->func = *src;
    wasm_functype_t *ft = wasmtime_func_type(cx, src);
    const wasm_valtype_vec_t *ps = wasm_functype_params(ft);
    const wasm_valtype_vec_t *rs = wasm_functype_results(ft);
    fn->nparams = (int)ps->size;
    if (fn->nparams > 8) fn->nparams = 8;
    for (int i = 0; i < fn->nparams; i++) {
        wasmtime_valtype_t vt;
        wasmtime_valtype_new(ps->data[i], &vt);
        if (vt.kind == WASMTIME_VALTYPE_KIND_I32) fn->param_kind[i] = WASMTIME_I32;
        else if (vt.kind == WASMTIME_VALTYPE_KIND_I64) fn->param_kind[i] = WASMTIME_I64;
        else if (vt.kind == WASMTIME_VALTYPE_KIND_F64) fn->param_kind[i] = WASMTIME_F64;
        else if (vt.kind == WASMTIME_VALTYPE_KIND_REF &&
                 vt.reftype.heaptype.kind == WASMTIME_HEAPTYPE_KIND_EXTERN)
            fn->param_kind[i] = WASMTIME_EXTERNREF;
        else if (vt.kind == WASMTIME_VALTYPE_KIND_REF &&
                 vt.reftype.heaptype.kind == WASMTIME_HEAPTYPE_KIND_FUNC)
            fn->param_kind[i] = WASMTIME_FUNCREF;
        else if (vt.kind == WASMTIME_VALTYPE_KIND_REF)
            fn->param_kind[i] = WASMTIME_ANYREF;
        else fn->param_kind[i] = 0xff;
        wasmtime_valtype_delete(&vt);
    }
    fn->nresults = (int)rs->size > 0 ? 1 : 0;
    fn->result_kind = 0xff;
    if (rs->size > 0) {
        wasmtime_valtype_t vt;
        wasmtime_valtype_new(rs->data[0], &vt);
        if (vt.kind == WASMTIME_VALTYPE_KIND_I32) fn->result_kind = WASMTIME_I32;
        else if (vt.kind == WASMTIME_VALTYPE_KIND_F64) fn->result_kind = WASMTIME_F64;
        else if (vt.kind == WASMTIME_VALTYPE_KIND_REF &&
                 vt.reftype.heaptype.kind == WASMTIME_HEAPTYPE_KIND_EXTERN)
            fn->result_kind = WASMTIME_EXTERNREF;
        else if (vt.kind == WASMTIME_VALTYPE_KIND_REF)
            fn->result_kind = WASMTIME_ANYREF;
        wasmtime_valtype_delete(&vt);
    }
    wasm_functype_delete(ft);
}

/* Node's createFunctionN is `new Function(paramNames..., body)`. The bodies
 * TeaVM emits for this image are single `return <expr>;` scripts. */
static int ident_char(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_' || c == '$';
}

static Obj *obj_bool(int v) {
    Obj *o = obj_new(TAG_BOOL);
    o->n = v ? 1 : 0;
    return o;
}

static int ident_start(char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_' || c == '$';
}

/* Node sanitizeName: a non-identifier character becomes '_'. */
static char *sanitize_js_name(const char *s) {
    if (!s || !s[0]) s = "JavaObject";
    size_t n = strlen(s);
    char *out = malloc(n + 1);
    out[0] = ident_start(s[0]) ? s[0] : '_';
    for (size_t i = 1; i < n; i++) out[i] = ident_char((char)s[i]) ? s[i] : '_';
    out[n] = 0;
    return out;
}

/* Class objects keep static methods as [name, value, ...] on items. body is the parent class. */
static void class_put(Obj *cls, Obj *key, Obj *val) {
    for (int i = 0; i + 1 < cls->n; i += 2) {
        Obj *k = cls->items[i];
        if (k && key && k->tag == TAG_STR && key->tag == TAG_STR && k->utf8 && key->utf8 &&
            strcmp(k->utf8, key->utf8) == 0) {
            cls->items[i + 1] = val;
            return;
        }
    }
    cls->items = realloc(cls->items, (size_t)(cls->n + 2) * sizeof(Obj *));
    cls->items[cls->n] = key;
    cls->items[cls->n + 1] = val;
    cls->n += 2;
}

static Obj *class_get(Obj *cls, const char *key) {
    for (Obj *c = cls; c && c->tag == TAG_OTHER; c = c->body) {
        for (int i = 0; i + 1 < c->n; i += 2) {
            Obj *k = c->items ? c->items[i] : NULL;
            if (k && k->tag == TAG_STR && k->utf8 && strcmp(k->utf8, key) == 0)
                return c->items[i + 1];
        }
    }
    return NULL;
}

/* 0 = no such parameter, 1 = present (value may be a null externref), 2 = missing. */
static int lookup_param(Obj *fn, const char *name, size_t nlen, Obj **args, int nargs, Obj **out) {
    *out = NULL;
    for (int i = 0; i < fn->n; i++) {
        Obj *p = fn->items ? fn->items[i] : NULL;
        if (p && p->tag == TAG_STR && p->utf8 && strlen(p->utf8) == nlen &&
            memcmp(p->utf8, name, nlen) == 0) {
            if (i < nargs) { *out = args[i]; return 1; }
            return 2;
        }
    }
    return 0;
}

static Obj *eval_jsbody(Obj *fn, Obj **args, int nargs) {
    const char *src = fn->body && fn->body->tag == TAG_STR && fn->body->utf8 ? fn->body->utf8 : "";
    const char *s = src;
    while (*s == ' ' || *s == '\n' || *s == '\t' || *s == '\r') s++;
    if (strncmp(s, "return", 6) != 0 || (s[6] != ' ' && s[6] != '\t' && s[6] != '\n' && s[6] != ';')) {
        fprintf(stderr, "jsbody unsupported: %s\n", src);
        return NULL;
    }
    s += 6;
    while (*s == ' ' || *s == '\n' || *s == '\t' || *s == '\r') s++;
    size_t len = strlen(s);
    while (len > 0 && (s[len - 1] == ';' || s[len - 1] == ' ' || s[len - 1] == '\n' || s[len - 1] == '\r'))
        len--;
    if (strncmp(s, "typeof ", 7) == 0 || strncmp(s, "typeof\t", 7) == 0) {
        const char *n = s + 7;
        while (*n == ' ') n++;
        size_t nl = 0;
        while (ident_char(n[nl])) nl++;
        const char *rest = n + nl;
        while ((size_t)(rest - s) < len && *rest == ' ') rest++;
        if (strncmp(rest, "==", 2) == 0) {
            rest += 2;
            while ((size_t)(rest - s) < len && *rest == ' ') rest++;
            if ((strncmp(rest, "'undefined'", 11) == 0 || strncmp(rest, "\"undefined\"", 11) == 0) &&
                (size_t)(rest + 11 - s) == len) {
                Obj *a = NULL;
                int found = lookup_param(fn, n, nl, args, nargs, &a);
                int undef = found == 2 || (found == 1 && a && a->tag == TAG_UNDEF);
                return obj_bool(undef);
            }
        }
    }
    if (len >= 6 && strncmp(s, "crypto", 6) == 0) {
        const char *r = s + 6;
        while ((size_t)(r - s) < len && *r == ' ') r++;
        if ((size_t)(r - s) + 2 <= len && strncmp(r, "!=", 2) == 0) {
            r += 2;
            while ((size_t)(r - s) < len && *r == ' ') r++;
            if ((size_t)(r - s) + 4 == len && strncmp(r, "null", 4) == 0) return obj_bool(0);
        }
    }
    if (len >= 29 && strncmp(s, "navigator.hardwareConcurrency", 29) == 0 &&
        (len == 29 || s[29] == ' ')) {
        Obj *o = obj_new(TAG_NUM);
        o->num = 1;
        return o;
    }
    size_t nl = 0;
    while (nl < len && ident_char(s[nl])) nl++;
    if (nl > 0 && nl + 11 == len && strncmp(s + nl, ".toString()", 11) == 0) {
        Obj *a = NULL;
        int found = lookup_param(fn, s, nl, args, nargs, &a);
        if (found == 2 || (found == 1 && a && a->tag == TAG_UNDEF)) return obj_str_utf8("undefined", 9);
        if (!a || a->tag == TAG_NULL) return obj_str_utf8("null", 4);
        if (a->tag == TAG_STR) return a;
        if (a->tag == TAG_BOOL) return a->n ? obj_str_utf8("true", 4) : obj_str_utf8("false", 5);
        if (a->tag == TAG_NUM) {
            char buf[64];
            int m = snprintf(buf, sizeof buf, "%.15g", a->num);
            if (m < 0) m = 0;
            return obj_str_utf8(buf, (size_t)m);
        }
        return obj_str_utf8("[object Object]", 15);
    }
    if (nl > 0 && nl == len) {
        Obj *a = NULL;
        int found = lookup_param(fn, s, nl, args, nargs, &a);
        if (found == 2) return obj_new(TAG_UNDEF);
        return a;
    }
    fprintf(stderr, "jsbody unsupported: %.*s\n", (int)len, s);
    return NULL;
}

/* Call a defineFunction / createFunction object the way teavmJso.callFunction does. */
static wasm_trap_t *invoke_obj(wasmtime_context_t *cx, Obj *o,
                              const wasmtime_val_t *extra, size_t nextra,
                              wasmtime_val_t *results, size_t nresults,
                              uint8_t expect) {
    if (!o || (o->tag != TAG_FN && o->tag != TAG_PARTIAL)) {
        fprintf(stderr, "callFunction id %d tag %d", o ? o->id : -1, o ? o->tag : -1);
        if (o && o->tag == TAG_STR && o->utf8) fprintf(stderr, " \"%s\"", o->utf8);
        fprintf(stderr, "\n");
        if (nresults > 0 && expect == WASMTIME_EXTERNREF) set_obj(cx, &results[0], NULL);
        return NULL;
    }
    if (o->tag == TAG_PARTIAL) {
        Obj *argsv[16];
        int na = 0;
        for (size_t i = 0; i < nextra && na < 16; i++) {
            if (extra[i].kind == WASMTIME_EXTERNREF)
                argsv[na++] = obj_from_extern(cx, &extra[i].of.externref);
            else if (extra[i].kind == WASMTIME_I32) {
                Obj *num = obj_new(TAG_NUM);
                num->num = extra[i].of.i32;
                argsv[na++] = num;
            } else if (extra[i].kind == WASMTIME_F64) {
                Obj *num = obj_new(TAG_NUM);
                num->num = extra[i].of.f64;
                argsv[na++] = num;
            } else argsv[na++] = NULL;
        }
        Obj *r = eval_jsbody(o, argsv, na);
        if (nresults > 0 && expect == WASMTIME_EXTERNREF) set_obj(cx, &results[0], r);
        else if (nresults > 0 && expect == WASMTIME_I32) {
            results[0].kind = WASMTIME_I32;
            results[0].of.i32 = (r && r->tag == TAG_BOOL) ? r->n : (r && r->tag == TAG_NUM ? (int32_t)r->num : 0);
        } else if (nresults > 0 && expect == WASMTIME_F64) {
            results[0].kind = WASMTIME_F64;
            results[0].of.f64 = r && r->tag == TAG_NUM ? r->num : 0;
        }
        return NULL;
    }
    if (o->tag != TAG_FN) return NULL;
    wasmtime_val_t wargs[8];
    memset(wargs, 0, sizeof wargs);
    int n = o->fn.nparams < 8 ? o->fn.nparams : 8;
    for (int i = 0; i < n; i++) {
        if ((size_t)i < nextra) wargs[i] = extra[i];
        else {
            wargs[i].kind = o->fn.param_kind[i];
            if (wargs[i].kind == WASMTIME_EXTERNREF) wasmtime_externref_set_null(&wargs[i].of.externref);
            else if (wargs[i].kind == WASMTIME_ANYREF) wasmtime_anyref_set_null(&wargs[i].of.anyref);
            else if (wargs[i].kind == WASMTIME_FUNCREF) wasmtime_funcref_set_null(&wargs[i].of.funcref);
        }
    }
    wasmtime_val_t res;
    memset(&res, 0, sizeof res);
    wasm_trap_t *trap = NULL;
    wasmtime_error_t *err = wasmtime_func_call(cx, &o->fn.func, wargs, (size_t)n,
                                               &res, (size_t)o->fn.nresults, &trap);
    if (err) {
        wasm_name_t msg;
        wasmtime_error_message(err, &msg);
        fprintf(stderr, "callFunction: %.*s\n", (int)msg.size, msg.data);
        wasm_byte_vec_delete(&msg);
        wasmtime_error_delete(err);
        return NULL;
    }
    if (trap) return trap;
    if (nresults > 0) {
        if (expect == WASMTIME_EXTERNREF) {
            /* callFunction's result is a JS value. A wasm i32/f64 is a number. */
            if (o->fn.nresults > 0 && res.kind == WASMTIME_EXTERNREF) results[0] = res;
            else if (o->fn.nresults > 0 && (res.kind == WASMTIME_I32 || res.kind == WASMTIME_F64)) {
                Obj *num = obj_new(TAG_NUM);
                num->num = res.kind == WASMTIME_I32 ? (double)res.of.i32 : res.of.f64;
                set_obj(cx, &results[0], num);
            } else set_obj(cx, &results[0], NULL);
        } else if (o->fn.nresults > 0) results[0] = res;
        else if (expect == WASMTIME_ANYREF) {
            results[0].kind = WASMTIME_ANYREF;
            wasmtime_anyref_set_null(&results[0].of.anyref);
        } else if (expect == WASMTIME_I32) {
            results[0].kind = WASMTIME_I32;
            results[0].of.i32 = 0;
        } else if (expect == WASMTIME_F64) {
            results[0].kind = WASMTIME_F64;
            results[0].of.f64 = 0;
        }
    }
    return NULL;
}

static double mono_ms(void);

/* teavmAsync.offer is setTimeout(fn, max(0, time - Date.now())) on Node.
 * The start function schedules init this way, and Node's event loop runs
 * those callbacks after instantiate returns and before main. A callback
 * that never runs leaves a cache or a root null; Object.getClass then
 * traps inside Numbers.inc. */
typedef struct {
    int live;
    int id;
    double time;
    wasmtime_func_t func;
    wasmtime_anyref_t event;
} AsyncOffer;
static __thread AsyncOffer async_q[128];
static __thread int async_n;
static __thread int async_ids;
static __thread int async_draining;

static double wall_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_REALTIME, &ts) != 0) return 0;
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1.0e6;
}

static void drain_offers(wasmtime_context_t *cx) {
    if (async_draining) return;
    async_draining = 1;
    /* One pass of what is already due. A callback may queue more work;
     * that runs on the next drain, when the wasm stack is empty again.
     * Running it here re-enters from inside an import. */
    double now = wall_ms();
    for (int i = 0; i < async_n; i++) {
        if (!async_q[i].live || async_q[i].time > now) continue;
        async_q[i].live = 0;
        wasmtime_val_t arg, result;
        memset(&arg, 0, sizeof arg);
        memset(&result, 0, sizeof result);
        arg.kind = WASMTIME_ANYREF;
        arg.of.anyref = async_q[i].event;
        wasm_trap_t *trap = NULL;
        wasmtime_error_t *err = wasmtime_func_call(cx, &async_q[i].func, &arg, 1, &result, 0, &trap);
        wasmtime_anyref_unroot(&async_q[i].event);
        if (err) {
            wasm_name_t msg;
            wasmtime_error_message(err, &msg);
            fprintf(stderr, "teavmAsync.offer callback: %.*s\n", (int)msg.size, msg.data);
            wasm_byte_vec_delete(&msg);
            wasmtime_error_delete(err);
        }
        if (trap) {
            wasm_name_t msg;
            wasm_trap_message(trap, &msg);
            fprintf(stderr, "teavmAsync.offer trap: %.*s\n", (int)msg.size, msg.data);
            wasm_byte_vec_delete(&msg);
            wasm_trap_delete(trap);
        }
    }
    async_draining = 0;
}

wasm_trap_t *eve_region_import(const char *name, const wasmtime_val_t *args, size_t nargs,
                               wasmtime_val_t *results, size_t nresults);
wasm_trap_t *eve_journal_import(const char *name, const wasmtime_val_t *args, size_t nargs,
                                wasmtime_val_t *results, size_t nresults);
wasm_trap_t *eve_body_import(const char *name, const wasmtime_val_t *args, size_t nargs,
                             wasmtime_val_t *results, size_t nresults);
void eve_body_set_path(const char *path);
void eve_region_use_shared(wasmtime_sharedmemory_t *mem);

static void call_export(wasmtime_context_t *cx, const char *exp, const wasmtime_val_t *arg,
                        wasmtime_val_t *out);

static wasm_trap_t *cb(void *env, wasmtime_caller_t *caller,
                       const wasmtime_val_t *args, size_t nargs,
                       wasmtime_val_t *results, size_t nresults) {
    typedef struct { char module[48]; char name[64]; uint8_t result_kind; } Imp;
    Imp *imp = env;
    wasmtime_context_t *cx = wasmtime_caller_context(caller);
    const char *mod = imp->module;
    const char *name = imp->name;
    note_call(mod, name);
    if (trace) {
        fprintf(stderr, "call %s::%s nargs=%zu", mod, name, nargs);
        for (size_t i = 0; i < nargs && i < 4; i++) fprintf(stderr, " k%zu=%u", i, args[i].kind);
        fprintf(stderr, "\n");
    }

    if (strcmp(mod, "eve.region") == 0)
        return eve_region_import(name, args, nargs, results, nresults);
    if (strcmp(mod, "eve.journal") == 0)
        return eve_journal_import(name, args, nargs, results, nresults);
    if (strcmp(mod, "eve.body") == 0)
        return eve_body_import(name, args, nargs, results, nresults);
    if (strcmp(mod, "late") == 0)
        return late_import(caller, name, args, nargs, results, nresults);

    if (strcmp(mod, "teavmConsole") == 0 && nargs >= 1 && args[0].kind == WASMTIME_I32) {
        putchar_buf(args[0].of.i32 & 0xff);
        return NULL;
    }

    if (strcmp(mod, "wasm:js-string") == 0) {
        if (strcmp(name, "fromCharCode") == 0 && nargs >= 1 && args[0].kind == WASMTIME_I32) {
            uint32_t c = (uint32_t)args[0].of.i32 & 0xffff;
            if (nresults) set_obj(cx, &results[0], obj_str_codes(&c, 1));
            return NULL;
        }
        if (strcmp(name, "fromCharCodeArray") == 0 && nargs >= 3 && args[0].kind == WASMTIME_ANYREF) {
            uint32_t *codes = NULL;
            int n = read_array_codes(cx, &args[0].of.anyref, args[1].of.i32, args[2].of.i32, &codes);
            Obj *s = n >= 0 ? obj_str_codes(codes, n) : obj_str_utf8("", 0);
            free(codes);
            if (trace) fprintf(stderr, "  fromCharCodeArray -> \"%s\"\n", s->utf8);
            if (nresults) set_obj(cx, &results[0], s);
            return NULL;
        }
        if (strcmp(name, "concat") == 0 && nresults) {
            Obj *a = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
            Obj *b = nargs > 1 && args[1].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[1].of.externref) : NULL;
            int na = a && a->tag == TAG_STR ? a->n : 0;
            int nb = b && b->tag == TAG_STR ? b->n : 0;
            uint32_t *codes = malloc((size_t)(na + nb + 1) * sizeof(uint32_t));
            if (na) memcpy(codes, a->codes, (size_t)na * sizeof(uint32_t));
            if (nb) memcpy(codes + na, b->codes, (size_t)nb * sizeof(uint32_t));
            set_obj(cx, &results[0], obj_str_codes(codes, na + nb));
            free(codes);
            return NULL;
        }
        if (strcmp(name, "length") == 0 && nresults) {
            Obj *a = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
            results[0].kind = WASMTIME_I32;
            results[0].of.i32 = a && a->tag == TAG_STR ? a->n : 0;
            return NULL;
        }
        if (strcmp(name, "charCodeAt") == 0 && nresults) {
            Obj *a = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
            int i = nargs > 1 && args[1].kind == WASMTIME_I32 ? args[1].of.i32 : 0;
            results[0].kind = WASMTIME_I32;
            results[0].of.i32 = (a && a->tag == TAG_STR && i >= 0 && i < a->n) ? (int32_t)a->codes[i] : 0;
            return NULL;
        }
        if (strcmp(name, "substring") == 0 && nresults) {
            Obj *a = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
            int lo = nargs > 1 && args[1].kind == WASMTIME_I32 ? args[1].of.i32 : 0;
            int hi = nargs > 2 && args[2].kind == WASMTIME_I32 ? args[2].of.i32 : 0;
            if (!a || a->tag != TAG_STR) set_obj(cx, &results[0], obj_str_utf8("", 0));
            else {
                if (lo < 0) lo = 0;
                if (hi > a->n) hi = a->n;
                if (hi < lo) hi = lo;
                set_obj(cx, &results[0], obj_str_codes(a->codes + lo, hi - lo));
            }
            return NULL;
        }
        if (strcmp(name, "intoCharCodeArray") == 0 && nargs >= 3 &&
            args[0].kind == WASMTIME_EXTERNREF && args[1].kind == WASMTIME_ANYREF) {
            Obj *a = obj_from_extern(cx, &args[0].of.externref);
            int start = args[2].kind == WASMTIME_I32 ? args[2].of.i32 : 0;
            wasmtime_arrayref_t arr;
            if (a && a->tag == TAG_STR && wasmtime_anyref_as_array(cx, &args[1].of.anyref, &arr)) {
                for (int i = 0; i < a->n; i++) {
                    wasmtime_val_t el;
                    memset(&el, 0, sizeof el);
                    el.kind = WASMTIME_I32;
                    el.of.i32 = (int32_t)a->codes[i];
                    wasmtime_error_t *err = wasmtime_arrayref_set(cx, &arr, (uint32_t)(start + i), &el);
                    if (err) wasmtime_error_delete(err);
                }
                wasmtime_arrayref_unroot(&arr);
            }
            return NULL;
        }
    }

    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "defineFunction") == 0 &&
        nargs >= 1 && args[0].kind == WASMTIME_FUNCREF) {
        Obj *o = obj_new(TAG_FN);
        record_fn(cx, &o->fn, &args[0].of.funcref);
        if (trace) fprintf(stderr, "  defineFunction id=%d nparams=%d result=%u\n", o->id, o->fn.nparams, o->fn.result_kind);
        if (nresults) set_obj(cx, &results[0], o);
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strncmp(name, "createFunction", 14) == 0 && nresults) {
        /* new Function(p1, p2, ..., body). The last argument is the source. */
        Obj *o = obj_new(TAG_PARTIAL);
        int nparams = nargs > 0 ? (int)nargs - 1 : 0;
        if (nparams > 16) nparams = 16;
        o->n = nparams;
        o->items = calloc((size_t)(nparams > 0 ? nparams : 1), sizeof(Obj *));
        for (int i = 0; i < nparams; i++) {
            if (args[i].kind == WASMTIME_EXTERNREF)
                o->items[i] = obj_from_extern(cx, &args[i].of.externref);
        }
        if (nargs >= 1 && args[nargs - 1].kind == WASMTIME_EXTERNREF)
            o->body = obj_from_extern(cx, &args[nargs - 1].of.externref);
        if (trace && o->body && o->body->tag == TAG_STR && o->body->utf8)
            fprintf(stderr, "createFunction id=%d body=\"%s\"\n", o->id, o->body->utf8);
        set_obj(cx, &results[0], o);
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "getProperty") == 0 && nresults) {
        Obj *obj = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        Obj *prop = nargs > 1 && args[1].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[1].of.externref) : NULL;
        const char *key = prop && prop->tag == TAG_STR ? prop->utf8 : "";
        if (trace) fprintf(stderr, "  getProperty obj=%d key=\"%s\"\n", obj ? obj->id : 0, key);
        if (obj && obj->tag == TAG_ARR && prop && prop->tag == TAG_NUM) {
            int i = (int)prop->num;
            set_obj(cx, &results[0], (i >= 0 && i < obj->n) ? obj->items[i] : NULL);
        } else if (obj && obj->tag == TAG_ARR && strcmp(key, "length") == 0) {
            Obj *n = obj_new(TAG_NUM);
            n->num = obj->n;
            set_obj(cx, &results[0], n);
        } else if (obj && obj->tag == TAG_ARR && key[0] >= '0' && key[0] <= '9') {
            int i = atoi(key);
            set_obj(cx, &results[0], (i >= 0 && i < obj->n) ? obj->items[i] : NULL);
        } else if (obj && obj->tag == TAG_STR && strcmp(key, "length") == 0) {
            Obj *n = obj_new(TAG_NUM);
            n->num = obj->n;
            set_obj(cx, &results[0], n);
        } else if (obj && obj->tag == TAG_OTHER) {
            set_obj(cx, &results[0], class_get(obj, key));
        } else {
            set_obj(cx, &results[0], NULL);
        }
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "createClass") == 0 && nresults) {
        /* Node: a constructor whose own properties hold the static methods. */
        Obj *nm = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        const char *raw = nm && nm->tag == TAG_STR && nm->utf8 ? nm->utf8 : NULL;
        Obj *o = obj_new(TAG_OTHER);
        o->utf8 = sanitize_js_name(raw);
        if (nargs > 1 && args[1].kind == WASMTIME_EXTERNREF &&
            !wasmtime_externref_is_null(&args[1].of.externref))
            o->body = obj_from_extern(cx, &args[1].of.externref);
        if (nargs > 2 && args[2].kind == WASMTIME_FUNCREF &&
            !wasmtime_funcref_is_null(&args[2].of.funcref)) {
            Obj *ctor = obj_new(TAG_FN);
            record_fn(cx, &ctor->fn, &args[2].of.funcref);
            o->bound = ctor;
        }
        set_obj(cx, &results[0], o);
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "defineStaticMethod") == 0) {
        /* cls[name] = defineFunction(fn, vararg). The result is void. */
        Obj *cls = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        Obj *nm = nargs > 1 && args[1].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[1].of.externref) : NULL;
        if (cls && nm && nm->tag == TAG_STR && nargs > 2 && args[2].kind == WASMTIME_FUNCREF &&
            !wasmtime_funcref_is_null(&args[2].of.funcref)) {
            Obj *fn = obj_new(TAG_FN);
            record_fn(cx, &fn->fn, &args[2].of.funcref);
            class_put(cls, nm, fn);
        }
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "unwrapInt") == 0 && nresults) {
        Obj *a = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        results[0].kind = WASMTIME_I32;
        if (a && a->tag == TAG_NUM) results[0].of.i32 = (int32_t)a->num;
        else if (a && a->tag == TAG_BOOL) results[0].of.i32 = a->n;
        else if (nargs > 0 && args[0].kind == WASMTIME_I32) results[0].of.i32 = args[0].of.i32;
        else results[0].of.i32 = 0;
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "unwrapDouble") == 0 && nresults) {
        Obj *a = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        results[0].kind = WASMTIME_F64;
        if (a && a->tag == TAG_NUM) results[0].of.f64 = a->num;
        else if (a && a->tag == TAG_BOOL) results[0].of.f64 = a->n ? 1 : 0;
        else if (nargs > 0 && args[0].kind == WASMTIME_F64) results[0].of.f64 = args[0].of.f64;
        else results[0].of.f64 = 0;
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "global") == 0 && nresults) {
        Obj *n = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        const char *s = n && n->tag == TAG_STR && n->utf8 ? n->utf8 : "";
        if (strcmp(s, "performance") == 0) {
            Obj *o = obj_new(TAG_OTHER);
            o->utf8 = strdup("performance");
            set_obj(cx, &results[0], o);
            return NULL;
        }
        {
            static char seen[8][64];
            static int nseen;
            int known = 0;
            for (int i = 0; i < nseen; i++) if (strcmp(seen[i], s) == 0) { known = 1; break; }
            if (!known) {
                fprintf(stderr, "global \"%s\" is not performance\n", s);
                if (nseen < 8) snprintf(seen[nseen++], sizeof seen[0], "%s", s);
            }
        }
        set_obj(cx, &results[0], NULL);
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "unwrapBoolean") == 0 && nresults) {
        Obj *a = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = (a && a->tag == TAG_BOOL) ? a->n : (a && a->tag == TAG_NUM && a->num != 0);
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strncmp(name, "wrap", 4) == 0 && nresults && strcmp(name, "wrapObject") != 0) {
        Obj *o = obj_new(TAG_NUM);
        if (nargs > 0 && args[0].kind == WASMTIME_I32) o->num = args[0].of.i32;
        else if (nargs > 0 && args[0].kind == WASMTIME_F64) o->num = args[0].of.f64;
        else if (nargs > 0 && args[0].kind == WASMTIME_I64) o->num = (double)args[0].of.i64;
        set_obj(cx, &results[0], o);
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "stringBuiltinsSupported") == 0 && nresults) {
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = 1;
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "isPrimitive") == 0 && nresults) {
        /* Node: `(value, type) => typeof value === type || value === null`. Strict-mode images check every value
         * they take from the host this way (the guest's args: getProperty, wrapObject, isPrimitive(v, "string")). */
        Obj *a = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        Obj *t = nargs > 1 && args[1].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[1].of.externref) : NULL;
        int is_null = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF &&
                      (wasmtime_externref_is_null(&args[0].of.externref) || (a && a->tag == TAG_NULL));
        const char *ty = "object";
        if (a) switch (a->tag) {
            case TAG_STR: ty = "string"; break;
            case TAG_NUM: ty = "number"; break;
            case TAG_BOOL: ty = "boolean"; break;
            case TAG_FN: ty = "function"; break;
            case TAG_UNDEF: ty = "undefined"; break;
            default: ty = "object"; break;
        }
        const char *want = t && t->tag == TAG_STR && t->utf8 ? t->utf8 : "";
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = (is_null || strcmp(ty, want) == 0) ? 1 : 0;
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "defineMethod") == 0) {
        /* Node: cls.prototype[name] = a function calling fn(this, ...). This host keeps one member table per class
         * (class_put, as defineStaticMethod): an instance method is found there by name. The result is void. */
        Obj *cls = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        Obj *nm = nargs > 1 && args[1].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[1].of.externref) : NULL;
        if (cls && nm && nm->tag == TAG_STR && nargs > 2 && args[2].kind == WASMTIME_FUNCREF &&
            !wasmtime_funcref_is_null(&args[2].of.funcref)) {
            Obj *fn = obj_new(TAG_FN);
            record_fn(cx, &fn->fn, &args[2].of.funcref);
            class_put(cls, nm, fn);
        }
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "isUndefined") == 0 && nresults) {
        /* Node: `(o) => typeof o === "undefined"`. A null externref is JS null. */
        Obj *a = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        int is_null = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF &&
                      wasmtime_externref_is_null(&args[0].of.externref);
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = (!is_null && a && a->tag == TAG_UNDEF) ? 1 : 0;
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "emptyArray") == 0 && nresults) {
        set_obj(cx, &results[0], obj_new(TAG_ARR));
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strncmp(name, "callFunction", 12) == 0) {
        Obj *fn = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        return invoke_obj(cx, fn, nargs > 1 ? args + 1 : NULL, nargs > 1 ? nargs - 1 : 0,
                          results, nresults, imp->result_kind);
    }
    if (strcmp(mod, "teavmJso") == 0 && strncmp(name, "callMethod", 10) == 0 && nresults) {
        Obj *obj = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        Obj *meth = nargs > 1 && args[1].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[1].of.externref) : NULL;
        const char *mn = meth && meth->tag == TAG_STR ? meth->utf8 : "";
        if (obj && obj->tag == TAG_STACK && strcmp(mn, "getStack") == 0) {
            set_obj(cx, &results[0], obj_new(TAG_ARR));
            return NULL;
        }
        if (obj && obj->utf8 && strcmp(obj->utf8, "performance") == 0 && strcmp(mn, "now") == 0) {
            Obj *num = obj_new(TAG_NUM);
            num->num = mono_ms();
            set_obj(cx, &results[0], num);
            return NULL;
        }
        /* Node returns undefined for a missing method. A non-null dummy is not undefined. */
        set_obj(cx, &results[0], NULL);
        return NULL;
    }
    if (strcmp(mod, "teavm") == 0 && strcmp(name, "takeStackTrace") == 0 && nresults) {
        set_obj(cx, &results[0], obj_new(TAG_STACK));
        return NULL;
    }
    if (strcmp(mod, "teavm") == 0 && strcmp(name, "decorateException") == 0) {
        return NULL;
    }
    if (strcmp(mod, "teavmDate") == 0 && strcmp(name, "dateToString") == 0 && nresults) {
        double ms = 0;
        if (nargs > 0 && args[0].kind == WASMTIME_F64) ms = args[0].of.f64;
        else if (nargs > 0 && args[0].kind == WASMTIME_I64) ms = (double)args[0].of.i64;
        char buf[64];
        snprintf(buf, sizeof buf, "Date(%g)", ms);
        set_obj(cx, &results[0], obj_str_utf8(buf, strlen(buf)));
        return NULL;
    }
    if (strcmp(mod, "teavm") == 0 && strcmp(name, "createStringWeakRef") == 0 && nresults &&
        nargs >= 1 && args[0].kind == WASMTIME_ANYREF) {
        Obj *o = obj_new(TAG_WEAK);
        wasmtime_anyref_clone(&args[0].of.anyref, &o->held);
        set_obj(cx, &results[0], o);
        return NULL;
    }
    if (strcmp(mod, "teavm") == 0 && strcmp(name, "stringDeref") == 0 && nresults) {
        Obj *o = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        results[0].kind = WASMTIME_ANYREF;
        if (o && o->tag == TAG_WEAK) wasmtime_anyref_clone(&o->held, &results[0].of.anyref);
        else wasmtime_anyref_set_null(&results[0].of.anyref);
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "hashCode") == 0 && nresults) {
        Obj *a = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = a ? a->id : 0;
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "sameRef") == 0 && nresults) {
        Obj *a = nargs > 0 && args[0].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[0].of.externref) : NULL;
        Obj *b = nargs > 1 && args[1].kind == WASMTIME_EXTERNREF ? obj_from_extern(cx, &args[1].of.externref) : NULL;
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = a && a == b ? 1 : 0;
        return NULL;
    }
    if (strcmp(mod, "teavmDate") == 0 && strcmp(name, "currentTimeMillis") == 0 && nresults) {
        struct timespec ts;
        clock_gettime(CLOCK_REALTIME, &ts);
        double ms = (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1.0e6;
        if (imp->result_kind == WASMTIME_F64) { results[0].kind = WASMTIME_F64; results[0].of.f64 = ms; }
        else { results[0].kind = WASMTIME_I64; results[0].of.i64 = (int64_t)ms; }
        return NULL;
    }
    if (strcmp(mod, "teavmJso") == 0 && strcmp(name, "wrapObject") == 0 && nresults) {
        /* Node calls teavm.jso.createWrapper and caches the Java wrapper. */
        results[0].kind = WASMTIME_ANYREF;
        int is_null = nargs == 0 || args[0].kind != WASMTIME_EXTERNREF ||
                      wasmtime_externref_is_null(&args[0].of.externref);
        if (is_null) {
            wasmtime_anyref_set_null(&results[0].of.anyref);
            return NULL;
        }
        Obj *a = obj_from_extern(cx, &args[0].of.externref);
        if (a && a->has_wrapper) {
            wasmtime_anyref_clone(&a->wrapper, &results[0].of.anyref);
            return NULL;
        }
        wasmtime_extern_t item;
        const char *exp = "teavm.jso.createWrapper";
        if (!wasmtime_caller_export_get(caller, exp, strlen(exp), &item) ||
            item.kind != WASMTIME_EXTERN_FUNC) {
            fprintf(stderr, "wrapObject: no %s export\n", exp);
            wasmtime_anyref_set_null(&results[0].of.anyref);
            return NULL;
        }
        wasmtime_val_t out;
        memset(&out, 0, sizeof out);
        wasm_trap_t *trap = NULL;
        wasmtime_error_t *err = wasmtime_func_call(cx, &item.of.func, &args[0], 1, &out, 1, &trap);
        if (err) {
            wasm_name_t msg;
            wasmtime_error_message(err, &msg);
            fprintf(stderr, "wrapObject: %.*s\n", (int)msg.size, msg.data);
            wasm_byte_vec_delete(&msg);
            wasmtime_error_delete(err);
            wasmtime_anyref_set_null(&results[0].of.anyref);
            return NULL;
        }
        if (trap) return trap;
        if (out.kind == WASMTIME_ANYREF) {
            if (a && !wasmtime_anyref_is_null(&out.of.anyref)) {
                wasmtime_anyref_clone(&out.of.anyref, &a->wrapper);
                a->has_wrapper = 1;
            }
            results[0] = out;
        } else {
            fprintf(stderr, "wrapObject: createWrapper result kind %u\n", out.kind);
            wasmtime_anyref_set_null(&results[0].of.anyref);
        }
        return NULL;
    }
    if (strcmp(mod, "teavmAsync") == 0 && strcmp(name, "offer") == 0 && nresults &&
        nargs >= 3 && args[0].kind == WASMTIME_ANYREF && args[1].kind == WASMTIME_FUNCREF) {
        int slot = -1;
        for (int i = 0; i < async_n; i++) if (!async_q[i].live) { slot = i; break; }
        if (slot < 0 && async_n < (int)(sizeof async_q / sizeof async_q[0])) slot = async_n++;
        int id = 0;
        if (slot >= 0 && !wasmtime_funcref_is_null(&args[1].of.funcref)) {
            id = ++async_ids;
            async_q[slot].live = 1;
            async_q[slot].id = id;
            async_q[slot].time = args[2].kind == WASMTIME_F64 ? args[2].of.f64 : wall_ms();
            async_q[slot].func = args[1].of.funcref;
            wasmtime_anyref_clone(&args[0].of.anyref, &async_q[slot].event);
        }
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = id;
        return NULL;
    }
    if (strcmp(mod, "teavmAsync") == 0 && strcmp(name, "kill") == 0) {
        int id = nargs > 0 && args[0].kind == WASMTIME_I32 ? args[0].of.i32 : 0;
        for (int i = 0; i < async_n; i++) {
            if (async_q[i].live && async_q[i].id == id) {
                async_q[i].live = 0;
                wasmtime_anyref_unroot(&async_q[i].event);
            }
        }
        if (nresults) { results[0].kind = WASMTIME_I32; results[0].of.i32 = 0; }
        return NULL;
    }
    if (strcmp(mod, "teavmMath") == 0 && nresults) {
        double x = nargs > 0 && args[0].kind == WASMTIME_F64 ? args[0].of.f64 : 0;
        double y = nargs > 1 && args[1].kind == WASMTIME_F64 ? args[1].of.f64 : 0;
        double r = 0;
        if (strcmp(name, "exp") == 0) r = exp(x);
        else if (strcmp(name, "log") == 0) r = x > 0 ? log(x) : -INFINITY;
        else if (strcmp(name, "ceil") == 0) r = ceil(x);
        else if (strcmp(name, "sqrt") == 0) r = x >= 0 ? sqrt(x) : NAN;
        else if (strcmp(name, "pow") == 0) r = pow(x, y);
        else if (strcmp(name, "random") == 0) r = 0.5;
        results[0].kind = WASMTIME_F64;
        results[0].of.f64 = r;
        return NULL;
    }

    {
        /* One line per name. A hot unhandled import must not fill the log. */
        static char seen[64][96];
        static int nseen;
        char key[96];
        snprintf(key, sizeof key, "%s::%s", mod, name);
        int known = 0;
        for (int i = 0; i < nseen; i++) if (strcmp(seen[i], key) == 0) { known = 1; break; }
        if (!known) {
            fprintf(stderr, "unhandled import %s\n", key);
            if (nseen < 64) snprintf(seen[nseen++], sizeof seen[0], "%s", key);
        }
    }
    if (nresults) {
        if (imp->result_kind == WASMTIME_I32) { results[0].kind = WASMTIME_I32; results[0].of.i32 = 0; }
        else if (imp->result_kind == WASMTIME_I64) { results[0].kind = WASMTIME_I64; results[0].of.i64 = 0; }
        else if (imp->result_kind == WASMTIME_F64) { results[0].kind = WASMTIME_F64; results[0].of.f64 = 0; }
        else if (imp->result_kind == WASMTIME_F32) { results[0].kind = WASMTIME_F32; results[0].of.f32 = 0; }
        else if (imp->result_kind == WASMTIME_EXTERNREF) set_obj(cx, &results[0], obj_new(TAG_OTHER));
        else if (imp->result_kind == WASMTIME_ANYREF) {
            results[0].kind = WASMTIME_ANYREF;
            wasmtime_anyref_set_null(&results[0].of.anyref);
        } else if (imp->result_kind == WASMTIME_FUNCREF) {
            results[0].kind = WASMTIME_FUNCREF;
            wasmtime_funcref_set_null(&results[0].of.funcref);
        }
    }
    return NULL;
}

/* performance.now() is milliseconds. System.nanoTime multiplies by 1e6. */
static double mono_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

static void print_rss(void) {
    FILE *f = fopen("/proc/self/status", "r");
    if (!f) return;
    char line[256];
    while (fgets(line, sizeof line, f)) {
        if (strncmp(line, "VmHWM:", 6) == 0 || strncmp(line, "VmPeak:", 7) == 0)
            fputs(line, stderr);
    }
    fclose(f);
}

static void die_err(wasmtime_error_t *err, const char *what) {
    dump_ring();
    wasm_name_t msg;
    wasmtime_error_message(err, &msg);
    fprintf(stderr, "%s: %.*s\n", what, (int)msg.size, msg.data);
    wasm_byte_vec_delete(&msg);
    wasmtime_error_delete(err);
    exit(1);
}

static void call_export(wasmtime_context_t *cx, const char *exp, const wasmtime_val_t *arg,
                        wasmtime_val_t *out) {
    wasmtime_extern_t item;
    size_t n = strlen(exp);
    if (!g_have_instance || !wasmtime_instance_export_get(cx, &g_instance, exp, n, &item) ||
        item.kind != WASMTIME_EXTERN_FUNC) {
        fprintf(stderr, "no export %s\n", exp);
        return;
    }
    wasm_trap_t *trap = NULL;
    wasmtime_error_t *err = wasmtime_func_call(cx, &item.of.func, arg, arg ? 1 : 0, out, 1, &trap);
    if (err) {
        wasm_name_t msg;
        wasmtime_error_message(err, &msg);
        fprintf(stderr, "%s: %.*s\n", exp, (int)msg.size, msg.data);
        wasm_byte_vec_delete(&msg);
        wasmtime_error_delete(err);
        return;
    }
    if (trap) {
        wasm_name_t msg;
        wasm_trap_message(trap, &msg);
        fprintf(stderr, "%s trap: %.*s\n", exp, (int)msg.size, msg.data);
        wasm_byte_vec_delete(&msg);
        wasm_trap_delete(trap);
    }
}

static void describe_trap(wasmtime_context_t *cx) {
    dump_ring();
    wasmtime_exnref_t exn;
    if (!wasmtime_context_take_exception(cx, &exn)) {
        fprintf(stderr, "trap has no pending wasm exception\n");
        return;
    }
    size_t nf = wasmtime_exnref_field_count(cx, &exn);
    fprintf(stderr, "wasm exception fields %zu\n", nf);
    for (size_t i = 0; i < nf && i < 2; i++) {
        wasmtime_val_t field;
        memset(&field, 0, sizeof field);
        wasmtime_error_t *err = wasmtime_exnref_field(cx, &exn, i, &field);
        if (err) {
            wasm_name_t msg;
            wasmtime_error_message(err, &msg);
            fprintf(stderr, "  field %zu: %.*s\n", i, (int)msg.size, msg.data);
            wasm_byte_vec_delete(&msg);
            wasmtime_error_delete(err);
            continue;
        }
        fprintf(stderr, "  field %zu kind %u\n", i, field.kind);
        if (i == 0) {
            wasmtime_val_t msg;
            memset(&msg, 0, sizeof msg);
            call_export(cx, "teavm.exceptionMessage", &field, &msg);
            fprintf(stderr, "  exceptionMessage kind %u\n", msg.kind);
            if (msg.kind == WASMTIME_ANYREF || msg.kind == WASMTIME_EXTERNREF) {
                wasmtime_val_t js;
                memset(&js, 0, sizeof js);
                call_export(cx, "teavm.stringToJs", &msg, &js);
                if (js.kind == WASMTIME_EXTERNREF) {
                    Obj *s = obj_from_extern(cx, &js.of.externref);
                    fprintf(stderr, "  message \"%s\"\n", s && s->tag == TAG_STR ? s->utf8 : "(not a string)");
                } else {
                    fprintf(stderr, "  stringToJs kind %u\n", js.kind);
                }
            }
        }
    }
    wasmtime_exnref_unroot(&exn);
}

/* Call the wasm function stored on a FN / PARTIAL object. */
static volatile int prof_run;
static wasmtime_store_t *prof_store;
static wasmtime_guestprofiler_t *prof;
static wasm_engine_t *prof_engine;

static wasmtime_error_t *prof_tick(const wasmtime_context_t *cx, void *data,
                                  uint64_t *delta, wasmtime_update_deadline_kind_t *kind) {
    (void)cx;
    (void)data;
    if (prof && prof_store) wasmtime_guestprofiler_sample(prof, prof_store, 2000000);
    *delta = 1;
    *kind = WASMTIME_UPDATE_DEADLINE_CONTINUE;
    return NULL;
}

static void *prof_thread(void *p) {
    (void)p;
    while (prof_run) {
        wasmtime_engine_increment_epoch(prof_engine);
        struct timespec ts = { 0, 2000000 };
        nanosleep(&ts, NULL);
    }
    return NULL;
}

static int call_obj(wasmtime_context_t *cx, Obj *o, Obj *arg, wasm_trap_t **trap) {
    Obj *fnobj = o;
    Obj *bound = NULL;
    if (o && o->tag == TAG_PARTIAL) {
        fnobj = o->body;
        bound = o->bound;
        if (fnobj && fnobj->tag == TAG_PARTIAL) {
            bound = fnobj->bound ? fnobj->bound : bound;
            fnobj = fnobj->body;
        }
    }
    if (!fnobj || fnobj->tag != TAG_FN) {
        fprintf(stderr, "main object tag %d is not a function\n", o ? o->tag : 0);
        return 1;
    }
    fprintf(stderr, "calling fn id=%d nparams=%d nresults=%d\n", fnobj->id, fnobj->fn.nparams, fnobj->fn.nresults);
    for (int i = 0; i < fnobj->fn.nparams; i++) fprintf(stderr, "  param %d kind %u\n", i, fnobj->fn.param_kind[i]);
    wasmtime_val_t wargs[8];
    memset(wargs, 0, sizeof wargs);
    int ai = 0;
    Obj *supplied[2];
    int ns = 0;
    if (bound) supplied[ns++] = bound;
    if (arg) supplied[ns++] = arg;
    for (int i = 0; i < fnobj->fn.nparams; i++) {
        uint8_t k = fnobj->fn.param_kind[i];
        wargs[i].kind = k;
        if (k == WASMTIME_EXTERNREF) {
            Obj *s = ai < ns ? supplied[ai++] : NULL;
            set_obj(cx, &wargs[i], s);
        } else if (k == WASMTIME_ANYREF) {
            wasmtime_anyref_set_null(&wargs[i].of.anyref);
        } else if (k == WASMTIME_FUNCREF) {
            wasmtime_funcref_set_null(&wargs[i].of.funcref);
        }
    }
    wasmtime_val_t res;
    memset(&res, 0, sizeof res);
    wasmtime_error_t *err = wasmtime_func_call(cx, &fnobj->fn.func, wargs, (size_t)fnobj->fn.nparams,
                                               &res, (size_t)fnobj->fn.nresults, trap);
    if (err) die_err(err, "main call");
    if (*trap) {
        describe_trap(cx);
        return 1;
    }
    return 0;
}

static wasmtime_sharedmemory_t *exchange_sm;

static int link_and_call(wasm_engine_t *engine, wasmtime_module_t *module, const char *body) {
    if (body) eve_body_set_path(body);
    wasmtime_store_t *store = wasmtime_store_new(engine, NULL, NULL);
    wasmtime_context_t *context = wasmtime_store_context(store);
    wasmtime_error_t *err = NULL;
    wasmtime_linker_t *linker = wasmtime_linker_new(engine);
    wasm_importtype_vec_t imports;
    wasmtime_module_imports(module, &imports);
    for (size_t i = 0; i < imports.size; i++) {
        const wasm_importtype_t *im = imports.data[i];
        const wasm_name_t *modn = wasm_importtype_module(im);
        const wasm_name_t *nm = wasm_importtype_name(im);
        const wasm_externtype_t *et = wasm_importtype_type(im);
        wasm_externkind_t kind = wasm_externtype_kind(et);
        if (kind == WASM_EXTERN_MEMORY) {
            const wasm_memorytype_t *mt = wasm_externtype_as_memorytype_const(et);
            int region_mem = modn->size == 10 && memcmp(modn->data, "eve.region", 10) == 0 &&
                             nm->size == 6 && memcmp(nm->data, "memory", 6) == 0;
            wasmtime_extern_t item;
            if (region_mem) {
                if (!exchange_sm) {
                    err = wasmtime_sharedmemory_new(engine, mt, &exchange_sm);
                    if (err) die_err(err, "shared memory");
                    eve_region_use_shared(exchange_sm);
                }
                item.kind = WASMTIME_EXTERN_SHAREDMEMORY;
                item.of.sharedmemory = exchange_sm;
            } else {
                wasmtime_memory_t mem;
                err = wasmtime_memory_new(context, mt, &mem);
                if (err) die_err(err, "memory");
                item.kind = WASMTIME_EXTERN_MEMORY;
                item.of.memory = mem;
            }
            err = wasmtime_linker_define(linker, context, modn->data, modn->size, nm->data, nm->size, &item);
            if (err) die_err(err, "define memory");
            continue;
        }
        if (kind != WASM_EXTERN_FUNC) continue;
        const wasm_functype_t *ft = wasm_externtype_as_functype_const(et);
        typedef struct { char module[48]; char name[64]; uint8_t result_kind; } Imp;
        Imp *imp = calloc(1, sizeof(Imp));
        snprintf(imp->module, sizeof imp->module, "%.*s", (int)modn->size, modn->data);
        snprintf(imp->name, sizeof imp->name, "%.*s", (int)nm->size, nm->data);
        imp->result_kind = 0xff;
        const wasm_valtype_vec_t *rs = wasm_functype_results(ft);
        if (rs->size > 0) {
            wasmtime_valtype_t vt;
            wasmtime_valtype_new(rs->data[0], &vt);
            if (vt.kind == WASMTIME_VALTYPE_KIND_I32) imp->result_kind = WASMTIME_I32;
            else if (vt.kind == WASMTIME_VALTYPE_KIND_I64) imp->result_kind = WASMTIME_I64;
            else if (vt.kind == WASMTIME_VALTYPE_KIND_F64) imp->result_kind = WASMTIME_F64;
            else if (vt.kind == WASMTIME_VALTYPE_KIND_F32) imp->result_kind = WASMTIME_F32;
            else if (vt.kind == WASMTIME_VALTYPE_KIND_REF) {
                if (vt.reftype.heaptype.kind == WASMTIME_HEAPTYPE_KIND_EXTERN)
                    imp->result_kind = WASMTIME_EXTERNREF;
                else if (vt.reftype.heaptype.kind == WASMTIME_HEAPTYPE_KIND_FUNC)
                    imp->result_kind = WASMTIME_FUNCREF;
                else
                    imp->result_kind = WASMTIME_ANYREF;
            }
            wasmtime_valtype_delete(&vt);
        }
        err = wasmtime_linker_define_func(linker, modn->data, modn->size, nm->data, nm->size, ft, cb, imp, free);
        if (err) die_err(err, "define func");
    }
    wasm_importtype_vec_delete(&imports);
    wasmtime_instance_t instance;
    wasm_trap_t *trap = NULL;
    err = wasmtime_linker_instantiate(linker, context, module, &instance, &trap);
    if (err) die_err(err, "instantiate");
    if (trap) {
        wasm_name_t msg;
        wasm_trap_message(trap, &msg);
        fprintf(stderr, "trap: %.*s\n", (int)msg.size, msg.data);
        wasm_byte_vec_delete(&msg);
        flush_out();
        return 1;
    }
    /* Start has returned. Node runs the zero-delay offers before main. */
    drain_offers(context);
    g_instance = instance;
    g_have_instance = 1;
    late_host_set_instance(context, instance);
    wasmtime_extern_t item;
    if (!wasmtime_instance_export_get(context, &instance, "main", 4, &item) ||
        item.kind != WASMTIME_EXTERN_GLOBAL) {
        fprintf(stderr, "main export missing\n");
        flush_out();
        return 1;
    }
    wasmtime_val_t gval;
    wasmtime_global_get(context, &item.of.global, &gval);
    Obj *mainobj = wasmtime_externref_data(context, &gval.of.externref);
    Obj *arr = obj_new(TAG_ARR);
    arr->n = 0;
    arr->items = calloc(1, sizeof(Obj *));
    int rc = call_obj(context, mainobj, arr, &trap);
    flush_out();
    if (trap) {
        wasm_name_t msg;
        wasm_trap_message(trap, &msg);
        fprintf(stderr, "main trap: %.*s\n", (int)msg.size, msg.data);
        wasm_byte_vec_delete(&msg);
        return 1;
    }
    return rc;
}

typedef struct { wasm_engine_t *engine; wasmtime_module_t *module; const char *body; int rc; } ExJob;
static void *ex_thread(void *p) {
    ExJob *j = p;
    j->rc = link_and_call(j->engine, j->module, j->body);
    return NULL;
}

/* The native stack the guest runs on. Under OPT=none / single_pass register allocation a large function's frame is
 * megabytes (measured on the shim image: one 18,605,184-byte frame, sub $0x11be480,%rsp), and its stack probe walked
 * off the process's 8 MiB main-thread stack: SIGSEGV before any step printed. The guest therefore runs on a thread
 * whose stack this host sizes (WASMTIME_HOST_STACK_MB, default 1024; the pages are committed only as they are
 * touched), and wasmtime's own limit (max_wasm_stack) is half of it, leaving the rest to host frames. */
static size_t host_stack_bytes(void) {
    const char *e = getenv("WASMTIME_HOST_STACK_MB");
    size_t mb = e && atol(e) > 0 ? (size_t)atol(e) : 1024;
    return mb << 20;
}
static int host_main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: wasmtime_host <classes.wasm> [args...]\n");
        return 2;
    }
    trace = getenv("WASMTIME_HOST_TRACE") != NULL;
    setvbuf(stdout, NULL, _IOLBF, 0);
    atexit(print_rss);
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 2; }
    fseek(f, 0, SEEK_END);
    long len = ftell(f);
    rewind(f);
    uint8_t *bytes = malloc((size_t)len);
    if (fread(bytes, 1, (size_t)len, f) != (size_t)len) { perror("read"); return 2; }
    fclose(f);

    wasm_config_t *config = wasm_config_new();
    wasmtime_config_wasm_gc_set(config, true);
    /* the engine refuses a max_wasm_stack above its async stack size even when no async call is made */
    wasmtime_config_async_stack_size_set(config, host_stack_bytes());
    wasmtime_config_max_wasm_stack_set(config, host_stack_bytes() / 2);
    wasmtime_config_wasm_function_references_set(config, true);
    wasmtime_config_wasm_exceptions_set(config, true);
    wasmtime_config_wasm_reference_types_set(config, true);
    wasmtime_config_gc_support_set(config, true);
    /* The module's linear memory holds data segments, not the GC heap.
     * Wasmtime's default reservation is 4 GiB. After this image's compile
     * has mapped ~10 GiB, that reservation does not fit in a 13 GiB
     * address-space cap (mmap of 0x104000000 failed). 16 MiB is enough
     * for the segments; growth may move. */
    /* Stock wasmtime C API v50 does not declare collector_set,
     * gc_heap_reservation_set / gc_heap_initial_size_set,
     * generate_address_map_set, or debug_symbols_set. The C API is
     * built with the released cargo feature gc-copying, and
     * Collector::Auto then selects Copying. An unset GC-heap
     * reservation copies memory_reservation, so WASMTIME_GC_HEAP
     * (when set) raises the linear-memory reservation — virtual,
     * not committed — and the GC heap inherits it. Independent
     * 16 MiB linear + 512 MiB GC reservations are not expressible
     * from stock C. Address maps and ELF symbols stay at stock
     * defaults (on). */
    uint64_t mem_reserve = 16u * 1024u * 1024u;
    const char *gc_heap = getenv("WASMTIME_GC_HEAP");
    if (gc_heap && gc_heap[0]) {
        unsigned long long bytes = strtoull(gc_heap, NULL, 10);
        if (bytes > mem_reserve)
            mem_reserve = (uint64_t)bytes;
    }
    wasmtime_config_memory_reservation_set(config, mem_reserve);
    wasmtime_config_memory_may_move_set(config, true);
    wasmtime_config_wasm_threads_set(config, true);
    wasmtime_config_shared_memory_set(config, true);
    if (getenv("WASMTIME_GUEST_PROF")) wasmtime_config_epoch_interruption_set(config, true);
    /* Compile-time knobs. The 14 MB bench2 module was not recompiled under
     * these: that compile was OOM-killed at ~15.3 GB RSS and is not retried
     * on this machine. Pooling is off unless WASMTIME_POOLING=1; the default
     * strategy is on-demand, so the killed compile was not the pooling
     * allocator. memory_reservation applies when the memory is created, after
     * wasmtime_module_new, which is where that compile died. */
    const char *par = getenv("WASMTIME_PARALLEL");
    if (par && par[0] == '0') wasmtime_config_parallel_compilation_set(config, false);
    const char *collector = getenv("WASMTIME_COLLECTOR");
    if (collector && collector[0]
        && strcmp(collector, "copying") != 0
        && strcmp(collector, "auto") != 0) {
        fprintf(stderr,
                "[host] warning: stock wasmtime C API cannot set the collector; "
                "WASMTIME_COLLECTOR=%s ignored (Auto selects Copying when the "
                "C API is built with --features gc-copying)\n",
                collector);
    }
    /* Default opt-level=s (SPEED_AND_SIZE). Official C API:
     * wasmtime_config_cranelift_opt_level_set. Official CLI: -O opt-level=s.
     * WASMTIME_OPT=none restores OPT_LEVEL_NONE; unset or "size" is the default. */
    const char *opt = getenv("WASMTIME_OPT");
    if (opt && strcmp(opt, "none") == 0)
        wasmtime_config_cranelift_opt_level_set(config, WASMTIME_OPT_LEVEL_NONE);
    else
        wasmtime_config_cranelift_opt_level_set(config, WASMTIME_OPT_LEVEL_SPEED_AND_SIZE);
    const char *pool = getenv("WASMTIME_POOLING");
    if (pool && pool[0] == '1') {
        wasmtime_pooling_allocation_config_t *pc = wasmtime_pooling_allocation_config_new();
        wasmtime_pooling_allocation_strategy_set(config, pc);
        wasmtime_pooling_allocation_config_delete(pc);
    }
    /* Native unwind info is on by Wasmtime default. On these TeaVM wasm-gc
     * images it is only ~2% of the .cwasm (.eh_frame); the emit blowup is
     * the GC stack-map section. Off unless opted back in, same as maps. */
    const char *unw = getenv("WASMTIME_UNWIND");
    if (!(unw && unw[0] == '1'))
        wasmtime_config_native_unwind_info_set(config, false);
    /* J-pins: default single-pass regalloc (linear in function size). Official
     * C API: wasmtime_config_cranelift_flag_set(config, "regalloc_algorithm",
     * "single_pass"). Official CLI: -O regalloc-algorithm=single-pass.
     * WASMTIME_REGALLOC=backtracking restores Cranelift's default. These knobs
     * are wasmtime-only; the Node / V8 host does not use them. */
    const char *ra = getenv("WASMTIME_REGALLOC");
    if (!(ra && ra[0])) ra = "single_pass";
    wasmtime_config_cranelift_flag_set(config, "regalloc_algorithm", ra);
    wasm_engine_t *engine = wasm_engine_new_with_config(config);
    prof_engine = engine;
    late_host_init(engine, argv[1]);
    wasmtime_store_t *store = wasmtime_store_new(engine, NULL, NULL);
    prof_store = store;
    wasmtime_context_t *context = wasmtime_store_context(store);
    wasmtime_module_t *module = NULL;
    wasmtime_error_t *err = NULL;
    int is_cwasm = strlen(argv[1]) >= 6 && strcmp(argv[1] + strlen(argv[1]) - 6, ".cwasm") == 0;
    if (is_cwasm)
        err = wasmtime_module_deserialize_file(engine, argv[1], &module);
    else
        err = wasmtime_module_new(engine, bytes, (size_t)len, &module);
    if (err) die_err(err, is_cwasm ? "deserialize" : "module");
    /* After a successful in-process compile, write a sibling .cwasm so
     * later C steps (and a retried C2) deserialize instead of compiling
     * again. Missing cache was not the first-compile OOM, but A2/B2
     * were each paying the 12 GB shim compile. Skip if WASMTIME_SERIALIZE=0. */
    if (!is_cwasm) {
        const char *ser = getenv("WASMTIME_SERIALIZE");
        if (!(ser && ser[0] == '0')) {
            wasm_byte_vec_t compiled;
            wasmtime_error_t *serr = wasmtime_module_serialize(module, &compiled);
            if (serr) {
                wasmtime_error_delete(serr);
            } else {
                char cpath[4096];
                snprintf(cpath, sizeof cpath, "%s.cwasm", argv[1]);
                FILE *cf = fopen(cpath, "wb");
                if (cf) {
                    fwrite(compiled.data, 1, compiled.size, cf);
                    fclose(cf);
                }
                wasm_byte_vec_delete(&compiled);
            }
        }
    }

    /* Peak RSS of the compile, readable even when the later run dies. */
    {
        FILE *st = fopen("/proc/self/status", "r");
        char ln[256];
        while (st && fgets(ln, sizeof ln, st))
            if (!strncmp(ln, "VmHWM:", 6)) { fprintf(stderr, "COMPILE-%s", ln); break; }
        if (st) fclose(st);
    }
    if (getenv("WASMTIME_COMPILE_ONLY")) { fprintf(stderr, "COMPILE-ONLY done\n"); return 0; }

    if (getenv("WASMTIME_EXCHANGE")) {
        ExJob a = { engine, module, getenv("WASMTIME_BODY_A"), 0 };
        ExJob b = { engine, module, getenv("WASMTIME_BODY_B"), 0 };
        pthread_t ta, tb;
        if (pthread_create(&ta, NULL, ex_thread, &a) != 0) { perror("serve"); return 1; }
        for (int i = 0; i < 6000 && !saw_ready; i++) {
            struct timespec ts = { 0, 10 * 1000 * 1000 };
            nanosleep(&ts, NULL);
        }
        if (!saw_ready) fprintf(stderr, "exchange: serve did not print READY\n");
        if (pthread_create(&tb, NULL, ex_thread, &b) != 0) { perror("call"); return 1; }
        pthread_join(ta, NULL);
        pthread_join(tb, NULL);
        flush_out();
        return a.rc || b.rc;
    }

    wasmtime_linker_t *linker = wasmtime_linker_new(engine);
    wasm_importtype_vec_t imports;
    wasmtime_module_imports(module, &imports);
    for (size_t i = 0; i < imports.size; i++) {
        const wasm_importtype_t *im = imports.data[i];
        const wasm_name_t *modn = wasm_importtype_module(im);
        const wasm_name_t *nm = wasm_importtype_name(im);
        const wasm_externtype_t *et = wasm_importtype_type(im);
        wasm_externkind_t kind = wasm_externtype_kind(et);
        if (kind == WASM_EXTERN_MEMORY) {
            const wasm_memorytype_t *mt = wasm_externtype_as_memorytype_const(et);
            int region_mem = modn->size == 10 && memcmp(modn->data, "eve.region", 10) == 0 &&
                             nm->size == 6 && memcmp(nm->data, "memory", 6) == 0;
            wasmtime_extern_t item;
            if (region_mem) {
                wasmtime_sharedmemory_t *sm = NULL;
                err = wasmtime_sharedmemory_new(engine, mt, &sm);
                if (err) die_err(err, "shared memory");
                item.kind = WASMTIME_EXTERN_SHAREDMEMORY;
                item.of.sharedmemory = sm;
                eve_region_use_shared(sm);
            } else {
                wasmtime_memory_t mem;
                err = wasmtime_memory_new(context, mt, &mem);
                if (err) die_err(err, "memory");
                item.kind = WASMTIME_EXTERN_MEMORY;
                item.of.memory = mem;
            }
            err = wasmtime_linker_define(linker, context, modn->data, modn->size, nm->data, nm->size, &item);
            if (err) die_err(err, "define memory");
            continue;
        }
        if (kind != WASM_EXTERN_FUNC) continue;
        const wasm_functype_t *ft = wasm_externtype_as_functype_const(et);
        typedef struct { char module[48]; char name[64]; uint8_t result_kind; } Imp;
        Imp *imp = calloc(1, sizeof(Imp));
        snprintf(imp->module, sizeof imp->module, "%.*s", (int)modn->size, modn->data);
        snprintf(imp->name, sizeof imp->name, "%.*s", (int)nm->size, nm->data);
        imp->result_kind = 0xff;
        const wasm_valtype_vec_t *rs = wasm_functype_results(ft);
        if (rs->size > 0) {
            wasmtime_valtype_t vt;
            wasmtime_valtype_new(rs->data[0], &vt);
            if (vt.kind == WASMTIME_VALTYPE_KIND_I32) imp->result_kind = WASMTIME_I32;
            else if (vt.kind == WASMTIME_VALTYPE_KIND_I64) imp->result_kind = WASMTIME_I64;
            else if (vt.kind == WASMTIME_VALTYPE_KIND_F64) imp->result_kind = WASMTIME_F64;
            else if (vt.kind == WASMTIME_VALTYPE_KIND_F32) imp->result_kind = WASMTIME_F32;
            else if (vt.kind == WASMTIME_VALTYPE_KIND_REF) {
                if (vt.reftype.heaptype.kind == WASMTIME_HEAPTYPE_KIND_EXTERN)
                    imp->result_kind = WASMTIME_EXTERNREF;
                else if (vt.reftype.heaptype.kind == WASMTIME_HEAPTYPE_KIND_FUNC)
                    imp->result_kind = WASMTIME_FUNCREF;
                else
                    imp->result_kind = WASMTIME_ANYREF;
            }
            wasmtime_valtype_delete(&vt);
        }
        err = wasmtime_linker_define_func(linker, modn->data, modn->size, nm->data, nm->size, ft, cb, imp, free);
        if (err) die_err(err, "define func");
    }
    wasm_importtype_vec_delete(&imports);

    wasmtime_instance_t instance;
    wasm_trap_t *trap = NULL;
    if (getenv("WASMTIME_GUEST_PROF"))
        wasmtime_context_set_epoch_deadline(context, UINT64_MAX / 4);
    err = wasmtime_linker_instantiate(linker, context, module, &instance, &trap);
    if (err) die_err(err, "instantiate");
    if (trap) {
        wasm_name_t msg;
        wasm_trap_message(trap, &msg);
        fprintf(stderr, "trap: %.*s\n", (int)msg.size, msg.data);
        wasm_byte_vec_delete(&msg);
        describe_trap(context);
        flush_out();
        return 1;
    }
    g_instance = instance;
    g_have_instance = 1;
    late_host_set_instance(context, instance);

    wasmtime_extern_t item;
    if (!wasmtime_instance_export_get(context, &instance, "main", 4, &item) ||
        item.kind != WASMTIME_EXTERN_GLOBAL) {
        fprintf(stderr, "main export missing\n");
        flush_out();
        return 1;
    }
    wasmtime_val_t gval;
    wasmtime_global_get(context, &item.of.global, &gval);
    if (gval.kind != WASMTIME_EXTERNREF || wasmtime_externref_is_null(&gval.of.externref)) {
        fprintf(stderr, "main global kind %u\n", gval.kind);
        flush_out();
        return 1;
    }
    Obj *mainobj = wasmtime_externref_data(context, &gval.of.externref);
    fprintf(stderr, "main externref tag=%d id=%d\n", mainobj ? mainobj->tag : 0, mainobj ? mainobj->id : 0);

    Obj *arr = obj_new(TAG_ARR);
    arr->n = argc - 2;
    arr->items = calloc((size_t)(arr->n > 0 ? arr->n : 1), sizeof(Obj *));
    for (int i = 0; i < arr->n; i++) arr->items[i] = obj_str_utf8(argv[i + 2], strlen(argv[i + 2]));

    pthread_t ticker;
    int ticking = 0;
    const char *prof_path = getenv("WASMTIME_GUEST_PROF");
    if (prof_path && prof_path[0]) {
        wasm_name_t pname;
        wasm_byte_vec_new(&pname, 5, (const wasm_byte_t *)"bench");
        wasmtime_guestprofiler_modules_t one;
        one.name = &pname;
        one.mod = module;
        prof = wasmtime_guestprofiler_new(engine, &pname, 2000000, &one, 1);
        wasm_byte_vec_delete(&pname);
        if (prof) {
            wasmtime_store_epoch_deadline_callback(store, prof_tick, NULL, NULL);
            wasmtime_context_set_epoch_deadline(context, 1);
            prof_run = 1;
            if (pthread_create(&ticker, NULL, prof_thread, NULL) == 0) ticking = 1;
        }
    }

    int rc = call_obj(context, mainobj, arr, &trap);
    if (ticking) {
        prof_run = 0;
        pthread_join(ticker, NULL);
    }
    if (prof) {
        wasm_byte_vec_t bytes_out;
        wasmtime_error_t *perr = wasmtime_guestprofiler_finish(prof, &bytes_out);
        prof = NULL;
        if (perr) {
            wasmtime_error_delete(perr);
            fprintf(stderr, "guest profiler finish failed\n");
        } else {
            FILE *pf = fopen(prof_path, "wb");
            if (pf) {
                fwrite(bytes_out.data, 1, bytes_out.size, pf);
                fclose(pf);
                fprintf(stderr, "guest profile %zu bytes -> %s\n", bytes_out.size, prof_path);
            }
            wasm_byte_vec_delete(&bytes_out);
        }
    }
    if (trap) {
        wasm_name_t msg;
        wasm_trap_message(trap, &msg);
        fprintf(stderr, "main trap: %.*s\n", (int)msg.size, msg.data);
        wasm_byte_vec_delete(&msg);
        flush_out();
        return 1;
    }
    flush_out();
    return rc;
}

struct host_args { int argc; char **argv; int rc; };
static void *host_thread(void *p) {
    struct host_args *a = p;
    a->rc = host_main(a->argc, a->argv);
    return NULL;
}
int main(int argc, char **argv) {
    struct host_args a = { argc, argv, 1 };
    pthread_attr_t attr;
    pthread_t t;
    pthread_attr_init(&attr);
    if (pthread_attr_setstacksize(&attr, host_stack_bytes()) != 0
            || pthread_create(&t, &attr, host_thread, &a) != 0) {
        fprintf(stderr, "wasmtime_host: cannot start the guest thread with a %zu-byte stack\n", host_stack_bytes());
        return 1;
    }
    pthread_join(t, NULL);
    return a.rc;
}
