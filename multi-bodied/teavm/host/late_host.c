#include "late_host.h"
#include "late_asm.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>

static wasm_engine_t *g_engine;
static wasmtime_context_t *g_cx;
static wasmtime_instance_t g_base;
static int g_have_base;
static char g_wasm_path[4096];
static LateContract g_contract;
static int g_have_contract;

static uint8_t *g_blob;
static size_t g_bn, g_bcap;

typedef struct {
    wasmtime_func_t *fns;
    int n;
    wasmtime_module_t *mod;
} LateMod;

static LateMod *L;
static int Lcap;

typedef struct { char *xname; wasmtime_func_t fn; } AotFn;
static AotFn *AOT;
static int nAOT, capAOT;


static wasm_trap_t *trap_msg(const char *s) {
    return wasmtime_trap_new(s, strlen(s));
}

void late_host_init(wasm_engine_t *engine, const char *path) {
    g_engine = engine;
    g_wasm_path[0] = 0;
    if (!path) return;
    size_t n = strlen(path);
    if (n >= 6 && strcmp(path + n - 6, ".cwasm") == 0 && n - 6 < sizeof g_wasm_path) {
        memcpy(g_wasm_path, path, n - 6);
        g_wasm_path[n - 6] = 0;
    } else if (n < sizeof g_wasm_path) {
        memcpy(g_wasm_path, path, n + 1);
    }
}

static void load_aot_parts(void);

void late_host_set_instance(wasmtime_context_t *cx, wasmtime_instance_t inst) {
    g_cx = cx;
    g_base = inst;
    g_have_base = 1;
    load_aot_parts();
}

static int ensure_contract(void) {
    if (g_have_contract) return 0;
    if (!g_wasm_path[0]) {
        fprintf(stderr, "late-host: no base wasm path\n");
        return -1;
    }
    FILE *f = fopen(g_wasm_path, "rb");
    if (!f) {
        fprintf(stderr, "late-host: cannot open base wasm %s\n", g_wasm_path);
        return -1;
    }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *b = malloc((size_t)n);
    if (!b || fread(b, 1, (size_t)n, f) != (size_t)n) {
        fclose(f);
        free(b);
        return -1;
    }
    fclose(f);
    if (late_contract_from_wasm(b, (size_t)n, &g_contract) != 0) {
        free(b);
        return -1;
    }
    free(b);
    g_have_contract = 1;
    fprintf(stderr, "LATE-CONTRACT types=%u groups=%u payload-bytes=%zu bridges=%u\n",
            g_contract.n_types, g_contract.n_groups, g_contract.payload_len, g_contract.n_imp);
    return 0;
}

static void blob_put(uint8_t b) {
    if (g_bn == g_bcap) {
        g_bcap = g_bcap ? g_bcap * 2 : (1u << 16);
        uint8_t *n = realloc(g_blob, g_bcap);
        if (!n) abort();
        g_blob = n;
    }
    g_blob[g_bn++] = b;
}

/* late.d / late.s, called from a just-linked module. env is "d" or "s". */
static wasm_trap_t *dyn_cb(void *env, wasmtime_caller_t *caller,
                           const wasmtime_val_t *args, size_t nargs,
                           wasmtime_val_t *results, size_t nresults) {
    wasmtime_context_t *cx = wasmtime_caller_context(caller);
    const char *which = env;
    if (nargs < 2) return trap_msg("late dyn: too few args");
    int last = (int)nargs - 1;
    int c, meth;
    size_t payload_n;
    if (which && which[0] == 'd') {
        /* (...xs, c, k) -> vt(xs[0], c, k) then L[hi][lo](...xs) */
        int k = args[last].kind == WASMTIME_I32 ? args[last].of.i32 : 0;
        c = args[last - 1].kind == WASMTIME_I32 ? args[last - 1].of.i32 : 0;
        wasmtime_extern_t item;
        if (!wasmtime_instance_export_get(cx, &g_base, "lr_vt", 5, &item) ||
            item.kind != WASMTIME_EXTERN_FUNC)
            return trap_msg("late dyn: lr_vt missing");
        wasmtime_val_t va[3], vr;
        memset(va, 0, sizeof va);
        memset(&vr, 0, sizeof vr);
        va[0] = args[0];
        va[1].kind = WASMTIME_I32; va[1].of.i32 = c;
        va[2].kind = WASMTIME_I32; va[2].of.i32 = k;
        wasm_trap_t *trap = NULL;
        wasmtime_error_t *err = wasmtime_func_call(cx, &item.of.func, va, 3, &vr, 1, &trap);
        if (err) { wasmtime_error_delete(err); return trap_msg("late dyn: lr_vt error"); }
        if (trap) return trap;
        int v = vr.kind == WASMTIME_I32 ? vr.of.i32 : 0;
        c = (v >> 16) & 0xffff;
        meth = v & 0xffff;
        payload_n = nargs - 2;
    } else {
        meth = args[last].kind == WASMTIME_I32 ? args[last].of.i32 : 0;
        c = args[last - 1].kind == WASMTIME_I32 ? args[last - 1].of.i32 : 0;
        payload_n = nargs - 2;
    }
    if (c < 0 || c >= Lcap || !L[c].fns || meth < 0 || meth >= L[c].n)
        return trap_msg("late dyn: class/method out of range");
    wasm_trap_t *trap = NULL;
    wasmtime_error_t *err = wasmtime_func_call(cx, &L[c].fns[meth], args, payload_n,
                                               results, nresults, &trap);
    if (err) { wasmtime_error_delete(err); return trap_msg("late dyn: call error"); }
    return trap;
}

static int link_class(int cls) {
    if (ensure_contract() != 0) return 1;
    if (!g_engine || !g_have_base || !g_cx) {
        fprintf(stderr, "LATE-LINK-FAIL class %d no instance\n", cls);
        return 1;
    }
    uint8_t *modbytes = NULL;
    size_t mlen = 0;
    int nf = 0;
    if (late_assemble(g_blob, g_bn, &g_contract, &modbytes, &mlen, &nf) != 0) {
        fprintf(stderr, "LATE-LINK-FAIL class %d assemble\n", cls);
        g_bn = 0;
        return 1;
    }
    g_bn = 0;
    wasmtime_module_t *mod = NULL;
    wasmtime_error_t *err = wasmtime_module_new(g_engine, modbytes, mlen, &mod);
    free(modbytes);
    if (err) {
        wasm_name_t msg;
        wasmtime_error_message(err, &msg);
        fprintf(stderr, "LATE-LINK-FAIL class %d compile: %.*s\n", cls, (int)msg.size, msg.data);
        wasm_byte_vec_delete(&msg);
        wasmtime_error_delete(err);
        return 1;
    }
    wasmtime_linker_t *linker = wasmtime_linker_new(g_engine);
    wasm_importtype_vec_t imps;
    wasmtime_module_imports(mod, &imps);
    for (size_t i = 0; i < imps.size; i++) {
        const wasm_importtype_t *im = imps.data[i];
        const wasm_name_t *modn = wasm_importtype_module(im);
        const wasm_name_t *nm = wasm_importtype_name(im);
        if (modn->size == 1 && modn->data[0] == 'b') {
            wasmtime_extern_t item;
            if (!wasmtime_instance_export_get(g_cx, &g_base, (const char *)nm->data, nm->size, &item)) {
                fprintf(stderr, "LATE-LINK-FAIL class %d missing base export %.*s\n",
                        cls, (int)nm->size, nm->data);
                wasm_importtype_vec_delete(&imps);
                wasmtime_linker_delete(linker);
                return 1;
            }
            err = wasmtime_linker_define(linker, g_cx, modn->data, modn->size,
                                         nm->data, nm->size, &item);
            if (err) {
                wasmtime_error_delete(err);
                fprintf(stderr, "LATE-LINK-FAIL class %d define b.%.*s\n", cls, (int)nm->size, nm->data);
                wasm_importtype_vec_delete(&imps);
                wasmtime_linker_delete(linker);
                return 1;
            }
            continue;
        }
        if (modn->size == 4 && memcmp(modn->data, "late", 4) == 0) {
            const wasm_externtype_t *et = wasm_importtype_type(im);
            const wasm_functype_t *ft = wasm_externtype_as_functype_const(et);
            char *which = malloc(nm->size + 1);
            memcpy(which, nm->data, nm->size);
            which[nm->size] = 0;
            err = wasmtime_linker_define_func(linker, modn->data, modn->size,
                                              nm->data, nm->size, ft, dyn_cb, which, free);
            if (err) {
                wasmtime_error_delete(err);
                fprintf(stderr, "LATE-LINK-FAIL class %d define late.%s\n", cls, which);
                wasm_importtype_vec_delete(&imps);
                wasmtime_linker_delete(linker);
                return 1;
            }
            continue;
        }
        fprintf(stderr, "LATE-LINK-FAIL class %d unknown import %.*s::%.*s\n",
                cls, (int)modn->size, modn->data, (int)nm->size, nm->data);
        wasm_importtype_vec_delete(&imps);
        wasmtime_linker_delete(linker);
        return 1;
    }
    wasm_importtype_vec_delete(&imps);
    wasmtime_instance_t inst;
    wasm_trap_t *trap = NULL;
    err = wasmtime_linker_instantiate(linker, g_cx, mod, &inst, &trap);
    wasmtime_linker_delete(linker);
    if (err || trap) {
        if (err) {
            wasm_name_t msg;
            wasmtime_error_message(err, &msg);
            fprintf(stderr, "LATE-LINK-FAIL class %d instantiate: %.*s\n", cls, (int)msg.size, msg.data);
            wasm_byte_vec_delete(&msg);
            wasmtime_error_delete(err);
        }
        if (trap) {
            wasm_name_t msg;
            wasm_trap_message(trap, &msg);
            fprintf(stderr, "LATE-LINK-FAIL class %d trap: %.*s\n", cls, (int)msg.size, msg.data);
            wasm_byte_vec_delete(&msg);
            wasm_trap_delete(trap);
        }
        return 1;
    }
    if (cls >= Lcap) {
        int ncap = cls + 1;
        if (ncap < 256) ncap = 256;
        while (ncap <= cls) ncap *= 2;
        LateMod *nl = realloc(L, (size_t)ncap * sizeof(LateMod));
        if (!nl) return 1;
        memset(nl + Lcap, 0, (size_t)(ncap - Lcap) * sizeof(LateMod));
        L = nl;
        Lcap = ncap;
    }
    if (L[cls].fns) free(L[cls].fns);
    L[cls].fns = calloc((size_t)(nf > 0 ? nf : 1), sizeof(wasmtime_func_t));
    L[cls].n = nf;
    L[cls].mod = mod;
    for (int i = 0; i < nf; i++) {
        char fnm[32];
        snprintf(fnm, sizeof fnm, "f%d", i);
        wasmtime_extern_t item;
        if (!wasmtime_instance_export_get(g_cx, &inst, fnm, strlen(fnm), &item) ||
            item.kind != WASMTIME_EXTERN_FUNC) {
            fprintf(stderr, "LATE-LINK-FAIL class %d missing export %s\n", cls, fnm);
            return 1;
        }
        L[cls].fns[i] = item.of.func;
    }
    return 0;
}

static wasm_trap_t *call_lm(wasmtime_context_t *cx, int c, int m,
                            const wasmtime_val_t *args, size_t nargs,
                            wasmtime_val_t *results, size_t nresults) {
    if (c < 0 || c >= Lcap || !L[c].fns || m < 0 || m >= L[c].n)
        return trap_msg("late tramp: class/method out of range");
    wasm_trap_t *trap = NULL;
    wasmtime_error_t *err = wasmtime_func_call(cx, &L[c].fns[m], args, nargs, results, nresults, &trap);
    if (err) { wasmtime_error_delete(err); return trap_msg("late tramp: call error"); }
    return trap;
}

wasm_trap_t *late_import(wasmtime_caller_t *caller, const char *name,
                         const wasmtime_val_t *args, size_t nargs,
                         wasmtime_val_t *results, size_t nresults) {
    wasmtime_context_t *cx = wasmtime_caller_context(caller);
    if (!name) return trap_msg("late: empty name");

    if (strcmp(name, "put") == 0) {
        if (nargs >= 1 && args[0].kind == WASMTIME_I32)
            blob_put((uint8_t)(args[0].of.i32 & 0xff));
        return NULL;
    }
    if (strcmp(name, "link") == 0) {
        int cls = nargs >= 1 && args[0].kind == WASMTIME_I32 ? args[0].of.i32 : 0;
        int rc;
        rc = link_class(cls);
        if (nresults) {
            results[0].kind = WASMTIME_I32;
            results[0].of.i32 = rc;
        }
        return NULL;
    }
    if (strcmp(name, "objIdx") == 0 || strcmp(name, "thrIdx") == 0) {
        if (ensure_contract() != 0) return trap_msg("late: contract failed");
        if (nresults) {
            results[0].kind = WASMTIME_I32;
            results[0].of.i32 = (int32_t)(name[0] == 'o' ? g_contract.obj_idx : g_contract.thr_idx);
        }
        return NULL;
    }
    if (strcmp(name, "s0") == 0) {
        int c = nargs >= 1 && args[0].kind == WASMTIME_I32 ? args[0].of.i32 : 0;
        int m = nargs >= 2 && args[1].kind == WASMTIME_I32 ? args[1].of.i32 : 0;
        return call_lm(cx, c, m, NULL, 0, results, nresults);
    }
    /* t<sig> and cN: (class, fn, ...payload) into L[c][m](...payload) */
    if ((name[0] == 't' && strchr(name, '>')) || (name[0] == 'c' && name[1] >= '0' && name[1] <= '9')) {
        if (nargs < 2) return trap_msg("late tramp: need class and method");
        int c = args[0].kind == WASMTIME_I32 ? args[0].of.i32 : 0;
        int m = args[1].kind == WASMTIME_I32 ? args[1].of.i32 : 0;
        const wasmtime_val_t *payload = nargs > 2 ? args + 2 : NULL;
        size_t pn = nargs > 2 ? nargs - 2 : 0;
        return call_lm(cx, c, m, payload, pn, results, nresults);
    }
    if (strncmp(name, "x:", 2) == 0) {
        for (int i = 0; i < nAOT; i++) {
            if (strcmp(AOT[i].xname, name) == 0) {
                wasm_trap_t *trap = NULL;
                wasmtime_error_t *err = wasmtime_func_call(cx, &AOT[i].fn, args, nargs,
                                                           results, nresults, &trap);
                if (err) { wasmtime_error_delete(err); return trap_msg("late x: call error"); }
                return trap;
            }
        }
        fprintf(stderr, "late: unbound x: import %s\n", name);
        return trap_msg("late: unbound x: import");
    }
    fprintf(stderr, "unhandled import late.%s\n", name);
    return NULL;
}

/* Bind AOT late partitions (sibling part*.wasm + manifest.json) so core
 * x: imports resolve to the exported functions in those modules. Same
 * store as the core, so they share the wasm-gc heap. */
static wasm_trap_t *aot_late_cb(void *env, wasmtime_caller_t *caller,
                                const wasmtime_val_t *args, size_t nargs,
                                wasmtime_val_t *results, size_t nresults) {
    return late_import(caller, (const char *)env, args, nargs, results, nresults);
}

static int instantiate_part(const char *path, wasmtime_instance_t *out) {
    FILE *f = fopen(path, "rb");
    if (!f) { fprintf(stderr, "LATE-AOT cannot open %s\n", path); return -1; }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *b = malloc((size_t)n);
    if (!b || fread(b, 1, (size_t)n, f) != (size_t)n) { fclose(f); free(b); return -1; }
    fclose(f);
    wasmtime_module_t *mod = NULL;
    wasmtime_error_t *err = wasmtime_module_new(g_engine, b, (size_t)n, &mod);
    free(b);
    if (err) {
        wasm_name_t msg;
        wasmtime_error_message(err, &msg);
        fprintf(stderr, "LATE-AOT compile %s: %.*s\n", path, (int)msg.size, msg.data);
        wasm_byte_vec_delete(&msg);
        wasmtime_error_delete(err);
        return -1;
    }
    wasmtime_linker_t *linker = wasmtime_linker_new(g_engine);
    wasm_importtype_vec_t imps;
    wasmtime_module_imports(mod, &imps);
    for (size_t i = 0; i < imps.size; i++) {
        const wasm_importtype_t *im = imps.data[i];
        const wasm_name_t *modn = wasm_importtype_module(im);
        const wasm_name_t *nm = wasm_importtype_name(im);
        if (modn->size == 1 && modn->data[0] == 'b') {
            wasmtime_extern_t item;
            if (!wasmtime_instance_export_get(g_cx, &g_base, (const char *)nm->data, nm->size, &item)) {
                fprintf(stderr, "LATE-AOT missing base export %.*s for %s\n",
                        (int)nm->size, nm->data, path);
                wasm_importtype_vec_delete(&imps);
                wasmtime_linker_delete(linker);
                return -1;
            }
            err = wasmtime_linker_define(linker, g_cx, modn->data, modn->size,
                                         nm->data, nm->size, &item);
            if (err) {
                wasmtime_error_delete(err);
                fprintf(stderr, "LATE-AOT define b.%.*s for %s\n", (int)nm->size, nm->data, path);
                wasm_importtype_vec_delete(&imps);
                wasmtime_linker_delete(linker);
                return -1;
            }
            continue;
        }
        if (modn->size == 4 && memcmp(modn->data, "late", 4) == 0) {
            const wasm_externtype_t *et = wasm_importtype_type(im);
            const wasm_functype_t *ft = wasm_externtype_as_functype_const(et);
            char *which = malloc(nm->size + 1);
            memcpy(which, nm->data, nm->size);
            which[nm->size] = 0;
            err = wasmtime_linker_define_func(linker, modn->data, modn->size,
                                              nm->data, nm->size, ft, aot_late_cb, which, free);
            if (err) {
                wasmtime_error_delete(err);
                fprintf(stderr, "LATE-AOT define late.%s for %s\n", which, path);
                wasm_importtype_vec_delete(&imps);
                wasmtime_linker_delete(linker);
                return -1;
            }
            continue;
        }
        fprintf(stderr, "LATE-AOT unknown import %.*s::%.*s in %s\n",
                (int)modn->size, modn->data, (int)nm->size, nm->data, path);
        wasm_importtype_vec_delete(&imps);
        wasmtime_linker_delete(linker);
        return -1;
    }
    wasm_importtype_vec_delete(&imps);
    wasm_trap_t *trap = NULL;
    err = wasmtime_linker_instantiate(linker, g_cx, mod, out, &trap);
    wasmtime_linker_delete(linker);
    if (err || trap) {
        if (err) {
            wasm_name_t msg;
            wasmtime_error_message(err, &msg);
            fprintf(stderr, "LATE-AOT instantiate %s: %.*s\n", path, (int)msg.size, msg.data);
            wasm_byte_vec_delete(&msg);
            wasmtime_error_delete(err);
        }
        if (trap) {
            wasm_name_t msg;
            wasm_trap_message(trap, &msg);
            fprintf(stderr, "LATE-AOT trap %s: %.*s\n", path, (int)msg.size, msg.data);
            wasm_byte_vec_delete(&msg);
            wasm_trap_delete(trap);
        }
        return -1;
    }
    return 0;
}

static char *json_str_after(const char *s, const char *key, const char **next) {
    const char *k = strstr(s, key);
    if (!k) return NULL;
    k += strlen(key);
    while (*k && *k != '"') k++;
    if (*k != '"') return NULL;
    k++;
    const char *e = strchr(k, '"');
    if (!e) return NULL;
    size_t n = (size_t)(e - k);
    char *out = malloc(n + 1);
    memcpy(out, k, n);
    out[n] = 0;
    if (next) *next = e + 1;
    return out;
}

static void aot_add(const char *xname, wasmtime_func_t fn) {
    if (nAOT == capAOT) {
        capAOT = capAOT ? capAOT * 2 : 128;
        AotFn *n = realloc(AOT, (size_t)capAOT * sizeof(AotFn));
        if (!n) abort();
        AOT = n;
    }
    AOT[nAOT].xname = strdup(xname);
    AOT[nAOT].fn = fn;
    nAOT++;
}

static void load_aot_parts(void) {
    if (!g_have_base || !g_engine || !g_cx || !g_wasm_path[0]) return;
    char dir[4096];
    snprintf(dir, sizeof dir, "%s", g_wasm_path);
    char *slash = strrchr(dir, '/');
    if (slash) *slash = 0;
    else snprintf(dir, sizeof dir, ".");
    char manpath[4200];
    snprintf(manpath, sizeof manpath, "%s/manifest.json", dir);
    FILE *mf = fopen(manpath, "rb");
    if (!mf) return;
    fseek(mf, 0, SEEK_END);
    long mn = ftell(mf);
    fseek(mf, 0, SEEK_SET);
    char *js = malloc((size_t)mn + 1);
    if (!js || fread(js, 1, (size_t)mn, mf) != (size_t)mn) { fclose(mf); free(js); return; }
    fclose(mf);
    js[mn] = 0;
    int modules = 0;
    const char *cursor = js;
    for (;;) {
        char *file = json_str_after(cursor, "\"file\"", &cursor);
        if (!file) break;
        const char *base = strrchr(file, '/');
        base = base ? base + 1 : file;
        char path[4200];
        snprintf(path, sizeof path, "%s/%s", dir, base);
        /* the next methods array for this part: stop at the next "part" or end */
        const char *next_part = strstr(cursor, "\"part\"");
        const char *region_end = next_part ? next_part : (js + mn);
        wasmtime_instance_t inst;
        if (instantiate_part(path, &inst) != 0) {
            free(file);
            continue;
        }
        modules++;
        const char *mc = cursor;
        for (;;) {
            const char *xn = strstr(mc, "\"xname\"");
            if (!xn || xn >= region_end) break;
            const char *after = NULL;
            char *xname = json_str_after(xn, "\"xname\"", &after);
            char *exp = json_str_after(xn, "\"export\"", NULL);
            /* export usually follows xname in the same object */
            if (!exp && after) exp = json_str_after(after, "\"export\"", NULL);
            if (xname && exp) {
                wasmtime_extern_t item;
                if (wasmtime_instance_export_get(g_cx, &inst, exp, strlen(exp), &item) &&
                    item.kind == WASMTIME_EXTERN_FUNC) {
                    aot_add(xname, item.of.func);
                } else {
                    fprintf(stderr, "LATE-AOT missing export %s for %s\n", exp, xname);
                }
            }
            free(xname);
            free(exp);
            mc = after ? after : xn + 7;
        }
        free(file);
        cursor = region_end;
    }
    free(js);
    fprintf(stderr, "LATE-AOT modules=%d imports-bound=%d\n", modules, nAOT);
}
