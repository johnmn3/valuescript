# toolchain/cc-wasm/build-llvm-wasm.cmake — builds clang+lld as ONE wasm32-wasip1 multicall module (llvm.wasm)
# with the X86, AArch64 and WebAssembly backends. No bash, no python: run it with
#
#   cmake -DWORK=<scratch dir> [-DJOBS=8] [-DLTO=ON] [-DHOST_CC=cc -DHOST_CXX=c++] -P toolchain/cc-wasm/build-llvm-wasm.cmake
#
# Recipe: YoWASP/clang build.sh @ codeberg.org/YoWASP/clang 36ccffbca647c590fe607a5221cfd8a9b0127aa4 (ISC), same
# options, ONE change: LLVM_TARGETS_TO_BUILD = X86;AArch64;WebAssembly (upstream: WebAssembly).
# Pins (PIN.md): llvm-project = github llvm/llvm-project fc4aad7b5d + YoWASP patch a8982d303c (sha256 33703def…)
# (commit id and patch sha256 = content pins); wasi-sdk 32 tarball sha256 55fc523e….
# Needs on PATH: cmake >= 3.20, ninja, git, a host C/C++ compiler (for the native tblgens). ~40 GB scratch with LTO=OFF.
# Output: ${WORK}/out/llvm.wasm, ${WORK}/out/resource/ (clang resource headers), ${WORK}/out/RECEIPT.txt.
cmake_minimum_required(VERSION 3.20)
if(NOT WORK)
  message(FATAL_ERROR "pass -DWORK=<scratch dir>")
endif()
if(NOT JOBS)
  cmake_host_system_information(RESULT JOBS QUERY NUMBER_OF_LOGICAL_CORES)
endif()
if(NOT DEFINED LTO)
  set(LTO ON)
endif()
set(WASI_URL https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-32/wasi-sdk-32.0-x86_64-linux.tar.gz)
set(WASI_SHA256 55fc523ebfbc98f69d1034fcfcb83d1ff5610cd9ab7eceef6cd097a30ba4ef93)
set(TARGETS "X86;AArch64;WebAssembly")
file(MAKE_DIRECTORY ${WORK} ${WORK}/out)

function(run)
  string(TIMESTAMP t "%Y-%m-%dT%H:%M:%S")
  message(STATUS "[${t}] ${ARGN}")
  execute_process(COMMAND ${ARGN} RESULT_VARIABLE rc)
  if(NOT rc EQUAL 0)
    message(FATAL_ERROR "failed (${rc}): ${ARGN}")
  endif()
endfunction()

# 1. wasi-sdk 32, sha256-checked
set(WASI ${WORK}/wasi-sdk-32.0-x86_64-linux)
if(NOT EXISTS ${WASI}/bin/clang)
  file(DOWNLOAD ${WASI_URL} ${WORK}/wasi-sdk-32.tgz EXPECTED_HASH SHA256=${WASI_SHA256} SHOW_PROGRESS)
  file(ARCHIVE_EXTRACT INPUT ${WORK}/wasi-sdk-32.tgz DESTINATION ${WORK})
  file(REMOVE ${WORK}/wasi-sdk-32.tgz)
endif()

# 2. llvm-project: upstream llvm/llvm-project (GitHub) at fc4aad7b5d — the parent of YoWASP's a8982d303c, release/22.x,
# 22.1.6 — plus YoWASP's ONE patch on it (a8982d303c "Conditionalize use of POSIX features missing on WASI/WebAssembly",
# committed beside this file, sha256-checked). MEASURED 2026-11-30 19:55 and 20:08 ET: codeberg's git fetch of
# a8982d303c died three tries out of three (curl 92 HTTP/2 CANCEL; GnuTLS -9, -110), so the source is GitHub's mirror.
set(LLVM_BASE fc4aad7b5db3fff421df9a9637605b9ca5667881)
set(LLVM_BASE_REPO https://github.com/llvm/llvm-project)
set(PATCH ${CMAKE_CURRENT_LIST_DIR}/llvm-wasi-a8982d303c.patch)
set(PATCH_SHA256 33703deff0ea234714baa3587303a2ddd01396a95c5941ba6d6605cc3a53765a)
file(SHA256 ${PATCH} psha)
if(NOT psha STREQUAL PATCH_SHA256)
  message(FATAL_ERROR "patch sha256 ${psha}, pinned ${PATCH_SHA256}")
endif()
set(SRC ${WORK}/llvm-src)
if(NOT EXISTS ${SRC}/.r8-patched)
  file(REMOVE_RECURSE ${SRC})
  file(MAKE_DIRECTORY ${SRC})
  run(git -C ${SRC} init -q)
  foreach(try 1 2 3)
    execute_process(COMMAND git -C ${SRC} -c http.version=HTTP/1.1 fetch -q --depth 1 ${LLVM_BASE_REPO} ${LLVM_BASE}
                    RESULT_VARIABLE frc)
    if(frc EQUAL 0)
      break()
    endif()
    message(STATUS "fetch try ${try} failed (${frc})")
  endforeach()
  if(NOT frc EQUAL 0)
    message(FATAL_ERROR "fetch of ${LLVM_BASE} failed three times")
  endif()
  run(git -C ${SRC} checkout -q FETCH_HEAD)
  execute_process(COMMAND git -C ${SRC} rev-parse HEAD OUTPUT_VARIABLE head OUTPUT_STRIP_TRAILING_WHITESPACE)
  if(NOT head STREQUAL LLVM_BASE)
    message(FATAL_ERROR "llvm-src is at ${head}, pinned ${LLVM_BASE}")
  endif()
  run(git -C ${SRC} apply ${PATCH})
  file(WRITE ${SRC}/.r8-patched "${LLVM_BASE} + ${PATCH_SHA256}\n")
endif()

# 3. the WASI toolchain files (as the recipe writes them)
set(CF "--sysroot ${WASI}/share/wasi-sysroot -mcpu=lime1 -D_WASI_EMULATED_MMAN")
set(LF "--sysroot ${WASI}/share/wasi-sysroot -lwasi-emulated-mman -Wl,--max-memory=4294967296 -Wl,-z,stack-size=8388608,--stack-first")
if(LTO)
  string(APPEND CF " -flto")
  string(APPEND LF " -flto -Wl,--strip-all")
else()
  string(APPEND LF " -Wl,--strip-all")
endif()
file(WRITE ${WORK}/Toolchain-WASI-LLVM.cmake
"include(${WASI}/share/cmake/wasi-sdk-p1.cmake)
set(CMAKE_C_FLAGS \"${CF}\")
set(CMAKE_CXX_FLAGS \"${CF}\")
set(CMAKE_EXE_LINKER_FLAGS \"${LF}\")
")

# 4. native tblgens
if(NOT EXISTS ${WORK}/tblgen/bin/clang-tblgen)
  # one host compiler family for C and C++ (MEASURED 2026-11-30 20:29 ET: cc = gcc with c++ = clang++ took clang's
  # warning flags into C compiles: "cc: error: unrecognized command-line option -Wcovered-switch-default")
  if(NOT HOST_CC)
    set(HOST_CC cc)
  endif()
  if(NOT HOST_CXX)
    set(HOST_CXX c++)
  endif()
  run(cmake -G Ninja -B ${WORK}/tblgen -S ${SRC}/llvm -DCMAKE_C_COMPILER=${HOST_CC} -DCMAKE_CXX_COMPILER=${HOST_CXX}
      -DCMAKE_BUILD_TYPE=MinSizeRel -DLLVM_BUILD_RUNTIME=OFF
      -DLLVM_BUILD_TOOLS=OFF -DLLVM_INCLUDE_UTILS=OFF -DLLVM_INCLUDE_RUNTIMES=OFF -DLLVM_INCLUDE_EXAMPLES=OFF
      -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF "-DLLVM_TARGETS_TO_BUILD=${TARGETS}"
      -DLLVM_ENABLE_PROJECTS=clang -DCLANG_BUILD_EXAMPLES=OFF -DCLANG_BUILD_TOOLS=OFF -DCLANG_INCLUDE_TESTS=OFF)
  run(cmake --build ${WORK}/tblgen -j ${JOBS} --target llvm-tblgen --target clang-tblgen)
endif()

# 5. clang+lld for wasm32-wasip1, multicall llvm-driver
set(OPTS
  "-DCMAKE_BUILD_TYPE=MinSizeRel"
  "-DLLVM_ENABLE_ASSERTIONS=ON"
  "-DLLVM_BUILD_SHARED_LIBS=OFF"
  "-DLLVM_ENABLE_PIC=OFF"
  "-DLLVM_BUILD_STATIC=ON"
  "-DLLVM_ENABLE_THREADS=OFF"
  "-DLLVM_BUILD_RUNTIME=OFF"
  "-DLLVM_BUILD_TOOLS=OFF"
  "-DLLVM_INCLUDE_UTILS=OFF"
  "-DLLVM_BUILD_UTILS=OFF"
  "-DLLVM_INCLUDE_RUNTIMES=OFF"
  "-DLLVM_INCLUDE_EXAMPLES=OFF"
  "-DLLVM_INCLUDE_TESTS=OFF"
  "-DLLVM_INCLUDE_BENCHMARKS=OFF"
  "-DLLVM_INCLUDE_DOCS=OFF"
  "-DLLVM_DEFAULT_TARGET_TRIPLE=wasm32-wasip1"
  "-DLLVM_TOOL_BUGPOINT_BUILD=OFF"
  "-DLLVM_TOOL_BUGPOINT_PASSES_BUILD=OFF"
  "-DLLVM_TOOL_DSYMUTIL_BUILD=OFF"
  "-DLLVM_TOOL_DXIL_DIS_BUILD=OFF"
  "-DLLVM_TOOL_GOLD_BUILD=OFF"
  "-DLLVM_TOOL_LLC_BUILD=OFF"
  "-DLLVM_TOOL_LLI_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_AR_BUILD=ON"
  "-DLLVM_TOOL_LLVM_AS_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_AS_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_BCANALYZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_CAT_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_CFI_VERIFY_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_CONFIG_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_COV_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_CVTRES_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_CXXDUMP_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_CXXFILT_BUILD=ON"
  "-DLLVM_TOOL_LLVM_CXXMAP_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_C_TEST_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_DEBUGINFOD_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_DEBUGINFOD_FIND_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_DEBUGINFO_ANALYZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_DIFF_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_DIS_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_DIS_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_DLANG_DEMANGLE_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_DRIVER_BUILD=ON"
  "-DLLVM_TOOL_LLVM_DWARFDUMP_BUILD=ON"
  "-DLLVM_TOOL_LLVM_DWARFUTIL_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_DWP_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_EXEGESIS_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_EXTRACT_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_GSYMUTIL_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_IFS_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_ISEL_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_ITANIUM_DEMANGLE_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_JITLINK_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_JITLISTENER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_LIBTOOL_DARWIN_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_LINK_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_LIPO_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_LTO2_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_LTO_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_MCA_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_MC_ASSEMBLE_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_MC_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_MC_DISASSEMBLE_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_MICROSOFT_DEMANGLE_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_ML_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_MODEXTRACT_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_MT_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_NM_BUILD=ON"
  "-DLLVM_TOOL_LLVM_OBJCOPY_BUILD=ON"
  "-DLLVM_TOOL_LLVM_OBJDUMP_BUILD=ON"
  "-DLLVM_TOOL_LLVM_OPT_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_OPT_REPORT_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_PDBUTIL_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_PROFDATA_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_PROFGEN_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_RC_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_READOBJ_BUILD=ON"
  "-DLLVM_TOOL_LLVM_READTAPI_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_REDUCE_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_REMARKUTIL_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_RTDYLD_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_RUST_DEMANGLE_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_SHLIB_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_SIM_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_SIZE_BUILD=ON"
  "-DLLVM_TOOL_LLVM_SPECIAL_CASE_LIST_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_SPLIT_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_STRESS_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_STRINGS_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_SYMBOLIZER_BUILD=ON"
  "-DLLVM_TOOL_LLVM_TLI_CHECKER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_UNDNAME_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_XRAY_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_YAML_NUMERIC_PARSER_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LLVM_YAML_PARSER_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_LTO_BUILD=OFF"
  "-DLLVM_TOOL_OBJ2YAML_BUILD=OFF"
  "-DLLVM_TOOL_OPT_BUILD=OFF"
  "-DLLVM_TOOL_OPT_VIEWER_BUILD=OFF"
  "-DLLVM_TOOL_REDUCE_CHUNK_LIST_BUILD=OFF"
  "-DLLVM_TOOL_REMARKS_SHLIB_BUILD=OFF"
  "-DLLVM_TOOL_SANCOV_BUILD=OFF"
  "-DLLVM_TOOL_SANSTATS_BUILD=OFF"
  "-DLLVM_TOOL_SPIRV_TOOLS_BUILD=OFF"
  "-DLLVM_TOOL_VERIFY_USELISTORDER_BUILD=OFF"
  "-DLLVM_TOOL_VFABI_DEMANGLE_FUZZER_BUILD=OFF"
  "-DLLVM_TOOL_XCODE_TOOLCHAIN_BUILD=OFF"
  "-DLLVM_TOOL_YAML2OBJ_BUILD=OFF"
  "-DLLVM_ENABLE_PROJECTS=clang;lld"
  "-DCLANG_ENABLE_ARCMT=OFF"
  "-DCLANG_ENABLE_STATIC_ANALYZER=OFF"
  "-DCLANG_INCLUDE_TESTS=OFF"
  "-DCLANG_BUILD_TOOLS=OFF"
  "-DCLANG_TOOL_CLANG_SCAN_DEPS_BUILD=OFF"
  "-DCLANG_TOOL_CLANG_INSTALLAPI_BUILD=OFF"
  "-DCLANG_BUILD_EXAMPLES=OFF"
  "-DCLANG_INCLUDE_DOCS=OFF"
  "-DCLANG_LINKS_TO_CREATE=clang;clang++"
  "-DLLD_BUILD_TOOLS=OFF"
  "-DDEFAULT_SYSROOT=/usr"
  "-DCLANG_RESOURCE_DIR=/usr"
)
if(NOT EXISTS ${WORK}/build/build.ninja)
  run(cmake -G Ninja -B ${WORK}/build -S ${SRC}/llvm -DCMAKE_TOOLCHAIN_FILE=${WORK}/Toolchain-WASI-LLVM.cmake
      -DLLVM_NATIVE_TOOL_DIR=${WORK}/tblgen/bin "-DLLVM_TARGETS_TO_BUILD=${TARGETS}" ${OPTS}
      -DCMAKE_INSTALL_PREFIX=${WORK}/prefix)
endif()
run(cmake --build ${WORK}/build -j ${JOBS} --target llvm-driver)
run(cmake --build ${WORK}/build -j ${JOBS} --target clang-resource-headers)

# 6. outputs + receipt
file(COPY_FILE ${WORK}/build/bin/llvm ${WORK}/out/llvm.wasm)
file(REMOVE_RECURSE ${WORK}/out/resource)
file(COPY ${WORK}/build/lib/clang DESTINATION ${WORK}/out/resource-tmp)
file(GLOB rdir ${WORK}/out/resource-tmp/clang/*)
file(RENAME ${rdir} ${WORK}/out/resource)
file(REMOVE_RECURSE ${WORK}/out/resource-tmp)
file(SHA256 ${WORK}/out/llvm.wasm sha)
file(SIZE ${WORK}/out/llvm.wasm sz)
string(TIMESTAMP t "%Y-%m-%dT%H:%M:%S")
cmake_host_system_information(RESULT host QUERY HOSTNAME)
file(WRITE ${WORK}/out/RECEIPT.txt "llvm.wasm sha256 ${sha} size ${sz}\nllvm ${LLVM_BASE_REPO} ${LLVM_BASE} + YoWASP a8982d303c patch ${PATCH_SHA256}\nwasi-sdk 32 ${WASI_SHA256}\ntargets ${TARGETS} lto ${LTO} jobs ${JOBS}\nbuilt ${t} on ${host}\n")
message(STATUS "llvm.wasm sha256 ${sha} size ${sz}")
