/*
 * win32/vs_platform_win32.c — the Windows side of vs_platform.h (docs/release/WINDOWS-INVENTORY.md): each POSIX call
 * the engine's C makes, as the Win32 call(s) that do the same thing. Linked into every Windows executable of the
 * toolchain (aot/build.c on _WIN32); never built for Linux or macOS.
 */
#include <winioctl.h>   /* FSCTL_SET_SPARSE, FSCTL_QUERY_ALLOCATED_RANGES (the snapshot map) */
#include "vs_platform.h"
/* this file calls the CRT's own functions under the names vs_platform.h redirects */
#undef stat
#undef fstat
#undef lstat
#undef open
#undef close
#undef rename
#undef unlink
#undef remove
#undef rmdir
#undef mkdir
#undef link
#undef chmod
#undef pipe
#undef signal
#undef kill
#undef waitpid
#undef poll
#undef execv
#undef execvp
#undef setenv
#undef unsetenv
#undef sysconf
#undef fcntl
#undef readlink
#undef realpath
#undef access
#undef st_mtime
#undef st_atime
#undef st_ctime
#undef socket
#undef send
#undef recv
#undef bind
#undef connect
#undef listen
#undef accept
#undef shutdown
#undef setsockopt
#undef getsockopt
#undef getsockname
#include <stdarg.h>
#include <bcrypt.h>
#include "sys/resource.h"
#include <sys/stat.h>
#include "../vsmod.h"

/* ---- errno from GetLastError ---- */
static int err_of(DWORD e) {
  switch (e) {
    case ERROR_FILE_NOT_FOUND: case ERROR_PATH_NOT_FOUND: case ERROR_INVALID_NAME: case ERROR_BAD_PATHNAME:
    case ERROR_INVALID_DRIVE: case ERROR_MOD_NOT_FOUND: return ENOENT;
    case ERROR_ALREADY_EXISTS: case ERROR_FILE_EXISTS: return EEXIST;
    case ERROR_ACCESS_DENIED: case ERROR_SHARING_VIOLATION: case ERROR_LOCK_VIOLATION: return EACCES;
    case ERROR_DIR_NOT_EMPTY: return ENOTEMPTY;
    case ERROR_NOT_SAME_DEVICE: return EXDEV;
    case ERROR_DIRECTORY: return ENOTDIR;
    case ERROR_NOT_ENOUGH_MEMORY: case ERROR_OUTOFMEMORY: case ERROR_COMMITMENT_LIMIT: return ENOMEM;
    case ERROR_INVALID_HANDLE: return EBADF;
    case ERROR_BROKEN_PIPE: case ERROR_NO_DATA: return EPIPE;
    case ERROR_DISK_FULL: return ENOSPC;
    case ERROR_INVALID_PARAMETER: return EINVAL;
    default: return EIO;
  }
}
static int fail_last(void) { errno = err_of(GetLastError()); return -1; }

static void slashes(char *p);
/* binary stdio, as on POSIX: no \n -> \r\n on the way out, no ^Z or \r\n folding on the way in */
__attribute__((constructor)) static void vs_platform_init(void) {
  _fmode = _O_BINARY;
  _setmode(0, _O_BINARY);
  _setmode(1, _O_BINARY);
  _setmode(2, _O_BINARY);
  /* the cache law's fallback is $HOME/.cache/vs/aot: Windows names the home USERPROFILE (with / separators here) */
  if (!getenv("HOME") && getenv("USERPROFILE")) {
    char h[PATH_MAX];
    snprintf(h, sizeof h, "%s", getenv("USERPROFILE"));
    slashes(h);
    _putenv_s("HOME", h);
  }
}

static int drive_at(const char *p);
/* a path for Win32: '/' kept (Win32 takes both), a trailing separator dropped (except a root), "/dev/null" is NUL */
static const char *wpath(const char *p, char *buf, size_t n) {
  size_t L;
  if (!strcmp(p, "/dev/null")) return "NUL";
  /* a guest under the "/" preopen names a drive path as "/C:/…" (or a relative "C:/…" joined to "/"): the drive path */
  while (p[0] == '/' && ((p[1] | 32) >= 'a' && (p[1] | 32) <= 'z') && p[2] == ':') p++;
  snprintf(buf, n, "%s", p);
  L = strlen(buf);
  while (L > 1 && (buf[L - 1] == '/' || buf[L - 1] == '\\') && !(L == 3 && buf[1] == ':')) buf[--L] = 0;
  return buf;
}
static void slashes(char *p) { for (; *p; p++) if (*p == '\\') *p = '/'; }
static int has_ext(const char *p) {
  const char *b = strrchr(p, '/'), *c = strrchr(p, '\\'), *d;
  if (c && (!b || c > b)) b = c;
  d = strrchr(b ? b : p, '.');
  return d != 0;
}

/* ---- stat over GetFileAttributesEx: 100 ns mtimes, directories and roots; a name with no extension is also found
 * as <name>.exe (the toolchain names its executables as POSIX does: vs-load, vs-aot) ---- */
static void ts_of(FILETIME f, struct timespec *t) {
  uint64_t v = ((uint64_t) f.dwHighDateTime << 32 | f.dwLowDateTime) - 116444736000000000ull; /* 1601 -> 1970 */
  t->tv_sec = (time_t) (v / 10000000ull);
  t->tv_nsec = (long) (v % 10000000ull) * 100;
}
static int stat_attr(const char *p, struct vs_stat *st) {
  WIN32_FILE_ATTRIBUTE_DATA a;
  char b[PATH_MAX];
  const char *w = wpath(p, b, sizeof b);
  if (!GetFileAttributesExA(w, GetFileExInfoStandard, &a)) return fail_last();
  memset(st, 0, sizeof *st);
  st->st_mode = (a.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ? (S_IFDIR | 0755) : (S_IFREG | 0644);
  if (!(a.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
    size_t L = strlen(w);
    if (L > 4 && (!_stricmp(w + L - 4, ".exe") || !_stricmp(w + L - 4, ".cmd") || !_stricmp(w + L - 4, ".bat"))) st->st_mode |= 0111;
  }
  st->st_nlink = 1;
  st->st_size = (int64_t) a.nFileSizeHigh << 32 | a.nFileSizeLow;
  ts_of(a.ftLastAccessTime, &st->st_atim);
  ts_of(a.ftLastWriteTime, &st->st_mtim);
  ts_of(a.ftCreationTime, &st->st_ctim);
  st->st_blksize = 4096;
  st->st_blocks = (st->st_size + 511) / 512;
  return 0;
}
int vs_stat(const char *p, struct vs_stat *st) {
  if (stat_attr(p, st) == 0) return 0;
  if (errno == ENOENT && !has_ext(p) && strlen(p) + 5 < PATH_MAX) {
    char e[PATH_MAX];
    int save = errno;
    snprintf(e, sizeof e, "%s.exe", p);
    if (stat_attr(e, st) == 0) return 0;
    errno = save;
  }
  return -1;
}

/* ---- directory fds: a table of paths (the WASI preopens and path_open of a directory) ---- */
#define DFD_BASE (1 << 20)
#define DFD_MAX 1024
static char *DFD[DFD_MAX];
static SRWLOCK DFD_LK = SRWLOCK_INIT;
static const char *dfd_path(int fd) { return fd >= DFD_BASE && fd < DFD_BASE + DFD_MAX ? DFD[fd - DFD_BASE] : 0; }
static int dfd_new(const char *path) {
  AcquireSRWLockExclusive(&DFD_LK);
  for (int k = 0; k < DFD_MAX; k++)
    if (!DFD[k]) {
      char *p = _strdup(path);
      slashes(p);
      DFD[k] = p;
      ReleaseSRWLockExclusive(&DFD_LK);
      return DFD_BASE + k;
    }
  ReleaseSRWLockExclusive(&DFD_LK);
  errno = EMFILE;
  return -1;
}
int vs_fstat(int fd, struct vs_stat *st) {
  const char *d = dfd_path(fd);
  struct _stat64 s;
  if (d) return vs_stat(d, st);
  if (_fstat64(fd, &s) != 0) return -1;
  memset(st, 0, sizeof *st);
  st->st_mode = s.st_mode;
  st->st_nlink = s.st_nlink;
  st->st_size = s.st_size;
  st->st_atim.tv_sec = s.st_atime;
  st->st_mtim.tv_sec = s.st_mtime;
  st->st_ctim.tv_sec = s.st_ctime;
  st->st_blksize = 4096;
  {
    HANDLE h = (HANDLE) _get_osfhandle(fd);
    FILETIME c, a, w;
    if (h != INVALID_HANDLE_VALUE && GetFileType(h) == FILE_TYPE_DISK && GetFileTime(h, &c, &a, &w)) {
      ts_of(a, &st->st_atim); ts_of(w, &st->st_mtim); ts_of(c, &st->st_ctim);
    }
  }
  return 0;
}
static int is_abs(const char *p) {
  return p[0] == '/' || p[0] == '\\' || (((p[0] | 32) >= 'a' && (p[0] | 32) <= 'z') && p[1] == ':');
}
static const char *at_path(int dirfd, const char *p, char *buf, size_t n) {
  const char *d;
  if (dirfd == AT_FDCWD) return p;
  d = dfd_path(dirfd);
  if (!d) { errno = EBADF; return 0; }
  /* a drive path (C:/…) is absolute on Windows: reachable only under the root preopen ("/", what vs.c passes); under
   * any other directory it would leave the sandbox the loader keeps (vs-load.c refuses "/…" and "..") */
  if (is_abs(p)) {
    if (!strcmp(d, "/") || !strcmp(d, "\\")) return p;
    errno = EACCES;
    return 0;
  }
  if (!*p || !strcmp(p, ".")) snprintf(buf, n, "%s", d);
  else snprintf(buf, n, "%s%s%s", d, d[strlen(d) - 1] == '/' ? "" : "/", p);
  return buf;
}
int vs_open(const char *path, int flags, ...) {
  int mode = 0644, fd;
  char b[PATH_MAX];
  struct vs_stat st;
  if (flags & O_CREAT) { va_list ap; va_start(ap, flags); mode = va_arg(ap, int); va_end(ap); }
  if (flags & O_DIRECTORY) {
    if (vs_stat(path, &st) != 0) return -1;
    if (!S_ISDIR(st.st_mode)) { errno = ENOTDIR; return -1; }
    return dfd_new(path);
  }
  fd = _open(wpath(path, b, sizeof b), (flags & ~(O_NONBLOCK | O_DIRECTORY)) | _O_BINARY | _O_NOINHERIT,
             (mode & 0200) ? _S_IREAD | _S_IWRITE : _S_IREAD);
  if (fd < 0 && (errno == EACCES || errno == ENOENT) && !(flags & (O_WRONLY | O_RDWR | O_CREAT))
      && vs_stat(path, &st) == 0 && S_ISDIR(st.st_mode)) return dfd_new(path); /* open(dir, O_RDONLY) */
  if (fd < 0 && errno == EACCES && vs_stat(path, &st) == 0 && S_ISDIR(st.st_mode)) errno = EISDIR;
  return fd;
}
int vs_openat(int dirfd, const char *path, int flags, ...) {
  int mode = 0644;
  char b[PATH_MAX];
  const char *p = at_path(dirfd, path, b, sizeof b);
  if (flags & O_CREAT) { va_list ap; va_start(ap, flags); mode = va_arg(ap, int); va_end(ap); }
  return p ? vs_open(p, flags, mode) : -1;
}
int vs_close(int fd) {
  if (dfd_path(fd)) {
    AcquireSRWLockExclusive(&DFD_LK);
    free(DFD[fd - DFD_BASE]);
    DFD[fd - DFD_BASE] = 0;
    ReleaseSRWLockExclusive(&DFD_LK);
    return 0;
  }
  return _close(fd);
}
int vs_fstatat(int dirfd, const char *path, struct vs_stat *st, int flags) {
  char b[PATH_MAX];
  const char *p = at_path(dirfd, path, b, sizeof b);
  (void) flags;
  /* vs_stat's <name>.exe too: a guest's fs/file? of <aot>/out/vs-aot found no vs-aot.exe — MEASURED 2026-11-30 9:33 PM ET,
   * windows-latest (Actions run 46560176075): "vs: the native engine is absent: /D:/a/…/aot/out/vs-aot", exit 4 */
  return p ? vs_stat(p, st) : -1;
}
int vs_mkdirat(int dirfd, const char *path, int mode) {
  char b[PATH_MAX];
  const char *p = at_path(dirfd, path, b, sizeof b);
  (void) mode;
  return p ? vs_mkdir(p) : -1;
}
int vs_unlinkat(int dirfd, const char *path, int flags) {
  char b[PATH_MAX];
  const char *p = at_path(dirfd, path, b, sizeof b);
  if (!p) return -1;
  return (flags & AT_REMOVEDIR) ? vs_rmdir(p) : vs_unlink(p);
}
int vs_renameat(int fd1, const char *p1, int fd2, const char *p2) {
  char b1[PATH_MAX], b2[PATH_MAX];
  const char *a = at_path(fd1, p1, b1, sizeof b1), *c = at_path(fd2, p2, b2, sizeof b2);
  return a && c ? vs_rename(a, c) : -1;
}
DIR *vs_fdopendir(int fd) {
  const char *d = dfd_path(fd);
  if (!d) { errno = EBADF; return 0; }
  return opendir(d);   /* the fd stays in the table until closed; closedir does not close it (a few bytes) */
}

/* ---- files ---- */
int vs_mkdir(const char *p) {
  char b[PATH_MAX];
  return CreateDirectoryA(wpath(p, b, sizeof b), 0) ? 0 : fail_last();
}
int vs_rename(const char *from, const char *to) {
  char a[PATH_MAX], b[PATH_MAX];
  const char *f = wpath(from, a, sizeof a), *t = wpath(to, b, sizeof b);
  for (int tries = 0; tries < 50; tries++) {
    if (MoveFileExA(f, t, MOVEFILE_REPLACE_EXISTING | MOVEFILE_COPY_ALLOWED)) return 0;
    DWORD e = GetLastError();
    if (e == ERROR_ACCESS_DENIED || e == ERROR_ALREADY_EXISTS) {
      DWORD fa = GetFileAttributesA(f), ta = GetFileAttributesA(t);
      /* POSIX renames a directory over an empty one */
      if (fa != INVALID_FILE_ATTRIBUTES && ta != INVALID_FILE_ATTRIBUTES && (fa & ta & FILE_ATTRIBUTE_DIRECTORY)) {
        if (!RemoveDirectoryA(t)) return fail_last();
        continue;
      }
    }
    if (e != ERROR_SHARING_VIOLATION && e != ERROR_ACCESS_DENIED && e != ERROR_LOCK_VIOLATION) { errno = err_of(e); return -1; }
    Sleep(10);   /* the target is open in another process (a reader of the old file): it closes, then we publish */
  }
  return fail_last();
}
int vs_link(const char *from, const char *to) {
  char a[PATH_MAX], b[PATH_MAX];
  return CreateHardLinkA(wpath(to, b, sizeof b), wpath(from, a, sizeof a), 0) ? 0 : fail_last();
}
int vs_symlink(const char *target, const char *path) { (void) target; (void) path; errno = ENOSYS; return -1; }
ssize_t vs_readlink(const char *path, char *buf, size_t n) {
  if (!strcmp(path, "/proc/self/exe")) {
    char p[PATH_MAX];
    DWORD k = GetModuleFileNameA(0, p, sizeof p);
    if (k == 0 || k >= sizeof p) return fail_last();
    slashes(p);
    if ((size_t) k > n) k = (DWORD) n;
    memcpy(buf, p, k);
    return (ssize_t) k;
  }
  errno = EINVAL;
  return -1;
}
char *vs_realpath(const char *path, char *resolved) {
  char b[PATH_MAX], out[PATH_MAX];
  DWORD k = GetFullPathNameA(wpath(path, b, sizeof b), sizeof out, out, 0);
  if (k == 0 || k >= sizeof out) { fail_last(); return 0; }
  if (GetFileAttributesA(out) == INVALID_FILE_ATTRIBUTES) {
    char e[PATH_MAX + 8];
    snprintf(e, sizeof e, "%s.exe", out);
    if (has_ext(out) || GetFileAttributesA(e) == INVALID_FILE_ATTRIBUTES) { fail_last(); return 0; }
  }
  slashes(out);
  if (!resolved) return _strdup(out);
  snprintf(resolved, PATH_MAX, "%s", out);
  return resolved;
}
int vs_chmod(const char *p, int m) { (void) p; (void) m; return 0; }   /* an executable is a name on Windows */
int vs_unlink(const char *p) {
  char b[PATH_MAX];
  const char *w = wpath(p, b, sizeof b);
  if (DeleteFileA(w)) return 0;
  if (GetLastError() == ERROR_ACCESS_DENIED) { SetFileAttributesA(w, FILE_ATTRIBUTE_NORMAL); if (DeleteFileA(w)) return 0; }
  return fail_last();
}
int vs_rmdir(const char *p) {
  char b[PATH_MAX];
  return RemoveDirectoryA(wpath(p, b, sizeof b)) ? 0 : fail_last();
}
int vs_remove(const char *p) {
  char b[PATH_MAX];
  DWORD a = GetFileAttributesA(wpath(p, b, sizeof b));
  if (a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY)) return vs_rmdir(p);
  return vs_unlink(p);
}
static void fill_x(char *t) {
  static const char cs[] = "abcdefghijklmnopqrstuvwxyz0123456789";
  size_t L = strlen(t);
  unsigned char r[6];
  vs_getentropy(r, sizeof r);
  for (size_t k = 0; k < 6 && L >= 6; k++) t[L - 6 + k] = cs[r[k] % 36];
}
char *vs_mkdtemp(char *t) {
  char save[PATH_MAX];
  snprintf(save, sizeof save, "%s", t);
  for (int k = 0; k < 100; k++) {
    snprintf(t, strlen(save) + 1, "%s", save);
    fill_x(t);
    if (vs_mkdir(t) == 0) return t;
    if (errno != EEXIST) return 0;
  }
  return 0;
}
int vs_mkstemp(char *t) {
  char save[PATH_MAX];
  /* a template named in the guest's form (/C:/…, a TMPDIR a guest set) is the host's C:/… — MEASURED 2026-11-30 9:45 PM
   * ET, windows-latest (Actions run 46561668692): "proc: a temporary file: Invalid argument" in the front's compile */
  if (t[0] == '/' && drive_at(t + 1)) memmove(t, t + 1, strlen(t));
  snprintf(save, sizeof save, "%s", t);
  for (int k = 0; k < 100; k++) {
    snprintf(t, strlen(save) + 1, "%s", save);
    fill_x(t);
    int fd = _open(t, _O_CREAT | _O_EXCL | _O_RDWR | _O_BINARY | _O_NOINHERIT, _S_IREAD | _S_IWRITE);
    if (fd >= 0 || errno != EEXIST) return fd;
  }
  return -1;
}
ssize_t vs_pread(int fd, void *buf, size_t n, int64_t off) {
  HANDLE h = (HANDLE) _get_osfhandle(fd);
  OVERLAPPED o;
  DWORD got = 0;
  int64_t here = _lseeki64(fd, 0, SEEK_CUR);
  memset(&o, 0, sizeof o);
  o.Offset = (DWORD) off;
  o.OffsetHigh = (DWORD) (off >> 32);
  if (h == INVALID_HANDLE_VALUE) { errno = EBADF; return -1; }
  BOOL ok = ReadFile(h, buf, (DWORD) n, &got, &o);
  if (here >= 0) _lseeki64(fd, here, SEEK_SET);   /* POSIX pread leaves the offset where it was */
  if (!ok && GetLastError() != ERROR_HANDLE_EOF) return fail_last();
  return (ssize_t) got;
}
ssize_t vs_pwrite(int fd, const void *buf, size_t n, int64_t off) {
  HANDLE h = (HANDLE) _get_osfhandle(fd);
  OVERLAPPED o;
  DWORD put = 0;
  int64_t here = _lseeki64(fd, 0, SEEK_CUR);
  memset(&o, 0, sizeof o);
  o.Offset = (DWORD) off;
  o.OffsetHigh = (DWORD) (off >> 32);
  if (h == INVALID_HANDLE_VALUE) { errno = EBADF; return -1; }
  BOOL ok = WriteFile(h, buf, (DWORD) n, &put, &o);
  if (here >= 0) _lseeki64(fd, here, SEEK_SET);
  if (!ok) return fail_last();
  return (ssize_t) put;
}
int vs_ftruncate(int fd, int64_t len) { return _chsize_s(fd, len) == 0 ? 0 : -1; }
int vs_fcntl(int fd, int cmd, ...) {
  va_list ap;
  long arg = 0;
  va_start(ap, cmd);
  if (cmd == F_SETFD || cmd == F_SETFL) arg = va_arg(ap, long);
  va_end(ap);
  if (dfd_path(fd)) return 0;
  if (_get_osfhandle(fd) == -1) { errno = EBADF; return -1; }
  if (cmd == F_SETFL && (arg & O_NONBLOCK)) {
    HANDLE h = (HANDLE) _get_osfhandle(fd);
    DWORD m = PIPE_READMODE_BYTE | PIPE_NOWAIT;
    if (GetFileType(h) == FILE_TYPE_PIPE) SetNamedPipeHandleState(h, &m, 0, 0);
  }
  return 0;   /* F_GETFD / F_GETFL: no flags; FD_CLOEXEC: every handle here is opened non-inheritable */
}
int vs_pipe(int p[2]) { return _pipe(p, 1 << 16, _O_BINARY | _O_NOINHERIT); }
static int ftw_walk(const char *dir, int (*fn)(const char *, const struct vs_stat *, int, struct FTW *), int flags, int level) {
  char pat[PATH_MAX], sub[PATH_MAX];
  WIN32_FIND_DATAA f;
  struct vs_stat st;
  struct FTW w;
  int r = 0;
  HANDLE h;
  if (stat_attr(dir, &st) != 0) { w.base = 0; w.level = level; return fn(dir, &st, FTW_NS, &w); }
  w.level = level;
  { const char *s = strrchr(dir, '/'); w.base = s ? (int) (s - dir + 1) : 0; }
  if (!S_ISDIR(st.st_mode)) return fn(dir, &st, FTW_F, &w);
  if (!(flags & FTW_DEPTH) && (r = fn(dir, &st, FTW_D, &w)) != 0) return r;
  snprintf(pat, sizeof pat, "%s/*", dir);
  h = FindFirstFileA(pat, &f);
  if (h != INVALID_HANDLE_VALUE) {
    do {
      if (!strcmp(f.cFileName, ".") || !strcmp(f.cFileName, "..")) continue;
      snprintf(sub, sizeof sub, "%s/%s", dir, f.cFileName);
      if ((r = ftw_walk(sub, fn, flags, level + 1)) != 0) break;
    } while (FindNextFileA(h, &f));
    FindClose(h);
  }
  if (r) return r;
  return (flags & FTW_DEPTH) ? fn(dir, &st, FTW_DP, &w) : 0;
}
int vs_nftw(const char *dir, int (*fn)(const char *, const struct vs_stat *, int, struct FTW *), int fds, int flags) {
  (void) fds;
  return ftw_walk(dir, fn, flags, 0);
}

/* ---- environment ---- */
int vs_setenv(const char *k, const char *v, int overwrite) {
  if (!overwrite && getenv(k)) return 0;
  if (!*v) { /* _putenv_s("K", "") would unset it; POSIX keeps an empty value */
    SetEnvironmentVariableA(k, "");
    return 0;
  }
  return _putenv_s(k, v) == 0 ? 0 : -1;
}
int vs_unsetenv(const char *k) { return _putenv_s(k, "") == 0 ? 0 : -1; }
long vs_sysconf(int name) {
  SYSTEM_INFO si;
  switch (name) {
    case _SC_NPROCESSORS_ONLN: case _SC_NPROCESSORS_CONF: {
      DWORD n = GetActiveProcessorCount(ALL_PROCESSOR_GROUPS);
      return n ? (long) n : 1;
    }
    case _SC_PAGESIZE: GetSystemInfo(&si); return (long) si.dwPageSize;
    default: errno = EINVAL; return -1;
  }
}

/* ---- processes ---- */
#define NKIDS 256
static struct { pid_t pid; HANDLE h; int sig; } KID[NKIDS];
static SRWLOCK KID_LK = SRWLOCK_INIT;
static void kid_add(pid_t pid, HANDLE h) {
  AcquireSRWLockExclusive(&KID_LK);
  for (int k = 0; k < NKIDS; k++) if (!KID[k].pid) { KID[k].pid = pid; KID[k].h = h; KID[k].sig = 0; break; }
  ReleaseSRWLockExclusive(&KID_LK);
}
static int kid_find(pid_t pid) {
  for (int k = 0; k < NKIDS; k++) if (KID[k].pid == pid) return k;
  return -1;
}
/* the MSVCRT/UCRT command-line rule: what CommandLineToArgv and every C main parse back to argv */
static void quote_arg(const char *a, char **o, size_t *n, size_t *cap) {
  size_t need = 2 * strlen(a) + 4;
  if (*n + need >= *cap) { *cap = 2 * (*cap + need); *o = realloc(*o, *cap); }
  char *p = *o + *n;
  if (*a && !strpbrk(a, " \t\n\v\"")) { size_t L = strlen(a); memcpy(p, a, L); p += L; }
  else {
    *p++ = '"';
    for (const char *s = a;; s++) {
      size_t bs = 0;
      while (*s == '\\') { s++; bs++; }
      if (!*s) { while (bs--) { *p++ = '\\'; *p++ = '\\'; } break; }
      if (*s == '"') { bs = 2 * bs + 1; while (bs--) *p++ = '\\'; *p++ = '"'; }
      else { while (bs--) *p++ = '\\'; *p++ = *s; }
    }
    *p++ = '"';
  }
  *p++ = ' ';
  *n = (size_t) (p - *o);
}
static char *cmdline(char *const argv[]) {
  size_t n = 0, cap = 256;
  char *o = malloc(cap);
  for (int k = 0; argv[k]; k++) quote_arg(argv[k], &o, &n, &cap);
  if (n) n--;
  o[n] = 0;
  return o;
}
static char *envblock(char *const envp[]) {
  size_t n = 1;
  for (int k = 0; envp[k]; k++) n += strlen(envp[k]) + 1;
  char *b = malloc(n + 1), *p = b;
  for (int k = 0; envp[k]; k++) { size_t L = strlen(envp[k]); memcpy(p, envp[k], L + 1); p += L + 1; }
  *p++ = 0;
  if (p == b + 1) *p = 0;   /* an empty block is two NULs */
  return b;
}
/* the executable a path names: as given, else with .exe */
static int exe_of(const char *path, char *out, size_t n) {
  char b[PATH_MAX];
  if (!strcmp(path, "/proc/self/exe")) {   /* this executable again (vs-embed-native's resident emitter) */
    DWORD k = GetModuleFileNameA(0, out, (DWORD) n);
    return k > 0 && k < n;
  }
  const char *w = wpath(path, b, sizeof b);
  DWORD a = GetFileAttributesA(w);
  if (a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY)) { snprintf(out, n, "%s", w); return 1; }
  snprintf(out, n, "%s.exe", w);
  a = GetFileAttributesA(out);
  return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
}
int posix_spawn_file_actions_init(posix_spawn_file_actions_t *fa) { memset(fa, 0, sizeof *fa); return 0; }
int posix_spawn_file_actions_destroy(posix_spawn_file_actions_t *fa) {
  for (int k = 0; k < fa->n; k++) free(fa->a[k].path);
  free(fa->a);
  free(fa->cwd);
  memset(fa, 0, sizeof *fa);
  return 0;
}
static int fa_push(posix_spawn_file_actions_t *fa, vs_spawn_act x) {
  if (fa->n == fa->cap) { fa->cap = fa->cap ? 2 * fa->cap : 8; fa->a = realloc(fa->a, fa->cap * sizeof *fa->a); }
  fa->a[fa->n++] = x;
  return 0;
}
int posix_spawn_file_actions_adddup2(posix_spawn_file_actions_t *fa, int fd, int to) { return fa_push(fa, (vs_spawn_act) {1, fd, to, 0, 0, 0}); }
int posix_spawn_file_actions_addopen(posix_spawn_file_actions_t *fa, int fd, const char *path, int oflag, int mode) {
  return fa_push(fa, (vs_spawn_act) {2, fd, 0, oflag, mode, _strdup(path)});
}
int posix_spawn_file_actions_addclose(posix_spawn_file_actions_t *fa, int fd) { return fa_push(fa, (vs_spawn_act) {3, fd, 0, 0, 0, 0}); }
int posix_spawn_file_actions_addchdir_np(posix_spawn_file_actions_t *fa, const char *dir) { free(fa->cwd); fa->cwd = _strdup(dir); return 0; }
int posix_spawnattr_init(posix_spawnattr_t *a) { memset(a, 0, sizeof *a); return 0; }
int posix_spawnattr_destroy(posix_spawnattr_t *a) { (void) a; return 0; }
int posix_spawnattr_setflags(posix_spawnattr_t *a, short f) { a->flags = f; return 0; }
int posix_spawnattr_setpgroup(posix_spawnattr_t *a, pid_t g) { a->pgroup = (int) g; return 0; }
static HANDLE open_for_child(const char *path, int oflag) {
  SECURITY_ATTRIBUTES sa = {sizeof sa, 0, TRUE};
  char b[PATH_MAX];
  DWORD acc = (oflag & O_RDWR) ? GENERIC_READ | GENERIC_WRITE : (oflag & O_WRONLY) ? GENERIC_WRITE : GENERIC_READ;
  DWORD disp = (oflag & O_CREAT) ? ((oflag & O_TRUNC) ? CREATE_ALWAYS : (oflag & O_EXCL) ? CREATE_NEW : OPEN_ALWAYS)
                                 : ((oflag & O_TRUNC) ? TRUNCATE_EXISTING : OPEN_EXISTING);
  if (oflag & O_APPEND) acc = FILE_APPEND_DATA | SYNCHRONIZE;
  return CreateFileA(wpath(path, b, sizeof b), acc, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, &sa, disp,
                     FILE_ATTRIBUTE_NORMAL, 0);
}
static int spawn_exe(pid_t *pid, const char *exe, const posix_spawn_file_actions_t *fa, const posix_spawnattr_t *at,
                     char *const argv[], char *const envp[]) {
  HANDLE std[3], mine[3] = {0, 0, 0}, opened[16];
  int nopened = 0;
  STARTUPINFOA si;
  PROCESS_INFORMATION pi;
  char *cl, *eb = 0;
  DWORD flags = 0;
  BOOL ok;
  for (int k = 0; k < 3; k++) std[k] = (HANDLE) _get_osfhandle(k);
  for (int i = 0; fa && i < fa->n; i++) {
    const vs_spawn_act *x = &fa->a[i];
    if (x->op == 1 && x->fd2 >= 0 && x->fd2 < 3) std[x->fd2] = x->fd < 3 ? std[x->fd] : (HANDLE) _get_osfhandle(x->fd);
    else if (x->op == 2 && x->fd >= 0 && x->fd < 3) {
      HANDLE h = open_for_child(x->path, x->oflag);
      if (h == INVALID_HANDLE_VALUE) { int e = err_of(GetLastError()); while (nopened) CloseHandle(opened[--nopened]); return e; }
      if (nopened < 16) opened[nopened++] = h;
      std[x->fd] = h;
    } else if (x->op == 3 && x->fd >= 0 && x->fd < 3) std[x->fd] = INVALID_HANDLE_VALUE;
  }
  /* the three handles the child gets, inheritable copies (the originals stay non-inheritable) */
  for (int k = 0; k < 3; k++)
    if (std[k] != INVALID_HANDLE_VALUE && std[k] != 0)
      DuplicateHandle(GetCurrentProcess(), std[k], GetCurrentProcess(), &mine[k], 0, TRUE, DUPLICATE_SAME_ACCESS);
  memset(&si, 0, sizeof si);
  si.cb = sizeof si;
  si.dwFlags = STARTF_USESTDHANDLES;
  si.hStdInput = mine[0];
  si.hStdOutput = mine[1];
  si.hStdError = mine[2];
  cl = cmdline(argv);
  if (envp && envp != _environ) eb = envblock(envp);
  else if (envp) eb = envblock(_environ);
  if (at && (at->flags & POSIX_SPAWN_SETPGROUP)) flags |= CREATE_NEW_PROCESS_GROUP;
  ok = CreateProcessA(exe, cl, 0, 0, TRUE, flags, eb, fa && fa->cwd ? fa->cwd : 0, &si, &pi);
  DWORD e = ok ? 0 : GetLastError();
  free(cl);
  free(eb);
  for (int k = 0; k < 3; k++) if (mine[k]) CloseHandle(mine[k]);
  while (nopened) CloseHandle(opened[--nopened]);
  if (!ok) return err_of(e);
  CloseHandle(pi.hThread);
  kid_add((pid_t) pi.dwProcessId, pi.hProcess);
  if (pid) *pid = (pid_t) pi.dwProcessId;
  return 0;
}
int posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *fa, const posix_spawnattr_t *at,
                char *const argv[], char *const envp[]) {
  char exe[PATH_MAX];
  if (!exe_of(path, exe, sizeof exe)) return ENOENT;
  return spawn_exe(pid, exe, fa, at, argv, envp);
}
static int search_path(const char *file, char *out, size_t n) {
  if (strchr(file, '/') || strchr(file, '\\')) return exe_of(file, out, n);
  if (SearchPathA(0, file, ".exe", (DWORD) n, out, 0)) return 1;
  return 0;
}
int posix_spawnp(pid_t *pid, const char *file, const posix_spawn_file_actions_t *fa, const posix_spawnattr_t *at,
                 char *const argv[], char *const envp[]) {
  char exe[PATH_MAX];
  if (!search_path(file, exe, sizeof exe)) return ENOENT;
  return spawn_exe(pid, exe, fa, at, argv, envp);
}
static int status_of(DWORD code, int sig) {
  if (sig) return sig & 0x7f;
  if (code >= 0xC0000000u) return code == 0xC000013Au ? SIGINT : SIGSEGV;   /* an NTSTATUS crash reads as a signal */
  return (int) (code & 0xff) << 8;
}
pid_t vs_waitpid(pid_t pid, int *status, int options) {
  DWORD ms = (options & WNOHANG) ? 0 : INFINITE;
  int k;
  if (pid == -1 || pid == 0) {
    HANDLE hs[MAXIMUM_WAIT_OBJECTS];
    int idx[MAXIMUM_WAIT_OBJECTS], n = 0;
    AcquireSRWLockShared(&KID_LK);
    for (int i = 0; i < NKIDS && n < MAXIMUM_WAIT_OBJECTS; i++) if (KID[i].pid) { hs[n] = KID[i].h; idx[n++] = i; }
    ReleaseSRWLockShared(&KID_LK);
    if (!n) { errno = ECHILD; return -1; }
    DWORD r = WaitForMultipleObjects((DWORD) n, hs, FALSE, ms);
    if (r == WAIT_TIMEOUT) return 0;
    if (r >= WAIT_OBJECT_0 + (DWORD) n) return fail_last();
    k = idx[r - WAIT_OBJECT_0];
  } else {
    AcquireSRWLockShared(&KID_LK);
    k = kid_find(pid);
    ReleaseSRWLockShared(&KID_LK);
    if (k < 0) { errno = ECHILD; return -1; }
    DWORD r = WaitForSingleObject(KID[k].h, ms);
    if (r == WAIT_TIMEOUT) return 0;
    if (r != WAIT_OBJECT_0) return fail_last();
  }
  DWORD code = 0;
  GetExitCodeProcess(KID[k].h, &code);
  if (status) *status = status_of(code, KID[k].sig);
  AcquireSRWLockExclusive(&KID_LK);
  pid_t got = KID[k].pid;
  CloseHandle(KID[k].h);
  KID[k].pid = 0;
  KID[k].h = 0;
  ReleaseSRWLockExclusive(&KID_LK);
  return got;
}
int vs_kill(pid_t pid, int sig) {
  int k;
  HANDLE h = 0;
  if (pid < 0) pid = -pid;   /* a process group: its leader (a job object per group is the follow-up, inventory #1) */
  AcquireSRWLockShared(&KID_LK);
  k = kid_find(pid);
  if (k >= 0) h = KID[k].h;
  ReleaseSRWLockShared(&KID_LK);
  if (sig == 0) {
    DWORD code = 0;
    int ok;
    if (h) return GetExitCodeProcess(h, &code) && code == STILL_ACTIVE ? 0 : (errno = ESRCH, -1);
    h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD) pid);
    if (!h) { errno = GetLastError() == ERROR_ACCESS_DENIED ? EPERM : ESRCH; return -1; }
    ok = GetExitCodeProcess(h, &code) && code == STILL_ACTIVE;
    CloseHandle(h);
    if (!ok) { errno = ESRCH; return -1; }
    return 0;
  }
  if (k >= 0) KID[k].sig = sig;
  if (!h) {
    h = OpenProcess(PROCESS_TERMINATE, FALSE, (DWORD) pid);
    if (!h) { errno = ESRCH; return -1; }
    BOOL ok = TerminateProcess(h, 128 + (UINT) sig);
    CloseHandle(h);
    return ok ? 0 : fail_last();
  }
  return TerminateProcess(h, 128 + (UINT) sig) || GetLastError() == ERROR_ACCESS_DENIED ? 0 : fail_last();
}
/* execv: Windows replaces no process image. The child gets this console and these handles; this process waits for it,
 * Ctrl-C going to the child (which shares the console) and not ending this one first, then exits with its code. */
static int exec_wait(const char *exe, char *const argv[]) {
  pid_t pid;
  int st = 0, e;
  fflush(0);
  e = spawn_exe(&pid, exe, 0, 0, argv, 0);
  if (e) { errno = e; return -1; }
  SetConsoleCtrlHandler(0, TRUE);
  if (vs_waitpid(pid, &st, 0) < 0) _exit(127);
  _exit(WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st));
}
int vs_execv(const char *path, char *const argv[]) {
  char exe[PATH_MAX];
  if (!exe_of(path, exe, sizeof exe)) { errno = ENOENT; return -1; }
  return exec_wait(exe, argv);
}
int vs_execvp(const char *file, char *const argv[]) {
  char exe[PATH_MAX];
  if (!search_path(file, exe, sizeof exe)) { errno = ENOENT; return -1; }
  return exec_wait(exe, argv);
}

/* ---- signals: faults through a vectored exception handler, Ctrl-C / close through the console's ctrl handler ---- */
static struct sigaction SA[NSIG];
static PVOID VEH;
struct alt_call { struct sigaction *a; int sig; siginfo_t si; void *ctx; };
static DWORD WINAPI alt_run(LPVOID p);
static LONG CALLBACK on_exception(PEXCEPTION_POINTERS x) {
  DWORD c = x->ExceptionRecord->ExceptionCode;
  int sig;
  siginfo_t si;
  if (c == EXCEPTION_ACCESS_VIOLATION || c == EXCEPTION_IN_PAGE_ERROR || c == EXCEPTION_STACK_OVERFLOW
      || c == EXCEPTION_GUARD_PAGE) sig = SIGSEGV;
  else if (c == EXCEPTION_ILLEGAL_INSTRUCTION || c == EXCEPTION_PRIV_INSTRUCTION) sig = SIGILL;
  else if (c == EXCEPTION_INT_DIVIDE_BY_ZERO || c == EXCEPTION_INT_OVERFLOW) sig = SIGFPE;
  else return EXCEPTION_CONTINUE_SEARCH;
  struct sigaction *a = &SA[sig];
  if (!(a->sa_flags & SA_SIGINFO) ? (!a->sa_handler || a->sa_handler == SIG_DFL || a->sa_handler == SIG_IGN) : !a->sa_sigaction)
    return EXCEPTION_CONTINUE_SEARCH;
  memset(&si, 0, sizeof si);
  si.si_signo = sig;
  si.si_addr = c == EXCEPTION_STACK_OVERFLOW ? (void *) x->ContextRecord->Rsp
             : x->ExceptionRecord->NumberParameters >= 2 ? (void *) x->ExceptionRecord->ExceptionInformation[1]
             : x->ExceptionRecord->ExceptionAddress;
  /* the engine's handlers report and _exit (vs-load on_segv). A stack overflow has no stack left to run one on: it
   * runs on a thread of its own (POSIX's sigaltstack), this thread waiting; any other fault runs it here */
  if (c == EXCEPTION_STACK_OVERFLOW) {
    static struct alt_call ac;
    ac.a = a; ac.sig = sig; ac.si = si; ac.ctx = x->ContextRecord;
    HANDLE t = CreateThread(0, 1 << 20, alt_run, &ac, 0, 0);
    if (t) { WaitForSingleObject(t, INFINITE); CloseHandle(t); }
    return EXCEPTION_CONTINUE_SEARCH;
  }
  if (a->sa_flags & SA_SIGINFO) a->sa_sigaction(sig, &si, x->ContextRecord);
  else a->sa_handler(sig);
  return EXCEPTION_CONTINUE_EXECUTION;
}
static BOOL WINAPI on_ctrl(DWORD t) {
  int sig = (t == CTRL_C_EVENT || t == CTRL_BREAK_EVENT) ? SIGINT : SIGTERM;
  if (sig == SIGTERM && SA[SIGHUP].sa_handler && SA[SIGHUP].sa_handler != SIG_DFL && t == CTRL_CLOSE_EVENT) sig = SIGHUP;
  struct sigaction *a = &SA[sig];
  if (a->sa_handler == SIG_IGN) return TRUE;
  if (a->sa_flags & SA_SIGINFO ? !!a->sa_sigaction : (a->sa_handler && a->sa_handler != SIG_DFL)) {
    if (a->sa_flags & SA_SIGINFO) { siginfo_t si = {0, sig, 0}; a->sa_sigaction(sig, &si, 0); }
    else a->sa_handler(sig);
    return TRUE;
  }
  return FALSE;
}
int vs_sigaction(int sig, const struct sigaction *sa, struct sigaction *old) {
  static int ctrl_on;
  if (sig <= 0 || sig >= NSIG) { errno = EINVAL; return -1; }
  if (old) *old = SA[sig];
  if (!sa) return 0;
  SA[sig] = *sa;
  if ((sig == SIGSEGV || sig == SIGBUS || sig == SIGILL || sig == SIGFPE) && !VEH) VEH = AddVectoredExceptionHandler(1, on_exception);
  if (sig == SIGBUS) SA[SIGSEGV] = SA[SIGSEGV].sa_sigaction || SA[SIGSEGV].sa_handler ? SA[SIGSEGV] : *sa;
  if ((sig == SIGINT || sig == SIGTERM || sig == SIGHUP) && !ctrl_on) { SetConsoleCtrlHandler(on_ctrl, TRUE); ctrl_on = 1; }
  return 0;
}
void (*vs_signal(int s, void (*h)(int)))(int) {
  struct sigaction sa, old;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = h;
  if (vs_sigaction(s, &sa, &old) != 0) return SIG_ERR;
  return old.sa_handler ? old.sa_handler : SIG_DFL;
}
const char *vs_strsignal(int s) {
  switch (s) {
    case SIGHUP: return "Hangup"; case SIGINT: return "Interrupt"; case SIGQUIT: return "Quit";
    case SIGILL: return "Illegal instruction"; case SIGABRT: return "Aborted"; case SIGFPE: return "Floating point exception";
    case SIGKILL: return "Killed"; case SIGSEGV: return "Segmentation fault"; case SIGPIPE: return "Broken pipe";
    case SIGTERM: return "Terminated"; default: return "Unknown signal";
  }
}

/* ---- dlopen: LoadLibrary; a module DLL's vs_* (vsmod.h) bound from this executable's exports ---- */
static __thread char DLERR[512];
static __thread int DLERR_SET;
static void dl_fail(const char *what) {
  char m[400] = "";
  DWORD e = GetLastError();
  FormatMessageA(FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS, 0, e, 0, m, sizeof m, 0);
  m[strcspn(m, "\r\n")] = 0;
  snprintf(DLERR, sizeof DLERR, "%s: %s (error %lu)", what, m, (unsigned long) e);
  DLERR_SET = 1;
}
static void *host_symbol(const char *name) { return (void *) GetProcAddress(GetModuleHandleA(0), name); }
typedef int (*vsmod_win32_bind_fn)(void *(*lookup)(const char *));
void *dlopen(const char *path, int flags) {
  char b[PATH_MAX];
  HMODULE h;
  (void) flags;
  if (!path) return GetModuleHandleA(0);
  snprintf(b, sizeof b, "%s", path);
  for (char *p = b; *p; p++) if (*p == '/') *p = '\\';
  h = is_abs(path) || strchr(path, '/') || strchr(path, '\\') ? LoadLibraryExA(b, 0, LOAD_WITH_ALTERED_SEARCH_PATH) : LoadLibraryA(b);
  if (!h) { dl_fail(path); return 0; }
  vsmod_win32_bind_fn bind_fn = (vsmod_win32_bind_fn) (void *) GetProcAddress(h, "vsmod_win32_bind");
  if (bind_fn && bind_fn(host_symbol) != 0) {
    snprintf(DLERR, sizeof DLERR, "%s: this executable does not export the loader's vs_* (link it -Wl,--export-all-symbols)", path);
    DLERR_SET = 1;
    FreeLibrary(h);
    return 0;
  }
  return h;
}
void *dlsym(void *h, const char *name) {
  void *p = (void *) GetProcAddress(h ? (HMODULE) h : GetModuleHandleA(0), name);
  if (!p) dl_fail(name);
  return p;
}
int dlclose(void *h) { return FreeLibrary((HMODULE) h) ? 0 : -1; }
char *dlerror(void) {
  if (!DLERR_SET) return 0;
  DLERR_SET = 0;
  return DLERR;
}
int dladdr(const void *addr, Dl_info *info) {
  HMODULE m;
  static __thread char name[PATH_MAX];
  if (!GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, addr, &m)) return 0;
  GetModuleFileNameA(m, name, sizeof name);
  info->dli_fname = name;
  info->dli_fbase = (void *) m;
  info->dli_sname = 0;
  info->dli_saddr = 0;
  return 1;
}

/* a file whose unwritten ranges are holes (the mesh's snapshot: its zero pages are skipped, mmap reads them back) */
void vs_set_sparse(int fd) {
  HANDLE fh = (HANDLE) _get_osfhandle(fd);
  DWORD nb;
  if (fh != INVALID_HANDLE_VALUE) DeviceIoControl(fh, FSCTL_SET_SPARSE, 0, 0, 0, 0, &nb, 0);
}

/* ---- mmap ---- */
static DWORD page_prot(int prot) {
  if (prot & PROT_EXEC) return (prot & PROT_WRITE) ? PAGE_EXECUTE_READWRITE : PAGE_EXECUTE_READ;
  if (prot & PROT_WRITE) return PAGE_READWRITE;
  if (prot & PROT_READ) return PAGE_READONLY;
  return PAGE_NOACCESS;
}
/* ---- a range over our reservations, cut where one allocation ends (a split window: vs_window_split; a snapshot view:
 * vs_map_snapshot): VirtualAlloc, VirtualFree and VirtualProtect each take one allocation's pages at a time ---- */
typedef int (*piece_fn)(char *a, size_t n, DWORD type, int prot);
static int each_alloc(char *a, size_t len, piece_fn fn, int prot) {
  char *e = a + len;
  while (a < e) {
    MEMORY_BASIC_INFORMATION mi, m2;
    if (!VirtualQuery(a, &mi, sizeof mi) || mi.State == MEM_FREE) { SetLastError(ERROR_INVALID_ADDRESS); return 0; }
    char *end = (char *) mi.BaseAddress + mi.RegionSize;
    while (end < e && VirtualQuery(end, &m2, sizeof m2) && m2.State != MEM_FREE && m2.AllocationBase == mi.AllocationBase)
      end = (char *) m2.BaseAddress + m2.RegionSize;
    if (end > e) end = e;
    if (!fn(a, (size_t) (end - a), mi.Type, prot)) return 0;
    a = end;
  }
  return 1;
}
/* a view's pages are copy-on-write: "read-write" there is PAGE_WRITECOPY */
static DWORD view_prot(int prot) {
  if (prot & PROT_EXEC) return (prot & PROT_WRITE) ? PAGE_EXECUTE_WRITECOPY : PAGE_EXECUTE_READ;
  return page_prot(prot) == PAGE_READWRITE ? PAGE_WRITECOPY : page_prot(prot);
}
static int piece_commit(char *a, size_t n, DWORD type, int prot) {   /* mprotect's commit (idempotent) */
  DWORD old;
  if (type == MEM_MAPPED) return VirtualProtect(a, n, view_prot(prot), &old) != 0;
  return VirtualAlloc(a, n, MEM_COMMIT, page_prot(prot)) != 0;
}
static int piece_protect(char *a, size_t n, DWORD type, int prot) {
  DWORD old;
  return VirtualProtect(a, n, type == MEM_MAPPED ? view_prot(prot) : page_prot(prot), &old) != 0;
}
static int piece_fresh(char *a, size_t n, DWORD type, int prot) {   /* fresh zero pages (a MAP_FIXED anonymous map) */
  DWORD old;
  if (type == MEM_MAPPED) {   /* a snapshot view: its pages made private zeros (a view cannot be decommitted) */
    if (!VirtualProtect(a, n, PAGE_WRITECOPY, &old)) return 0;
    memset(a, 0, n);
    if (prot == PROT_NONE) return VirtualProtect(a, n, PAGE_NOACCESS, &old) != 0;
    return 1;
  }
  VirtualFree(a, n, MEM_DECOMMIT);
  if (prot == PROT_NONE) return 1;
  return VirtualAlloc(a, n, MEM_COMMIT, page_prot(prot)) != 0;
}

void *mmap(void *addr, size_t len, int prot, int flags, int fd, int64_t off) {
  if (flags & MAP_ANONYMOUS) {
    void *p;
    if (flags & MAP_FIXED) {   /* inside a reservation of ours: commit (and zero) it */
      if (!each_alloc((char *) addr, len, piece_fresh, prot)) { fail_last(); return MAP_FAILED; }
      return addr;
    } else if (prot == PROT_NONE)   /* a Wasm memory's window (4 GiB and more): its writes watched (vs_written_pages) */
      p = VirtualAlloc(addr, len, MEM_RESERVE | (len >= ((size_t) 1 << 32) ? MEM_WRITE_WATCH : 0), PAGE_NOACCESS);
    else p = VirtualAlloc(addr, len, MEM_RESERVE | MEM_COMMIT, page_prot(prot));
    if (!p) { fail_last(); return MAP_FAILED; }
    return p;
  }
  if (flags & MAP_FIXED) {
    /* a private file map over our own reservation (vs-embed-native-mesh's memory images): Windows cannot map a view
     * into a VirtualAlloc reservation, so the range is committed and the file read in — a private map's contents */
    if (!(flags & MAP_PRIVATE)) { errno = ENOSYS; return MAP_FAILED; }
    if (!each_alloc((char *) addr, len, piece_fresh, PROT_READ | PROT_WRITE)) { fail_last(); return MAP_FAILED; }
    /* only the file's allocated ranges are read: a sparse file's holes (vs_set_sparse: the mesh's snapshot skips its
     * zero pages) are the fresh commit's zeros already. A file that is not sparse is one range, the whole file. */
    FILE_ALLOCATED_RANGE_BUFFER q = {.FileOffset.QuadPart = off, .Length.QuadPart = (LONGLONG) len}, rg[64];
    DWORD nb = 0;
    HANDLE fh = (HANDLE) _get_osfhandle(fd);
    int nr = -1;
    if (fh != INVALID_HANDLE_VALUE && DeviceIoControl(fh, FSCTL_QUERY_ALLOCATED_RANGES, &q, sizeof q, rg, sizeof rg, &nb, 0))
      nr = (int) (nb / sizeof rg[0]);
    if (nr < 0) { nr = 1; rg[0] = q; }   /* not answered (or more than 64 ranges): the whole length */
    for (int i = 0; i < nr; i++) {
      int64_t a = rg[i].FileOffset.QuadPart, e = a + rg[i].Length.QuadPart;
      if (a < off) a = off;
      if (e > off + (int64_t) len) e = off + (int64_t) len;
      for (int64_t at = a; at < e;) {
        int64_t want = e - at > (1 << 30) ? (1 << 30) : e - at;
        ssize_t r = vs_pread(fd, (char *) addr + (at - off), (size_t) want, at);
        if (r < 0) return MAP_FAILED;
        if (r == 0) break;   /* past the end of the file: zeros, as mmap gives */
        at += r;
      }
    }
    if (prot != (PROT_READ | PROT_WRITE)) each_alloc((char *) addr, len, piece_protect, prot);
    return addr;
  }
  HANDLE fh = (HANDLE) _get_osfhandle(fd);
  if (fh == INVALID_HANDLE_VALUE) { errno = EBADF; return MAP_FAILED; }
  int priv = (flags & MAP_PRIVATE) != 0, wr = (prot & PROT_WRITE) != 0;
  HANDLE mh = CreateFileMappingA(fh, 0, wr ? (priv ? PAGE_WRITECOPY : PAGE_READWRITE) : PAGE_READONLY, 0, 0, 0);
  if (!mh) { fail_last(); return MAP_FAILED; }
  void *p = MapViewOfFile(mh, wr ? (priv ? FILE_MAP_COPY : FILE_MAP_WRITE) : FILE_MAP_READ, (DWORD) ((uint64_t) off >> 32),
                          (DWORD) off, len);
  CloseHandle(mh);
  if (!p) { fail_last(); return MAP_FAILED; }
  return p;
}
static size_t alloc_extent(char *a) {   /* the bytes of the allocation that starts at a */
  MEMORY_BASIC_INFORMATION mi;
  char *end = a;
  while (VirtualQuery(end, &mi, sizeof mi) && mi.State != MEM_FREE && mi.AllocationBase == a) end = (char *) mi.BaseAddress + mi.RegionSize;
  return (size_t) (end - a);
}
int munmap(void *addr, size_t len) {
  MEMORY_BASIC_INFORMATION mi;
  if (!VirtualQuery(addr, &mi, sizeof mi)) return fail_last();
  if (mi.AllocationBase != addr) return VirtualFree(addr, len, MEM_DECOMMIT) ? 0 : fail_last();
  /* whole allocations from addr on (a split window is two or three: vs_window_split, vs_map_snapshot) */
  for (char *a = (char *) addr, *e = a + len; a < e;) {
    if (!VirtualQuery(a, &mi, sizeof mi) || mi.State == MEM_FREE || mi.AllocationBase != a) break;
    size_t n = alloc_extent(a);
    if (!(mi.Type == MEM_MAPPED ? UnmapViewOfFile(a) : VirtualFree(a, 0, MEM_RELEASE))) return fail_last();
    a += n;
  }
  return 0;
}
int mprotect(void *addr, size_t len, int prot) {
  if (!len) return 0;
  if (prot == PROT_NONE) return each_alloc((char *) addr, len, piece_protect, prot) ? 0 : fail_last();
  /* the loader's memory.grow: commit reserved pages (idempotent on committed ones) with the protection */
  return each_alloc((char *) addr, len, piece_commit, prot) ? 0 : fail_last();
}

/* the pages of [base, base+len) written since their window was reserved (MEM_WRITE_WATCH: a Wasm memory's), up to cap
 * of them into out; -1 when the range is not watched */
long vs_written_pages(void *base, size_t len, void **out, size_t cap) {
  ULONG_PTR n = cap;
  ULONG gran = 0;
  if (GetWriteWatch(0, base, len, out, &n, &gran) != 0 || gran != 4096 || n >= cap) return -1;
  return (long) n;
}

/* ---- THE MAPPED SNAPSHOT (vs_platform.h) ---- */
#ifndef MEM_RESERVE_PLACEHOLDER
#define MEM_RESERVE_PLACEHOLDER 0x00040000
#endif
#ifndef MEM_REPLACE_PLACEHOLDER
#define MEM_REPLACE_PLACEHOLDER 0x00004000
#endif
#ifndef MEM_PRESERVE_PLACEHOLDER
#define MEM_PRESERVE_PLACEHOLDER 0x00000002
#endif
typedef PVOID(WINAPI *va2_fn)(HANDLE, PVOID, SIZE_T, ULONG, ULONG, void *, ULONG);
typedef PVOID(WINAPI *mv3_fn)(HANDLE, HANDLE, PVOID, ULONG64, SIZE_T, ULONG, ULONG, void *, ULONG);
static va2_fn p_va2;
static mv3_fn p_mv3;
static int ph_load(void) {   /* Windows 10 1803+; older: 0, and every caller keeps the one-reservation, read-in path */
  static int tried;
  if (!tried) {
    HMODULE k = GetModuleHandleA("kernelbase.dll");
    if (k) {
      p_va2 = (va2_fn) (void (*)(void)) GetProcAddress(k, "VirtualAlloc2");
      p_mv3 = (mv3_fn) (void (*)(void)) GetProcAddress(k, "MapViewOfFile3");
    }
    tried = 1;
  }
  return p_va2 && p_mv3;
}
/* a placeholder [a, a+n) made a normal reservation, its first `commit` bytes committed read-write */
static int ph_normal(char *a, size_t n, size_t commit) {
  if (!p_va2(0, a, n, MEM_RESERVE | MEM_REPLACE_PLACEHOLDER, PAGE_NOACCESS, 0, 0)) return 0;
  if (commit > n) commit = n;
  return !commit || VirtualAlloc(a, commit, MEM_COMMIT, PAGE_READWRITE) != 0;
}
/* the reservation at base (total bytes; nothing in it yet but `committed` zero bytes) remade as [0, first) + the rest */
int vs_window_split(void *base, size_t total, size_t first, size_t committed) {
  char *b = (char *) base;
  if (!ph_load() || first >= total || (first & 0xFFFF) || ((uintptr_t) b & 0xFFFF) || alloc_extent(b) != total) return 0;
  if (!VirtualFree(b, 0, MEM_RELEASE)) return 0;
  if (!p_va2(0, b, total, MEM_RESERVE | MEM_RESERVE_PLACEHOLDER, PAGE_NOACCESS, 0, 0)) {
    /* the address taken back as one reservation (another thread's allocation in between: the window is lost) */
    if (!VirtualAlloc(b, total, MEM_RESERVE, PAGE_NOACCESS)) return -1;
    return committed && !VirtualAlloc(b, committed, MEM_COMMIT, PAGE_READWRITE) ? -1 : 0;
  }
  if (!VirtualFree(b, first, MEM_RELEASE | MEM_PRESERVE_PLACEHOLDER)) return ph_normal(b, total, committed) ? 0 : -1;
  if (!ph_normal(b, first, committed)) return -1;
  if (!ph_normal(b + first, total - first, committed > first ? committed - first : 0)) return -1;
  return 1;
}
int vs_map_snapshot(void *base, int fd, size_t flen, size_t committed) {
  char *b = (char *) base;
  MEMORY_BASIC_INFORMATION mi;
  if (!ph_load() || ((uintptr_t) b & 0xFFFF) || (flen & 4095) || flen < 65536) return 0;
  if (!VirtualQuery(b, &mi, sizeof mi) || mi.AllocationBase != b || mi.Type != MEM_PRIVATE) return 0;
  size_t A = alloc_extent(b), lv = flen & ~(size_t) 0xFFFF, keep = committed < A ? committed : A;
  if (flen > A || committed < flen) return 0;
  HANDLE fh = (HANDLE) _get_osfhandle(fd);
  if (fh == INVALID_HANDLE_VALUE) return 0;
  HANDLE mh = CreateFileMappingA(fh, 0, PAGE_WRITECOPY, 0, 0, 0);
  if (!mh) return 0;
  /* nothing of [0, A) is kept: the snapshot is [0, flen) and the pages after it are zeros (a fresh commit) */
  if (!VirtualFree(b, 0, MEM_RELEASE)) { CloseHandle(mh); return 0; }
  if (!p_va2(0, b, A, MEM_RESERVE | MEM_RESERVE_PLACEHOLDER, PAGE_NOACCESS, 0, 0)) {
    CloseHandle(mh);
    if (!VirtualAlloc(b, A, MEM_RESERVE, PAGE_NOACCESS)) return -1;
    return VirtualAlloc(b, keep, MEM_COMMIT, PAGE_READWRITE) ? 0 : -1;
  }
  if (lv < A && !VirtualFree(b, lv, MEM_RELEASE | MEM_PRESERVE_PLACEHOLDER)) { CloseHandle(mh); return ph_normal(b, A, keep) ? 0 : -1; }
  void *v = p_mv3(mh, GetCurrentProcess(), b, 0, lv, MEM_REPLACE_PLACEHOLDER, PAGE_WRITECOPY, 0, 0);
  CloseHandle(mh);
  if (v != b) {   /* not mapped: both placeholders normal again, committed, for the read-in path */
    if (!ph_normal(b, lv, keep)) return -1;
    if (lv < A && !ph_normal(b + lv, A - lv, keep > lv ? keep - lv : 0)) return -1;
    return 0;
  }
  if (lv < A && !ph_normal(b + lv, A - lv, keep - lv)) return -1;
  for (int64_t at = (int64_t) lv; at < (int64_t) flen;) {   /* the file's tail past the last 64 KiB boundary, read in */
    ssize_t r = vs_pread(fd, b + at, (size_t) ((int64_t) flen - at), at);
    if (r <= 0) return -1;
    at += r;
  }
  return 1;
}

/* ---- poll: pipes by PeekNamedPipe, files always ready, the console by its input handle ---- */
int vs_poll(struct pollfd *fds, nfds_t n, int timeout_ms) {
  ULONGLONG end = timeout_ms < 0 ? 0 : GetTickCount64() + (ULONGLONG) timeout_ms;
  for (;;) {
    int ready = 0;
    for (nfds_t k = 0; k < n; k++) {
      fds[k].revents = 0;
      if ((int) fds[k].fd < 0) continue;
      HANDLE h = (HANDLE) _get_osfhandle((int) fds[k].fd);
      if (h == INVALID_HANDLE_VALUE) { fds[k].revents = POLLNVAL; ready++; continue; }
      DWORD t = GetFileType(h);
      if (t == FILE_TYPE_PIPE) {
        DWORD avail = 0;
        if (!PeekNamedPipe(h, 0, 0, 0, &avail, 0)) {
          DWORD e = GetLastError();
          if (e == ERROR_BROKEN_PIPE) fds[k].revents |= POLLHUP;
          else if (fds[k].events & POLLOUT) fds[k].revents |= POLLOUT;   /* a write end */
          else fds[k].revents |= POLLERR;
        } else {
          if ((fds[k].events & POLLIN) && avail) fds[k].revents |= POLLIN;
          if (fds[k].events & POLLOUT) fds[k].revents |= POLLOUT;
        }
      } else if (t == FILE_TYPE_CHAR) {
        if ((fds[k].events & POLLIN) && WaitForSingleObject(h, 0) == WAIT_OBJECT_0) fds[k].revents |= POLLIN;
        if (fds[k].events & POLLOUT) fds[k].revents |= POLLOUT;
      } else fds[k].revents = fds[k].events & (POLLIN | POLLOUT);
      if (fds[k].revents) ready++;
    }
    if (ready || timeout_ms == 0) return ready;
    if (timeout_ms > 0 && GetTickCount64() >= end) return 0;
    Sleep(1);
  }
}
int vs_pselect(int n, fd_set *r, fd_set *w, fd_set *e, const struct timespec *ts, const sigset_t *mask) {
  (void) n; (void) r; (void) w; (void) e; (void) mask;
  Sleep(ts ? (DWORD) (ts->tv_sec * 1000 + ts->tv_nsec / 1000000) : 50);
  errno = EINTR;
  return -1;   /* the terminal pump is off on Windows (inventory #21) */
}
int vs_nosock(void) { errno = ENOSYS; return -1; }
int vs_ioctl(int fd, unsigned long req, ...) { (void) fd; (void) req; errno = ENOTTY; return -1; }

/* ---- the rest ---- */
char *vs_strndup(const char *s, size_t n) {
  size_t L = strnlen(s, n);
  char *d = malloc(L + 1);
  if (!d) return 0;
  memcpy(d, s, L);
  d[L] = 0;
  return d;
}
void *vs_memmem(const void *h, size_t hn, const void *nd, size_t nn) {
  const unsigned char *a = h;
  if (!nn) return (void *) h;
  for (size_t k = 0; k + nn <= hn; k++) if (a[k] == *(const unsigned char *) nd && !memcmp(a + k, nd, nn)) return (void *) (a + k);
  return 0;
}
ssize_t vs_getentropy(void *buf, size_t n) {
  return BCryptGenRandom(0, buf, (ULONG) n, BCRYPT_USE_SYSTEM_PREFERRED_RNG) == 0 ? (ssize_t) n : -1;
}
ssize_t vs_getrandom(void *buf, size_t n) { return vs_getentropy(buf, n); }
int backtrace(void **bt, int n) { return (int) CaptureStackBackTrace(0, (DWORD) n, bt, 0); }

/* ---- sqlite3, from sqlite3.dll at first use (the sql bridge; vs-bridge-sql.h) ---- */
#include "sqlite3.h"
static HMODULE SQ;
static void *sq(const char *n) {
  if (!SQ) SQ = LoadLibraryA("sqlite3.dll");
  return SQ ? (void *) GetProcAddress(SQ, n) : 0;
}
#define SQF(ret, name, params, args, dflt) \
  ret name params { static ret (*f) params; if (!f) f = (ret (*) params) sq(#name); return f ? f args : dflt; }
SQF(int, sqlite3_open, (const char *p, sqlite3 **db), (p, db), (*db = 0, SQLITE_CANTOPEN))
SQF(int, sqlite3_close, (sqlite3 *d), (d), 0)
SQF(const char *, sqlite3_errmsg, (sqlite3 *d), (d), "sqlite3.dll is not on this host's PATH")
SQF(int, sqlite3_prepare_v2, (sqlite3 *d, const char *s, int n, sqlite3_stmt **st, const char **t), (d, s, n, st, t), SQLITE_CANTOPEN)
SQF(int, sqlite3_step, (sqlite3_stmt *s), (s), SQLITE_DONE)
SQF(int, sqlite3_finalize, (sqlite3_stmt *s), (s), 0)
SQF(int, sqlite3_bind_double, (sqlite3_stmt *s, int i, double v), (s, i, v), 0)
SQF(int, sqlite3_bind_int, (sqlite3_stmt *s, int i, int v), (s, i, v), 0)
SQF(int, sqlite3_bind_int64, (sqlite3_stmt *s, int i, sqlite3_int64 v), (s, i, v), 0)
SQF(int, sqlite3_bind_null, (sqlite3_stmt *s, int i), (s, i), 0)
SQF(int, sqlite3_bind_text, (sqlite3_stmt *s, int i, const char *t, int n, void (*d)(void *)), (s, i, t, n, d), 0)
SQF(int, sqlite3_column_count, (sqlite3_stmt *s), (s), 0)
SQF(int, sqlite3_column_type, (sqlite3_stmt *s, int i), (s, i), SQLITE_NULL)
SQF(const char *, sqlite3_column_name, (sqlite3_stmt *s, int i), (s, i), "")
SQF(const void *, sqlite3_column_blob, (sqlite3_stmt *s, int i), (s, i), 0)
SQF(int, sqlite3_column_bytes, (sqlite3_stmt *s, int i), (s, i), 0)
SQF(double, sqlite3_column_double, (sqlite3_stmt *s, int i), (s, i), 0)
SQF(sqlite3_int64, sqlite3_column_int64, (sqlite3_stmt *s, int i), (s, i), 0)
SQF(const unsigned char *, sqlite3_column_text, (sqlite3_stmt *s, int i), (s, i), 0)

/* the stack-overflow handler's own thread (on_exception) */
static DWORD WINAPI alt_run(LPVOID p) {
  struct alt_call *c = p;
  if (c->a->sa_flags & SA_SIGINFO) c->a->sa_sigaction(c->sig, &c->si, c->ctx);
  else c->a->sa_handler(c->sig);
  return 0;
}

/* every thread keeps 64 KiB of stack back for the overflow's exception (SetThreadStackGuarantee): without it the
 * exception has no room to be delivered and the thread ends silently (MEASURED under wine 10: "stack overflow 3776
 * bytes", the guest thread gone and vs-load exiting 0). A TLS callback runs on every thread's start, so the loader's
 * pthread_create needs no change. */
static void NTAPI vs_tls_cb(PVOID h, DWORD reason, PVOID r) {
  (void) h; (void) r;
  if (reason == DLL_THREAD_ATTACH || reason == DLL_PROCESS_ATTACH) { ULONG g = 64 << 10; SetThreadStackGuarantee(&g); }
}
__attribute__((section(".CRT$XLB"), used)) PIMAGE_TLS_CALLBACK vs_tls_callback = vs_tls_cb;

int vs_asprintf(char **out, const char *fmt, ...) {
  va_list ap, aq;
  va_start(ap, fmt);
  va_copy(aq, ap);
  int n = vsnprintf(0, 0, fmt, ap);
  va_end(ap);
  *out = n >= 0 ? malloc((size_t) n + 1) : 0;
  if (!*out) { va_end(aq); return -1; }
  vsnprintf(*out, (size_t) n + 1, fmt, aq);
  va_end(aq);
  return n;
}

/* setpriority(PRIO_PROCESS, 0, n): a nice value as a priority class (who 0 = this process) */
int vs_setpriority(int which, int who, int prio) {
  (void) which;
  HANDLE h = who == 0 ? GetCurrentProcess() : OpenProcess(PROCESS_SET_INFORMATION, FALSE, (DWORD) who);
  DWORD c = prio >= 15 ? IDLE_PRIORITY_CLASS : prio > 0 ? BELOW_NORMAL_PRIORITY_CLASS : prio < 0 ? ABOVE_NORMAL_PRIORITY_CLASS : NORMAL_PRIORITY_CLASS;
  BOOL ok = h && SetPriorityClass(h, c);
  if (h && who != 0) CloseHandle(h);
  return ok ? 0 : fail_last();
}
int vs_getrusage(int who, struct rusage *u) {
  FILETIME c, e, k, us;
  memset(u, 0, sizeof *u);
  if (who != RUSAGE_SELF || !GetProcessTimes(GetCurrentProcess(), &c, &e, &k, &us)) return 0;
  uint64_t kt = ((uint64_t) k.dwHighDateTime << 32 | k.dwLowDateTime) / 10, ut = ((uint64_t) us.dwHighDateTime << 32 | us.dwLowDateTime) / 10;
  u->ru_utime.tv_sec = (long) (ut / 1000000); u->ru_utime.tv_usec = (long) (ut % 1000000);
  u->ru_stime.tv_sec = (long) (kt / 1000000); u->ru_stime.tv_usec = (long) (kt % 1000000);
  return 0;
}
int vs_access(const char *p, int mode) {
  char b[PATH_MAX];
  const char *w = wpath(p, b, sizeof b);
  if (_access(w, mode & 6) == 0) return 0;
  if (!has_ext(w)) {
    char e[PATH_MAX + 8];
    snprintf(e, sizeof e, "%s.exe", w);
    if (_access(e, mode & 6) == 0) return 0;
  }
  return -1;
}

/* ---- THE WASI PATH BOUNDARY (vs_platform.h) ---- */
static int drive_at(const char *p) { return ((p[0] | 32) >= 'a' && (p[0] | 32) <= 'z') && p[1] == ':' && (p[2] == '/' || p[2] == '\\'); }
const char *vs_guest_env(const char *kv) {
  const char *eq = strchr(kv, '='), *v;
  char *o;
  if (!eq || eq == kv) return kv;
  v = eq + 1;
  if (!drive_at(v) || strchr(v, ';')) return kv;   /* one drive path, not a list (PATH) */
  o = malloc(strlen(kv) + 2);
  if (!o) return kv;
  memcpy(o, kv, (size_t) (v - kv));
  o[v - kv] = '/';
  strcpy(o + (v - kv) + 1, v);
  for (char *c = o + (v - kv); *c; c++) if (*c == '\\') *c = '/';
  return o;
}
void vs_host_paths(char *s) {
  for (char *c = s; *c; c++) {
    int at = c == s || c[-1] == '=' || (c - s == 2 && s[0] == '-');
    if (at && c[0] == '/' && drive_at(c + 1)) memmove(c, c + 1, strlen(c));
  }
}
void vs_default_tmpdir(void) {
  char t[MAX_PATH + 1];
  DWORD n;
  const char *v = getenv("TMPDIR");
  if (v && *v) return;
  n = GetTempPathA(sizeof t, t);
  if (n == 0 || n >= sizeof t) return;
  while (n > 3 && (t[n - 1] == '\\' || t[n - 1] == '/')) t[--n] = 0;
  slashes(t);
  vs_setenv("TMPDIR", t, 1);
}
