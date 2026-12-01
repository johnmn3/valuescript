@echo off
rem vs.cmd - the `vs` command on Windows (docs/release/WINDOWS-GATE.md). It runs the native `vs` (vs.exe, built from
rem spike/chicory-selfhost/aot/vs.c) and nothing else: no bash, no other engine. When vs.exe is absent it says so and
rem exits 69; it never falls back.
setlocal
rem the path is held in "vscmd_exe", not a VS_ name: every VS_* variable is in the mesh snapshot's key (vs-embed-native-mesh.c
rem mboot_env_key), so a VS_EXE here made a run through vs.cmd and one of vs.exe itself two boots (Actions run 46611397494)
set "vscmd_exe=%~dp0..\spike\chicory-selfhost\aot\out\vs.exe"
if not exist "%vscmd_exe%" goto absent
"%vscmd_exe%" %*
exit /b %ERRORLEVEL%
:absent
>&2 echo vs: the native engine is not built: "%vscmd_exe%" is absent. Build or fetch it (docs/release/WINDOWS-GATE.md); no other engine is tried.
exit /b 69
