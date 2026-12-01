#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>
#include <stdarg.h>
#include <spawn.h>
static double now(void){struct timespec t;clock_gettime(CLOCK_REALTIME,&t);return t.tv_sec%1000+t.tv_nsec/1e9;}
static double t0;
static void lg(const char*fmt,...){const char*f=getenv("TR_LOG");if(!f)return;int fd=open(f,O_WRONLY|O_APPEND|O_CREAT,0644);if(fd<0)return;char b[4096];int n=snprintf(b,sizeof b,"%.4f %d ",now(),getpid());va_list a;va_start(a,fmt);n+=vsnprintf(b+n,sizeof b-n,fmt,a);va_end(a);if(n>(int)sizeof b-2)n=sizeof b-2;b[n++]='\n';write(fd,b,n);close(fd);}
__attribute__((constructor)) static void st(void){t0=now();char c[512]={0};int fd=open("/proc/self/cmdline",O_RDONLY);int n=fd>=0?read(fd,c,511):0;if(fd>=0)close(fd);for(int i=0;i<n-1;i++)if(!c[i])c[i]=' ';lg("START ppid=%d %s",getppid(),c);}
__attribute__((destructor)) static void en(void){lg("END %.4fs",now()-t0);}
static void args(const char*k,const char*p,char*const*av){char b[2000];int n=0;for(int i=0;av&&av[i]&&n<1900;i++)n+=snprintf(b+n,2000-n,"%s ",av[i]);b[n]=0;lg("%s %s :: %s",k,p,b);}
int execve(const char*p,char*const a[],char*const e[]){args("EXECVE",p,a);int(*r)(const char*,char*const*,char*const*)=dlsym(RTLD_NEXT,"execve");return r(p,a,e);}
int execv(const char*p,char*const a[]){args("EXECV",p,a);int(*r)(const char*,char*const*)=dlsym(RTLD_NEXT,"execv");return r(p,a);}
int posix_spawn(pid_t*pid,const char*p,const posix_spawn_file_actions_t*fa,const posix_spawnattr_t*at,char*const a[],char*const e[]){args("SPAWN",p,a);int(*r)(pid_t*,const char*,const posix_spawn_file_actions_t*,const posix_spawnattr_t*,char*const*,char*const*)=dlsym(RTLD_NEXT,"posix_spawn");return r(pid,p,fa,at,a,e);}
int posix_spawnp(pid_t*pid,const char*p,const posix_spawn_file_actions_t*fa,const posix_spawnattr_t*at,char*const a[],char*const e[]){args("SPAWNP",p,a);int(*r)(pid_t*,const char*,const posix_spawn_file_actions_t*,const posix_spawnattr_t*,char*const*,char*const*)=dlsym(RTLD_NEXT,"posix_spawnp");return r(pid,p,fa,at,a,e);}
