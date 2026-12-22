#!/usr/bin/env bash
# Run Tiny Tapeout's precheck (DRC, pins, layers) on the hardened design.
# On the host it needs Nix, which supplies the same Magic and KLayout as CI.
# In the container it uses the container's Magic and KLayout.
#
# Usage: ./scripts/precheck.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/config.sh"
use_venv
need_run
if [ "$TT_MODE" = container ]; then
  need_pdk
else
  command -v nix-shell >/dev/null || die "nix is not installed (https://nixos.org/download)"
fi
[ -x "$PRECHECK_VENV/bin/python" ] || die "run ./scripts/setup.sh again to add the precheck packages"

top="$(tt_tool --print-top-module)"
gds="$PROJECT_DIR/tt_submission/$top.gds"
[ -f "$gds" ] || die "$gds not found. Run ./scripts/harden.sh first."

cd tt/precheck
step "Running precheck"
cmd=("$PRECHECK_VENV/bin/python" precheck.py --gds "$gds" --tech "$PDK")
if [ "$TT_MODE" = docker ]; then
  cmd=(nix-shell --run "$(printf '%q ' "${cmd[@]}")")
fi
"${cmd[@]}" || die "precheck failed. See tt/precheck/reports/"
step "Precheck passed. Reports: tt/precheck/reports/"
