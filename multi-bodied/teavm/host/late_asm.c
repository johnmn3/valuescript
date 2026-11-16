/* Port of multi-bodied/teavm/late/host/late-host.mjs (readBase, contractOf, assemble). */
#include "late_asm.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { uint8_t *p; size_t n, cap; } Buf;

static void b_need(Buf *b, size_t more) {
    if (b->n + more <= b->cap) return;
    size_t cap = b->cap ? b->cap : 256;
    while (cap < b->n + more) cap *= 2;
    uint8_t *p = realloc(b->p, cap);
    if (!p) abort();
    b->p = p; b->cap = cap;
}
static void b_u8(Buf *b, uint8_t x) { b_need(b, 1); b->p[b->n++] = x; }
static void b_uleb(Buf *b, uint64_t n) {
    do {
        uint8_t byt = n & 0x7f;
        n >>= 7;
        if (n) byt |= 0x80;
        b_u8(b, byt);
    } while (n);
}
static void b_sleb(Buf *b, int32_t n) {
    for (;;) {
        uint8_t byt = n & 0x7f;
        n >>= 7; /* arithmetic, int32_t */
        if ((n == 0 && !(byt & 0x40)) || (n == -1 && (byt & 0x40))) {
            b_u8(b, byt);
            return;
        }
        b_u8(b, byt | 0x80);
    }
}
static void b_str(Buf *b, const char *s) {
    size_t n = strlen(s);
    b_uleb(b, n);
    b_need(b, n);
    memcpy(b->p + b->n, s, n);
    b->n += n;
}
static void b_bytes(Buf *b, const uint8_t *p, size_t n) {
    b_need(b, n);
    memcpy(b->p + b->n, p, n);
    b->n += n;
}
static void b_sec(Buf *out, uint8_t id, Buf *body) {
    b_u8(out, id);
    b_uleb(out, body->n);
    b_bytes(out, body->p, body->n);
}

/* ---- wasm reader ---- */
typedef struct {
    const uint8_t *d;
    size_t n, p;
} R;

static int r_ok(R *r) { return r->p <= r->n; }
static uint8_t r_u8(R *r) { return r->p < r->n ? r->d[r->p++] : 0; }
static uint32_t r_uleb(R *r) {
    uint32_t v = 0, s = 0, b;
    do {
        if (r->p >= r->n) return 0;
        b = r->d[r->p++];
        v |= (b & 0x7f) << s;
        s += 7;
    } while (b & 0x80);
    return v;
}
static int32_t r_sleb(R *r) {
    uint32_t v = 0, s = 0, b;
    do {
        if (r->p >= r->n) return 0;
        b = r->d[r->p++];
        v |= (b & 0x7f) << s;
        s += 7;
    } while (b & 0x80);
    if (s < 32 && (b & 0x40)) v |= (~0u << s);
    return (int32_t)v;
}
static int r_name(R *r, char *buf, size_t cap) {
    uint32_t n = r_uleb(r);
    if (r->p + n > r->n || n >= cap) return -1;
    memcpy(buf, r->d + r->p, n);
    buf[n] = 0;
    r->p += n;
    return (int)n;
}

/* valtype / storage / comptype / subtype — we keep a raw-ish tree. */
typedef struct { int is_ref; int32_t ht; uint8_t prim, refb; } VType;
typedef struct { VType t; uint8_t mut; } Field;
typedef struct {
    uint8_t k;          /* 0x60 func, 0x5f struct, 0x5e array */
    uint8_t sub, rec;   /* sub opcode 0x50/0x4f/0; unused rec here */
    uint32_t *sup;
    uint32_t nsup;
    VType *ps, *rs;
    uint32_t nps, nrs;
    Field *fs;
    uint32_t nfs;
    VType at; uint8_t amut; /* array */
} CType;

typedef struct {
    uint8_t sub;
    uint32_t *sup; uint32_t nsup;
    CType c;
} Member;

typedef struct {
    uint32_t first;
    int rec;
    Member *members;
    uint32_t nm;
} Group;

typedef struct {
    char *name;
    uint8_t kind;
    uint32_t idx;
} Export;

typedef struct {
    Group *groups; uint32_t ng;
    Member *types; uint32_t nt;       /* flattened, types[i] */
    uint32_t *type_group;             /* type idx -> group idx */
    uint32_t *func_types; uint32_t nft, nimported_funcs;
    uint32_t *tags; uint32_t ntags;
    Export *exports; uint32_t nexp;
} Base;

static void vtype_read(R *r, VType *v) {
    uint8_t b = r_u8(r);
    memset(v, 0, sizeof *v);
    if (b == 0x63 || b == 0x64) {
        v->is_ref = 1;
        v->refb = b;
        v->ht = r_sleb(r);
    } else {
        v->prim = b;
    }
}
static void storage_read(R *r, VType *v) {
    uint8_t b = r->p < r->n ? r->d[r->p] : 0;
    if (b == 0x78 || b == 0x77) {
        r->p++;
        memset(v, 0, sizeof *v);
        v->prim = b;
        return;
    }
    vtype_read(r, v);
}
static void comptype_read(R *r, CType *c) {
    memset(c, 0, sizeof *c);
    c->k = r_u8(r);
    if (c->k == 0x60) {
        c->nps = r_uleb(r);
        c->ps = calloc(c->nps ? c->nps : 1, sizeof(VType));
        for (uint32_t i = 0; i < c->nps; i++) vtype_read(r, &c->ps[i]);
        c->nrs = r_uleb(r);
        c->rs = calloc(c->nrs ? c->nrs : 1, sizeof(VType));
        for (uint32_t i = 0; i < c->nrs; i++) vtype_read(r, &c->rs[i]);
    } else if (c->k == 0x5f) {
        c->nfs = r_uleb(r);
        c->fs = calloc(c->nfs ? c->nfs : 1, sizeof(Field));
        for (uint32_t i = 0; i < c->nfs; i++) {
            storage_read(r, &c->fs[i].t);
            c->fs[i].mut = r_u8(r);
        }
    } else if (c->k == 0x5e) {
        storage_read(r, &c->at);
        c->amut = r_u8(r);
    } else {
        fprintf(stderr, "late-asm: comptype 0x%x\n", c->k);
    }
}
static void subtype_read(R *r, Member *m) {
    memset(m, 0, sizeof *m);
    uint8_t b = r->p < r->n ? r->d[r->p] : 0;
    if (b == 0x50 || b == 0x4f) {
        r->p++;
        m->sub = b;
        m->nsup = r_uleb(r);
        m->sup = calloc(m->nsup ? m->nsup : 1, sizeof(uint32_t));
        for (uint32_t i = 0; i < m->nsup; i++) m->sup[i] = r_uleb(r);
        comptype_read(r, &m->c);
        m->c.sub = b;
        m->c.nsup = m->nsup;
        m->c.sup = m->sup;
    } else {
        m->sub = 0;
        comptype_read(r, &m->c);
    }
}

static int read_base(const uint8_t *d, size_t n, Base *out) {
    memset(out, 0, sizeof *out);
    if (n < 8 || memcmp(d, "\0asm", 4) != 0) return -1;
    R r = { d, n, 8 };
    while (r.p < r.n) {
        uint8_t id = r_u8(&r);
        uint32_t sz = r_uleb(&r);
        size_t end = r.p + sz;
        if (end > r.n) return -1;
        if (id == 1) {
            uint32_t ng = r_uleb(&r);
            uint32_t idx = 0;
            out->groups = calloc(ng ? ng : 1, sizeof(Group));
            out->ng = ng;
            /* first pass we'll grow types */
            for (uint32_t g = 0; g < ng; g++) {
                Group *grp = &out->groups[g];
                grp->first = idx;
                if (r.p < r.n && r.d[r.p] == 0x4e) {
                    r.p++;
                    grp->rec = 1;
                    grp->nm = r_uleb(&r);
                } else {
                    grp->rec = 0;
                    grp->nm = 1;
                }
                grp->members = calloc(grp->nm, sizeof(Member));
                for (uint32_t m = 0; m < grp->nm; m++) subtype_read(&r, &grp->members[m]);
                idx += grp->nm;
            }
            out->nt = idx;
            out->types = calloc(idx ? idx : 1, sizeof(Member));
            out->type_group = calloc(idx ? idx : 1, sizeof(uint32_t));
            uint32_t t = 0;
            for (uint32_t g = 0; g < ng; g++) {
                for (uint32_t m = 0; m < out->groups[g].nm; m++, t++) {
                    out->types[t] = out->groups[g].members[m];
                    out->type_group[t] = g;
                }
            }
        } else if (id == 2) {
            uint32_t ni = r_uleb(&r);
            char m[256], nm[256];
            for (uint32_t i = 0; i < ni; i++) {
                if (r_name(&r, m, sizeof m) < 0 || r_name(&r, nm, sizeof nm) < 0) return -1;
                uint8_t kind = r_u8(&r);
                if (kind == 0) {
                    uint32_t t = r_uleb(&r);
                    out->func_types = realloc(out->func_types, (out->nft + 1) * sizeof(uint32_t));
                    out->func_types[out->nft++] = t;
                    out->nimported_funcs++;
                } else if (kind == 1) {
                    /* memtype: skip valtype-less limits */
                    /* actually memory: no valtype, just limits */
                    /* wait, kind 1 is table in wasm 1.0? 0 func 1 table 2 mem 3 global 4 tag */
                    VType dummy;
                    vtype_read(&r, &dummy);
                    uint8_t f = r_u8(&r);
                    r_uleb(&r);
                    if (f & 1) r_uleb(&r);
                } else if (kind == 2) {
                    uint8_t f = r_u8(&r);
                    r_uleb(&r);
                    if (f & 1) r_uleb(&r);
                } else if (kind == 3) {
                    VType dummy;
                    vtype_read(&r, &dummy);
                    r_u8(&r);
                } else if (kind == 4) {
                    r_u8(&r); /* attrib */
                    uint32_t t = r_uleb(&r);
                    out->tags = realloc(out->tags, (out->ntags + 1) * sizeof(uint32_t));
                    out->tags[out->ntags++] = t;
                }
            }
        } else if (id == 3) {
            uint32_t nf = r_uleb(&r);
            for (uint32_t i = 0; i < nf; i++) {
                uint32_t t = r_uleb(&r);
                out->func_types = realloc(out->func_types, (out->nft + 1) * sizeof(uint32_t));
                out->func_types[out->nft++] = t;
            }
        } else if (id == 13) {
            uint32_t nt = r_uleb(&r);
            for (uint32_t i = 0; i < nt; i++) {
                r_u8(&r);
                uint32_t t = r_uleb(&r);
                out->tags = realloc(out->tags, (out->ntags + 1) * sizeof(uint32_t));
                out->tags[out->ntags++] = t;
            }
        } else if (id == 7) {
            uint32_t ne = r_uleb(&r);
            out->exports = calloc(ne ? ne : 1, sizeof(Export));
            out->nexp = ne;
            char nm[256];
            for (uint32_t i = 0; i < ne; i++) {
                if (r_name(&r, nm, sizeof nm) < 0) return -1;
                out->exports[i].name = strdup(nm);
                out->exports[i].kind = r_u8(&r);
                out->exports[i].idx = r_uleb(&r);
            }
        }
        r.p = end;
    }
    return 0;
}

static int fn_type(Base *b, const char *nm, uint32_t *out) {
    for (uint32_t i = 0; i < b->nexp; i++) {
        if (b->exports[i].kind == 0 && strcmp(b->exports[i].name, nm) == 0) {
            uint32_t idx = b->exports[i].idx;
            if (idx >= b->nft) return -1;
            *out = b->func_types[idx];
            return 0;
        }
    }
    return -1;
}

static void enc_v(Buf *a, VType *v, uint32_t (*Rmap)(uint32_t, void *), void *ctx) {
    if (v->is_ref) {
        b_u8(a, v->refb);
        b_sleb(a, v->ht < 0 ? v->ht : (int32_t)Rmap((uint32_t)v->ht, ctx));
    } else {
        b_u8(a, v->prim);
    }
}
static void enc_sub(Buf *a, Member *m, uint32_t (*Rmap)(uint32_t, void *), void *ctx) {
    if (m->sub) {
        b_u8(a, m->sub);
        b_uleb(a, m->nsup);
        for (uint32_t i = 0; i < m->nsup; i++) b_uleb(a, Rmap(m->sup[i], ctx));
    }
    CType *c = &m->c;
    b_u8(a, c->k);
    if (c->k == 0x60) {
        b_uleb(a, c->nps);
        for (uint32_t i = 0; i < c->nps; i++) enc_v(a, &c->ps[i], Rmap, ctx);
        b_uleb(a, c->nrs);
        for (uint32_t i = 0; i < c->nrs; i++) enc_v(a, &c->rs[i], Rmap, ctx);
    } else if (c->k == 0x5f) {
        b_uleb(a, c->nfs);
        for (uint32_t i = 0; i < c->nfs; i++) {
            enc_v(a, &c->fs[i].t, Rmap, ctx);
            b_u8(a, c->fs[i].mut);
        }
    } else {
        enc_v(a, &c->at, Rmap, ctx);
        b_u8(a, c->amut);
    }
}

typedef struct {
    Base *b;
    uint8_t *want; /* per group */
    int *remap;    /* type idx -> remapped, -1 if missing */
    uint32_t ntypes;
} NeedCtx;

static void need_type(NeedCtx *c, int32_t ti);

static void need_v(NeedCtx *c, VType *v) {
    if (v->is_ref) need_type(c, v->ht);
}
static void need_type(NeedCtx *c, int32_t ti) {
    if (ti < 0) return;
    uint32_t t = (uint32_t)ti;
    if (t >= c->b->nt) return;
    uint32_t g = c->b->type_group[t];
    if (c->want[g]) return;
    c->want[g] = 1;
    Group *grp = &c->b->groups[g];
    for (uint32_t m = 0; m < grp->nm; m++) {
        Member *mb = &grp->members[m];
        for (uint32_t s = 0; s < mb->nsup; s++) need_type(c, (int32_t)mb->sup[s]);
        CType *ct = &mb->c;
        if (ct->k == 0x60) {
            for (uint32_t i = 0; i < ct->nps; i++) need_v(c, &ct->ps[i]);
            for (uint32_t i = 0; i < ct->nrs; i++) need_v(c, &ct->rs[i]);
        } else if (ct->k == 0x5f) {
            for (uint32_t i = 0; i < ct->nfs; i++) need_v(c, &ct->fs[i].t);
        } else {
            need_v(c, &ct->at);
        }
    }
}

static uint32_t remap_fn(uint32_t ti, void *ctx) {
    NeedCtx *c = ctx;
    if (ti >= c->b->nt || c->remap[ti] < 0) {
        fprintf(stderr, "late-asm: type %u outside the closure\n", ti);
        return 0;
    }
    return (uint32_t)c->remap[ti];
}

int late_contract_from_wasm(const uint8_t *bytes, size_t n, LateContract *out) {
    memset(out, 0, sizeof *out);
    Base b;
    if (read_base(bytes, n, &b) != 0) {
        fprintf(stderr, "late-asm: failed to parse base wasm\n");
        return -1;
    }
    uint32_t lr_gf;
    if (fn_type(&b, "lr_gf", &lr_gf) != 0) {
        fprintf(stderr, "late-asm: base export missing lr_gf\n");
        return -1;
    }
    /* objT = types[fnType('lr_gf')].c.ps[0].ht */
    if (lr_gf >= b.nt || b.types[lr_gf].c.nps < 1 || !b.types[lr_gf].c.ps[0].is_ref) {
        fprintf(stderr, "late-asm: lr_gf type shape unexpected\n");
        return -1;
    }
    int32_t objT = b.types[lr_gf].c.ps[0].ht;
    int tagE = -1;
    for (uint32_t i = 0; i < b.nexp; i++) {
        if (strcmp(b.exports[i].name, "teavm.javaException") == 0) {
            tagE = (int)b.exports[i].idx;
            break;
        }
    }
    if (tagE < 0 || (uint32_t)tagE >= b.ntags) {
        fprintf(stderr, "late-asm: base exports no teavm.javaException tag\n");
        return -1;
    }
    uint32_t tagT = b.tags[tagE];
    if (tagT >= b.nt || b.types[tagT].c.nps < 1 || !b.types[tagT].c.ps[0].is_ref) {
        fprintf(stderr, "late-asm: exception tag type unexpected\n");
        return -1;
    }
    int32_t thrT = b.types[tagT].c.ps[0].ht;

    NeedCtx nc;
    memset(&nc, 0, sizeof nc);
    nc.b = &b;
    nc.want = calloc(b.ng ? b.ng : 1, 1);
    need_type(&nc, objT);
    need_type(&nc, thrT);
    need_type(&nc, (int32_t)tagT);

    /* collect bridge types */
    typedef struct { char *nm; uint32_t t; } Br;
    Br *brs = NULL;
    uint32_t nbr = 0;
    for (uint32_t i = 0; i < b.nexp; i++) {
        Export *e = &b.exports[i];
        if (e->kind != 0) continue;
        if (strncmp(e->name, "lb", 2) != 0 && strncmp(e->name, "lr_", 3) != 0) continue;
        if (e->idx >= b.nft) continue;
        uint32_t t = b.func_types[e->idx];
        need_type(&nc, (int32_t)t);
        brs = realloc(brs, (nbr + 1) * sizeof(Br));
        brs[nbr].nm = strdup(e->name);
        brs[nbr].t = t;
        nbr++;
    }

    /* groups in ascending index */
    uint32_t nsel = 0;
    for (uint32_t g = 0; g < b.ng; g++) if (nc.want[g]) nsel++;
    uint32_t *groups = calloc(nsel ? nsel : 1, sizeof(uint32_t));
    uint32_t k = 0;
    for (uint32_t g = 0; g < b.ng; g++) if (nc.want[g]) groups[k++] = g;

    nc.remap = malloc(b.nt * sizeof(int));
    for (uint32_t i = 0; i < b.nt; i++) nc.remap[i] = -1;
    uint32_t nremap = 0;
    for (uint32_t gi = 0; gi < nsel; gi++) {
        Group *grp = &b.groups[groups[gi]];
        for (uint32_t m = 0; m < grp->nm; m++) nc.remap[grp->first + m] = (int)nremap++;
    }
    nc.ntypes = nremap;

    Buf payload = {0};
    for (uint32_t gi = 0; gi < nsel; gi++) {
        Group *grp = &b.groups[groups[gi]];
        if (grp->rec) {
            b_u8(&payload, 0x4e);
            b_uleb(&payload, grp->nm);
        }
        for (uint32_t m = 0; m < grp->nm; m++) enc_sub(&payload, &grp->members[m], remap_fn, &nc);
    }

    if (nc.remap[(uint32_t)objT] < 0 || nc.remap[(uint32_t)thrT] < 0 || nc.remap[tagT] < 0) {
        fprintf(stderr, "late-asm: obj/thr/tag outside closure\n");
        return -1;
    }
    out->n_groups = nsel;
    out->n_types = nremap;
    out->obj_idx = (uint32_t)nc.remap[(uint32_t)objT];
    out->thr_idx = (uint32_t)nc.remap[(uint32_t)thrT];
    out->tag_type = (uint32_t)nc.remap[tagT];
    out->payload = payload.p;
    out->payload_len = payload.n;
    out->n_imp = nbr;
    out->imp_names = calloc(nbr ? nbr : 1, sizeof(char *));
    out->imp_types = calloc(nbr ? nbr : 1, sizeof(uint32_t));
    for (uint32_t i = 0; i < nbr; i++) {
        out->imp_names[i] = brs[i].nm;
        out->imp_types[i] = (uint32_t)nc.remap[brs[i].t];
    }
    free(brs);
    free(groups);
    free(nc.want);
    free(nc.remap);
    /* Base memory is leaked on purpose for a one-shot tool; host process is long-lived
       but we only build the contract once. Export names stay in out->imp_names. */
    return 0;
}

void late_contract_free(LateContract *c) {
    if (!c) return;
    free(c->payload);
    for (uint32_t i = 0; i < c->n_imp; i++) free(c->imp_names[i]);
    free(c->imp_names);
    free(c->imp_types);
    memset(c, 0, sizeof *c);
}

static int imp_type(const LateContract *c, const char *nm, uint32_t *t) {
    for (uint32_t i = 0; i < c->n_imp; i++)
        if (strcmp(c->imp_names[i], nm) == 0) { *t = c->imp_types[i]; return 0; }
    return -1;
}

int late_assemble(const uint8_t *u8, size_t n, const LateContract *c,
                  uint8_t **out_mod, size_t *out_len, int *nfuncs) {
    R r = { u8, n, 0 };
    uint32_t nimp = r_uleb(&r);
    char **imports = calloc(nimp ? nimp : 1, sizeof(char *));
    for (uint32_t i = 0; i < nimp; i++) {
        char tmp[256];
        if (r_name(&r, tmp, sizeof tmp) < 0) return -1;
        imports[i] = strdup(tmp);
    }
    uint32_t nglob = r_uleb(&r);
    uint8_t *globals = malloc(nglob ? nglob : 1);
    for (uint32_t i = 0; i < nglob; i++) globals[i] = r_u8(&r);
    uint32_t nf = r_uleb(&r);
    typedef struct { char *sig; const uint8_t *body; uint32_t len; } Fn;
    Fn *funcs = calloc(nf ? nf : 1, sizeof(Fn));
    for (uint32_t i = 0; i < nf; i++) {
        char tmp[256];
        if (r_name(&r, tmp, sizeof tmp) < 0) return -1;
        funcs[i].sig = strdup(tmp);
        funcs[i].len = r_uleb(&r);
        if (r.p + funcs[i].len > r.n) return -1;
        funcs[i].body = r.d + r.p;
        r.p += funcs[i].len;
    }

    /* own types: sig strings -> index */
    char **own = NULL;
    uint32_t nown = 0;
    int own_get(const char *sig) {
        for (uint32_t i = 0; i < nown; i++) if (strcmp(own[i], sig) == 0) return (int)(c->n_types + i);
        own = realloc(own, (nown + 1) * sizeof(char *));
        own[nown] = strdup(sig);
        int idx = (int)(c->n_types + nown);
        nown++;
        return idx;
    }
    for (uint32_t i = 0; i < nf; i++) own_get(funcs[i].sig);
    for (uint32_t i = 0; i < nimp; i++) {
        if (strncmp(imports[i], "late:", 5) == 0) {
            const char *q = strchr(imports[i] + 5, ':');
            if (q) own_get(q + 1);
        }
    }

    Buf ts = {0};
    b_uleb(&ts, c->n_groups + nown);
    b_bytes(&ts, c->payload, c->payload_len);
    for (uint32_t i = 0; i < nown; i++) {
        const char *sig = own[i];
        const char *gt = strchr(sig, '>');
        if (!gt) continue;
        uint32_t nps = (uint32_t)(gt - sig);
        uint32_t nrs = (uint32_t)strlen(gt + 1);
        b_u8(&ts, 0x60);
        b_uleb(&ts, nps);
        for (uint32_t k = 0; k < nps; k++) {
            char ch = sig[k];
            if (ch == 'O') { b_u8(&ts, 0x63); b_sleb(&ts, (int32_t)c->obj_idx); }
            else if (ch == 'I') b_u8(&ts, 0x7f);
            else if (ch == 'J') b_u8(&ts, 0x7e);
            else if (ch == 'F') b_u8(&ts, 0x7d);
            else if (ch == 'D') b_u8(&ts, 0x7c);
            else b_u8(&ts, 0x7f);
        }
        b_uleb(&ts, nrs);
        for (uint32_t k = 0; k < nrs; k++) {
            char ch = gt[1 + k];
            if (ch == 'O') { b_u8(&ts, 0x63); b_sleb(&ts, (int32_t)c->obj_idx); }
            else if (ch == 'I') b_u8(&ts, 0x7f);
            else if (ch == 'J') b_u8(&ts, 0x7e);
            else if (ch == 'F') b_u8(&ts, 0x7d);
            else if (ch == 'D') b_u8(&ts, 0x7c);
            else b_u8(&ts, 0x7f);
        }
    }

    Buf m = {0};
    uint8_t magic[] = {0, 0x61, 0x73, 0x6d, 1, 0, 0, 0};
    b_bytes(&m, magic, 8);
    b_sec(&m, 1, &ts);

    Buf ib = {0};
    b_uleb(&ib, nimp + 1);
    for (uint32_t i = 0; i < nimp; i++) {
        if (strncmp(imports[i], "late:", 5) == 0) {
            const char *q = strchr(imports[i] + 5, ':');
            char field[128];
            size_t fl = q ? (size_t)(q - (imports[i] + 5)) : 0;
            if (fl >= sizeof field) fl = sizeof field - 1;
            memcpy(field, imports[i] + 5, fl);
            field[fl] = 0;
            b_str(&ib, "late");
            b_str(&ib, field);
            b_u8(&ib, 0);
            b_uleb(&ib, (uint32_t)own_get(q ? q + 1 : ""));
            continue;
        }
        uint32_t t;
        if (imp_type(c, imports[i], &t) != 0) {
            fprintf(stderr, "late-asm: base has no export %s\n", imports[i]);
            return -1;
        }
        b_str(&ib, "b");
        b_str(&ib, imports[i]);
        b_u8(&ib, 0);
        b_uleb(&ib, t);
    }
    b_str(&ib, "b");
    b_str(&ib, "teavm.javaException");
    b_u8(&ib, 4);
    b_u8(&ib, 0);
    b_uleb(&ib, c->tag_type);
    b_sec(&m, 2, &ib);

    Buf fb = {0};
    b_uleb(&fb, nf);
    for (uint32_t i = 0; i < nf; i++) b_uleb(&fb, (uint32_t)own_get(funcs[i].sig));
    b_sec(&m, 3, &fb);

    if (nglob) {
        Buf gb = {0};
        b_uleb(&gb, nglob);
        for (uint32_t i = 0; i < nglob; i++) {
            uint8_t k = globals[i];
            if (k == 0) {
                b_u8(&gb, 0x63); b_sleb(&gb, (int32_t)c->obj_idx);
                b_u8(&gb, 1); b_u8(&gb, 0xd0); b_sleb(&gb, (int32_t)c->obj_idx);
            } else if (k == 1) { b_u8(&gb, 0x7f); b_u8(&gb, 1); b_u8(&gb, 0x41); b_u8(&gb, 0); }
            else if (k == 2) { b_u8(&gb, 0x7e); b_u8(&gb, 1); b_u8(&gb, 0x42); b_u8(&gb, 0); }
            else if (k == 3) { b_u8(&gb, 0x7d); b_u8(&gb, 1); b_u8(&gb, 0x43); b_u8(&gb, 0); b_u8(&gb, 0); b_u8(&gb, 0); b_u8(&gb, 0); }
            else { b_u8(&gb, 0x7c); b_u8(&gb, 1); b_u8(&gb, 0x44);
                   for (int z = 0; z < 8; z++) b_u8(&gb, 0); }
            b_u8(&gb, 0x0b);
        }
        b_sec(&m, 6, &gb);
        free(gb.p);
    }

    Buf eb = {0};
    b_uleb(&eb, nf);
    for (uint32_t i = 0; i < nf; i++) {
        char fnm[32];
        snprintf(fnm, sizeof fnm, "f%u", i);
        b_str(&eb, fnm);
        b_u8(&eb, 0);
        b_uleb(&eb, nimp + i);
    }
    b_sec(&m, 7, &eb);

    Buf cb = {0};
    b_uleb(&cb, nf);
    for (uint32_t i = 0; i < nf; i++) {
        b_uleb(&cb, funcs[i].len);
        b_bytes(&cb, funcs[i].body, funcs[i].len);
    }
    b_sec(&m, 10, &cb);

    *out_mod = m.p;
    *out_len = m.n;
    *nfuncs = (int)nf;

    for (uint32_t i = 0; i < nimp; i++) free(imports[i]);
    free(imports);
    free(globals);
    for (uint32_t i = 0; i < nf; i++) free(funcs[i].sig);
    free(funcs);
    for (uint32_t i = 0; i < nown; i++) free(own[i]);
    free(own);
    free(ts.p); free(ib.p); free(fb.p); free(eb.p); free(cb.p);
    return 0;
}

#ifdef LATE_CONTRACT_MAIN
int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: late_contract <base.wasm>\n"); return 2; }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 1; }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *b = malloc((size_t)n);
    if (fread(b, 1, (size_t)n, f) != (size_t)n) { fclose(f); return 1; }
    fclose(f);
    LateContract c;
    if (late_contract_from_wasm(b, (size_t)n, &c) != 0) return 1;
    printf("objIdx=%u thrIdx=%u types=%u groups=%u payload=%zu bridges=%u\n",
           c.obj_idx, c.thr_idx, c.n_types, c.n_groups, c.payload_len, c.n_imp);
    late_contract_free(&c);
    free(b);
    return 0;
}
#endif
