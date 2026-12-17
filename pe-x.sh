#!/usr/bin/env bash
# Shell in the pe-verif image (IIC-OSIC-TOOLS + verification extras, see
# README.md) with the GUI forwarded to your local X server, so KLayout, the
# OpenROAD GUI, GTKWave/Surfer, Xschem ... open as windows on your desktop.
#
#   verification/docker/pe-x.sh               interactive bash
#   verification/docker/pe-x.sh <cmd> [args]  run one command, e.g.
#       verification/docker/pe-x.sh klayout
#       verification/docker/pe-x.sh make -C /foss/designs/protocol-emulator/test
#
# Same model as pe-shell.sh: $DESIGNS is mounted at /foss/designs, the
# container runs as your UID/GID (files written there stay yours), it is
# removed on exit (--rm), and a second call while one is open joins it
# (docker exec). The display forwarding follows the IIC-OSIC-TOOLS start_x.sh.
#
# Display handling, PE_X11:
#   auto (default)  forward the display if one is found, else run headless
#   1               require a display, fail if none is found
#   0               headless, exactly like pe-shell.sh
#
# Every variable below can be overridden from the environment. Also:
#   DISP, XSOCK, XAUTH       display, X socket dir, Xauthority file to use
#   PE_WAYLAND=1             also forward the Wayland socket (X11 via
#                            Xwayland is used otherwise, which is enough)
#   PE_SELINUX_LABEL         label option on SELinux hosts (default: disable,
#                            set empty to switch the workaround off)
#   OPENSSL_armcap           Apple Silicon SIGILL workaround (default 0)
#   DOCKER_EXTRA_PARAMS      extra "docker run" options (word-split)
#   DRY_RUN=1                print the docker command instead of running it
set -euo pipefail

DESIGNS="${DESIGNS:-$HOME/edatools/designs}"
# Published on GHCR; a local build under the same name works too (README.md).
IMAGE="${IMAGE:-ghcr.io/siva-21/pe-verif:2026.10}"
# PDK for the session. The image defaults to ihp-sg13g2; its startup derives
# PDKPATH, STD_CELL_LIBRARY, KLAYOUT_PATH and SPICE_USERINIT_DIR from $PDK
# (under $PDK_ROOT=/foss/pdks), so no personal $DESIGNS/.designinit is needed.
PDK="${PDK:-ihp-sg13cmos5l}"
# Own name, so a headless pe-shell.sh container and this one can coexist.
CONTAINER_NAME="${CONTAINER_NAME:-pe-verif_x_uid_$(id -u)}"
PE_X11="${PE_X11:-auto}"
PE_WAYLAND="${PE_WAYLAND:-0}"
DOCKER_EXTRA_PARAMS="${DOCKER_EXTRA_PARAMS:-}"
DRY_RUN="${DRY_RUN:-}"

info() { echo "[INFO] $*" >&2; }
warn() { echo "[WARNING] $*" >&2; }
die()  { echo "[ERROR] $*" >&2; exit 1; }

case "${OSTYPE:-}" in
	linux*)  HOST_OS=linux ;;   # includes WSL2/WSLg
	darwin*) HOST_OS=mac ;;
	*) die "Host OS '${OSTYPE:-unknown}' is not supported (on Windows, run this from WSL2)." ;;
esac

# On macOS the files go through Docker Desktop's VM, so the UID mapping does
# not matter; 1000 avoids clashes with the image's system users (start_x.sh).
if [ "$HOST_OS" = mac ]; then
	CONTAINER_USER="${CONTAINER_USER:-1000}"
	CONTAINER_GROUP="${CONTAINER_GROUP:-1000}"
else
	CONTAINER_USER="${CONTAINER_USER:-$(id -u)}"
	CONTAINER_GROUP="${CONTAINER_GROUP:-$(id -g)}"
fi
if [ "$CONTAINER_USER" -ne 0 ] && [ "$CONTAINER_USER" -lt 1000 ]; then
	warn "UID $CONTAINER_USER is below 1000 and may clash with users inside the image."
fi

# --- cleanup of host-side state (no "exec docker run", so this always runs) --
SOCAT_PID=""
XHOST_RESET=""
XAUTH_TMP=""
cleanup() {
	if [ -n "$SOCAT_PID" ]; then
		kill "$SOCAT_PID" 2>/dev/null || true
		wait "$SOCAT_PID" 2>/dev/null || true
		SOCAT_PID=""
	fi
	if [ -n "$XHOST_RESET" ]; then
		xhost -local: > /dev/null 2>&1 || true
		XHOST_RESET=""
	fi
	if [ -n "$XAUTH_TMP" ]; then
		rm -f "$XAUTH_TMP"
		XAUTH_TMP=""
	fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# --- same checks as pe-shell.sh ---------------------------------------------
if ! docker image inspect "$IMAGE" > /dev/null 2>&1; then
	echo "[ERROR] Image $IMAGE not found. Pull it with:" >&2
	echo "        docker pull $IMAGE" >&2
	echo "        or build it (from the repo root): docker build -t $IMAGE verification/docker" >&2
	exit 1
fi
[ -d "$DESIGNS" ] || die "DESIGNS directory $DESIGNS does not exist (set DESIGNS=...)."

tty_flags=(-i)
[ -t 0 ] && [ -t 1 ] && tty_flags=(-it)

state="$(docker inspect -f '{{.State.Running}}' "$CONTAINER_NAME" 2>/dev/null || true)"
if [ "$state" = "true" ]; then
	# Shell already open: join it. docker exec skips the entrypoint, so call it
	# explicitly; it sets up PATH/env and the nss_wrapper user, as for docker run.
	# DISPLAY/XAUTHORITY were set at "docker run" time and are inherited; the
	# container (and every joined shell) ends when the first call exits.
	[ $# -gt 0 ] || set -- /bin/bash
	exec docker exec "${tty_flags[@]}" -w /foss/designs "$CONTAINER_NAME" \
		/dockerstartup/scripts/ui_startup.sh -s "$@"
elif [ -n "$state" ]; then
	echo "[ERROR] A stopped container named $CONTAINER_NAME exists (left by an older start script)." >&2
	echo "        Remove it with: docker rm $CONTAINER_NAME" >&2
	exit 1
fi

# --- display forwarding -------------------------------------------------------
X_ARGS=()     # docker run options added by the display setup
DOCKER_IS_SNAP=""

# Linux with Docker Desktop: containers run in a VM and cannot see the host's
# X socket, so relay TCP 6000 -> the local X socket with socat. socat connects
# as a local client, so "xhost +local:" (not "xhost +") is enough.
setup_docker_desktop_linux() {
	command -v socat > /dev/null 2>&1 || {
		warn "socat is required for X11 with Docker Desktop (e.g. sudo apt -y install socat)."
		return 1
	}
	local num="${DISP#*:}"
	num="${num%%.*}"
	[ -S "/tmp/.X11-unix/X$num" ] || { warn "X socket /tmp/.X11-unix/X$num not found."; return 1; }
	if command -v xhost > /dev/null 2>&1; then
		xhost +local: > /dev/null && XHOST_RESET=1
	else
		warn "xhost not found, X access control may have to be managed manually."
	fi
	# Note: socat listens on all interfaces while the shell is open.
	socat TCP-LISTEN:6000,reuseaddr,fork "UNIX-CONNECT:/tmp/.X11-unix/X$num" &
	SOCAT_PID=$!
	sleep 0.5
	kill -0 "$SOCAT_PID" 2>/dev/null || { SOCAT_PID=""; warn "socat could not listen on port 6000 (in use?)."; return 1; }
	info "Docker Desktop: relaying X11 via socat (PID $SOCAT_PID)."
	X_ARGS+=(-e "DISPLAY=host.docker.internal:0" -e LIBGL_ALWAYS_INDIRECT=1)
}

setup_display_linux() {
	DISP="${DISP:-${DISPLAY:-}}"
	[ -n "$DISP" ] || { warn "No DISPLAY set."; return 1; }

	if docker version --format '{{.Server.Platform.Name}}' 2>/dev/null | grep -qi "Docker Desktop"; then
		setup_docker_desktop_linux
		return
	fi

	# Docker CE / Podman: mount the X socket directory.
	XSOCK="${XSOCK:-/tmp/.X11-unix}"
	[ -d "$XSOCK" ] || { warn "X11 socket directory $XSOCK not found (set XSOCK=...)."; return 1; }

	# The Docker snap has a private /tmp: mounts from /tmp come up empty.
	if docker info --format '{{.DockerRootDir}}' 2>/dev/null | grep -q "^/var/snap/docker/"; then
		DOCKER_IS_SNAP=1
	fi

	case "$DISP" in
		localhost:* | 127.0.0.1:*)
			# SSH X11 forwarding: sshd listens on host loopback TCP 6000+N and
			# creates no socket, so share the host network to reach it.
			if ! echo "$DOCKER_EXTRA_PARAMS" | grep -qE -- "--net(work)?[= ]"; then
				info "SSH X11 forwarding detected (DISPLAY=$DISP), adding --net=host."
				X_ARGS+=(--net=host)
			fi
			;;
		*:*)
			local num="${DISP#*:}"
			num="${num%%.*}"
			if [ -n "$DOCKER_IS_SNAP" ]; then
				warn "The Docker snap cannot see the X sockets in /tmp; install Docker CE instead."
				return 1
			fi
			if [ "${DISP%%:*}" = "" ] || [ "${DISP%%:*}" = "unix" ]; then
				[ -S "$XSOCK/X$num" ] || { warn "X socket $XSOCK/X$num not found for DISPLAY=$DISP."; return 1; }
			fi
			;;
	esac
	X_ARGS+=(-e "DISPLAY=$DISP" -v "$XSOCK:/tmp/.X11-unix:rw")

	# Xauthority: copy this display's cookie into a temp file and set its
	# address family to "ffff" (wildcard), so it matches the container's
	# hostname too. Displays without authentication (e.g. WSLg) skip this.
	local src="${XAUTH:-${XAUTHORITY:-$HOME/.Xauthority}}"
	if command -v xauth > /dev/null 2>&1 && [ -f "$src" ]; then
		local tmpl="/tmp/.${CONTAINER_NAME}_xauthority.XXXXXX"
		if [ -n "$DOCKER_IS_SNAP" ]; then
			mkdir -p "$HOME/eda"   # the snap only reads non-hidden paths in $HOME
			tmpl="$HOME/eda/${CONTAINER_NAME}_xauthority.XXXXXX"
		fi
		XAUTH_TMP="$(mktemp "$tmpl")"
		{ xauth -f "$src" nlist "$DISP" 2>/dev/null || true; } \
			| sed -e 's/^..../ffff/' | xauth -f "$XAUTH_TMP" nmerge - 2>/dev/null || true
		[ -s "$XAUTH_TMP" ] || warn "No X cookie for $DISP in $src; the X server may refuse the connection."
		X_ARGS+=(-v "$XAUTH_TMP:/headless/.xauthority:rw" -e XAUTHORITY=/headless/.xauthority)
	else
		info "No Xauthority file/xauth found, connecting without a cookie."
	fi

	# Optional Wayland forwarding (X11 through Xwayland works without it).
	if [ "$PE_WAYLAND" = 1 ]; then
		local xdg="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
		local wl="${WAYLAND_DISP:-${WAYLAND_DISPLAY:-}}"
		if [ -n "$wl" ] && [ -S "$xdg/$wl" ]; then
			# Neutral mount path; the image's startup links it into the
			# per-user XDG_RUNTIME_DIR (see start_x.sh).
			X_ARGS+=(-v "$xdg/$wl:/tmp/host-wayland/$wl:rw" -e "WAYLAND_DISPLAY=$wl")
			info "Forwarding Wayland socket $xdg/$wl."
		else
			warn "Wayland socket not found, using X11 only."
		fi
	fi

	# GPU for direct OpenGL (KLayout, OpenROAD GUI). The container user also
	# needs the device groups (video/render) to open /dev/dri.
	if [ -d /dev/dri ]; then
		X_ARGS+=(--device=/dev/dri:/dev/dri)
		local gids=" " dev gid
		for dev in /dev/dri/renderD* /dev/dri/card*; do
			[ -e "$dev" ] || continue
			gid="$(stat -c %g "$dev")"
			if [ "$gid" != 0 ] && [[ "$gids" != *" $gid "* ]]; then
				gids="$gids$gid "
				X_ARGS+=(--group-add "$gid")
			fi
		done
		info "Forwarding /dev/dri for OpenGL acceleration."
	else
		X_ARGS+=(-e LIBGL_ALWAYS_INDIRECT=1)
	fi
}

setup_display_mac() {
	local xhost_bin xdefaults
	xhost_bin="$(command -v xhost || echo /opt/X11/bin/xhost)"
	[ -x "$xhost_bin" ] || { warn "xhost not found, is XQuartz installed?"; return 1; }
	# XQuartz needs GLX over the network (indirect GLX) for OpenGL apps.
	xdefaults="$(defaults read org.xquartz.x11 enable_iglx 2>/dev/null || true)"
	if [ "$xdefaults" = 0 ]; then
		defaults write org.xquartz.x11 enable_iglx 1
		die "Enabled indirect GLX in XQuartz. Restart XQuartz, then run this again."
	fi
	# XQuartz must also allow "connections from network clients" (Settings ->
	# Security). Not reset on exit: other containers may rely on it (start_x.sh).
	"$xhost_bin" +localhost > /dev/null 2>&1 || { warn "xhost +localhost failed, is XQuartz running?"; return 1; }
	DISP="${DISP:-host.docker.internal:0}"
	X_ARGS+=(-e "DISPLAY=$DISP" -e LIBGL_ALWAYS_INDIRECT=1)
}

if [ "$PE_X11" != 0 ]; then
	if setup_display_"$HOST_OS"; then
		info "GUI forwarding enabled."
	elif [ "$PE_X11" = 1 ]; then
		die "No usable display found (PE_X11=1)."
	else
		warn "No usable display, starting headless (set PE_X11=1 to make this an error)."
		cleanup
		X_ARGS=()
	fi
fi
# Headless: pass DISPLAY exactly as pe-shell.sh does.
if [ ${#X_ARGS[@]} -eq 0 ]; then
	X_ARGS=(-e "DISPLAY=${DISPLAY:-:0}")
fi

# --- platform workarounds (as in start_x.sh) ---------------------------------
EXTRA=()
# Apple Silicon: the VM reports SVE2 without SVE, and OpenSSL's CPU probe then
# dies with SIGILL (breaks cocotb). Pin the capability mask; export
# OPENSSL_armcap empty to switch this off.
if [ "$HOST_OS" = mac ] && [ "$(uname -m)" = arm64 ]; then
	armcap="${OPENSSL_armcap-0}"
	[ -z "$armcap" ] || EXTRA+=(-e "OPENSSL_armcap=$armcap")
fi
# SELinux: the container (container_t) cannot open the host X socket
# (user_tmp_t) or $DESIGNS (user_home_t); switch type enforcement off for
# this container only.
if [ "$HOST_OS" = linux ] && { command -v selinuxenabled > /dev/null 2>&1 && selinuxenabled || [ -f /sys/fs/selinux/enforce ]; }; then
	label="${PE_SELINUX_LABEL-disable}"
	if [ -n "$label" ] && ! echo "$DOCKER_EXTRA_PARAMS" | grep -qE -- "--security-opt[= ]label="; then
		info "SELinux detected, adding --security-opt label=$label."
		EXTRA+=(--security-opt "label=$label")
	fi
fi
if [ -n "$DOCKER_EXTRA_PARAMS" ]; then
	read -r -a user_extra <<< "$DOCKER_EXTRA_PARAMS"
	EXTRA+=("${user_extra[@]}")
fi

# --- run ------------------------------------------------------------------------
# Same options as pe-shell.sh (seccomp, designs mount, PDK, --rm), plus display.
args=(--rm "${tty_flags[@]}" --name "$CONTAINER_NAME"
	--user "$CONTAINER_USER:$CONTAINER_GROUP"
	-e "PDK=$PDK"
	--security-opt seccomp=unconfined
	-v "$DESIGNS:/foss/designs:rw"
	"${X_ARGS[@]}")
# "${EXTRA[@]+...}" keeps an empty array safe under set -u in macOS's bash 3.2.
args+=(${EXTRA[@]+"${EXTRA[@]}"})

[ $# -gt 0 ] || set -- /bin/bash

if [ -n "$DRY_RUN" ]; then
	printf '%q ' docker run "${args[@]}" "$IMAGE" -s "$@"
	echo
	exit 0
fi

# Not "exec": the EXIT trap has to stop socat and remove the cookie afterwards.
rc=0
docker run "${args[@]}" "$IMAGE" -s "$@" || rc=$?
exit "$rc"
