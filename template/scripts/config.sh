# Shared settings. The other scripts load this file; you don't run it.
#
# Versions follow the "ttihp27a" tag of TinyTapeout/tt-gds-action, which is what
# this template's .github/workflows/gds.yaml uses. If that tag changes, check
# LIBRELANE_VERSION in the action's action.yml and update it here.

TT_PDK="ihp-sg13cmos5l"
LIBRELANE_VERSION="3.1.0rc1"   # not used inside IIC-OSIC-TOOLS, see below
TT_TOOLS_REPO="https://github.com/TinyTapeout/tt-support-tools"
TT_TOOLS_REF="main"

# How LibreLane runs:
#   container  you are inside IIC-OSIC-TOOLS: use its LibreLane, tools and PDK
#   docker     you are on the host: LibreLane starts its own Docker container
if [ -z "${TT_MODE:-}" ]; then
  if [ -d "${TOOLS:-/foss/tools}/openroad-librelane" ]; then
    TT_MODE=container
  else
    TT_MODE=docker
  fi
fi

# Python environments (and in docker mode the PDK) go here, shared between
# projects. In the container this must be on the mounted folder: its home
# folder can disappear with the container.
if [ "$TT_MODE" = container ]; then
  TTSETUP="${TTSETUP:-${DESIGNS:-/foss/designs}/.ttsetup}"
else
  TTSETUP="${TTSETUP:-$HOME/ttsetup}"
fi

# ---- nothing to edit below ----

if [ "$TT_MODE" = container ]; then
  VENV="$TTSETUP/venv-container"
else
  VENV="$TTSETUP/venv-$LIBRELANE_VERSION"
fi
PRECHECK_VENV="$TTSETUP/venv-precheck"

# The project is the folder that contains scripts/.
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Set these outright, so values from another PDK setup can't leak in.
export PDK="$TT_PDK"
if [ "$TT_MODE" = container ]; then
  export PDK_ROOT="${PDK_ROOT:-/foss/pdks}"
  export TT_CONTAINER_PATH="$PROJECT_DIR/scripts/container/bin:${TOOLS:-/foss/tools}/openroad-librelane/bin:$PATH"
  export TT_CONTAINER_PYTHONPATH="${PYTHONPATH:-}"
else
  export PDK_ROOT="$TTSETUP/pdk"
fi
unset STD_CELL_LIBRARY PDKPATH PYTHONPATH

die()  { echo "Error: $*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }

[ -f "$PROJECT_DIR/info.yaml" ] ||
  die "no info.yaml in $PROJECT_DIR. Put scripts/ inside your Tiny Tapeout project folder."
cd "$PROJECT_DIR"

use_venv() {
  if [ ! -f "$VENV/.ready" ] || [ ! -f tt/tt_tool.py ]; then
    die "setup hasn't been completed. Run ./scripts/setup.sh first."
  fi
  export PATH="$VENV/bin:$PATH"
}

tt_tool() {
  if [ "$TT_MODE" = container ]; then
    python scripts/container/tt_tool.py --pdk "$PDK" --no-docker "$@"
  else
    python tt/tt_tool.py --pdk "$PDK" "$@"
  fi
}

# tt_tool.py records which commit it hardened, and fails at the very end without one.
need_git() {
  command -v git >/dev/null || die "git is not installed"
  if [ ! -e .git ] || ! git rev-parse --verify --quiet HEAD >/dev/null; then
    die "the project must be its own git repository with at least one commit. Run:
  cd '$PROJECT_DIR' && git init && git add -A && git commit -m 'Initial commit'"
  fi
}

need_librelane() {
  local tool
  if [ "$TT_MODE" = docker ]; then
    need_docker
    return
  fi
  for tool in yosys verilator openroad sta magic netgen klayout; do
    PATH="$TT_CONTAINER_PATH" command -v "$tool" >/dev/null || die "$tool is not on PATH in this container"
  done
  PYTHONPATH="$TT_CONTAINER_PYTHONPATH" PATH="$TT_CONTAINER_PATH" python3 -c 'import librelane' 2>/dev/null ||
    die "this container's python3 can't import librelane"
  need_pdk
}

need_pdk() {
  [ -d "$PDK_ROOT/$PDK" ] || die "PDK not found at $PDK_ROOT/$PDK"
}

need_docker() {
  command -v docker >/dev/null ||
    die "docker is not installed. Inside an IIC-OSIC-TOOLS container, set TT_MODE=container."
  docker info >/dev/null 2>&1 ||
    die "can't reach Docker. Check that it's running and that your user may use it."
}

need_run() {
  [ -d runs/wokwi/final ] || die "no finished run found. Run ./scripts/harden.sh first."
}
