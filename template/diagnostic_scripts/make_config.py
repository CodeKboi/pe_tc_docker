"""Write src/config_merged.json from info.yaml and src/config.json.

Same as "tt_tool.py --create-user-config", minus its check of the Verilog
ports: broken Verilog should reach the lint stage, which reports it in detail.
"""
import logging
import os
import sys

sys.path.insert(0, os.path.join(os.getcwd(), "tt"))

from project import Project  # noqa: E402
from tt_logging import setup_logging  # noqa: E402

setup_logging(logging.WARNING)
project = Project(0, "unknown", ".", os.environ["PDK"], is_user_project=True)
project.check_ports = lambda *args, **kwargs: None
project.create_user_config()
