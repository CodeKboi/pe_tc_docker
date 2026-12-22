# Tiny Tapeout IHP toolkit

Creates a Tiny Tapeout Verilog project for the IHP SG13CMOS5L process, with
scripts to harden it on your own machine and to debug the flow stage by stage.

## You need

- Git, make, Python 3 and iverilog
- One of these for the chip tools:
  - **Docker on your machine**, usable without `sudo`. LibreLane runs in its own
    official image, in the version Tiny Tapeout's CI uses. This also needs
    Python 3.11 or 3.12 with `venv` (or `uv`), and Nix if you want the precheck.
  - **An IIC-OSIC-TOOLS container**, or an image based on it. Work inside the
    container; the scripts use its LibreLane, tools and PDK. Create projects in
    the folder you mount at `/foss/designs`.

The scripts detect which one applies.

## Start

```bash
git clone <this repo> tt-ihp-toolkit
cd tt-ihp-toolkit

./new_ttp_setup.sh -d ~/projects \
  --title "Blinker" --author "Your Name" --description "Blinks an LED" \
  my-project tt_um_yourname_blinker

cd ~/projects/my-project
./scripts/setup.sh          # once: tools and PDK
./scripts/test.sh           # test the Verilog
./scripts/harden.sh         # Verilog to GDS
./scripts/precheck.sh       # Tiny Tapeout's checks
```

Title, author and description are required for hardening. If you leave them
out, fill them in later in `info.yaml`.

## What you get

```
my-project/
├── src/, test/, docs/, info.yaml   # the Tiny Tapeout template
├── scripts/                        # setup, harden, test, precheck, view
├── diagnostic_scripts/             # run the flow stage by stage
├── diagnostic_runs/                # results of those runs (not in git)
└── tools/                          # downloaded tools (not in git)
```

Each project is its own git repo and doesn't need this toolkit afterwards, so
you can push it to GitHub and submit it as usual.

When hardening fails, find out where:

```bash
make -C diagnostic_scripts help
make -C diagnostic_scripts upto-place
```

## Versions

They're set in each project's `scripts/config.sh`. With Docker on the host, you
get the LibreLane version Tiny Tapeout's CI uses. Inside a container you get the
container's version, which can differ, so a design can pass there and fail in
CI. Treat the GitHub Action's result as the final one.
