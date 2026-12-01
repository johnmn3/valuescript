# toolchain/cc-wasm/darwin-sysroot.cmake — the macOS sysroot for aarch64/x86_64-apple-darwin builds: the Mac's own SDK,
# found at run time. Mach-O builds run only on a Mac (John 2026-12-01 3:11 AM ET: "Drop zig entirely; build the Mac
# binary only on a Mac"); no Apple file and no third-party sysroot is downloaded or shipped.
#
#   cmake -DOUT=<dir> -P toolchain/cc-wasm/darwin-sysroot.cmake      then: clang -isysroot <dir> --target=arm64-apple-macos11
#
# <dir> becomes a link to `xcrun --show-sdk-path` (the Command Line Tools or Xcode SDK; it carries libSystem, libm,
# libdl, libpthread and libsqlite3 as .tbd stubs). On any other host this fails.
cmake_minimum_required(VERSION 3.20)
if(NOT OUT)
  message(FATAL_ERROR "pass -DOUT=<dir>")
endif()
set(host_os "${CMAKE_HOST_SYSTEM_NAME}")
if(NOT host_os)
  cmake_host_system_information(RESULT host_os QUERY OS_NAME)
endif()
if(NOT host_os MATCHES "^(Darwin|macOS)$")
  message(FATAL_ERROR "Mach-O builds run only on a Mac. (this host: ${host_os})")
endif()
execute_process(COMMAND xcrun --show-sdk-path OUTPUT_VARIABLE sdk OUTPUT_STRIP_TRAILING_WHITESPACE RESULT_VARIABLE xrc)
if(NOT xrc EQUAL 0 OR NOT IS_DIRECTORY "${sdk}")
  message(FATAL_ERROR "xcrun --show-sdk-path failed (${xrc}: '${sdk}'): install the Command Line Tools (xcode-select --install)")
endif()
if(EXISTS ${OUT} OR IS_SYMLINK ${OUT})
  file(REMOVE_RECURSE ${OUT})
endif()
get_filename_component(parent ${OUT} DIRECTORY)
file(MAKE_DIRECTORY ${parent})
file(CREATE_LINK ${sdk} ${OUT} SYMBOLIC)
message(STATUS "darwin sysroot: ${OUT} -> ${sdk} (the Mac's own SDK; nothing downloaded)")
