# jank wasm32-wasip1 AOT runtime — the recipe (rules_vs jank leg; Bazel build-out W4-C).
#
# Builds libjank-wasm-runtime.a: jank's AOT ("static") runtime — libjank-common + libjank-static, i.e. the
# reader/runtime and the JIT-free stubs jank itself ships for --runtime static — plus clojure.core /
# clojure.string / clojure.walk (C++ the pinned jank compiler generated, JANK_CORE_CPP_DIR) and the
# third-party pieces they need (bdwgc with its WASI port, folly's small runtime subset, miniz/zip).
# Header-only deps (immer, boost-preprocessor, boost-multiprecision, stduuid, nlohmann/json) are include
# paths. NOT built: libjank-compiler (analyzer/codegen), libjank-dynamic (JIT), CppInterOp/clang/LLVM,
# cpptrace (no WASI unwinder), nREPL, isocline, nanobench — an AOT-only program reaches none of them.
#
# Pins: jank f3d82d65 (the 0.1-alpha deb's tree: its 238 installed headers and 31 .jank sources are
# byte-identical to f3d82d65), patched by patches/jank-f3d82d65-wasm32-wasip1.patch; compiler wasi-sdk 24
# (clang 18.1.2) over the overlay sysroot (wasi-sdk-24-p1-eh.cmake, README.md).
#
#   cmake -S <this dir> -B <build> -G Ninja -DCMAKE_TOOLCHAIN_FILE=<this dir>/wasi-sdk-24-p1-eh.cmake \
#         -DWASI_SDK_PREFIX=<wasi-sdk 24> -DWASI_SYSROOT=<overlay sysroot> \
#         -DJANK_SOURCE_DIR=<jank @ f3d82d65, patched>/compiler+runtime -DJANK_CORE_CPP_DIR=<generated core C++>
#   cmake --build <build> && cmake --install <build> --prefix <out>
cmake_minimum_required(VERSION 3.20)
project(jank_wasm_runtime C CXX)

foreach(v JANK_SOURCE_DIR JANK_CORE_CPP_DIR)
  if(NOT ${v})
    message(FATAL_ERROR "set -D${v}=…")
  endif()
endforeach()
set(J ${JANK_SOURCE_DIR})
set(T ${J}/third-party)

# ---- bdwgc (jank's pinned fork; WASI port in include/private/gcconfig.h) ----
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(GC_BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)  # bdwgc has its own switch; a libgc.so cannot link on wasip1
set(enable_cplusplus ON CACHE BOOL "" FORCE)
set(build_cord OFF CACHE BOOL "" FORCE)
set(enable_docs OFF CACHE BOOL "" FORCE)
set(enable_threads OFF CACHE BOOL "" FORCE)        # wasm32-wasip1: one thread
set(enable_large_config ON CACHE BOOL "" FORCE)
set(enable_throw_bad_alloc_library ON CACHE BOOL "" FORCE)
set(enable_gc_debug OFF CACHE BOOL "" FORCE)
set(enable_dynamic_loading OFF CACHE BOOL "" FORCE)
set(enable_munmap OFF CACHE BOOL "" FORCE)
set(install_headers OFF CACHE BOOL "" FORCE)
set(_c_flags_saved "${CMAKE_C_FLAGS}")
set(_cxx_flags_saved "${CMAKE_CXX_FLAGS}")
set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -w")
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -w")
add_subdirectory(${T}/bdwgc bdwgc EXCLUDE_FROM_ALL)
# GC_clear_stack_inner recurses until the *shadow*-stack address reaches its limit; on wasm the
# engine call stack (not the 8 MiB shadow stack) runs out first ("call stack exhausted" in
# GC_clear_stack_inner, provenance in README.md). Clear a fixed small area instead.
foreach(_t gc gctba)
  target_compile_definitions(${_t} PRIVATE ALWAYS_SMALL_CLEAR_STACK)
endforeach()
set(CMAKE_C_FLAGS "${_c_flags_saved}")
set(CMAKE_CXX_FLAGS "${_cxx_flags_saved}")

# ---- jank AOT runtime sources (jank f3d82d65 CMakeLists.txt: jank_common_lib + jank_static_lib) ----
set(jank_common_sources
  ${J}/src/cpp/jtl/panic.cpp
  ${J}/src/cpp/jtl/assert.cpp
  ${J}/src/cpp/jtl/string_builder.cpp
  ${J}/src/cpp/jtl/utf8.cpp
  ${J}/src/cpp/jtl/terminal.cpp
  ${J}/src/cpp/jank/c_api.cpp
  ${J}/src/cpp/jank/hash.cpp
  ${J}/src/cpp/jank/util/cli.cpp
  ${J}/src/cpp/jank/util/environment.cpp
  ${J}/src/cpp/jank/util/scope_exit.cpp
  ${J}/src/cpp/jank/util/escape.cpp
  ${J}/src/cpp/jank/util/string.cpp
  ${J}/src/cpp/jank/util/fmt.cpp
  ${J}/src/cpp/jank/util/fmt/print.cpp
  ${J}/src/cpp/jank/util/path.cpp
  ${J}/src/cpp/jank/util/try.cpp
  ${J}/src/cpp/jank/profile/time.cpp
  ${J}/src/cpp/jank/error.cpp
  ${J}/src/cpp/jank/error/report.cpp
  ${J}/src/cpp/jank/error/aot.cpp
  ${J}/src/cpp/jank/error/lex.cpp
  ${J}/src/cpp/jank/error/parse.cpp
  ${J}/src/cpp/jank/error/analyze.cpp
  ${J}/src/cpp/jank/error/runtime.cpp
  ${J}/src/cpp/jank/error/system.cpp
  ${J}/src/cpp/jank/error/codegen.cpp
  ${J}/src/cpp/jank/read/source.cpp
  ${J}/src/cpp/jank/read/lex.cpp
  ${J}/src/cpp/jank/read/parse.cpp
  ${J}/src/cpp/jank/read/reparse.cpp
  ${J}/src/cpp/jank/runtime/detail/type.cpp
  ${J}/src/cpp/jank/runtime/core.cpp
  ${J}/src/cpp/jank/runtime/core/equal.cpp
  ${J}/src/cpp/jank/runtime/core/to_string.cpp
  ${J}/src/cpp/jank/runtime/core/seq.cpp
  ${J}/src/cpp/jank/runtime/core/array.cpp
  ${J}/src/cpp/jank/runtime/core/munge.cpp
  ${J}/src/cpp/jank/runtime/core/math.cpp
  ${J}/src/cpp/jank/runtime/core/meta.cpp
  ${J}/src/cpp/jank/runtime/core/call.cpp
  ${J}/src/cpp/jank/runtime/sequence_range.cpp
  ${J}/src/cpp/jank/runtime/module/loader.cpp
  ${J}/src/cpp/jank/runtime/object.cpp
  ${J}/src/cpp/jank/runtime/detail/native_array_map.cpp
  ${J}/src/cpp/jank/runtime/detail/native_array_blocking_queue.cpp
  ${J}/src/cpp/jank/runtime/context.cpp
  ${J}/src/cpp/jank/runtime/rtti.cpp
  ${J}/src/cpp/jank/runtime/lazy_meta.cpp
  ${J}/src/cpp/jank/runtime/ns.cpp
  ${J}/src/cpp/jank/runtime/var.cpp
  ${J}/src/cpp/jank/runtime/obj/array.cpp
  ${J}/src/cpp/jank/runtime/obj/nil.cpp
  ${J}/src/cpp/jank/runtime/obj/number.cpp
  ${J}/src/cpp/jank/runtime/obj/native_function_wrapper.cpp
  ${J}/src/cpp/jank/runtime/obj/jit_function.cpp
  ${J}/src/cpp/jank/runtime/obj/jit_variadic_function.cpp
  ${J}/src/cpp/jank/runtime/obj/jit_closure.cpp
  ${J}/src/cpp/jank/runtime/obj/jit_variadic_closure.cpp
  # src/cpp/jank/runtime/obj/deferred_cpp_function.cpp: JIT-only (clang::Value C++ interop), not in an AOT build
  ${J}/src/cpp/jank/runtime/obj/multi_function.cpp
  ${J}/src/cpp/jank/runtime/obj/native_pointer_wrapper.cpp
  ${J}/src/cpp/jank/runtime/obj/symbol.cpp
  ${J}/src/cpp/jank/runtime/obj/keyword.cpp
  ${J}/src/cpp/jank/runtime/obj/tagged_literal.cpp
  ${J}/src/cpp/jank/runtime/obj/re_pattern.cpp
  ${J}/src/cpp/jank/runtime/obj/re_matcher.cpp
  ${J}/src/cpp/jank/runtime/obj/uuid.cpp
  ${J}/src/cpp/jank/runtime/obj/inst.cpp
  ${J}/src/cpp/jank/runtime/obj/opaque_box.cpp
  ${J}/src/cpp/jank/runtime/obj/character.cpp
  ${J}/src/cpp/jank/runtime/obj/big_integer.cpp
  ${J}/src/cpp/jank/runtime/obj/big_decimal.cpp
  ${J}/src/cpp/jank/runtime/obj/persistent_list.cpp
  ${J}/src/cpp/jank/runtime/obj/persistent_vector.cpp
  ${J}/src/cpp/jank/runtime/obj/persistent_vector_sequence.cpp
  ${J}/src/cpp/jank/runtime/obj/persistent_array_map.cpp
  ${J}/src/cpp/jank/runtime/obj/transient_array_map.cpp
  ${J}/src/cpp/jank/runtime/obj/persistent_hash_map.cpp
  ${J}/src/cpp/jank/runtime/obj/transient_hash_map.cpp
  ${J}/src/cpp/jank/runtime/obj/persistent_sorted_map.cpp
  ${J}/src/cpp/jank/runtime/obj/transient_sorted_map.cpp
  ${J}/src/cpp/jank/runtime/obj/detail/base_persistent_map.cpp
  ${J}/src/cpp/jank/runtime/obj/detail/base_persistent_map_sequence.cpp
  ${J}/src/cpp/jank/runtime/obj/transient_vector.cpp
  ${J}/src/cpp/jank/runtime/obj/persistent_hash_set.cpp
  ${J}/src/cpp/jank/runtime/obj/transient_hash_set.cpp
  ${J}/src/cpp/jank/runtime/obj/persistent_sorted_set.cpp
  ${J}/src/cpp/jank/runtime/obj/transient_sorted_set.cpp
  ${J}/src/cpp/jank/runtime/obj/persistent_string.cpp
  ${J}/src/cpp/jank/runtime/obj/persistent_string_sequence.cpp
  ${J}/src/cpp/jank/runtime/obj/cons.cpp
  ${J}/src/cpp/jank/runtime/obj/range.cpp
  ${J}/src/cpp/jank/runtime/obj/integer_range.cpp
  ${J}/src/cpp/jank/runtime/obj/repeat.cpp
  ${J}/src/cpp/jank/runtime/obj/ratio.cpp
  ${J}/src/cpp/jank/runtime/obj/iterator.cpp
  ${J}/src/cpp/jank/runtime/obj/lazy_sequence.cpp
  ${J}/src/cpp/jank/runtime/obj/chunk_buffer.cpp
  ${J}/src/cpp/jank/runtime/obj/array_chunk.cpp
  ${J}/src/cpp/jank/runtime/obj/chunked_cons.cpp
  ${J}/src/cpp/jank/runtime/obj/detail/iterator_sequence.cpp
  ${J}/src/cpp/jank/runtime/obj/native_array_sequence.cpp
  ${J}/src/cpp/jank/runtime/obj/native_vector_sequence.cpp
  ${J}/src/cpp/jank/runtime/obj/atom.cpp
  ${J}/src/cpp/jank/runtime/obj/volatile.cpp
  ${J}/src/cpp/jank/runtime/obj/delay.cpp
  ${J}/src/cpp/jank/runtime/obj/future.cpp
  ${J}/src/cpp/jank/runtime/obj/promise.cpp
  ${J}/src/cpp/jank/runtime/obj/reduced.cpp
  ${J}/src/cpp/jank/runtime/obj/reader_conditional.cpp
  ${J}/src/cpp/jank/runtime/obj/exception_info.cpp
  ${J}/src/cpp/jank/runtime/behavior/metadatable.cpp
  ${J}/src/cpp/jank/codegen/api.cpp
  ${J}/src/cpp/jank/aot/resource.cpp
  ${J}/src/cpp/clojure/string_native.cpp
  ${J}/src/cpp/clojure/data/json_native.cpp
)
set(jank_static_sources
  ${J}/src/cpp/jank/error/report_static.cpp
  ${J}/src/cpp/jank/c_api_static.cpp
  ${J}/src/cpp/jank/util/environment_static.cpp
  ${J}/src/cpp/jank/runtime/module/loader_static.cpp
  ${J}/src/cpp/jank/runtime/context_static.cpp
  ${J}/src/cpp/jank/runtime/ns_static.cpp
  ${J}/src/cpp/jank/jit/object_static.cpp
  ${J}/src/cpp/jank/jit/processor_static.cpp
  ${J}/src/cpp/jank/codegen/api_static.cpp
  ${J}/src/cpp/jank/util/uncompress.cpp
)
set(folly_sources   # jank f3d82d65 cmake/dependency/folly.cmake (non-Windows)
  ${T}/folly/folly/ScopeGuard.cpp
  ${T}/folly/folly/SharedMutex.cpp
  ${T}/folly/folly/concurrency/CacheLocality.cpp
  ${T}/folly/folly/synchronization/ParkingLot.cpp
  ${T}/folly/folly/synchronization/SanitizeThread.cpp
  ${T}/folly/folly/lang/SafeAssert.cpp
  ${T}/folly/folly/lang/ToAscii.cpp
  ${T}/folly/folly/system/ThreadId.cpp
  ${T}/folly/folly/system/AtFork.cpp
  ${T}/folly/folly/detail/Futex.cpp
  ${T}/folly/folly/memory/folly_stubs.cpp
)
file(GLOB_RECURSE jank_core_sources CONFIGURE_DEPENDS ${JANK_CORE_CPP_DIR}/*.cpp)
list(SORT jank_core_sources)
if(NOT jank_core_sources)
  message(FATAL_ERROR "no generated core C++ under ${JANK_CORE_CPP_DIR}")
endif()

add_library(jank_wasm_runtime STATIC
  ${jank_common_sources} ${jank_static_sources} ${folly_sources} ${jank_core_sources}
  ${T}/zip/src/zip.c
  $<TARGET_OBJECTS:gc> $<TARGET_OBJECTS:gctba>)
set_target_properties(jank_wasm_runtime PROPERTIES OUTPUT_NAME jank-wasm-runtime)
target_include_directories(jank_wasm_runtime PUBLIC ${J}/include/cpp)
target_include_directories(jank_wasm_runtime SYSTEM PUBLIC
  ${T}/folly ${T}/bdwgc/include ${T}/immer ${T}/zip/src ${T}/boost-preprocessor/include
  ${T}/boost-multiprecision/include ${T}/stduuid/include ${T}/json/include)
set(jank_wasm_cxx_flags
  -std=gnu++20 -frtti -fexceptions -O2 -DNDEBUG -w
  -DJANK_VERSION="jank-0.1-alpha" -DJANK_CMAKE_BUILD_TYPE="Release"
  -DIMMER_HAS_LIBGC=1 -DIMMER_TAGGED_NODE=0 -DHAVE_CXX14=1
  -DFOLLY_HAVE_JEMALLOC=0 -DFOLLY_HAVE_TCMALLOC=0 -DFOLLY_ASSUME_NO_JEMALLOC=1 -DFOLLY_ASSUME_NO_TCMALLOC=1
  # AOT-only: no JIT, no clang on the target; these name the absent host pieces for diagnostics only
  -DJANK_RESOURCE_DIR="" -DJANK_CLANG_PATH="" -DJANK_CLANG_MAJOR_VERSION="" -DJANK_CLANG_RESOURCE_DIR=""
  -DJANK_CLANG_PREFIX="" -DJANK_JIT_FLAGS="" -DJANK_AOT_FLAGS="")
target_compile_options(jank_wasm_runtime PRIVATE $<$<COMPILE_LANGUAGE:CXX>:${jank_wasm_cxx_flags}>
  $<$<COMPILE_LANGUAGE:C>:-O2 -w>)
# the generated core libraries are large straight-line init code; jank builds them at -O3 natively, -O1 here
# host-generated C++ spells host integer types (usize = unsigned long long on x86_64) in brace-inits;
# on wasm32 usize is unsigned long, so the (value-preserving) narrowing is allowed, not an error
set_source_files_properties(${jank_core_sources} PROPERTIES COMPILE_OPTIONS "-O1;-Wno-c++11-narrowing")

install(TARGETS jank_wasm_runtime ARCHIVE DESTINATION lib)
install(DIRECTORY ${J}/include/cpp/ DESTINATION include)
foreach(d folly/folly bdwgc/include immer/immer boost-preprocessor/include/boost boost-multiprecision/include/boost
          stduuid/include json/include/nlohmann)
  get_filename_component(_leaf ${d} NAME)
  if(_leaf STREQUAL "include")
    install(DIRECTORY ${T}/${d}/ DESTINATION include)
  else()
    install(DIRECTORY ${T}/${d} DESTINATION include)
  endif()
endforeach()
