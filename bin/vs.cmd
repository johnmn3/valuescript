@echo off
rem vs.cmd - the `vs` command on Windows (docs/release/WINDOWS-GATE.md). It runs the native `vs` (vs.exe, built from
rem spike/chicory-selfhost/aot/vs.c) and nothing else: no bash, no other engine. When vs.exe is absent it says so and
rem exits 69; it never falls back.
setlocal
set "VS_EXE=%~dp0..\spike\chicory-selfhost\aot\out\vs.exe"
if not exist "%VS_EXE%" goto absent
"%VS_EXE%" %*
exit /b %ERRORLEVEL%
:absent
>&2 echo vs: the native engine is not built: "%VS_EXE%" is absent. Build or fetch it (docs/release/WINDOWS-GATE.md); no other engine is tried.
exit /b 69
