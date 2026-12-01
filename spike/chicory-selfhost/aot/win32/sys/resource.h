#include "../vs_platform.h"
#ifndef VS_WIN32_RESOURCE_H
#define VS_WIN32_RESOURCE_H
typedef unsigned long long rlim_t;
struct rlimit { rlim_t rlim_cur, rlim_max; };
struct rusage { struct timeval ru_utime, ru_stime; long ru_maxrss; };
#define RLIMIT_STACK 3
#define RLIMIT_NOFILE 7
#define RLIMIT_AS 9
#define RLIM_INFINITY (~0ull)
#define RUSAGE_SELF 0
#define RUSAGE_CHILDREN (-1)
#define PRIO_PROCESS 0
#define PRIO_PGRP 1
#define PRIO_USER 2
int vs_setpriority(int which, int who, int prio);
#define setpriority vs_setpriority
#define getpriority(w, i) 0
static inline int getrlimit(int r, struct rlimit *l) { (void) r; l->rlim_cur = l->rlim_max = RLIM_INFINITY; return 0; }
static inline int setrlimit(int r, const struct rlimit *l) { (void) r; (void) l; return 0; }
int vs_getrusage(int who, struct rusage *u);
#define getrusage vs_getrusage
#endif
