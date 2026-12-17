# pe-verif image

This is [IIC-OSIC-TOOLS](https://github.com/iic-jku/IIC-OSIC-TOOLS) `2026.10` plus the
verification and Tiny Tapeout pieces it lacks. Every flow in
[verification/](../README.md) and `scripts/` runs in it. The default PDK is
**IHP SG13CMOS5L** (`PDK=ihp-sg13cmos5l`).

| File | Purpose |
|---|---|
| `pe-setup.sh` | **one-time host setup**: folders, Docker check/install, image, smoke test |
| `pe-shell.sh` | shell (or one command) in the image |
| `pe-x.sh` | shell (or one command) with GUI windows on your local X server |
| `pe-desktop.sh` | browser desktop (noVNC) on `localhost` |
| `Dockerfile` | the image |
| `patches/librelane-get-lib-voltage-gzip.patch` | gzip-Liberty fix re-applied to LibreLane (used by the Dockerfile) |

---

## Quick start

### 0. What you need

| | |
|---|---|
| OS | Linux (Ubuntu/Debian are easiest), macOS, or Windows via **WSL2** |
| CPU | **x86_64** for the published image. On ARM (e.g. Apple Silicon), build locally (step 3b) |
| Disk | **~25 GB free** (the image is 18.7 GB unpacked) |
| Software | Docker. Ubuntu/Debian: `pe-setup.sh --install-deps` installs it. macOS: Docker Desktop, plus XQuartz for `pe-x.sh` |

### 1. Get the repo into `~/edatools/designs`

All start scripts mount `~/edatools/designs` at `/foss/designs` in the container.
The container sees only what is under that folder, and a symlink pointing
outside it does not work, so the repo must live there:

```bash
mkdir -p ~/edatools/designs
cd ~/edatools/designs
git clone <repo-url> protocol-emulator
cd protocol-emulator
```

If you have already cloned it somewhere else, move it:
`mv <old-path> ~/edatools/designs/protocol-emulator`.

### 2. Run the setup script (once)

```bash
verification/docker/pe-setup.sh
```

It does the following and stops with a clear message if something is missing:

1. Checks the host: OS, CPU, Docker running and reachable, free disk, Docker snap pitfalls.
2. Creates `~/edatools/` (mode 700) and `~/edatools/designs/`.
3. Checks that this repo is below `~/edatools/designs`.
4. Pulls `ghcr.io/siva-21/pe-verif:2026.10`, or keeps the copy you already have.
5. Runs a smoke test through `pe-shell.sh`. It checks your user, the PDK path,
   the std-cell library, the main tools and that `/foss/designs` is writable.

The script is safe to run again: anything that already exists is left alone.

**Options**

| Option | Effect |
|---|---|
| `--install-deps` | Ubuntu/Debian: install Docker (`docker.io`), `socat`, `xauth`, `xhost`, `git` with sudo, and add you to the `docker` group. **Log out and back in afterwards**, then run the script again |
| `--repo-url URL` | clone the repo to `~/edatools/designs/protocol-emulator` if it is not there yet |
| `--build` | build the image locally instead of pulling it (needs the patch file, see step 3b) |
| `--no-image` | only check the host and create the folders |

Common first run on a fresh Ubuntu machine:

```bash
verification/docker/pe-setup.sh --install-deps   # then log out and back in
verification/docker/pe-setup.sh
```

### 3. The image

**3a. Pull (default, x86_64).** Step 2 already did this. To do it by hand:

```bash
docker pull ghcr.io/siva-21/pe-verif:2026.10
```

If the pull is refused, the GHCR package is private. Log in with a GitHub token
that has `read:packages`:

```bash
echo <token> | docker login ghcr.io -u <github-user> --password-stdin
```

**3b. Build (ARM hosts, or to change the image).** First put
`librelane-get-lib-voltage-gzip.patch` into `verification/docker/patches/`.
Then, from the repo root:

```bash
verification/docker/pe-setup.sh --build
# same as: docker build -t ghcr.io/siva-21/pe-verif:2026.10 verification/docker
```

The build uses the same image name, so the start scripts need no change.

### 4. Start working

All three scripts run as your UID/GID, so files you write in `/foss/designs`
stay yours. All three set `PDK=ihp-sg13cmos5l`. The image derives `PDKPATH`,
`STD_CELL_LIBRARY`, `KLAYOUT_PATH` and `SPICE_USERINIT_DIR` from it, so you need
no personal `.designinit`.

**Shell.** The container is removed on exit. A second call while a shell is
open joins the same container:

```bash
verification/docker/pe-shell.sh
```

**One command:**

```bash
verification/docker/pe-shell.sh bash -c 'cd /foss/designs/protocol-emulator && scripts/lint_rtl.sh'
```

**GUI windows on your own desktop** (KLayout, OpenROAD GUI, GTKWave/Surfer, Xschem):

```bash
verification/docker/pe-x.sh               # shell; GUI apps open as local windows
verification/docker/pe-x.sh klayout       # one GUI command
```

- Linux needs a running X server or Xwayland (any normal desktop session).
- SSH needs `ssh -X`.
- macOS needs XQuartz with *Allow connections from network clients* turned on.
- `PE_X11=1` makes a missing display an error. `PE_X11=0` runs headless.

**Browser desktop.** This is the full XFCE desktop at `http://localhost:8080`
(`WEB_PORT`), bound to `127.0.0.1` only. The password is generated on first use
into `~/edatools/.vnc_password` (`PASSWORD_FILE`, mode 600):

```bash
verification/docker/pe-desktop.sh         # start
verification/docker/pe-desktop.sh url     # login URL (contains the password)
verification/docker/pe-desktop.sh stop    # stop and remove
```

### 5. Overrides

Every setting is a variable at the top of each script, and you can override any
of them from the environment:

```bash
DESIGNS=/data/designs verification/docker/pe-shell.sh       # different designs root
PDK=ihp-sg13g2 verification/docker/pe-shell.sh              # 7-metal SG13G2 instead of CMOS5L
IMAGE=ghcr.io/siva-21/pe-verif:2026.10-2 verification/docker/pe-desktop.sh
WEB_PORT=8081 verification/docker/pe-desktop.sh
```

If you move `DESIGNS`, pass the same value to `pe-setup.sh` and to all three
start scripts, or export it in your shell profile.

### Troubleshooting

| Symptom | Fix |
|---|---|
| `permission denied ... /var/run/docker.sock` | `sudo usermod -aG docker $USER`, then log out and back in |
| `Image ... not found` | `verification/docker/pe-setup.sh` (pulls it) or `docker pull` it |
| Files in `/foss/designs` missing in the container | the repo is not under `~/edatools/designs` (step 1) |
| `A stopped container named ... exists` | `docker rm <name>` (left over by an older script) |
| `pe-x.sh`: no display / `cannot open display` | start from a desktop session or `ssh -X`. Docker Desktop on Linux also needs `socat` |
| Docker installed as a snap | X11 mounts from `/tmp` fail. Use `docker.io` or Docker CE |
| Desktop page does not load | `pe-desktop.sh stop`, then start it again. Check `docker logs pe-verif_xvnc_uid_$(id -u)` |
| cocotb crashes with SIGILL on Apple Silicon | already handled by `pe-x.sh` (`OPENSSL_armcap=0`). Add `-e OPENSSL_armcap=0` elsewhere |

---

## Contents

Base: `hpretl/iic-osic-tools:2026.10`
(`sha256:306585de35d198e70ea58950f77147c86f56c698726a19afea9f1c83009557be`).
It already has Yosys 0.70, SymbiYosys, Verilator 5.052, Icarus, cocotb 2.1.0,
KLayout, Magic, Netgen, OpenROAD and the IHP PDKs in `/foss/pdks`. Added:

| Added | Version | Source | Why |
|---|---|---|---|
| z3 | 4.8.12 | apt (Ubuntu 24.04) | SMT solver for `yosys-smtbmc` |
| liblz4-dev | 1.9.4 | apt (Ubuntu 24.04) | Verilator `--trace-fst` (lz4.h, -llz4) |
| bitwuzla | 0.9.1 | GitHub release, sha256-checked | SMT solver (Boolector's successor) |
| pytest-xdist | 3.8.0 | pip | parallel test runs |
| cocotb-coverage | 2.0 | pip | functional coverage |
| pyyaml | 6.0.3 (unchanged) | pip | scripts read `info.yaml` |
| librelane | 3.1.0.dev4 (base: dev3), gzip patch re-applied | pip, in place | Tiny Tapeout CI parity for `ihp-sg13cmos5l` (temporary) |
| ciel | 3.2.0 (base: 2.6.1) | pip, in place | required by librelane dev4 (temporary) |
| CI PDK `ihp-sg13` | `89d42ee6d2fd9b50b86a1aada6fee6673c3e6008` in `/foss/pdks-ci` (`$PDK_ROOT_CI`) | ciel-releases | the PDK version TT CI uses; offline hardening (temporary) |

Full version tables (base and additions), the comparison with Tiny Tapeout CI and
the local hardening/precheck checks: [docs/toolchain.md](../../docs/toolchain.md).

The build pins every other base package to its installed version (pip
constraints file), so nothing else changes. The temporary block (librelane,
ciel, CI PDK) goes away once an IIC-OSIC-TOOLS release ships
librelane >= 3.1.0.dev4. After that, only `BASE_TAG` is bumped.

The default user is `1000:1000`, as in the base.

## Tag policy

- The tag is the base release: `ghcr.io/siva-21/pe-verif:2026.10` is built on `iic-osic-tools:2026.10`.
- **Until the first GHCR publish**, a rebuild keeps the same tag.
- **After the first publish** (`ghcr.io/siva-21/pe-verif:2026.10`), every
  Dockerfile change bumps the tag (e.g. `2026.10-2`), so a published tag never
  changes. Bump the `IMAGE` default in `pe-setup.sh`, `pe-shell.sh`,
  `pe-desktop.sh` and `pe-x.sh` with it, or set
  `IMAGE=ghcr.io/siva-21/pe-verif:<tag>` for a one-off.
