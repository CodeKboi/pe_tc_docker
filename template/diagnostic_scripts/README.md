# Diagnostic scripts

Run the hardening flow one stage, or one step, at a time and see what each one
produced. Run these in the project folder, on the host or inside IIC-OSIC-TOOLS.
They use the same LibreLane as `scripts/harden.sh` does there.

Run `./scripts/setup.sh` once before the first use.

```bash
make -C diagnostic_scripts lint          # one stage, then its report
make -C diagnostic_scripts synth         # continues from lint's result
make -C diagnostic_scripts upto-cts      # every stage up to cts
make -C diagnostic_scripts step STEP=OpenROAD.CTS   # a single step
make -C diagnostic_scripts status        # which stages are ok, failed or out of date
make -C diagnostic_scripts report-synth VERBOSE=1   # show a report again, in full
make -C diagnostic_scripts gui STAGE=place          # open a result in OpenROAD
```

## Stages

| Stage | Covers |
|---|---|
| `lint` | Verilator lint and lint checks |
| `synth` | Yosys synthesis and netlist checks |
| `sta-pre` | SDC check, timing before layout |
| `floorplan` | Floorplan, rows, tap and endcap cells |
| `pdn` | Power grid |
| `place` | IO, global and detailed placement |
| `cts` | Clock tree and timing repair |
| `grt` | Global routing and antenna repair |
| `drt` | Detailed routing and route checks |
| `fill-sta` | Fill, RC extraction, final timing, IR drop |
| `gds` | GDS and LEF output, render |
| `drc` | Magic DRC (KLayout DRC is off in Tiny Tapeout's config) |
| `lvs` | SPICE extraction and Netgen LVS |
| `eqy` | Optional equivalence check; only runs when you ask for it by name |
| `checks` | Final timing, slew and cap checks |

`classic_steps.txt` lists the steps inside them.

## Options

| Option | Effect |
|---|---|
| `TAG=name` | keep separate runs apart (default `diag`) |
| `EXTRA="-c KEY=VALUE"` | change a LibreLane setting for this run only |
| `VERBOSE=1` | print the contents of report files too |
| `FORCE=1` | run even if the earlier result is missing, failed or out of date |

For example, to try a higher placement density without editing the config:

```bash
make -C diagnostic_scripts upto-place TAG=dense EXTRA="-c PL_TARGET_DENSITY_PCT=75"
```

## Results

Everything goes in `diagnostic_runs/<tag>/`, which git ignores:

- `NN-<step>/`: the step's logs, reports and output files
- `_diag/reports/<stage>.txt`: the report you saw on screen
- `_diag/logs/`: the full LibreLane output

These runs don't touch `runs/wokwi/`, where `scripts/harden.sh` works. Only
`harden.sh` produces files to submit.

## After changing LibreLane version

Run `make -C diagnostic_scripts sync-steps`. If a stage no longer matches, it
tells you which line of `stages.conf` to edit.
