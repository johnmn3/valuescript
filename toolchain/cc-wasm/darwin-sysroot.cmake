# toolchain/cc-wasm/darwin-sysroot.cmake — a macOS sysroot for aarch64/x86_64-apple-darwin builds with NO Apple SDK
# file in it (R8; John 2026-11-30 7:49 PM ET: prefer the Mac's own SDK at run time, ship no Apple file publicly).
#
#   cmake -DOUT=<dir> [-DCROSS=ON] -P toolchain/cc-wasm/darwin-sysroot.cmake   then: clang -isysroot <dir> --target=arm64-apple-macos11
#
# macOS host (default): <dir> -> `xcrun --show-sdk-path`, no download. Other hosts (or -DCROSS=ON), contents, all redistributable:
#   usr/include/        zig 0.15.2's lib/libc/include/any-macos-any — the darwin libc/POSIX headers zig ships from Apple's
#                       open-source releases (Libc, xnu, … under APSL-2.0), zig itself MIT
#   usr/lib/libSystem.tbd, SDKSettings.json   zig 0.15.2's lib/libc/darwin (a text stub: symbol names, no code)
#   usr/lib/lib{m,dl,pthread}.tbd             copies of libSystem.tbd (on macOS they are libSystem)
#   usr/include/sqlite3.h                     SQLite 3.50.4 amalgamation (public domain)
#   usr/lib/libsqlite3.tbd                    written here: the sqlite3_* symbols the engine calls (a text stub)
# Pins: zig-x86_64-linux-0.15.2.tar.xz sha256 02aa270f183da276e5b5920b1dac44a63f1a49e55050ebde3aecc9eb82f93239 (ziglang.org
# index.json); sqlite-amalgamation-3500400.zip sha256 1d3049dd0f830a025a53105fc79fd2ab9431aea99e137809d064d8ee8356b032.
cmake_minimum_required(VERSION 3.20)
if(NOT OUT)
  message(FATAL_ERROR "pass -DOUT=<dir>")
endif()
# On a macOS host the default is the Mac's own SDK, found at run time (`xcrun --show-sdk-path`): <dir> becomes a link to
# it and nothing is downloaded. The zig 0.15.2 sysroot below is the cross path for non-Mac hosts (the box's Mach-O
# gate), or a Mac with -DCROSS=ON.
set(host_os "${CMAKE_HOST_SYSTEM_NAME}")
if(NOT host_os)
  cmake_host_system_information(RESULT host_os QUERY OS_NAME)
endif()
if(host_os MATCHES "^(Darwin|macOS)$" AND NOT CROSS)
  execute_process(COMMAND xcrun --show-sdk-path OUTPUT_VARIABLE sdk OUTPUT_STRIP_TRAILING_WHITESPACE RESULT_VARIABLE xrc)
  if(NOT xrc EQUAL 0 OR NOT IS_DIRECTORY "${sdk}")
    message(FATAL_ERROR "xcrun --show-sdk-path failed (${xrc}: '${sdk}'): install the Command Line Tools (xcode-select --install), or -DCROSS=ON")
  endif()
  if(EXISTS ${OUT} OR IS_SYMLINK ${OUT})
    file(REMOVE_RECURSE ${OUT})
  endif()
  file(CREATE_LINK ${sdk} ${OUT} SYMBOLIC)
  message(STATUS "darwin sysroot: ${OUT} -> ${sdk} (the Mac's own SDK; nothing downloaded)")
  return()
endif()
set(W ${OUT}.work)
file(MAKE_DIRECTORY ${W} ${OUT}/usr/lib)
file(DOWNLOAD https://ziglang.org/download/0.15.2/zig-x86_64-linux-0.15.2.tar.xz ${W}/zig.tar.xz
     EXPECTED_HASH SHA256=02aa270f183da276e5b5920b1dac44a63f1a49e55050ebde3aecc9eb82f93239)
file(ARCHIVE_EXTRACT INPUT ${W}/zig.tar.xz DESTINATION ${W}
     PATTERNS zig-x86_64-linux-0.15.2/lib/libc/include/any-macos-any zig-x86_64-linux-0.15.2/lib/libc/darwin)
file(DOWNLOAD https://www.sqlite.org/2025/sqlite-amalgamation-3500400.zip ${W}/sqlite.zip
     EXPECTED_HASH SHA256=1d3049dd0f830a025a53105fc79fd2ab9431aea99e137809d064d8ee8356b032)
file(ARCHIVE_EXTRACT INPUT ${W}/sqlite.zip DESTINATION ${W} PATTERNS sqlite-amalgamation-3500400/sqlite3.h)
set(Z ${W}/zig-x86_64-linux-0.15.2/lib/libc)
file(REMOVE_RECURSE ${OUT}/usr/include)
file(COPY ${Z}/include/any-macos-any/ DESTINATION ${OUT}/usr/include)
file(COPY ${Z}/darwin/libSystem.tbd DESTINATION ${OUT}/usr/lib)
file(COPY ${Z}/darwin/SDKSettings.json DESTINATION ${OUT})
foreach(l m dl pthread)
  file(COPY_FILE ${Z}/darwin/libSystem.tbd ${OUT}/usr/lib/lib${l}.tbd)
endforeach()
file(COPY ${W}/sqlite-amalgamation-3500400/sqlite3.h DESTINATION ${OUT}/usr/include)
file(WRITE ${OUT}/usr/lib/libsqlite3.tbd [=[--- !tapi-tbd
tbd-version:     4
targets:         [ x86_64-macos, arm64-macos, arm64e-macos ]
install-name:    '/usr/lib/libsqlite3.dylib'
current-version: 9.6
exports:
  - targets:         [ x86_64-macos, arm64-macos, arm64e-macos ]
    symbols:         [ _sqlite3_bind_double, _sqlite3_bind_int, _sqlite3_bind_int64, _sqlite3_bind_null, _sqlite3_bind_text, _sqlite3_close, _sqlite3_column_blob, _sqlite3_column_bytes, _sqlite3_column_count, _sqlite3_column_double, _sqlite3_column_int64, _sqlite3_column_name, _sqlite3_column_text, _sqlite3_column_type, _sqlite3_errmsg, _sqlite3_finalize, _sqlite3_open, _sqlite3_prepare_v2, _sqlite3_step ]
...
]=])
file(REMOVE_RECURSE ${W})
message(STATUS "darwin sysroot: ${OUT}")
