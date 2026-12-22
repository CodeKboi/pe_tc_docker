#!/usr/bin/env bash
# Install what local hardening needs. Safe to run again; it also updates tools/.
#
# Usage: ./scripts/setup.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/config.sh"

need_git

# Tiny Tapeout's pinned packages need Python 3.11 or 3.12.
make_venv() {
  local dir="$1" py
  [ -x "$dir/bin/python" ] && "$dir/bin/python" -m pip --version >/dev/null 2>&1 && return
  mkdir -p "$TTSETUP"
  for py in python3.11 python3.12 python3; do
    if "$py" -c 'import sys, ensurepip; sys.exit(sys.version_info[:2] not in ((3,11),(3,12)))' 2>/dev/null; then
      "$py" -m venv --clear "$dir"
      return
    fi
  done
  command -v uv >/dev/null ||
    die "need Python 3.11 or 3.12 with its venv package, or uv (https://docs.astral.sh/uv/)"
  uv venv --seed --clear --python 3.11 "$dir"
}

step "Getting tt-support-tools ($TT_TOOLS_REF)"
# They live in tools/. Tiny Tapeout expects them at tt/, so that is a link.
if [ -e tt ] && [ ! -L tt ]; then
  die "$PROJECT_DIR/tt exists but isn't the link this script makes. Move it away first."
fi
tt_dir="tools/tt-support-tools"
if [ -d "$tt_dir/.git" ]; then
  git -C "$tt_dir" fetch --quiet --depth 1 origin "$TT_TOOLS_REF"
  git -C "$tt_dir" checkout --quiet -B "$TT_TOOLS_REF" FETCH_HEAD
else
  git clone --quiet --depth 1 --branch "$TT_TOOLS_REF" "$TT_TOOLS_REPO" "$tt_dir"
fi
ln -sfn "$tt_dir" tt

# Keep tt/ out of the project's commits without editing its .gitignore.
exclude="$(git rev-parse --git-path info/exclude)"
mkdir -p "$(dirname "$exclude")"
grep -qxF '/tt' "$exclude" 2>/dev/null || echo '/tt' >> "$exclude"

echo "Mode: $TT_MODE"
packages=(-r test/requirements.txt)
if [ "$TT_MODE" = docker ]; then
  packages+=("librelane==$LIBRELANE_VERSION")
fi
step "Installing Python packages in $VENV"
make_venv "$VENV"
wanted="$(cat tt/requirements.txt test/requirements.txt | git hash-object --stdin)"
if [ "$(cat "$VENV/.packages" 2>/dev/null)" != "$wanted" ]; then
  rm -f "$VENV/.packages"
  "$VENV/bin/pip" install --quiet --upgrade pip
  "$VENV/bin/pip" install --quiet -r tt/requirements.txt
  "$VENV/bin/pip" install --quiet "${packages[@]}"
  echo "$wanted" > "$VENV/.packages"
fi

if [ "$TT_MODE" = container ]; then
  step "Checking the container's tools and PDK"
  need_librelane
  PYTHONPATH="$TT_CONTAINER_PYTHONPATH" python3 -c 'import librelane; print("LibreLane", librelane.__version__)'
  echo "PDK: $PDK_ROOT/$PDK"
else
  step "Downloading the $PDK PDK to $PDK_ROOT"
  hash="$("$VENV/bin/python" - <<'PY'
import os, librelane, yaml
path = os.path.join(os.path.dirname(librelane.__file__), "pdk_hashes.yaml")
print(yaml.safe_load(open(path))["ihp-sg13"])
PY
)"
  "$VENV/bin/ciel" enable --pdk-family ihp-sg13 --pdk-root "$PDK_ROOT" "$hash"
  [ -d "$PDK_ROOT/$PDK" ] || die "the PDK was not installed at $PDK_ROOT/$PDK"
fi

if [ "$TT_MODE" = container ] || command -v nix-shell >/dev/null; then
  step "Installing precheck packages in $PRECHECK_VENV"
  make_venv "$PRECHECK_VENV"
  "$PRECHECK_VENV/bin/pip" install --quiet -r tt/precheck/requirements.txt
fi

touch "$VENV/.ready"
step "Setup finished"
[ "$TT_MODE" = container ] || command -v docker >/dev/null || echo "Missing: docker, needed by harden.sh"
command -v make >/dev/null      || echo "Missing: make, needed by test.sh"
command -v iverilog >/dev/null  || echo "Missing: iverilog, needed by test.sh"
[ "$TT_MODE" = container ] || command -v nix-shell >/dev/null || echo "Missing: nix, needed by precheck.sh (optional). Rerun setup.sh after installing it."
exit 0
