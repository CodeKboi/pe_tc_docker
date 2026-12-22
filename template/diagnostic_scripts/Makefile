# Run the hardening flow one stage at a time. From the project folder:
#   make -C diagnostic_scripts help
# Works on the host and inside IIC-OSIC-TOOLS, like the files in scripts/.

SHELL := /bin/bash
.DEFAULT_GOAL := help

DIAG_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))

TAG     ?= diag
STAGE   ?= place
STEP    ?=
EXTRA   ?=
FORCE   ?= 0
VERBOSE ?= 0
export EXTRA

OPTS = --tag "$(TAG)" --extra="$$EXTRA" \
       $(if $(filter 1,$(FORCE)),--force) $(if $(filter 1,$(VERBOSE)),--verbose)

LOCAL  = python3 "$(DIAG_DIR)/diag.py"
RUN    = "$(DIAG_DIR)/diag.sh"

STAGES := $(shell awk -F'|' '!/^\#/ && NF==5 {gsub(/ /,"",$$1); print $$1}' "$(DIAG_DIR)/stages.conf")

.PHONY: help all step gui klayout status stages check-stages sync-steps list-runs clean-run \
        $(STAGES) $(STAGES:%=upto-%) $(STAGES:%=report-%)

$(STAGES):
	@$(RUN) run $@ $(OPTS)

$(STAGES:%=upto-%): upto-%:
	@$(RUN) upto $* $(OPTS)

all: upto-checks

step:
	@[ -n "$(STEP)" ] || { echo "[diag] set STEP=<step id>, e.g. STEP=OpenROAD.CTS"; exit 2; }
	@$(RUN) step "$(STEP)" $(OPTS)

gui:
	@$(RUN) view $(STAGE) --tool openroad $(OPTS)

klayout:
	@$(RUN) view $(STAGE) --tool klayout $(OPTS)

sync-steps:
	@$(RUN) sync-steps

$(STAGES:%=report-%): report-%:
	@$(LOCAL) report $* $(OPTS)

status:
	@$(LOCAL) status $(OPTS)

stages:
	@$(LOCAL) stages

check-stages:
	@$(LOCAL) check

list-runs:
	@ls -1 "$(DIAG_DIR)/../diagnostic_runs"

clean-run:
	@[[ "$(TAG)" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$$ ]] || { echo "[diag] bad TAG"; exit 2; }
	rm -rf -- "$(DIAG_DIR)/../diagnostic_runs/$(TAG)"

help:
	@echo "Run the hardening flow one stage at a time:"
	@echo
	@echo "  make <stage>           run one stage and show its report"
	@echo "  make upto-<stage>      run every stage up to and including <stage>"
	@echo "  make all               run every stage"
	@echo "  make step STEP=<id>    run a single step, e.g. STEP=OpenROAD.CTS"
	@echo "  make report-<stage>    show a report again (VERBOSE=1 prints the files)"
	@echo "  make status            which stages are ok, failed or out of date"
	@echo "  make gui STAGE=<stage>       open a stage's result in OpenROAD"
	@echo "  make klayout STAGE=<stage>   open a stage's result in KLayout"
	@echo "  make list-runs | clean-run | sync-steps | check-stages"
	@echo
	@echo "Stages:"
	@$(LOCAL) stages
	@echo
	@echo "Options: TAG=<name> (separate runs)  EXTRA='-c KEY=VALUE'  FORCE=1  VERBOSE=1"
