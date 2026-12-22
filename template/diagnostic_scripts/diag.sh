#!/usr/bin/env bash
# Set up the same environment as scripts/, then run diag.py. Used by the Makefile.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/config.sh"
use_venv

case "${1:-}" in
  run|upto|step)
    need_librelane
    python diagnostic_scripts/make_config.py ;;
  view) need_librelane ;;
esac

if [ "$TT_MODE" = container ]; then
  # LibreLane belongs to the container's Python, not to the venv.
  export PATH="$TT_CONTAINER_PATH" PYTHONPATH="$TT_CONTAINER_PYTHONPATH" TT_MODE
  exec python3 diagnostic_scripts/diag.py "$@"
fi
export TT_MODE
exec python diagnostic_scripts/diag.py "$@"
