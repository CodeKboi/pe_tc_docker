#!/usr/bin/env bash
# One-time host setup for the pe-verif image. Run this before pe-shell.sh,
# pe-x.sh or pe-desktop.sh.
#
#   verification/docker/pe-setup.sh                   check host, create folders, pull image, smoke test
#   verification/docker/pe-setup.sh --install-deps    also install Docker + X11 helpers (Ubuntu/Debian, sudo)
#   verification/docker/pe-setup.sh --repo-url URL    also clone the repo to $DESIGNS/protocol-emulator
#   verification/docker/pe-setup.sh --build           build the image locally instead of pulling it
#   verification/docker/pe-setup.sh --no-image        skip pull/build and the smoke test
#
# What it sets up:
#   ~/edatools/                 (mode 700) - also holds .vnc_password (pe-desktop.sh)
#   ~/edatools/designs/         mounted at /foss/designs by every start script
#   ~/edatools/designs/protocol-emulator   this repo (clone or move it here)
#
# Safe to run again: existing folders, clones and images are left as they are.
# Every variable below can be overridden from the environment.
set -euo pipefail

EDATOOLS="${EDATOOLS:-$HOME/edatools}"
DESIGNS="${DESIGNS:-$EDATOOLS/designs}"
IMAGE="${IMAGE:-ghcr.io/siva-21/pe-verif:2026.10}"
REPO_NAME="${REPO_NAME:-protocol-emulator}"
MIN_FREE_GB="${MIN_FREE_GB:-25}"
PDK="${PDK:-ihp-sg13cmos5l}"

INSTALL_DEPS=0
BUILD=0
NO_IMAGE=0
REPO_URL=""

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

info() { echo "[INFO] $*"; }
ok()   { echo "[ OK ] $*"; }
warn() { echo "[WARNING] $*" >&2; }
die()  { echo "[ERROR] $*" >&2; exit 1; }

usage() { sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
	case "$1" in
		--install-deps) INSTALL_DEPS=1 ;;
		--build)        BUILD=1 ;;
		--no-image)     NO_IMAGE=1 ;;
		--repo-url)     [ $# -ge 2 ] || die "--repo-url needs a URL"; REPO_URL="$2"; shift ;;
		-h|--help)      usage; exit 0 ;;
		*)              usage >&2; die "unknown option: $1" ;;
	esac
	shift
done

# --- host -----------------------------------------------------------------------
case "${OSTYPE:-}" in
	linux*)  HOST_OS=linux ;;
	darwin*) HOST_OS=mac ;;
	*) die "Host OS '${OSTYPE:-unknown}' is not supported (on Windows, run this from WSL2)." ;;
esac
IS_WSL=0
grep -qi microsoft /proc/version 2>/dev/null && IS_WSL=1
info "Host: $HOST_OS$([ "$IS_WSL" = 1 ] && echo " (WSL2)") $(uname -m)"
if [ "$(uname -m)" != x86_64 ]; then
	warn "The published image is x86_64 only. On $(uname -m), use --build (see README.md)."
fi

# --- optional dependency install (Ubuntu/Debian only) ---------------------------
install_deps_linux() {
	command -v apt-get > /dev/null 2>&1 || die "--install-deps supports apt-based distros only; install Docker manually."
	local pkgs=(socat xauth x11-xserver-utils curl git)
	if ! command -v docker > /dev/null 2>&1; then
		# Ubuntu/Debian packages; Docker CE from docker.com works just as well.
		pkgs+=(docker.io)
		apt-cache show docker-compose-v2 > /dev/null 2>&1 && pkgs+=(docker-compose-v2)
	fi
	info "Installing with sudo: ${pkgs[*]}"
	sudo apt-get update
	sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${pkgs[@]}"
	if [ "$IS_WSL" = 0 ] && command -v systemctl > /dev/null 2>&1; then
		sudo systemctl enable --now docker || warn "Could not start the docker service."
	fi
	if ! id -nG "$USER" | tr ' ' '\n' | grep -qx docker; then
		# Membership in "docker" is root-equivalent on this machine.
		sudo usermod -aG docker "$USER"
		warn "Added $USER to the 'docker' group. Log out and back in (or run 'newgrp docker'), then run this script again."
		exit 0
	fi
}

if [ "$INSTALL_DEPS" = 1 ]; then
	if [ "$HOST_OS" = linux ]; then
		install_deps_linux
	else
		warn "On macOS install these yourself: Docker Desktop (docker.com) and, for pe-x.sh, XQuartz (xquartz.org)."
	fi
fi

# --- docker -----------------------------------------------------------------------
command -v docker > /dev/null 2>&1 || die "docker not found. Run with --install-deps (Ubuntu/Debian) or install Docker first."
if ! docker info > /dev/null 2>&1; then
	if [ "$HOST_OS" = linux ] && [ -S /var/run/docker.sock ] && [ ! -w /var/run/docker.sock ]; then
		die "No permission for /var/run/docker.sock. Add yourself to the docker group: sudo usermod -aG docker \$USER, then log in again."
	fi
	die "The Docker daemon is not reachable. Start Docker (Docker Desktop, or: sudo systemctl start docker)."
fi
ok "Docker $(docker version --format '{{.Server.Version}}' 2>/dev/null || echo '?') is running"

if docker info --format '{{.DockerRootDir}}' 2>/dev/null | grep -q '^/var/snap/docker/'; then
	warn "Docker is installed as a snap: mounts from /tmp (X11 for pe-x.sh) will not work. Docker CE or docker.io is recommended."
fi

# Disk: the image is ~19 GB unpacked.
root_dir="$(docker info --format '{{.DockerRootDir}}' 2>/dev/null || true)"
[ -n "$root_dir" ] && [ -d "$root_dir" ] || root_dir=/
free_gb="$(df -Pk "$root_dir" 2>/dev/null | awk 'NR==2 {print int($4/1024/1024)}')"
if [ "$HOST_OS" = mac ]; then
	info "macOS: the image lives in Docker Desktop's disk image; give it at least ${MIN_FREE_GB} GB (Settings -> Resources)."
elif [ -n "$free_gb" ] && [ "$free_gb" -lt "$MIN_FREE_GB" ]; then
	warn "Only ${free_gb} GB free at $root_dir; the image needs about ${MIN_FREE_GB} GB."
else
	ok "${free_gb:-?} GB free at $root_dir"
fi

# GUI helpers used by pe-x.sh (not needed for pe-shell.sh / pe-desktop.sh).
if [ "$HOST_OS" = linux ]; then
	missing=()
	for t in xauth xhost socat; do command -v "$t" > /dev/null 2>&1 || missing+=("$t"); done
	if [ ${#missing[@]} -gt 0 ]; then
		info "Optional for pe-x.sh: ${missing[*]} not found (--install-deps installs them)."
	fi
fi

# --- folders --------------------------------------------------------------------
umask 077
mkdir -p "$EDATOOLS"
chmod 700 "$EDATOOLS"
umask 022
mkdir -p "$DESIGNS"
ok "Designs folder: $DESIGNS  (mounted at /foss/designs)"

# --- repo -----------------------------------------------------------------------
target="$DESIGNS/$REPO_NAME"
here_repo="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null || true)"
designs_real="$(cd "$DESIGNS" && pwd -P)"

if [ -n "$REPO_URL" ]; then
	if [ -d "$target/.git" ]; then
		ok "Repo already present: $target"
	elif [ -e "$target" ]; then
		die "$target exists and is not a git checkout; move it away or pick REPO_NAME=..."
	else
		command -v git > /dev/null 2>&1 || die "git not found."
		info "Cloning $REPO_URL -> $target"
		git clone "$REPO_URL" "$target"
		ok "Cloned to $target"
	fi
elif [ -n "$here_repo" ]; then
	here_real="$(cd "$here_repo" && pwd -P)"
	case "$here_real/" in
		"$designs_real"/*)
			ok "This repo is below the designs folder: /foss/designs/${here_real#"$designs_real"/}" ;;
		*)
			# A symlink would not work: the container only sees what is under $DESIGNS.
			warn "This repo ($here_real) is outside $DESIGNS, so the container cannot see it."
			warn "Move it there:  mv \"$here_real\" \"$target\""
			warn "or clone it:    $0 --repo-url <url>" ;;
	esac
elif [ -d "$target" ]; then
	ok "Repo folder present: $target"
else
	info "No repo cloned yet. Clone it into $target (or rerun with --repo-url <url>)."
fi

# --- image ----------------------------------------------------------------------
if [ "$NO_IMAGE" = 1 ]; then
	info "Skipping image pull/build and smoke test (--no-image)."
	exit 0
fi

if docker image inspect "$IMAGE" > /dev/null 2>&1; then
	ok "Image present: $IMAGE"
elif [ "$BUILD" = 1 ]; then
	[ -f "$SCRIPT_DIR/patches/librelane-get-lib-voltage-gzip.patch" ] \
		|| die "Missing $SCRIPT_DIR/patches/librelane-get-lib-voltage-gzip.patch (needed by the Dockerfile)."
	info "Building $IMAGE from $SCRIPT_DIR (this takes a while) ..."
	docker build -t "$IMAGE" "$SCRIPT_DIR"
	ok "Built $IMAGE"
else
	info "Pulling $IMAGE (~4.5 GB download) ..."
	if ! docker pull "$IMAGE"; then
		warn "Pull failed. If the GHCR package is private, log in first:"
		warn "    echo <token with read:packages> | docker login ghcr.io -u <github-user> --password-stdin"
		die "or build locally with: $0 --build"
	fi
	ok "Pulled $IMAGE"
fi

# --- smoke test -----------------------------------------------------------------
# Runs through pe-shell.sh, so it checks the same mount, user and PDK setup.
info "Smoke test in the container ..."
if PDK="$PDK" DESIGNS="$DESIGNS" IMAGE="$IMAGE" CONTAINER_NAME="pe-verif_setup_uid_$(id -u)" \
	"$SCRIPT_DIR/pe-shell.sh" bash -c '
		set -e
		echo "    whoami     : $(whoami) ($(id -u):$(id -g))"
		echo "    PDK        : $PDK  ->  ${PDKPATH:-?}"
		echo "    std cells  : ${STD_CELL_LIBRARY:-?}"
		test -d "${PDKPATH:-/nonexistent}" || { echo "    PDKPATH missing"; exit 1; }
		for t in yosys openroad librelane klayout verilator iverilog; do
			command -v "$t" > /dev/null || { echo "    missing tool: $t"; exit 1; }
		done
		echo "    tools      : yosys openroad librelane klayout verilator iverilog"
		touch /foss/designs/.pe-setup-write-test && rm /foss/designs/.pe-setup-write-test
		echo "    /foss/designs is writable"
	'; then
	ok "Container works."
else
	die "Smoke test failed (see above)."
fi

cat <<EOF

Setup done. Next:
  $SCRIPT_DIR/pe-shell.sh       shell in the image
  $SCRIPT_DIR/pe-x.sh           shell with GUI windows on your X server
  $SCRIPT_DIR/pe-desktop.sh     browser desktop on http://localhost:8080
EOF
