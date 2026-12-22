# Project scripts: local hardening

Runs the same steps as the template's GitHub Actions on your own machine, for
the `ihp-sg13cmos5l` PDK.

The scripts detect where they run:

- **Inside IIC-OSIC-TOOLS** (or an image based on it): they use the container's
  LibreLane, tools and PDK. Docker and Nix are not needed.
- **On the host:** LibreLane starts its own Docker container, in the version
  Tiny Tapeout's CI uses.

Set `TT_MODE=container` or `TT_MODE=docker` to override the detection.

## You need on the host

- Docker, running, and usable without `sudo`
- Git, make and iverilog
- Python 3.11 or 3.12 with `venv` (or `uv`)
- Optional: Nix for the precheck; `librsvg2-bin` and `pngquant` for PNG renders

Keep the project outside `/tmp`, which Tiny Tapeout's
bundled Yosys can't read.

## Use

First fill in `title`, `author` and `description` in `info.yaml`. Hardening
stops if any of them is empty.

```bash
./scripts/setup.sh         # once; run again to update
./scripts/test.sh          # test the Verilog
./scripts/harden.sh        # Verilog to GDS
./scripts/test.sh gl       # test the hardened netlist
./scripts/precheck.sh      # DRC and pin checks
./scripts/view.sh          # KLayout; also: openroad, png
```

## Where things go

| Path | Contents |
|---|---|
| `tt_submission/` | GDS, LEF, netlist and stats for the shuttle |
| `runs/wokwi/` | every LibreLane step, with logs and reports |
| `tools/` | Tiny Tapeout's tools (kept out of your commits); `tt` links to them |
| `~/ttsetup/` | host: Python environments and PDK, shared by projects |
| `/foss/designs/.ttsetup/` | container: Python environments, shared by projects |

Versions are set in `config.sh`. Set `TTSETUP` to move the shared folder.

## If it fails

Run the flow stage by stage to find out where: see
[`diagnostic_scripts/`](../diagnostic_scripts/README.md).

- **Placement error GPL-0302:** raise `PL_TARGET_DENSITY_PCT` in
  `src/config.json`, or use more `tiles` in `info.yaml`.
- **Setup violations:** raise `CLOCK_PERIOD` (ns) in `src/config.json`.
- **GUI can't open display (host):** run `xhost +local:docker`.
- **New Verilog file:** add it to `source_files` in `info.yaml` and to
  `PROJECT_SOURCES` in `test/Makefile`.
