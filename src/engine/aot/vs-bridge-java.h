/* vs-bridge-java.h — the vs.host bridge's `java` family on the native host (vs-bridge.h): the TeaVM sister's seat,
 * loaded and called INSIDE this process. John, 2026-12-18: "Teavm was not supposed to be a seperate process outside of
 * VS." · "The teavm process is supposed to be embedded in the vs process." Two verbs:
 *
 *   [rid "java" "open" path]  loads the seat module at path (a .wasm): true. A second open of the same path is true;
 *                             of another path, an error (one seat a process).
 *   [rid "java" "call" line]  one request line of the seat's protocol (src/engine/sister-c/seat/SisterSeat.java:
 *                             N / S / G / M / R, tab-separated): the seat's answer line, a string. With no open
 *                             before it, VS_SISTER in this process's environment names the seat.
 *
 * THE SEAT is a module as any other this loader runs: built to native code by the runtime compile (vs-module.h's
 * vsm_build: `vs-aot --build`, cached by its content, so a seat is compiled once), opened, and instantiated beside the
 * program with its own memory, its imports bound as the loader binds any module's (WASI). Its `_start` brings Java's
 * runtime up and returns; a call is then three calls of its exports — vs_seat_alloc(n): where the request's n bytes
 * go; vs_seat_answer(n): serve them, the answer's byte count; vs_seat_out(): where those bytes are. The bytes are
 * copied between this function's frame and the seat's memory; the program never sees the seat's memory and the seat
 * never sees the program's.
 *
 * A trap or an exit inside the seat is contained (vsm_contained: the thread's exit frame is replaced for the call) and
 * answers as the op's error; the program goes on. While the seat runs, this thread's bridge is muted (BRIDGE_MUTE):
 * the seat's own fd 1 is the process's stdout and its fd 0 the real stdin, so a byte it prints is never read as a
 * frame of the program's and it takes none of the program's answers. Labeled distance: a served class's own use of
 * the bridge (java.net's sockets in the sister's classlib are bridge frames) is therefore not served in this seat.
 *
 * Why here (CLAUDE.md, host capabilities): running Java classes the program did not compile is a genuine host
 * capability, served by the native embedder as it serves the program's database (vs-bridge-sql.h): in its own
 * process, an op of the bridge. MEASURED before (2026-12-18, this tree): vs.cohost.sister started the seat with
 * [proc spawn] (`vs-aot --host <seat>`), read `SEAT <port>` from its stdout and spoke to it over [net connect
 * 127.0.0.1 port] — a second process and a loopback socket.
 */

static struct { module *m; vs_inst *I; int st; char *path; char why[500]; } SEAT;   /* st 0 unopened, 1 open, -1 failed */

/* a function export of the seat with the signature `want` ("i:i", ":i", ":"), as a ref; 0 and why when it has none */
static const vs_ref *seat_export(const char *name, const char *want, char *why, size_t cap) {
  const vsmod_export *ex = export_find(SEAT.m, name);
  if (!ex || ex->kind != VSMOD_FUNC) {
    snprintf(why, cap, "java: the seat exports no function %s (%s is not a seat built for the in-process route)", name, SEAT.path);
    return 0;
  }
  uint64_t code = SEAT.m->d->fsigs[ex->index];
  char sig[24];
  int n = 0;
  if (!(code >> 63))
    for (int sh = 60; sh >= 0; sh -= 3) {   /* the signature's letters after its leading 1 (vs-module.h vsm_call) */
      if (n == 0 && ((code >> sh) & 7) != 1) continue;
      if (n == 0) { n = 1; continue; }
      sig[n - 1] = "?ilfdr:"[(code >> sh) & 7];
      n++;
    }
  sig[n ? n - 1 : 0] = 0;
  if (strcmp(sig, want)) {
    snprintf(why, cap, "java: the seat's %s has the signature %s, not %s", name, sig, want);
    return 0;
  }
  return func_ref(SEAT.m, SEAT.I, ex->index);
}

typedef struct { const vs_ref *r; int np; int64_t a0, res; } seat_call_args;
static void seat_call_fn(void *p) {
  seat_call_args *c = p;
  /* an i32 parameter is read from the low half of its register and an i32 result written to it (vs-module.h) */
  c->res = c->np ? ((int64_t (*)(vs_inst *, int64_t)) c->r->fn)(c->r->inst, c->a0)
                 : ((int64_t (*)(vs_inst *)) c->r->fn)(c->r->inst);
}

/* one contained call of a seat export, the bridge muted for it: 1 and *res, or 0 and why */
static int seat_run(vs_inst *caller, const char *name, const char *want, int64_t a0, uint32_t *res, char *why, size_t cap) {
  const vs_ref *r = seat_export(name, want, why, cap);
  if (!r) return 0;
  seat_call_args c = {r, want[0] != ':', a0, 0};
  int code = 0, mute = BRIDGE_MUTE;
  BRIDGE_MUTE = 1;
  int how = vsm_contained(caller, seat_call_fn, &c, &code);
  BRIDGE_MUTE = mute;
  if (how == 1) { snprintf(why, cap, "java: the seat trapped in %s (its message is on stderr)", name); return 0; }
  if (how == 2 && !(code == 0 && !strcmp(name, "_start"))) {
    snprintf(why, cap, "java: the seat exited with status %d in %s", code, name);
    return 0;
  }
  if (res) *res = (uint32_t) c.res;
  return 1;
}

static int seat_open(vs_inst *caller, const char *path) {
  if (SEAT.st > 0) {
    if (path && strcmp(path, SEAT.path)) {
      snprintf(SEAT.why, sizeof SEAT.why, "java open: this process's seat is %s (one seat a process); asked for %s", SEAT.path, path);
      return 0;
    }
    return 1;
  }
  if (SEAT.st < 0 && (!path || (SEAT.path && !strcmp(path, SEAT.path)))) return 0;   /* the same seat failed: its reason stands */
  if (!path || !*path) path = getenv("VS_SISTER");
  if (!path || !*path) {
    snprintf(SEAT.why, sizeof SEAT.why, "java: no seat: no [java open path] and VS_SISTER names none");
    return 0;
  }
  free(SEAT.path);
  SEAT.path = strdup(path);
  SEAT.st = -1;
  char so[PATH_MAX];
  if (!vsm_build(path, so, sizeof so)) { snprintf(SEAT.why, sizeof SEAT.why, "java: the seat %s could not be built to native code", path); return 0; }
  module *m = module_open(strdup(so));
  if (!m) { snprintf(SEAT.why, sizeof SEAT.why, "java: the seat's object %s would not open", so); return 0; }
  vs_inst *J = instantiate(m, caller->thr);
  if (!J) { snprintf(SEAT.why, sizeof SEAT.why, "java: an import of the seat %s has no binding", path); return 0; }
  vsm_init_args a = {m, J};
  int code = 0, mute = BRIDGE_MUTE;
  BRIDGE_MUTE = 1;
  int how = vsm_contained(caller, vsm_init, &a, &code);
  BRIDGE_MUTE = mute;
  if (how != 0) { snprintf(SEAT.why, sizeof SEAT.why, "java: the seat %s trapped or exited in its init", path); return 0; }
  SEAT.m = m;
  SEAT.I = J;
  if (!seat_run(caller, "_start", ":", 0, 0, SEAT.why, sizeof SEAT.why)) return 0;   /* Java's runtime up; main returns */
  SEAT.st = 1;
  return 1;
}

static void serve_java(jv *rid, const char *verb, jv *args, size_t nargs) {
  char why[600];
  vs_inst *caller = BRIDGE_I;
  if (!caller) { answer_error(rid, "java: no calling instance (the bridge serves this family on the program's own thread)"); return; }
  if (!strcmp(verb, "open")) {
    if (nargs < 1 || args[0].t != J_STR) { answer_error(rid, "java open: the seat's path is not a string"); return; }
    if (!seat_open(caller, args[0].s)) { answer_error(rid, SEAT.why); return; }
    answer_value(rid, "true");
    return;
  }
  if (strcmp(verb, "call")) {
    snprintf(why, sizeof why, "java: no verb %s (open, call)", verb);
    answer_error(rid, why);
    return;
  }
  if (nargs < 1 || args[0].t != J_STR) { answer_error(rid, "java call: the request line is not a string"); return; }
  if (!seat_open(caller, 0)) { answer_error(rid, SEAT.why); return; }
  size_t n = args[0].len;
  uint32_t at = 0, on = 0, op = 0;
  if (n > 0x3fffffff) { answer_error(rid, "java call: the request line is too long"); return; }
  if (!seat_run(caller, "vs_seat_alloc", "i:i", (int64_t) n, &at, why, sizeof why)) { answer_error(rid, why); return; }
  if (!at || !span(SEAT.I, at, n)) { answer_error(rid, "java call: the seat gave no room for the request"); return; }
  memcpy(SEAT.I->mem + at, args[0].s, n);
  if (!seat_run(caller, "vs_seat_answer", "i:i", (int64_t) n, &on, why, sizeof why)) { answer_error(rid, why); return; }
  if (!seat_run(caller, "vs_seat_out", ":i", 0, &op, why, sizeof why)) { answer_error(rid, why); return; }
  if (!op || !span(SEAT.I, op, on)) { answer_error(rid, "java call: the seat's answer is outside its memory"); return; }
  sbuf out = {0};
  sb_jstr(&out, (const char *) SEAT.I->mem + op, on);
  sb_c(&out, 0);
  answer_value(rid, out.p);
  free(out.p);
}
