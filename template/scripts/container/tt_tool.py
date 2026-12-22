"""Run Tiny Tapeout's tt_tool.py with the LibreLane and PDK of IIC-OSIC-TOOLS.

tt/ itself is not modified. Three things differ from plain tt_tool.py:
- LibreLane runs with the container's Python, not the one with tt_tool's packages.
- LibreLane uses the container's PDK (--manual-pdk) instead of downloading one.
- The PDK version is also read from COMMIT, the file the container's PDK has.
"""

import os
import runpy
import sys

TT_DIR = os.path.join(os.getcwd(), "tt")
sys.path.insert(0, TT_DIR)

import project  # noqa: E402
import tech  # noqa: E402

pdk_name = os.environ["PDK"]
pdk_tech = tech.tech_map[pdk_name]
pdk_tech.librelane_pdk_args += " --manual-pdk"


def container_env(self, no_venv=False):
    env = os.environ.copy()
    env["PATH"] = env["TT_CONTAINER_PATH"]
    env["PYTHONPATH"] = env["TT_CONTAINER_PYTHONPATH"]
    return env


project.Project.librelane_env = container_env

original_read = pdk_tech.read_pdk_version


def read_pdk_version(pdk_root):
    try:
        return original_read(pdk_root)
    except Exception:
        version = "unknown"
        try:
            with open(os.path.join(pdk_root, pdk_name, "COMMIT")) as f:
                version = f.read().split()[-1]
        except (OSError, IndexError):
            print("Warning: could not find the PDK version", file=sys.stderr)
        return tech.PDKVersionInfo(source="IHP-Open-PDK", version=version)


pdk_tech.read_pdk_version = read_pdk_version

script = os.path.join(TT_DIR, "tt_tool.py")
sys.argv[0] = script
runpy.run_path(script, run_name="__main__")
