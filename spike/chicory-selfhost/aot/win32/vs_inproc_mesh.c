/* win32/vs_inproc_mesh.c — THE WARM -e ON WINDOWS RUNS IN vs.exe (coordinator 2026-11-30 11:54 PM ET: "vs.exe loads the
 * cached module itself"). Actions run 46583612951: a warm `vs -e "(+ 1 2 3)"` took 95 ms against the gate's 50, its
 * vs.exe spawning vs-embed-native.exe (CreateProcess, and the second image's load, under Windows' file filters).
 * Windows' vs.exe links the native embedder's mesh (vs-embed-native.c, its main renamed) and vs.c's eval_fast calls it
 * in-process when the run-e entry's embedder is this engine's own out/vs-embed-native.exe — the same sources, built in
 * the same gate. Every _exit of the embedder's runtime goes to vs.c's vs_inproc_exit, which prints the run's output as
 * eval_fast prints a spawned mesh's, then exits. Windows only: no Linux source changes; Linux spawns as before. */
#ifndef _WIN32
#error "win32/vs_inproc_mesh.c is Windows' vs.exe's"
#endif
#include <unistd.h>
#include <stdlib.h>
__attribute__((noreturn)) void vs_inproc_exit(int code);
#define _exit vs_inproc_exit
#define main vsen_main
#include "../vs-embed-native.c"
#undef main
#undef _exit
/* the system timer at 1 ms while the mesh runs (Windows' default tick is 15.6 ms: every timed wait, Sleep and
 * condition-variable timeout in the runtime rounds up to it; the timer is restored at process exit) */
#include <mmsystem.h>
/* VS_MESH_TIME: when the mesh is entered, from the process's creation (vs.c's marks end at "entry held"; run 46629813872's
 * fresh-cache second run printed its output 14 ms past entry held + the mesh's own main_end, the restored cache's 1 ms) */
static double inproc_ms(void) {
  FILETIME c, e, k, u, now;
  if (!GetProcessTimes(GetCurrentProcess(), &c, &e, &k, &u)) return -1;
  GetSystemTimePreciseAsFileTime(&now);
  ULARGE_INTEGER a = {.LowPart = c.dwLowDateTime, .HighPart = c.dwHighDateTime}, b = {.LowPart = now.dwLowDateTime, .HighPart = now.dwHighDateTime};
  return (double) (b.QuadPart - a.QuadPart) / 1e4;
}
int vs_inproc_mesh(int argc, char **argv) {
  timeBeginPeriod(1);
  if (getenv("VS_MESH_TIME")) fprintf(stderr, "vs: time mesh entered %.1f ms\n", inproc_ms());
  return mesh_main(argc, argv);
}
