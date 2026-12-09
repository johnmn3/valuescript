/*
 * vs-term.h — the native terminal host (the host side of vs/term/ARCHITECTURE.md's byte-pump contract) and THE TRAP
 * REPORT, included by vs-load.c. It replaces the Python host vs/term/hosts/wasmtime/vs-term: the same contract, served
 * inside the loader instead of around a wasmtime child. Off unless the loader is started with --term (the terminal) or
 * --names (the report).
 *
 * --term, when stdin AND stdout are terminals and --plain is absent:
 *   * puts the terminal in raw INPUT mode — no echo, no line discipline, no signal keys, no flow control, 8-bit (libuv's
 *     UV_TTY_MODE_RAW, what Node's setRawMode and the Python host set) — and keeps output post-processing (ONLCR);
 *   * announces it to the guest: VS_TERM=raw, COLUMNS and LINES (the size now), unless an --env named them;
 *   * pumps the terminal's bytes to the guest's fd 0 unchanged (C-c arrives as the byte 0x03): fd 0 is a pipe's read end,
 *     a pump thread writes the terminal's bytes into its other end, as the Python host wrote a child's stdin pipe;
 *   * delivers events IN-BAND on that stream: a resize (SIGWINCH) as ESC [ 8 ; rows ; cols t, a SIGINT or SIGQUIT sent
 *     to this process as 0x03 — each only at a key boundary (never inside an escape sequence or a bracketed paste the
 *     terminal is sending; a lone ESC releases it after 100 ms, a paste never);
 *   * restores the terminal on every exit — the guest's, a trap, a signal (SIGTERM, SIGHUP: exit 128 + n); SIGTSTP
 *     suspends with the terminal restored, and SIGCONT re-arms raw mode and reports the size again.
 *   Anywhere else (a pipe or a file on stdin or stdout, or --plain) the guest's stdio are left as they are.
 *   With --host as well (a program that also runs others: the REPL's host, src/repl/host.vs), fd 0 stays the bridge's and
 *   the terminal's bytes — the in-band events among them — arrive as events of family tty on it, one line each,
 *   {"t":"tty","data":"<base64>"}, then {"t":"tty","eof":true} when the terminal hangs up; VS_HOST_OPS gains tty.
 *   SIGTERM and SIGHUP also kill the programs the proc family started.
 *   The signals are blocked in every thread but the pump's, which takes them only inside its pselect: no guest call is
 *   ever interrupted, and a signal arriving while the pump works waits for its next wait.
 *
 * --names <file>: THE TRAP REPORT. A trap (vs_trap, or a fault on a memory's window or the guest's stack) prints, in
 * place of the loader's one line, the trap's reason in wasmtime's words, the guest's last three non-blank lines on
 * stderr (only on a terminal, where the guest wrote them to its alternate screen, which the host leaves first:
 * ESC[?1049l, colors reset, the cursor shown, bracketed paste off) and the backtrace, innermost first: each native
 * frame inside the module's object mapped to its Wasm function (the nearest function entry at or below the return
 * address, from the descriptor's function table) and named through the file (`<funcidx>\t<name>` lines; an index's last
 * line names it). The address column is the frame's offset in the module's native object (wasmtime printed the Wasm
 * code offset); a function the C compiler inlined into its caller has no frame of its own. No such file: the loader's
 * own line, as the Python host relayed wasmtime's text unchanged. The exit code is 134 either way.
 *
 * POSIX (termios, pselect). A wrapper decides nothing: every byte the guest reads is the terminal's or an event the
 * contract names, every byte it writes reaches the terminal as written.
 */
#include <termios.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <execinfo.h>

static int TERM_ON, TERM_PLAIN;     /* --term, --plain; NAMES (--names) is declared at vs-load.c's top */
static int TERM_RAW;               /* raw mode taken: stdin and stdout are terminals, --term, not --plain */
static volatile sig_atomic_t TERM_ARMED;   /* the raw attributes are in force */
static struct termios TERM_SAVED;
static int TERM_PIPE_W = -1;        /* the pump's end of the guest's fd 0 */

static void write_full(int fd, const void *p, size_t n) {
  const char *c = p;
  while (n) {
    ssize_t w = write(fd, c, n);
    if (w < 0 && errno == EINTR) continue;
    if (w <= 0) return;
    c += w;
    n -= (size_t) w;
  }
}

static void term_winsize(int *rows, int *cols) {
  struct winsize ws;
  if (ioctl(1, TIOCGWINSZ, &ws) == 0 && ws.ws_row > 0 && ws.ws_col > 0) { *rows = ws.ws_row; *cols = ws.ws_col; return; }
  *rows = 24;
  *cols = 80;
}

static void term_arm(void) {
  struct termios a = TERM_SAVED;
  a.c_iflag &= (tcflag_t) ~(BRKINT | ICRNL | INPCK | ISTRIP | IXON);
  a.c_oflag |= OPOST | ONLCR;
  a.c_cflag |= CS8;
  a.c_lflag &= (tcflag_t) ~(ECHO | ICANON | IEXTEN | ISIG);
  a.c_cc[VMIN] = 1;
  a.c_cc[VTIME] = 0;
  tcsetattr(0, TCSAFLUSH, &a);
  TERM_ARMED = 1;
}

/* the terminal as it was, and bracketed paste off (a guest that died mid-line left it on); async-signal-safe */
static void term_restore(void) {
  if (!TERM_ARMED) return;
  TERM_ARMED = 0;
  tcsetattr(0, TCSAFLUSH, &TERM_SAVED);
  write_full(1, "\x1b[?2004l", 8);
}

/* ---- the pump: the terminal's bytes -> the guest's fd 0, events inserted at key boundaries ---- */
static sbuf T_OUT, T_EV;            /* bytes owed to the guest; events waiting for a key boundary */
static unsigned char T_TAIL[32];    /* the last bytes forwarded (the escape-sequence state) */
static size_t T_TAILN;
static int T_PASTE;                 /* between ESC [ 200 ~ and ESC [ 201 ~ */
static double T_DEFERRED = -1;      /* when an event began to wait, -1 none */
static int T_STDIN_OPEN = 1;
static volatile sig_atomic_t T_SIG[NSIG];
#define DEFER_MS 100.0

static long t_rfind(const unsigned char *h, size_t n, const char *s) {
  size_t k = strlen(s);
  for (size_t i = n >= k ? n - k + 1 : 0; i-- > 0;) if (!memcmp(h + i, s, k)) return (long) i;
  return -1;
}
static void t_forwarded(const unsigned char *d, size_t n) {
  unsigned char t[64];
  size_t m = 0;
  if (n >= 32) { memcpy(t, d + n - 32, 32); m = 32; }
  else {
    size_t keep = T_TAILN + n > 32 ? 32 - n : T_TAILN;
    memcpy(t, T_TAIL + T_TAILN - keep, keep);
    memcpy(t + keep, d, n);
    m = keep + n;
  }
  memcpy(T_TAIL, t, m);
  T_TAILN = m;
  long k200 = t_rfind(T_TAIL, T_TAILN, "\x1b[200~"), k201 = t_rfind(T_TAIL, T_TAILN, "\x1b[201~");
  if (k200 >= 0 || k201 >= 0) T_PASTE = k200 > k201;
}
/* does the tail end inside an escape sequence (ESC · ESC [ params · ESC O) — not at a key boundary? */
static int t_open_sequence(void) {
  long j = -1;
  for (size_t i = T_TAILN; i-- > 0;) if (T_TAIL[i] == 0x1b) { j = (long) i; break; }
  if (j < 0) return 0;
  const unsigned char *r = T_TAIL + j + 1;
  size_t rn = T_TAILN - (size_t) j - 1;
  if (rn == 0 || (rn == 1 && r[0] == 'O')) return 1;
  if (r[0] == '[') {
    for (size_t i = 1; i < rn; i++) if (r[i] < 0x20 || r[i] > 0x3f) return 0;
    return 1;
  }
  return 0;
}
static void t_flush_events(int force) {
  if (!T_EV.n) { T_DEFERRED = -1; return; }
  if ((!T_PASTE && !t_open_sequence()) || (force && !T_PASTE)) {   /* a paste is never split, however slow */
    sb_put(&T_OUT, T_EV.p, T_EV.n);
    T_EV.n = 0;
    T_DEFERRED = -1;
    T_TAILN = 0;
  } else if (T_DEFERRED < 0) T_DEFERRED = mono_ms();
}
static void t_event(const char *d, size_t n) {
  if (!T_STDIN_OPEN) return;   /* the guest's input is closed: nothing can deliver an event any more */
  sb_put(&T_EV, d, n);
  t_flush_events(0);
}
static void t_resize(void) {
  int rows, cols;
  char e[48];
  term_winsize(&rows, &cols);
  int n = snprintf(e, sizeof e, "\x1b[8;%d;%dt", rows, cols);
  t_event(e, (size_t) n);
}

static void t_on_signal(int s) { if (s > 0 && s < NSIG) T_SIG[s] = 1; }
static const int T_SIGNALS[] = {SIGWINCH, SIGINT, SIGQUIT, SIGTERM, SIGHUP, SIGTSTP, SIGCONT};
#define T_NSIG ((int) (sizeof T_SIGNALS / sizeof *T_SIGNALS))

static void t_stop_self(void) {
  struct sigaction dfl, old;
  sigset_t u;
  memset(&dfl, 0, sizeof dfl);
  dfl.sa_handler = SIG_DFL;
  sigaction(SIGTSTP, &dfl, &old);
  kill(getpid(), SIGTSTP);             /* pending: blocked in every thread */
  sigemptyset(&u);
  sigaddset(&u, SIGTSTP);
  pthread_sigmask(SIG_UNBLOCK, &u, 0); /* delivered here: the process stops until SIGCONT */
  pthread_sigmask(SIG_BLOCK, &u, 0);
  sigaction(SIGTSTP, &old, 0);
}

static void *t_pump(void *unused) {
  (void) unused;
  sigset_t wait_mask;
  pthread_sigmask(SIG_BLOCK, 0, &wait_mask);
  for (int k = 0; k < T_NSIG; k++) sigdelset(&wait_mask, T_SIGNALS[k]);
  for (;;) {
    for (int k = 0; k < T_NSIG; k++) {
      int s = T_SIGNALS[k];
      if (!T_SIG[s]) continue;
      T_SIG[s] = 0;
      if (s == SIGWINCH) t_resize();
      else if (s == SIGINT || s == SIGQUIT) t_event("\x03", 1);
      else if (s == SIGTERM || s == SIGHUP) {   /* the programs proc started go with this one, as the Python hosts killed theirs */
        proc_signal_kids(SIGINT, SIGKILL);      /* a :session child's group, so eve's thread servers go with bb */
        proc_kill_tree();                       /* and every descendant: THE TREE (vs-bridge.h) */
        term_restore();
        _exit(128 + s);
      }
      else if (s == SIGTSTP) { term_restore(); t_stop_self(); term_arm(); t_resize(); }
      else if (s == SIGCONT) { term_arm(); t_resize(); }
    }
    if (T_DEFERRED >= 0 && mono_ms() - T_DEFERRED > DEFER_MS) t_flush_events(1);
    if (BRIDGE && T_OUT.n) {   /* --host: the bytes owed are one event of family tty, for the guest's next wait on fd 0 */
      sbuf e = {0};
      sb_s(&e, "{\"t\":\"tty\",\"data\":");
      sb_b64(&e, (unsigned char *) T_OUT.p, T_OUT.n);
      sb_c(&e, '}');
      T_OUT.n = 0;
      post_event(e.p);
    }
    fd_set r, w;
    FD_ZERO(&r);
    FD_ZERO(&w);
    int top = 0;
    if (T_STDIN_OPEN) { FD_SET(0, &r); top = 1; }
    if (T_OUT.n && TERM_PIPE_W >= 0) { FD_SET(TERM_PIPE_W, &w); if (TERM_PIPE_W + 1 > top) top = TERM_PIPE_W + 1; }
    struct timespec ts = {0, (long) (DEFER_MS * 1e6)};
    int n = pselect(top, &r, &w, 0, T_DEFERRED >= 0 ? &ts : 0, &wait_mask);
    if (n < 0) continue;   /* EINTR: a signal, served at the loop's top */
    if (T_STDIN_OPEN && FD_ISSET(0, &r)) {
      unsigned char buf[4096];
      ssize_t got = read(0, buf, sizeof buf);
      if (got < 0 && (errno == EINTR || errno == EAGAIN)) continue;
      if (got <= 0) {                  /* the terminal hung up: end of input for the guest */
        T_STDIN_OPEN = 0;
        T_OUT.n = 0;
        if (TERM_PIPE_W >= 0) { close(TERM_PIPE_W); TERM_PIPE_W = -1; }
        if (BRIDGE) { post_event(strdup("{\"t\":\"tty\",\"eof\":true}")); TTY_LIVE = 0; }
      } else {
        sb_put(&T_OUT, buf, (size_t) got);
        t_forwarded(buf, (size_t) got);
        t_flush_events(0);
      }
      continue;   /* (under --host the bytes leave as an event at the loop's top) */
    }
    if (TERM_PIPE_W >= 0 && T_OUT.n && FD_ISSET(TERM_PIPE_W, &w)) {
      ssize_t put = write(TERM_PIPE_W, T_OUT.p, T_OUT.n);
      if (put > 0) { memmove(T_OUT.p, T_OUT.p + put, T_OUT.n - (size_t) put); T_OUT.n -= (size_t) put; }
      else if (put < 0 && errno == EPIPE) T_OUT.n = 0;
    }
  }
  return 0;
}

static int genv_has(const char *k) {
  size_t kl = strlen(k);
  for (int i = 0; i < GENVC; i++) if (!strncmp(GENV[i], k, kl) && GENV[i][kl] == '=') return 1;
  return 0;
}

/* --term: before the guest's first instruction. Raw mode when the terminal is the guest's; else nothing. */
static void term_start(void) {
  if (!TERM_ON || TERM_PLAIN || !isatty(0) || !isatty(1) || tcgetattr(0, &TERM_SAVED) != 0) return;
  int p[2] = {-1, -1};
  if (!BRIDGE && pipe(p) != 0) { fprintf(stderr, "vs-load: --term: a pipe: %s\n", strerror(errno)); exit(70); }
  if (!BRIDGE) {
    fcntl(p[0], F_SETFD, FD_CLOEXEC);
    fcntl(p[1], F_SETFD, FD_CLOEXEC);
    fcntl(p[1], F_SETFL, fcntl(p[1], F_GETFL) | O_NONBLOCK);
  }
  int rows, cols;
  static char e_rows[32], e_cols[32];
  term_winsize(&rows, &cols);
  snprintf(e_cols, sizeof e_cols, "COLUMNS=%d", cols);
  snprintf(e_rows, sizeof e_rows, "LINES=%d", rows);
  if (!genv_has("VS_TERM")) genv_set("VS_TERM=raw");
  if (!genv_has("COLUMNS")) genv_set(e_cols);
  if (!genv_has("LINES")) genv_set(e_rows);
  /* the signals the pump serves: blocked in this thread and every thread it starts (the guest's among them) */
  sigset_t set;
  sigemptyset(&set);
  for (int k = 0; k < T_NSIG; k++) sigaddset(&set, T_SIGNALS[k]);
  pthread_sigmask(SIG_BLOCK, &set, 0);
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = t_on_signal;
  sigemptyset(&sa.sa_mask);
  for (int k = 0; k < T_NSIG; k++) sigaction(T_SIGNALS[k], &sa, 0);
  TERM_RAW = 1;
  term_arm();
  if (BRIDGE) {   /* --host --term: fd 0 is the bridge's; the terminal's bytes are events of family tty */
    wake_init();
    TTY_LIVE = 1;
    genv_set("VS_HOST_OPS=proc,net,fetch,timer,tty");
  } else {
    FD[0].host = p[0];
    TERM_PIPE_W = p[1];
  }
  signal(SIGPIPE, SIG_IGN);
  pthread_t th;
  if (pthread_create(&th, 0, t_pump, 0) != 0) { term_restore(); fprintf(stderr, "vs-load: --term: cannot start the pump\n"); exit(70); }
  pthread_detach(th);
}

/* ---- the guest's last lines on stderr (fd_write to fd 2 under --names) ---- */
#define T_LINE 4096
static char T_RECENT[3][T_LINE];
static size_t T_RECENTN[3];
static int T_RECENT_AT, T_RECENT_K;
static char T_CUR[T_LINE];
static size_t T_CURN;
static void t_stderr(const uint8_t *p, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (p[i] != '\n') { if (T_CURN < T_LINE) T_CUR[T_CURN++] = (char) p[i]; continue; }
    size_t m = T_CURN;
    while (m && (T_CUR[m - 1] == '\r' || T_CUR[m - 1] == '\n')) m--;
    int blank = 1;
    for (size_t k = 0; k < m; k++) if (!strchr(" \t\r\n\v\f", T_CUR[k])) { blank = 0; break; }
    if (!blank) {
      memcpy(T_RECENT[T_RECENT_AT], T_CUR, m);
      T_RECENTN[T_RECENT_AT] = m;
      T_RECENT_AT = (T_RECENT_AT + 1) % 3;
      if (T_RECENT_K < 3) T_RECENT_K++;
    }
    T_CURN = 0;
  }
}

/* ---- THE TRAP REPORT ---- */
static const char *wasmtime_words(const char *what) {
  if (!strcmp(what, "unreachable")) return "wasm `unreachable` instruction executed";
  if (!strcmp(what, "out of bounds table access") || !strcmp(what, "undefined element"))
    return "undefined element: out of bounds table access";
  return what;
}

/* the frames' Wasm function indices, from the module's function table (every defined function's entry): the nearest
 * entry at or below each return address inside the module's object, -1 for a frame outside it */
typedef struct { void *pc; long fn; uintptr_t off; } t_frame;
static int t_frames(void **bt, int n, t_frame *out) {
  const vsmod_desc *d = RUN.m ? RUN.m->d : 0;
  Dl_info mi;
  if (!d || d->nfuncs <= d->nfuncs_imported || !dladdr(d->funcs[0], &mi)) return 0;
  int k = 0;
  for (int i = 0; i < n; i++) {
    Dl_info fi;
    uintptr_t pc = (uintptr_t) bt[i] - 1;
    if (!dladdr((void *) pc, &fi) || fi.dli_fbase != mi.dli_fbase) continue;
    long best = -1;
    uintptr_t at = 0;
    for (uint32_t f = 0; f < d->nfuncs - d->nfuncs_imported; f++) {
      uintptr_t s = (uintptr_t) d->funcs[f];
      if (s <= pc && (best < 0 || s > at)) { best = f; at = s; }
    }
    if (best < 0) continue;
    out[k++] = (t_frame) {bt[i], (long) d->nfuncs_imported + best, pc + 1 - (uintptr_t) mi.dli_fbase};
  }
  return k;
}

static void t_put(sbuf *b, const char *fmt, ...) {
  char t[1024];
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(t, sizeof t, fmt, ap);
  va_end(ap);
  if (n > 0) sb_put(b, t, (size_t) n < sizeof t ? (size_t) n : sizeof t - 1);
}

/* the names file's path as Python's os.path.abspath writes it: absolute, "." and ".." resolved, no doubled "/" */
static void t_abspath(const char *p, char *out, size_t cap) {
  char raw[8192];
  if (p[0] == '/') snprintf(raw, sizeof raw, "%s", p);
  else {
    char cwd[4096];
    if (!getcwd(cwd, sizeof cwd)) cwd[0] = 0;
    snprintf(raw, sizeof raw, "%s/%s", cwd, p);
  }
  size_t o = 0;
  out[0] = 0;
  for (char *s = raw; *s;) {
    while (*s == '/') s++;
    char *e = strchr(s, '/');
    size_t L = e ? (size_t) (e - s) : strlen(s);
    if (L == 0) break;
    if (L == 1 && s[0] == '.') {}
    else if (L == 2 && s[0] == '.' && s[1] == '.') { while (o && out[o - 1] != '/') o--; if (o) o--; }
    else if (o + 1 + L < cap) { out[o++] = '/'; memcpy(out + o, s, L); o += L; }
    s += L;
  }
  if (!o) out[o++] = '/';
  out[o] = 0;
}

static volatile sig_atomic_t T_REPORTED;
static const char LEAVE_SCREEN[] = "\x1b[?2004l\x1b[0m\x1b[?25h\x1b[?1049l";   /* what a trapped guest could not write */

/* a trap: the terminal restored, then the report (1) — or 0 when there is no names file to report through (the
 * loader prints its own line then) */
static int term_trap(const char *what, void **bt, int nbt) {
  if (T_REPORTED) return 1;
  int raw = TERM_RAW;
  term_restore();
  if (!NAMES) return 0;
  int fd = open(NAMES, O_RDONLY | O_CLOEXEC);
  struct stat st;
  if (fd < 0 || fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) { if (fd >= 0) close(fd); return 0; }
  T_REPORTED = 1;
  t_frame fr[256];
  int nf = t_frames(bt, nbt < 256 ? nbt : 256, fr);
  /* one pass over the names file: each frame's function, its last line */
  const char **nm = calloc((size_t) (nf ? nf : 1), sizeof *nm);
  size_t *nml = calloc((size_t) (nf ? nf : 1), sizeof *nml);
  char *text = st.st_size ? mmap(0, (size_t) st.st_size, PROT_READ, MAP_PRIVATE, fd, 0) : 0;
  close(fd);
  if (text == MAP_FAILED) text = 0;
  for (size_t at = 0; text && at < (size_t) st.st_size;) {
    char *nl = memchr(text + at, '\n', (size_t) st.st_size - at);
    size_t end = nl ? (size_t) (nl - text) : (size_t) st.st_size, le = end;
    while (le > at && text[le - 1] == '\r') le--;
    char *tab = memchr(text + at, '\t', le - at);
    if (tab && tab > text + at) {
      long ix = 0;
      int digits = 1;
      for (char *c = text + at; c < tab; c++) { if (*c < '0' || *c > '9') { digits = 0; break; } ix = ix * 10 + (*c - '0'); }
      if (digits)
        for (int k = 0; k < nf; k++) if (fr[k].fn == ix) { nm[k] = tab + 1; nml[k] = (size_t) (text + le - tab - 1); }
    }
    at = end + 1;
  }
  char names_abs[8192];
  t_abspath(NAMES, names_abs, sizeof names_abs);
  sbuf b = {0};
  t_put(&b, "vs-term: the program trapped: %s\n", wasmtime_words(what));
  if (raw && T_RECENT_K) {
    sb_s(&b, "  the program's last lines on stderr:\n");
    for (int k = 0; k < T_RECENT_K; k++) {
      int i = (T_RECENT_AT - T_RECENT_K + k + 3) % 3;
      sb_s(&b, "    ");
      sb_put(&b, T_RECENT[i], T_RECENTN[i]);
      sb_c(&b, '\n');
    }
  }
  if (nf) {
    t_put(&b, "  backtrace, innermost first (names: %s):\n", names_abs);
    for (int k = 0; k < nf; k++) {
      char addr[32];
      snprintf(addr, sizeof addr, "0x%lx", (unsigned long) fr[k].off);
      t_put(&b, "    %3d  %9s  ", k, addr);
      if (nm[k]) { sb_put(&b, nm[k], nml[k]); t_put(&b, "  (function %ld)\n", fr[k].fn); }
      else t_put(&b, "<wasm function %ld>\n", fr[k].fn);
    }
  }
  if (raw) write_full(1, LEAVE_SCREEN, sizeof LEAVE_SCREEN - 1);
  write_full(2, b.p ? b.p : "", b.n);
  return 1;
}

/* vs_trap's: the frames from here (the loader's own are outside the module and dropped) */
static int term_trap_here(const char *what) {
  void *bt[256];
  int n = backtrace(bt, 256);
  return term_trap(what, bt, n);
}
