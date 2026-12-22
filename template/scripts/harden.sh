#!/usr/bin/env bash
# Harden the project (Verilog to GDS), using the same steps as Tiny Tapeout's CI.
#
# Usage: ./scripts/harden.sh
#
# Results: runs/wokwi/final/  all LibreLane outputs
#          tt_submission/     the files the shuttle uses
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/config.sh"
use_venv

need_git
need_librelane

step "Creating the LibreLane config from info.yaml"
tt_tool --create-user-config

# Clear old results first, so a failed run can't be mistaken for a good one.
rm -rf tt_submission

if [ "$TT_MODE" = container ]; then
  step "Hardening with this container's LibreLane"
else
  step "Hardening (the first run also downloads the LibreLane Docker image)"
fi
tt_tool --harden

step "Creating tt_submission/"
tt_tool --create-tt-submission

# The layout is finished by now, so a problem in a report shouldn't fail the run.
for report in warnings stats cell-category; do
  step "Report: $report"
  tt_tool "--print-$report" || echo "Could not produce the $report report."
done

step "Done"
echo "GDS: $(ls "$PROJECT_DIR"/tt_submission/*.gds)"
