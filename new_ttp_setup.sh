#!/usr/bin/env bash
# Create a Tiny Tapeout IHP project with local hardening and diagnostic scripts.
#
# Usage: ./new_ttp_setup.sh [options] [folder] [top_module]
#   folder       name of the new folder (default: ttihp-verilog-template)
#   top_module   optional new top module name, must start with "tt_um_"
#
# Options:
#   -d, --dir LOCATION   where to create the folder; created if missing
#                        (default: current directory, or next to this toolkit
#                        when you run it from inside the toolkit)
#   --title TEXT         fill in "title" in info.yaml
#   --author TEXT        fill in "author" in info.yaml
#   --description TEXT   fill in "description" in info.yaml
#   --setup              also run scripts/setup.sh (installs the tools)
#   -h, --help           show this help
#
# Example:
#   ./new_ttp_setup.sh -d ~/projects --title "Blinker" --author "Me" \
#     --description "Blinks an LED" my-project tt_um_me_blinker
set -euo pipefail

REPO_URL="${TT_TEMPLATE_URL:-https://github.com/TinyTapeout/ttihp-verilog-template}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

die() { echo "Error: $*" >&2; exit 1; }
usage() { awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "${BASH_SOURCE[0]}"; }
need_value() { [ -n "${2:-}" ] || die "$1 needs a value"; }

LOCATION="" TITLE="" AUTHOR="" DESCRIPTION="" RUN_SETUP=0
ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    -d|--dir) need_value "$@"; LOCATION="$2"; shift 2 ;;
    --title) need_value "$@"; TITLE="$2"; shift 2 ;;
    --author) need_value "$@"; AUTHOR="$2"; shift 2 ;;
    --description) need_value "$@"; DESCRIPTION="$2"; shift 2 ;;
    --setup) RUN_SETUP=1; shift ;;
    -*) die "unknown option: $1 (try --help)" ;;
    *) ARGS+=("$1"); shift ;;
  esac
done
[ ${#ARGS[@]} -le 2 ] || die "too many arguments (try --help)"

NAME="${ARGS[0]:-ttihp-verilog-template}"
TOP="${ARGS[1]:-}"

command -v git >/dev/null || die "git is not installed"
[ -d "$HERE/template" ] || die "the toolkit's template/ folder is missing; clone the whole repo, not just this script"
[[ "$NAME" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ ]] ||
  die "folder name '$NAME' may only use letters, digits, '.', '_' and '-' (use -d for the location)"
if [ -n "$TOP" ] && ! [[ "$TOP" =~ ^tt_um_[A-Za-z0-9_]+$ ]]; then
  die "top module must start with 'tt_um_' and use only letters, digits and _"
fi

# Don't create projects inside the toolkit's own git repo by accident.
if [ -z "$LOCATION" ]; then
  LOCATION="$(pwd -P)"
  case "$LOCATION/" in "$HERE"/*) LOCATION="$(dirname "$HERE")" ;; esac
fi

DEST="${LOCATION%/}/$NAME"
if [ -e "$DEST" ] || [ -L "$DEST" ]; then
  die "'$DEST' already exists, not overwriting it"
fi

# Work in a temp folder so a failed download leaves nothing half-made behind.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading template..."
git clone --quiet --depth 1 "$REPO_URL" "$TMP/template"
rm -rf "$TMP/template/.git"   # drop the template's own git history

if [ -n "$TOP" ]; then
  for f in info.yaml src/project.v test/tb.v; do
    sed "s/tt_um_example/$TOP/g" "$TMP/template/$f" > "$TMP/edited"
    cat "$TMP/edited" > "$TMP/template/$f"
  done
fi

# set_info KEY VALUE: fill in an empty KEY: "" line in info.yaml
set_info() {
  [ -n "$2" ] || return 0
  KEY="$1" VALUE="$2" awk '
    BEGIN { key = ENVIRON["KEY"]; value = ENVIRON["VALUE"]
            gsub(/\\/, "\\\\", value); gsub(/"/, "\\\"", value) }
    !done && $1 == key ":" && (i = index($0, "\"\"")) {
      $0 = substr($0, 1, i) value substr($0, i + 1); done = 1 }
    { print }
    END { exit !done }' "$TMP/template/info.yaml" > "$TMP/edited" ||
    die "could not find an empty '$1' in info.yaml"
  cat "$TMP/edited" > "$TMP/template/info.yaml"
}
set_info title "$TITLE"
set_info author "$AUTHOR"
set_info description "$DESCRIPTION"

echo "Adding scripts/, diagnostic_scripts/, diagnostic_runs/ and tools/..."
for d in scripts diagnostic_scripts diagnostic_runs tools; do
  [ ! -e "$TMP/template/$d" ] || die "the Tiny Tapeout template now has its own $d/; the toolkit needs updating"
  cp -R "$HERE/template/$d" "$TMP/template/$d"
done
printf '\n# Tiny Tapeout tools, linked by scripts/setup.sh\n/tt\n' >> "$TMP/template/.gitignore"

mkdir -p "$(dirname "$DEST")"
mv "$TMP/template" "$DEST"
DEST="$(cd "$DEST" && pwd -P)"

# Hardening records the commit hash, so the project must be its own git repo
# with at least one commit.
git -C "$DEST" init --quiet
git -C "$DEST" add -A
ID=()
git -C "$DEST" config user.name >/dev/null || ID+=(-c "user.name=Tiny Tapeout project")
git -C "$DEST" config user.email >/dev/null || ID+=(-c "user.email=project@localhost")
git -C "$DEST" ${ID[@]+"${ID[@]}"} commit --quiet --no-gpg-sign -m "Create project from the Tiny Tapeout IHP template"

echo "Created: $DEST"
if [ "$RUN_SETUP" = 1 ]; then
  "$DEST/scripts/setup.sh"
else
  echo "Next:    cd \"$DEST\" && ./scripts/setup.sh"
fi
