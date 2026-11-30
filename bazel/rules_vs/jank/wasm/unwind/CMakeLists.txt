# libunwind for wasm32-wasip1 with Wasm exception handling (rules_vs jank leg; W4-C).
#
# llvmorg-18.1.2's libunwind carries the Wasm-EH unwinder (src/Unwind-wasm.c) but its CMake/config only
# admits native register-unwinding targets (__libunwind_config.h: "Unsupported architecture." for wasm32).
# Wasm EH needs only the _Unwind_* entry points of Unwind-wasm.c — the same single-source library
# Emscripten and wasi-sdk >= 25 ship — so this builds exactly that, from the pinned LLVM source.
#
#   cmake -S <this dir> -B <build> -DCMAKE_TOOLCHAIN_FILE=../wasi-sdk-24-p1-eh.cmake \
#         -DWASI_SDK_PREFIX=<wasi-sdk 24> -DWASI_SYSROOT=<overlay sysroot> -DLLVM_SOURCE_DIR=<llvm-project @ llvmorg-18.1.2>
cmake_minimum_required(VERSION 3.20)
project(jank_wasm_unwind C)
if(NOT LLVM_SOURCE_DIR)
  message(FATAL_ERROR "set -DLLVM_SOURCE_DIR=<llvm-project checkout at llvmorg-18.1.2>")
endif()
add_library(unwind STATIC ${LLVM_SOURCE_DIR}/libunwind/src/Unwind-wasm.c)
target_include_directories(unwind PRIVATE ${LLVM_SOURCE_DIR}/libunwind/include)
# config.h's _LIBUNWIND_IS_NATIVE_ONLY branch has no wasm32 row; the multi-target branch only sizes
# unw_context_t, which Unwind-wasm.c never uses.
target_compile_options(unwind PRIVATE -std=c11 -O2 -fwasm-exceptions -funwind-tables -D_LIBUNWIND_HIDE_SYMBOLS)
install(TARGETS unwind ARCHIVE DESTINATION lib/wasm32-wasip1)
