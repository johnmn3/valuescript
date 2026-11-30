"""//bazel/rules_vs/vs:defs.bzl in the miniature module: a re-export of @rules_vs//vs:defs.bzl.

W3-B's generator writes load("//bazel/rules_vs/vs:defs.bzl", "vs_library"), the label rules_vs has at the valuescript
checkout root. The miniature is its own module, because its generated srcs are //:src/mini/* and keys //src/mini:*, so
//: must be the miniature project's root. That makes the label land here. Re-exporting, rather than copying or
symlinking rules_vs in, keeps defs.bzl's Label("//tools:...") and Label("@vs//...") defaults resolving in @rules_vs.
"""

load("@rules_vs//vs:defs.bzl", _vs_library = "vs_library")
load("@rules_vs//vs:providers.bzl", _VsInfo = "VsInfo")

vs_library = _vs_library
VsInfo = _VsInfo
