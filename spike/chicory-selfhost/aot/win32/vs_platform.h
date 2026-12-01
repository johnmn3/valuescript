/*
 * win32/vs_platform.h — the POSIX surface the engine's C uses, on Windows x86-64 (docs/release/WINDOWS-INVENTORY.md).
 *
 * Built only for Windows: the Windows build force-includes this header (-include vs_platform.h) and puts win32/ first
 * on the include path, so <dlfcn.h>, <sys/mman.h>, <spawn.h>, <sys/wait.h>, … resolve to the one-line headers beside
 * this one. Linux and macOS never see this directory: their sources, flags and binaries are unchanged byte for byte.
 * Every call here is one Win32 call or a short composition of them (vs_platform_win32.c); where Windows has no
 * equivalent the call answers -1 with errno set (ENOSYS), named in the inventory.
 */
#ifndef VS_PLATFORM_H
#define VS_PLATFORM_H
#ifndef _WIN32
#error "win32/vs_platform.h is the Windows build's header only"
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
/* the system headers first, so every macro below lands after their declarations */
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <io.h>
#include <direct.h>
#include <process.h>
#include <fcntl.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>
#include <signal.h>
#include <setjmp.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <unistd.h>
#include <dirent.h>
#include <pthread.h>
#include <limits.h>

#undef PATH_MAX
#define PATH_MAX 4096

/* ---- errno values POSIX has and the CRT lacks ---- */
#ifndef ENOTSUP
#define ENOTSUP 129
#endif
#ifndef ELOOP
#define ELOOP 114
#endif
#ifndef ENOTCONN
#define ENOTCONN 126
#endif
#ifndef ESRCH
#define ESRCH 3
#endif

/* ---- the stat family: a struct with POSIX's timespec members (st_mtim), over _stat64 ---- */
struct vs_stat {
  _dev_t st_dev; _ino_t st_ino; unsigned short st_mode; short st_nlink; short st_uid, st_gid; _dev_t st_rdev;
  int64_t st_size;
  struct timespec st_atim, st_mtim, st_ctim;
  int64_t st_blksize, st_blocks;
};
#define st_atimespec st_atim
#define st_mtimespec st_mtim
#define st_ctimespec st_ctim
#define st_mtime st_mtim.tv_sec
#define st_atime st_atim.tv_sec
#define st_ctime st_ctim.tv_sec
int vs_stat(const char *path, struct vs_stat *st);
int vs_fstat(int fd, struct vs_stat *st);
#define stat vs_stat
#define fstat vs_fstat
#define lstat vs_stat
#ifndef S_ISLNK
#define S_ISLNK(m) 0
#endif
#ifndef S_IFLNK
#define S_IFLNK 0xA000
#endif
#ifndef S_ISSOCK
#define S_ISSOCK(m) 0
#endif
#ifndef S_ISFIFO
#define S_ISFIFO(m) (((m) & S_IFMT) == _S_IFIFO)
#endif
#ifndef S_ISCHR
#define S_ISCHR(m) (((m) & S_IFMT) == _S_IFCHR)
#endif
#ifndef S_ISBLK
#define S_ISBLK(m) 0
#endif
#ifndef X_OK
#define X_OK 0   /* Windows: executable is a name (.exe), not a bit — existence */
#endif
int vs_access(const char *p, int mode);   /* _access, and <name>.exe for a name with no extension */
#define access vs_access

/* ---- files and directories ---- */
#define mkdir(p, m) vs_mkdir(p)
int vs_mkdir(const char *p);
#define rename vs_rename         /* MoveFileEx(REPLACE_EXISTING|COPY_ALLOWED): the cache law publishes over a file */
int vs_rename(const char *from, const char *to);
#define link vs_link             /* CreateHardLink */
int vs_link(const char *from, const char *to);
#define symlink vs_symlink
int vs_symlink(const char *target, const char *path);
#define readlink vs_readlink      /* "/proc/self/exe": GetModuleFileName; else EINVAL (no symlinks followed here) */
ssize_t vs_readlink(const char *path, char *buf, size_t n);
#define realpath vs_realpath      /* GetFullPathName, '/' separators, the file must exist */
char *vs_realpath(const char *path, char *resolved);
#define chmod(p, m) vs_chmod(p, m)
int vs_chmod(const char *p, int m);
#define unlink vs_unlink
int vs_unlink(const char *p);
#define remove vs_remove
int vs_remove(const char *p);
#define rmdir vs_rmdir
int vs_rmdir(const char *p);
#define mkdtemp vs_mkdtemp
char *vs_mkdtemp(char *tmpl);
#define mkstemp vs_mkstemp
#define mkostemp(t, f) vs_mkstemp(t)
int vs_mkstemp(char *tmpl);

/* open, close and the *at family over a table of DIRECTORY fds (Windows' CRT cannot open a directory as an fd) */
#ifndef O_DIRECTORY
#define O_DIRECTORY 0x01000000
#endif
#ifndef O_CLOEXEC
#define O_CLOEXEC 0               /* the CRT's handles are opened non-inheritable here (vs_open) */
#endif
#ifndef O_NOFOLLOW
#define O_NOFOLLOW 0
#endif
#ifndef O_NONBLOCK
#define O_NONBLOCK 0x02000000
#endif
#ifndef O_SYNC
#define O_SYNC 0
#endif
#ifndef O_DSYNC
#define O_DSYNC 0
#endif
#define AT_FDCWD (-100)
#define AT_SYMLINK_NOFOLLOW 0x100
#define AT_REMOVEDIR 0x200
int vs_open(const char *path, int flags, ...);
int vs_openat(int dirfd, const char *path, int flags, ...);
int vs_close(int fd);
int vs_fstatat(int dirfd, const char *path, struct vs_stat *st, int flags);
int vs_mkdirat(int dirfd, const char *path, int mode);
int vs_unlinkat(int dirfd, const char *path, int flags);
int vs_renameat(int fd1, const char *p1, int fd2, const char *p2);
DIR *vs_fdopendir(int fd);
#define open vs_open
#define openat vs_openat
#define close vs_close
#define fstatat vs_fstatat
#define mkdirat vs_mkdirat
#define unlinkat vs_unlinkat
#define renameat vs_renameat
#define fdopendir vs_fdopendir
ssize_t vs_pread(int fd, void *buf, size_t n, int64_t off);
void vs_set_sparse(int fd);
ssize_t vs_pwrite(int fd, const void *buf, size_t n, int64_t off);
#define pread vs_pread
#define pwrite vs_pwrite
#define fsync(fd) _commit(fd)
#define fdatasync(fd) _commit(fd)
#define ftruncate vs_ftruncate
int vs_ftruncate(int fd, int64_t len);

/* readdir's d_type (mingw's dirent has none): the loader stats when it is DT_UNKNOWN, as on XFS */
#define DT_UNKNOWN 0
#define DT_FIFO 1
#define DT_CHR 2
#define DT_DIR 4
#define DT_BLK 6
#define DT_REG 8
#define DT_LNK 10
#define DT_SOCK 12
#define d_type d_namlen ? DT_UNKNOWN : DT_UNKNOWN

/* nftw over FindFirstFile (vs.c's rm_tree) */
#define FTW_F 0
#define FTW_D 1
#define FTW_DNR 2
#define FTW_NS 3
#define FTW_SL 4
#define FTW_DP 5
#define FTW_SLN 6
#define FTW_PHYS 1
#define FTW_MOUNT 2
#define FTW_CHDIR 4
#define FTW_DEPTH 8
struct FTW { int base, level; };
int vs_nftw(const char *dir, int (*fn)(const char *, const struct vs_stat *, int, struct FTW *), int fds, int flags);
#define nftw vs_nftw

/* fcntl: descriptor flags are inheritance (off by default here); O_NONBLOCK on a pipe is PIPE_NOWAIT */
#define F_GETFD 1
#define F_SETFD 2
#define F_GETFL 3
#define F_SETFL 4
#define FD_CLOEXEC 1
int vs_fcntl(int fd, int cmd, ...);
#define fcntl vs_fcntl
#define pipe(p) vs_pipe(p)
int vs_pipe(int p[2]);
#define pipe2(p, f) vs_pipe(p)

/* ---- the environment ---- */
#ifndef environ
#define environ _environ
#endif
int vs_setenv(const char *k, const char *v, int overwrite);
int vs_unsetenv(const char *k);
#define setenv vs_setenv
#define unsetenv vs_unsetenv

/* ---- processes: posix_spawn over CreateProcess, waitpid over WaitForSingleObject, execv = spawn + wait + exit ---- */
typedef struct vs_spawn_act { int op, fd, fd2, oflag, mode; char *path; } vs_spawn_act;
typedef struct { int n, cap; vs_spawn_act *a; char *cwd; } posix_spawn_file_actions_t;
typedef struct { int flags; int pgroup; } posix_spawnattr_t;
#define POSIX_SPAWN_SETPGROUP 0x02
#define POSIX_SPAWN_SETSIGMASK 0x08
#define POSIX_SPAWN_SETSIGDEF 0x04
#define POSIX_SPAWN_SETSID 0x80
int posix_spawn_file_actions_init(posix_spawn_file_actions_t *fa);
int posix_spawn_file_actions_destroy(posix_spawn_file_actions_t *fa);
int posix_spawn_file_actions_adddup2(posix_spawn_file_actions_t *fa, int fd, int to);
int posix_spawn_file_actions_addopen(posix_spawn_file_actions_t *fa, int fd, const char *path, int oflag, int mode);
int posix_spawn_file_actions_addclose(posix_spawn_file_actions_t *fa, int fd);
int posix_spawn_file_actions_addchdir_np(posix_spawn_file_actions_t *fa, const char *dir);
int posix_spawnattr_init(posix_spawnattr_t *a);
int posix_spawnattr_destroy(posix_spawnattr_t *a);
int posix_spawnattr_setflags(posix_spawnattr_t *a, short f);
int posix_spawnattr_setpgroup(posix_spawnattr_t *a, pid_t g);
int posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *fa, const posix_spawnattr_t *at,
                char *const argv[], char *const envp[]);
int posix_spawnp(pid_t *pid, const char *file, const posix_spawn_file_actions_t *fa, const posix_spawnattr_t *at,
                 char *const argv[], char *const envp[]);
#define WNOHANG 1
#define WUNTRACED 2
/* status: exit code << 8, or the "signal" (a child we terminated, or an NTSTATUS crash) in the low 7 bits */
#define WIFEXITED(s) (((s) & 0x7f) == 0)
#define WEXITSTATUS(s) (((s) >> 8) & 0xff)
#define WIFSIGNALED(s) (((s) & 0x7f) != 0)
#define WTERMSIG(s) ((s) & 0x7f)
#define WIFSTOPPED(s) 0
#define WCOREDUMP(s) 0
pid_t vs_waitpid(pid_t pid, int *status, int options);
#define waitpid vs_waitpid
int vs_kill(pid_t pid, int sig);
#define kill vs_kill
#define killpg(g, s) vs_kill(g, s)
#define setpgid(p, g) 0
#define getpgrp() getpid()
int vs_execv(const char *path, char *const argv[]);
int vs_execvp(const char *file, char *const argv[]);
#define execv vs_execv
#define execvp vs_execvp

/* ---- signals: the CRT has SIGINT SIGILL SIGFPE SIGSEGV SIGTERM SIGABRT; the rest are numbers no one sends ---- */
#define SIGHUP 1
#define SIGQUIT 3
#define SIGTRAP 5
#define SIGBUS 7
#define SIGKILL 9
#define SIGUSR1 10
#define SIGUSR2 12
#define SIGPIPE 13
#define SIGALRM 14
#define SIGCHLD 17
#define SIGCONT 18
#define SIGSTOP 19
#define SIGTSTP 20
#define SIGTTIN 21
#define SIGTTOU 22
#define SIGWINCH 28
#ifndef NSIG
#define NSIG 32
#endif
typedef struct { void *si_addr; int si_signo, si_code; } siginfo_t;
typedef struct { void *ss_sp; int ss_flags; size_t ss_size; } stack_t;
typedef unsigned long long vs_sigset_t;
#define sigset_t vs_sigset_t
struct sigaction {
  void (*sa_handler)(int);
  void (*sa_sigaction)(int, siginfo_t *, void *);
  sigset_t sa_mask;
  int sa_flags;
};
#define SA_SIGINFO 4
#define SA_ONSTACK 0x08000000
#define SA_RESTART 0x10000000
#define SA_RESETHAND 0x80000000
#define SA_NODEFER 0x40000000
#define SIG_BLOCK 0
#define SIG_UNBLOCK 1
#define SIG_SETMASK 2
int vs_sigaction(int sig, const struct sigaction *sa, struct sigaction *old);
#define sigaction(s, a, o) vs_sigaction(s, a, o)
static inline int vs_sigemptyset(sigset_t *s) { *s = 0; return 0; }
static inline int vs_sigfillset(sigset_t *s) { *s = ~0ull; return 0; }
static inline int vs_sigaddset(sigset_t *s, int n) { *s |= 1ull << n; return 0; }
static inline int vs_sigdelset(sigset_t *s, int n) { *s &= ~(1ull << n); return 0; }
static inline int vs_sigismember(const sigset_t *s, int n) { return (int) ((*s >> n) & 1); }
#define sigemptyset vs_sigemptyset
#define sigfillset vs_sigfillset
#define sigaddset vs_sigaddset
#define sigdelset vs_sigdelset
#define sigismember vs_sigismember
#define sigprocmask(h, s, o) 0
#undef pthread_sigmask
#define pthread_sigmask(h, s, o) 0
#define sigaltstack(s, o) ((void) (s), 0)     /* the vectored handler runs on the faulting thread's own stack reserve */
#define posix_spawnattr_setsigmask(a, s) ((void) (a), (void) (s), 0)
#define posix_spawnattr_setsigdefault(a, s) ((void) (a), (void) (s), 0)
#define signal(s, h) vs_signal(s, h)
void (*vs_signal(int s, void (*h)(int)))(int);
const char *vs_strsignal(int s);
#define strsignal vs_strsignal

/* ---- dlopen over LoadLibrary; a module DLL's vs_* bound from the host executable (vsmod_win32_bind) ---- */
#define RTLD_LAZY 1
#define RTLD_NOW 2
#define RTLD_GLOBAL 0x100
#define RTLD_LOCAL 0
#define RTLD_DEFAULT ((void *) 0)
void *dlopen(const char *path, int flags);
void *dlsym(void *h, const char *name);
int dlclose(void *h);
char *dlerror(void);

/* ---- mmap over VirtualAlloc (reserve PROT_NONE, commit by mprotect) and MapViewOfFile ---- */
#define PROT_NONE 0
#define PROT_READ 1
#define PROT_WRITE 2
#define PROT_EXEC 4
#define MAP_SHARED 1
#define MAP_PRIVATE 2
#define MAP_FIXED 0x10
#define MAP_ANONYMOUS 0x20
#define MAP_ANON MAP_ANONYMOUS
#define MAP_NORESERVE 0x4000
#define MAP_POPULATE 0x8000
#define MAP_FAILED ((void *) -1)
#define MADV_DONTNEED 4
#define MADV_WILLNEED 3
void *mmap(void *addr, size_t len, int prot, int flags, int fd, int64_t off);
int munmap(void *addr, size_t len);
int mprotect(void *addr, size_t len, int prot);
#define madvise(a, l, f) 0
/* THE MAPPED SNAPSHOT (Windows 10 1803+: VirtualAlloc2 placeholders and MapViewOfFile3, looked up at run time):
 * vs_window_split makes a memory window two reservations, [0, first) and the rest, so the first can be remade alone
 * (0: not split, one reservation as before; -1: the window lost). vs_map_snapshot maps a snapshot file copy-on-write
 * over [0, flen) of the first reservation (1), or leaves [0, committed) committed for the read-in path (0), or -1 (the
 * window lost: the caller stops). */
int vs_window_split(void *base, size_t total, size_t first, size_t committed);
int vs_map_snapshot(void *base, int fd, size_t flen, size_t committed);
long vs_written_pages(void *base, size_t len, void **out, size_t cap);   /* -1: not watched (MEM_WRITE_WATCH) */

/* ---- sysconf, rlimit ---- */
#define _SC_NPROCESSORS_ONLN 84
#define _SC_NPROCESSORS_CONF 83
#define _SC_PAGESIZE 30
#define _SC_PAGE_SIZE 30
long vs_sysconf(int name);
#define sysconf vs_sysconf

/* ---- poll over PeekNamedPipe / WSAPoll; sockets are not CRT fds, so the net family answers ENOSYS (inventory #22) ---- */
#ifndef POLLRDNORM
#define POLLRDNORM 0x0100
#endif
typedef unsigned long nfds_t;
#define poll vs_poll
int vs_poll(struct pollfd *fds, nfds_t n, int timeout_ms);
#define socket(d, t, p) vs_nosock()
#define accept(s, a, l) vs_nosock()
#define accept4(s, a, l, f) vs_nosock()
#define SOCK_CLOEXEC 0
#define SOCK_NONBLOCK 0
#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0
#endif
int vs_nosock(void);
#define send(s, b, n, f) vs_nosock()
#define setsockopt(s, l, o, v, n) vs_nosock()
#define getsockopt(s, l, o, v, n) vs_nosock()
#define connect(s, a, n) vs_nosock()
#define VS_NARG6(_1, _2, _3, _4, _5, _6, N, ...) N
#define bind(...) VS_NARG6(__VA_ARGS__, vs_bind_loader, vs_bind_x5, vs_bind_x4, vs_bind_sock, vs_bind_x2, vs_bind_x1, x)(__VA_ARGS__)
#define vs_bind_sock(s, a, n) vs_nosock()   /* vs-load.c has a 6-argument bind of its own: that one is renamed, not stubbed */
#define vs_bind_loader (bind)
#define listen(s, n) vs_nosock()
#define getsockname(s, a, n) vs_nosock()
#define shutdown(s, h) vs_nosock()
#define recv(s, b, n, f) vs_nosock()

/* ---- the rest ---- */
#define strndup vs_strndup
char *vs_strndup(const char *s, size_t n);
#define memmem vs_memmem
void *vs_memmem(const void *h, size_t hn, const void *n, size_t nn);
#define getrandom(b, n, f) vs_getrandom(b, n)
ssize_t vs_getrandom(void *buf, size_t n);
#define GRND_NONBLOCK 1
#define VS_CP_SEP ";"
#define VS_DEFAULT_CC "gcc"
#define VS_PATH_LIST_SEP ';'
#define VS_LIBJVM "bin/server/jvm.dll"
#define getentropy(b, n) (vs_getentropy(b, n) == (ssize_t) (n) ? 0 : -1)
ssize_t vs_getentropy(void *buf, size_t n);
typedef struct { const char *dli_fname; void *dli_fbase; const char *dli_sname; void *dli_saddr; } Dl_info;
int dladdr(const void *addr, Dl_info *info);
int vs_pselect(int n, fd_set *r, fd_set *w, fd_set *e, const struct timespec *ts, const sigset_t *mask);
#define pselect vs_pselect
int backtrace(void **bt, int n);
#define localtime_r(t, tm) (localtime_s((tm), (t)) == 0 ? (tm) : 0)
#define gmtime_r(t, tm) (gmtime_s((tm), (t)) == 0 ? (tm) : 0)
int vs_asprintf(char **out, const char *fmt, ...);
#define asprintf vs_asprintf
/* THE WASI PATH BOUNDARY: a guest (POSIX paths, "/" preopened as "/") names the drive path C:/x as /C:/x. Env values
 * the loader hands a guest are given that form (vs_guest_env: a value that is one drive path); a guest's argv and env
 * for a host process are given back the host's (vs_host_paths: /C:/ at the start, after '=', or after a two-char
 * option such as -I). MEASURED 2026-11-30 9:17 PM ET, windows-latest (Actions run 46558703874): a guest handed
 * D:/a/… took it as relative ("no such program file: D:/a/valuescript/valuescript/src/vs/main/front.vs"). */
const char *vs_guest_env(const char *kv);
void vs_host_paths(char *s);
/* TMPDIR, the POSIX scratch every tool here reads (else "/tmp", which is no directory on Windows): when unset, the
 * user's temp directory (GetTempPath), '/'-separated. MEASURED 2026-11-30 11:23 PM ET, windows-latest (Actions run
 * 46570275533): the front rebuilt, then the -e compile died "proc: a temporary file: No such file or directory"
 * (vs-bridge.h tmpfd: "/tmp/vs-load.XXXXXX") */
void vs_default_tmpdir(void);
#endif
