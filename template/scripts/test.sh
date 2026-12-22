#!/usr/bin/env bash
# Run the project's cocotb tests.
#
# Usage: ./scripts/test.sh [rtl|gl]
#   rtl  test the Verilog source (default)
#   gl   test the hardened gate-level netlist; run harden.sh first
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/config.sh"
MODE="${1:-rtl}"
case "$MODE" in rtl|gl) ;; *) die "use 'rtl' or 'gl'" ;; esac
use_venv
command -v iverilog >/dev/null || die "iverilog is not installed"
command -v make >/dev/null || die "make is not installed"

GATES=no
if [ "$MODE" = gl ]; then
  need_run
  GATES=yes
  top="$(tt_tool --print-top-module)"
  # IHP's cell models have no power pins, so use the unpowered (nl) netlist.
  cp "runs/wokwi/final/nl/$top.nl.v" test/gate_level_netlist.v
fi

cd test
rm -f results.xml tb.fst
step "Running $MODE tests"
make -B GATES="$GATES"
# make succeeds even when tests fail, so check the results file too.
python -m cocotb_tools.check_results results.xml
step "$MODE tests passed"
