#!/usr/bin/env bash
# queue12.sh — TRIAL sets: can today's generator (toolchain/eve-kernel) put a flat namespace INTO a kernel module?
# The two flat namespaces whose chain holds no macro — eve.flat.contract (the EVS1 chunk header's writer and reader) and
# eve.flat.source (the sister's field-source protocols) — each as a trial set under --check (regenerated and reported,
# never written into the tree). VS_EVE_ROOT at the pin. Each alone behind the lane's lock.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
PIN=/home/user/eve-0932-pin
EVE_KERNEL_TRIAL="tflat-contract eve.flat.contract - - vs.eve-kernel-test.eve-flat-contract test-kernels/flat/vs/eve_kernel_test/eve_flat_contract.vs" \
  $B "$L/ek-trial-contract.log" "$T/ek-check.sh" trial "$PIN" tflat-contract
EVE_KERNEL_TRIAL="tflat-source eve.flat.source - - vs.eve-kernel-test.eve-flat-source test-kernels/flat/vs/eve_kernel_test/eve_flat_source.vs" \
  $B "$L/ek-trial-source.log" "$T/ek-check.sh" trial "$PIN" tflat-source
echo QUEUE12-DONE
