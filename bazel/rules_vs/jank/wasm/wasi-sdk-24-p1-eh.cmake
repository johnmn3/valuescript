# wasi-sdk-24-p1-eh.cmake — CMake toolchain for the jank wasm32-wasip1 runtime (rules_vs jank leg; W4-C).
#
# wasi-sdk 24 (clang 18.1.2, pinned by digest as @sister_wasi_sdk) compiles; the sysroot is the jank
# overlay sysroot (WASI_SYSROOT): wasi-sdk 24's sysroot with wasi-libc rebuilt at a05277a (THREAD_MODEL=single
# + the stub pthread library of wasi-libc #518) and libc++/libc++abi/libunwind rebuilt from llvmorg-18.1.2
# with C++ exceptions (-fwasm-exceptions) and the pthread API on. See jank/wasm/README.md for the recipe.
#
# Inputs (cache variables): WASI_SDK_PREFIX — the wasi-sdk 24 root; WASI_SYSROOT — the sysroot to use.
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES WASI_SDK_PREFIX WASI_SYSROOT)
set(CMAKE_SYSTEM_NAME WASI)
set(CMAKE_SYSTEM_VERSION 1)
set(CMAKE_SYSTEM_PROCESSOR wasm32)
set(triple wasm32-wasip1)
if(NOT WASI_SDK_PREFIX)
  message(FATAL_ERROR "set -DWASI_SDK_PREFIX=<wasi-sdk 24 root>")
endif()
if(NOT WASI_SYSROOT)
  set(WASI_SYSROOT "${WASI_SDK_PREFIX}/share/wasi-sysroot")
endif()
set(CMAKE_C_COMPILER ${WASI_SDK_PREFIX}/bin/clang)
set(CMAKE_CXX_COMPILER ${WASI_SDK_PREFIX}/bin/clang++)
set(CMAKE_ASM_COMPILER ${WASI_SDK_PREFIX}/bin/clang)
set(CMAKE_AR ${WASI_SDK_PREFIX}/bin/llvm-ar)
set(CMAKE_RANLIB ${WASI_SDK_PREFIX}/bin/llvm-ranlib)
set(CMAKE_NM ${WASI_SDK_PREFIX}/bin/llvm-nm)
set(CMAKE_C_COMPILER_TARGET ${triple})
set(CMAKE_CXX_COMPILER_TARGET ${triple})
set(CMAKE_ASM_COMPILER_TARGET ${triple})
set(CMAKE_SYSROOT ${WASI_SYSROOT})
# clang 18 does not predefine __USING_WASM_EXCEPTIONS__ under -fwasm-exceptions (Emscripten's driver does);
# libunwind (Unwind-wasm.c), libc++abi and <cxxabi.h> all key the Wasm-EH ABI on it, so every TU defines it.
# reproducible objects: no build paths in debug info or __FILE__
set(_wasi_eh_flags "-fwasm-exceptions -D__USING_WASM_EXCEPTIONS__ -D_WASI_EMULATED_PTHREAD -D_WASI_EMULATED_MMAN -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_PROCESS_CLOCKS -ffile-prefix-map=${CMAKE_SOURCE_DIR}=. -no-canonical-prefixes")
set(CMAKE_C_FLAGS_INIT "${_wasi_eh_flags}")
set(CMAKE_CXX_FLAGS_INIT "${_wasi_eh_flags}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
