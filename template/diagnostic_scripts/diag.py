#!/usr/bin/env python3
"""Run the LibreLane Classic flow one stage or step at a time, and report on it.

Used through the Makefile in this folder (try "make help"). Every run starts
from the newest result of the steps before it, passed to LibreLane as the
initial state.
"""
import argparse
import json
import os
import re
import shlex
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.dirname(HERE)
STEPS_FILE = os.path.join(HERE, "classic_steps.txt")
STAGES_FILE = os.path.join(HERE, "stages.conf")
TEXT_REPORTS = (".rpt", ".json", ".csv", ".txt")
HIT = re.compile(r"\b(error|warning|violation|violated)s?\b", re.I)
QUIET = re.compile(r"INFO +(Skipping step|Gating variable for step)")
NO_HIT = re.compile(r"\b(0|no) (error|warning|violation)s?\b", re.I)


def die(msg, code=2):
    print(f"[diag] ERROR: {msg}", file=sys.stderr)
    sys.exit(code)


def info(msg):
    print(f"[diag] {msg}", flush=True)


def slug(step_id):
    return re.sub(r"[^a-z0-9]+", "-", step_id.lower()).strip("-")


def when(ts):
    return time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(ts))


def load_json(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


# ----------------------------------------------------------- steps and stages
class Stage:
    def __init__(self, name, steps, start, overrides, desc):
        self.name, self.steps, self.start = name, steps, start
        self.overrides, self.desc = overrides, desc
        self.optional = desc.startswith("optional")


def load_steps():
    with open(STEPS_FILE) as f:
        return [s.strip() for s in f if s.strip() and not s.startswith("#")]


def load_stages(all_steps):
    stages, problems, expected = [], [], 0
    with open(STAGES_FILE) as f:
        rows = [r for r in f if r.strip() and not r.startswith("#")]
    for row in rows:
        cols = [c.strip() for c in row.split("|")]
        if len(cols) != 5:
            problems.append(f"need 5 columns: {row.strip()}")
            continue
        name, first, last, overrides, desc = cols
        missing = [s for s in (first, last) if s not in all_steps]
        if missing:
            problems.append(f"stage '{name}': {', '.join(missing)} not in classic_steps.txt")
            continue
        a, b = all_steps.index(first), all_steps.index(last)
        if a != expected or b < a:
            problems.append(f"stage '{name}' leaves a gap, overlaps, or is out of order")
        expected = b + 1
        stages.append(Stage(name, all_steps[a:b + 1], a, overrides.split(), desc))
    if not problems and expected != len(all_steps):
        problems.append(f"steps after the last stage: {', '.join(all_steps[expected:])}")
    return stages, problems


# ------------------------------------------------------------- run directory
class Runs:
    """The step folders LibreLane wrote into one run directory."""

    def __init__(self, run_dir, all_steps):
        self.dir, self.all_steps = run_dir, all_steps
        self.latest = {}
        ids = {slug(s): s for s in all_steps}
        for name in os.listdir(run_dir) if os.path.isdir(run_dir) else []:
            m = re.match(r"(\d+)-(.+)$", name)
            step = ids.get(m.group(2)) if m else None
            if step is None:
                continue
            path = os.path.join(run_dir, name)
            state = os.path.join(path, "state_out.json")
            done = os.path.isfile(state)
            entry = {"name": name, "path": path, "state": state, "done": done,
                     "number": int(m.group(1)), "step": step,
                     "time": os.path.getmtime(state if done else path)}
            # Step folders are numbered in the order they ran.
            if step not in self.latest or entry["number"] > self.latest[step]["number"]:
                self.latest[step] = entry

    def before(self, index):
        """Result to start step number `index` from, and what is wrong with it."""
        earlier = [self.latest[s] for s in self.all_steps[:index] if s in self.latest]
        done = [e for e in earlier if e["done"]]
        if not done:
            return None, "nothing has run before this yet. Use 'make upto-<stage>' to run the stages in order."
        start = done[-1]
        failed = [e for e in earlier if not e["done"]]
        newer = [e for e in done if e["number"] > start["number"]]
        if failed:
            return start, f"{failed[0]['name']} failed. Fix that and re-run its stage first."
        if newer:
            return start, (f"the result to start from ({start['name']}) is out of date: "
                           f"{newer[-1]['name']} ran after it. Re-run the stages in between.")
        return start, None


# ------------------------------------------------------------------- running
def librelane(args):
    """The LibreLane command for the mode scripts/config.sh detected (see diag.sh)."""
    mode, pdk_root, pdk = (os.environ.get(k) for k in ("TT_MODE", "PDK_ROOT", "PDK"))
    if not (mode and pdk_root and pdk):
        die("run this through the Makefile")
    pdk_args = ["--pdk-root", pdk_root, "--pdk", pdk]
    if mode == "container":
        return ["python3", "-m", "librelane", "--manual-pdk"] + pdk_args + args
    # --pdk-root comes first too: options after --dockerized only apply inside.
    return [sys.executable, "-m", "librelane", "--pdk-root", pdk_root,
            "--docker-no-tty", "--dockerized"] + pdk_args + args


def run_and_log(cmd, log_path):
    os.makedirs(os.path.dirname(log_path), exist_ok=True)
    line = "$ " + " ".join(shlex.quote(c) for c in cmd)
    info(line)
    with open(log_path, "w") as log:
        log.write(line + "\n")
        with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True, errors="replace", cwd=PROJECT,
                              env={**os.environ, "COLUMNS": "200"}) as p:
            quiet = False
            for out in p.stdout:
                log.write(out)
                # Hide the message about each step outside this stage, with its
                # wrapped continuation lines. The log file keeps everything.
                quiet = bool(QUIET.search(out)) or (quiet and out.startswith("     "))
                if not quiet:
                    sys.stdout.write(out)
        return p.returncode


def run_slice(stage, a, all_steps):
    """Run one stage (or a one-step Stage), then print its report."""
    if not os.path.isfile(a.config):
        die(f"no config at {a.config}; run this through the Makefile")
    start, problem = Runs(a.run_dir, all_steps).before(stage.start)
    if stage.start == 0:
        problem = None
    if problem and not a.force:
        die(problem + " FORCE=1 runs it anyway.")
    if problem:
        info(f"FORCE=1, ignoring: {problem}")

    args = ["--hide-progress-bar", "--run-tag", os.path.basename(a.run_dir),
            "--force-run-dir", a.run_dir, "--from", stage.steps[0], "--to", stage.steps[-1]]
    if start:
        info(f"starting from {start['name']} ({when(start['time'])})")
        args += ["--with-initial-state", start["state"]]
    else:
        # Without this, LibreLane would start from the newest state in the run
        # folder, even one from a later stage.
        empty = os.path.join(a.run_dir, "_diag", "empty_state.json")
        os.makedirs(os.path.dirname(empty), exist_ok=True)
        with open(empty, "w") as f:
            f.write('{"metrics": {}}\n')
        args += ["--with-initial-state", empty]
    for o in stage.overrides:
        args += ["-c", o]
    args += shlex.split(a.extra) + [a.config]

    os.makedirs(a.run_dir, exist_ok=True)
    began = time.time()
    log = os.path.join(a.run_dir, "_diag", "logs",
                       f"{slug(stage.name)}-{time.strftime('%Y%m%d-%H%M%S')}.log")
    info(f"=== {stage.name}: {stage.steps[0]} -> {stage.steps[-1]} ===")
    rc = run_and_log(librelane(args), log)
    report(stage, a, all_steps, log)
    info(f"{stage.name} {'finished' if rc == 0 else f'FAILED (exit {rc})'} "
         f"in {time.time() - began:.0f}s")
    return rc


# ------------------------------------------------------------------- reports
def hits(path):
    with open(path, errors="replace") as f:
        return [s.rstrip()[:200] for s in f if HIT.search(s) and not NO_HIT.search(s)]


def short(value, run_dir):
    if isinstance(value, dict):
        return ", ".join(f"{k}: {short(v, run_dir)}" for k, v in value.items())
    if isinstance(value, list):
        return ", ".join(short(v, run_dir) for v in value)
    text = str(value)
    # State files hold the paths as seen inside the container.
    marker = os.path.relpath(run_dir, PROJECT) + os.sep
    return text.split(marker, 1)[1] if marker in text else text


def step_report(e, a, out):
    out.append(f"\n-- {e['name']}  [{'ok' if e['done'] else 'FAILED'}]  {when(e['time'])}")
    if e["done"]:
        before, after = load_json(os.path.join(e["path"], "state_in.json")), load_json(e["state"])
        for k, v in after.items():
            if k != "metrics" and v is not None and before.get(k) != v:
                out.append(f"   output  {k}: {short(v, a.run_dir)}")
        old, new = before.get("metrics") or {}, after.get("metrics") or {}
        changed = [(k, v) for k, v in new.items() if old.get(k) != v]
        shown = changed if a.verbose else changed[:20]
        for k, v in shown:
            out.append(f"   metric  {k} = {v}" + (f"  (was {old[k]})" if k in old else ""))
        if len(changed) > len(shown):
            out.append(f"   ... {len(changed) - len(shown)} more metrics (VERBOSE=1 shows all)")
    for root, _, files in sorted(os.walk(e["path"])):
        for name in sorted(files):
            path = os.path.join(root, name)
            rel = os.path.relpath(path, e["path"])
            if name in ("state_in.json", "state_out.json", "config.json", "runtime.txt") or name.endswith(".process_stats.json"):
                continue
            out.append(f"   file    {rel}  ({os.path.getsize(path):,} bytes)")
            if name.endswith(".log"):
                found = hits(path)
                limit = 50 if a.verbose else 5
                out += [f"           {h}" for h in found[:limit]]
                if len(found) > limit:
                    out.append(f"           ... {len(found) - limit} more lines")
            elif a.verbose and name.endswith(TEXT_REPORTS):
                with open(path, errors="replace") as f:
                    lines = f.read().splitlines()
                out += [f"           {s[:200]}" for s in lines[:80]]
                if len(lines) > 80:
                    out.append(f"           ... {len(lines) - 80} more lines")


def report(stage, a, all_steps, log=None):
    runs = Runs(a.run_dir, all_steps)
    out = ["", "=" * 78, f" {stage.name}: {stage.desc}", f" {a.run_dir}", "=" * 78]
    skipped = []
    for s in stage.steps:
        if s in runs.latest:
            step_report(runs.latest[s], a, out)
        else:
            skipped.append(s)
    if skipped:
        out += ["", "-- not run (switched off in the config, or the flow stopped earlier):"]
        out += [f"   {s}" for s in skipped]
    if log:
        out += ["", f"-- full log: {os.path.relpath(log, PROJECT)}"]
    text = "\n".join(out) + "\n"
    print(text)
    path = os.path.join(a.run_dir, "_diag", "reports", f"{slug(stage.name)}.txt")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)
    info(f"report saved: {os.path.relpath(path, PROJECT)}")


def status(stages, a, all_steps):
    runs = Runs(a.run_dir, all_steps)
    print(f"{a.run_dir}\n\n{'stage':<11}{'steps run':<11}{'last run':<21}state")
    newest = 0
    for st in stages:
        found = [runs.latest[s] for s in st.steps if s in runs.latest]
        if not found:
            print(f"{st.name:<11}{'0/' + str(len(st.steps)):<11}{'-':<21}not run")
            continue
        failed = [e["name"] for e in found if not e["done"]]
        if failed:
            state = f"FAILED at {failed[0]}"
        elif min(e["number"] for e in found) < newest:
            state = "out of date (an earlier stage ran later)"
        else:
            state = "ok"
        newest = max([newest] + [e["number"] for e in found])
        print(f"{st.name:<11}{str(len(found)) + '/' + str(len(st.steps)):<11}"
              f"{when(max(e['time'] for e in found)):<21}{state}")


def view(stage, a, all_steps):
    runs = Runs(a.run_dir, all_steps)
    done = [runs.latest[s] for s in stage.steps if s in runs.latest and runs.latest[s]["done"]]
    if not done:
        die(f"stage '{stage.name}' has no finished step to open")
    flow = {"openroad": "OpenInOpenROAD", "klayout": "OpenInKLayout"}[a.tool]
    info(f"opening {done[-1]['name']} in {a.tool}")
    viewer = os.path.join(a.run_dir, "_diag", "viewer")
    os.makedirs(viewer, exist_ok=True)   # LibreLane wants it to exist already
    return subprocess.call(librelane(
        ["--flow", flow, "--run-tag", "viewer", "--force-run-dir", viewer,
         "--with-initial-state", done[-1]["state"], a.config]), cwd=PROJECT)


SYNC = """
from librelane.flows import Flow
import librelane
used = set()
print("# LibreLane Classic flow, ordered step IDs, from librelane " + librelane.__version__ + ".")
print("# Regenerate from the LibreLane in your image with: make sync-steps")
for s in Flow.factory.get("Classic").Steps:
    name, n = s.id, 0
    while name in used:
        n += 1
        name = f"{s.id}-{n}"
    used.add(name)
    print(name)
"""


def sync_steps():
    r = subprocess.run([sys.executable, "-c", SYNC], capture_output=True, text=True)
    if r.returncode:
        die(f"could not read the steps from LibreLane:\n{r.stderr}")
    with open(STEPS_FILE, "w") as f:
        f.write(r.stdout)
    info(f"wrote {len(load_steps())} steps to classic_steps.txt")


# ---------------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("command", choices=["run", "upto", "step", "report", "status", "stages",
                                        "view", "check", "sync-steps"])
    ap.add_argument("name", nargs="?", help="stage name, or step ID for 'step'")
    ap.add_argument("--tag", default="diag")
    ap.add_argument("--config", default="src/config_merged.json")
    ap.add_argument("--extra", default="")
    ap.add_argument("--tool", choices=["openroad", "klayout"], default="openroad")
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--verbose", action="store_true")
    a = ap.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", a.tag):
        die("TAG may only use letters, digits, '.', '_' and '-'")
    a.run_dir = os.path.join(PROJECT, "diagnostic_runs", a.tag)
    a.config = os.path.join(PROJECT, a.config)

    if a.command == "sync-steps":
        sync_steps()
    all_steps = load_steps()
    stages, problems = load_stages(all_steps)
    if problems:
        die("stages.conf doesn't match classic_steps.txt:\n  " + "\n  ".join(problems))
    if a.command in ("check", "sync-steps"):
        info(f"{len(stages)} stages cover all {len(all_steps)} steps")
        return 0
    if a.command == "stages":
        for st in stages:
            print(f"  {st.name:<11}{st.desc}")
        return 0
    if a.command == "status":
        status(stages, a, all_steps)
        return 0
    if a.command == "step":
        ids = {s.lower(): s for s in all_steps}
        step = ids.get((a.name or "").lower()) or die(
            f"unknown step '{a.name}'; classic_steps.txt lists them all")
        overrides = next(st.overrides for st in stages if step in st.steps)
        return run_slice(Stage(step, [step], all_steps.index(step), overrides, "single step"),
                         a, all_steps)

    stage = next((s for s in stages if s.name == a.name), None) or die(
        f"unknown stage '{a.name}'; one of: {', '.join(s.name for s in stages)}")
    if a.command == "run":
        return run_slice(stage, a, all_steps)
    if a.command == "upto":
        for st in stages[:stages.index(stage) + 1]:
            if st.optional and st is not stage:
                continue
            rc = run_slice(st, a, all_steps)
            if rc:
                die(f"stopped at stage '{st.name}'", rc)
        return 0
    if a.command == "report":
        report(stage, a, all_steps)
        return 0
    return view(stage, a, all_steps)


if __name__ == "__main__":
    sys.exit(main())
