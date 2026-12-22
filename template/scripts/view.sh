#!/usr/bin/env bash
# Look at the hardened layout.
#
# Usage: ./scripts/view.sh [klayout|openroad|png]
#   klayout   open the layout in KLayout (default)
#   openroad  open it in the OpenROAD GUI
#   png       write gds_render.png (needs rsvg-convert and pngquant)
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/config.sh"
MODE="${1:-klayout}"
case "$MODE" in klayout|openroad|png) ;; *) die "use 'klayout', 'openroad' or 'png'" ;; esac
use_venv
need_run

case "$MODE" in
  klayout)  need_librelane; tt_tool --open-in-klayout ;;
  openroad) need_librelane; tt_tool --open-in-openroad ;;
  png)
    command -v rsvg-convert >/dev/null || die "rsvg-convert is not installed (package librsvg2-bin)"
    command -v pngquant >/dev/null || die "pngquant is not installed"
    tt_tool --create-png
    echo "Created: $PROJECT_DIR/gds_render.png" ;;
esac
