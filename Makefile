SHELL := /bin/bash
VERILATOR ?= verilator
OBJ_DIR := build
COMMON := common/rv32_ooo_pkg.sv common/accelerator_pkg.sv common/frontend_backend_if.sv common/backend_memory_if.sv common/csr_accelerator_if.sv
PKG := common/rv32_ooo_pkg.sv
RTL_ALL := rtl/backend_pkg.sv $(filter-out rtl/backend_pkg.sv,$(sort $(wildcard rtl/*.sv)))
EXEC_RTL := rtl/backend_pkg.sv rtl/backend_lane.sv rtl/alu_unit.sv rtl/branch_unit.sv rtl/recovery_control.sv rtl/PRF_ready_table.sv rtl/bypass_network.sv rtl/result_buffer.sv
VFLAGS := --sv --timing --assert -Wall -Wno-fatal -j 2

# ----------------------------------------------------------------------------
# Output mode
#   make test-csr        clean output: test results + warnings worth reading
#   make test-csr V=1    full Verilator / compiler / simulator output (old style)
# Full logs are always saved: build/<name>/build.log and build/<name>/sim.log
# ----------------------------------------------------------------------------
V ?= 0

# Warnings hidden in clean mode (known harmless): course files, testbench style
QUIET_WARN := TIMESCALEMOD|UNUSEDPARAM|PROCASSINIT|BLKSEQ|: common/|UNUSEDSIGNAL: tb/

# Build + run one testbench
# $(1) = build folder, $(2) = top module, $(3) = source files
define run_test
	@mkdir -p build/$(1)
	@if [ "$(V)" = "1" ]; then \
		$(VERILATOR) --binary $(VFLAGS) --trace --top-module $(2) --Mdir build/$(1)/obj $(3) && ./build/$(1)/obj/V$(2); exit $$?; fi; \
	echo "== $(2) =="; \
	if ! $(VERILATOR) --binary $(VFLAGS) --trace --top-module $(2) --Mdir build/$(1)/obj $(3) > build/$(1)/build.log 2>&1; then \
		cat build/$(1)/build.log; echo "BUILD FAILED: $(2)"; exit 1; fi; \
	grep -E '^%Warning' build/$(1)/build.log | grep -v -E '$(QUIET_WARN)' | sed 's/^/  /'; \
	if ./build/$(1)/obj/V$(2) > build/$(1)/sim.log 2>&1 && ! grep -qE '%(Fatal|Error)' build/$(1)/sim.log; then \
		grep -v -E '^- ' build/$(1)/sim.log; \
	else cat build/$(1)/sim.log; echo "TEST FAILED: $(2) (full log: build/$(1)/sim.log)"; exit 1; fi
endef

# Lint only (no simulation)
# $(1) = log name, $(2) = top module, $(3) = source files
define run_lint
	@mkdir -p build
	@if [ "$(V)" = "1" ]; then $(VERILATOR) --lint-only $(VFLAGS) --top-module $(2) $(3); exit $$?; fi; \
	echo "== lint $(2) =="; \
	if ! $(VERILATOR) --lint-only $(VFLAGS) --top-module $(2) $(3) > build/$(1).log 2>&1; then \
		cat build/$(1).log; echo "LINT FAILED: $(2)"; exit 1; fi; \
	grep -E '^%Warning' build/$(1).log | grep -v -E '$(QUIET_WARN)' | sed 's/^/  /'; \
	echo "LINT OK: $(2) (full log: build/$(1).log)"
endef

.DEFAULT_GOAL := help
.PHONY: help setup files lint lint-all test test-iq test-dispatch test-alu \
        test-wakeup test-prf test-result-buffer test-completion-arbiter \
        test-legacy test-backend-dispatch waves clean

help:
	@echo 'ECE 180DA/DW - backend RTL verification'
	@echo 'make setup                    Fetch 4 official shared .sv files'
	@echo 'make files                    List every .sv in this project'
	@echo 'make test                     Run all five updated directed unit tests'
	@echo 'make test-iq                  Test issue queue'
	@echo 'make test-wakeup              Test wakeup/select'
	@echo 'make test-prf                 Test integrated PRF/ready table'
	@echo 'make test-result-buffer       Test result buffer'
	@echo 'make test-completion-arbiter  Test completion arbiter'
	@echo 'make test-dispatch            Test dispatch control (existing TB)'
	@echo 'make test-alu                 Test ALU (existing TB)'
	@echo 'make test-legacy              Run existing dispatch and ALU tests'
	@echo 'make test-backend-dispatch    Test backend integration (requires updated top/TB)'
	@echo 'make lint                     Lint issue queue and its testbench'
	@echo 'make lint-all                 Lint full backend (requires updated top)'
	@echo 'make waves                    Run IQ with tracing (requires TB dump calls)'
	@echo 'make clean                    Remove build/'

setup:
	@COURSE_COMMON="$(COURSE_COMMON)" bash scripts/setup_common.sh > /dev/null

files:
	@find rtl tb common -name '*.sv' -type f | sort

# -----------------------------------------------------------------------------
# Lint
# -----------------------------------------------------------------------------
lint: setup
	$(VERILATOR) --lint-only $(VFLAGS) --top-module tb_issue_queue \
		$(PKG) rtl/issue_queue.sv tb/tb_issue_queue.sv

lint-all: setup
	$(VERILATOR) --lint-only $(VFLAGS) --top-module backend_top \
		$(COMMON) $(RTL_ALL)

test: test-iq test-wakeup test-prf test-result-buffer test-completion-arbiter
	@echo 'All five directed backend unit tests passed.'

test-iq: setup
	@mkdir -p $(OBJ_DIR)/iq/obj $(OBJ_DIR)/waves
	$(VERILATOR) --binary $(VFLAGS) --trace --top-module tb_issue_queue \
		--Mdir $(OBJ_DIR)/iq/obj \
		$(PKG) rtl/issue_queue.sv tb/tb_issue_queue.sv
	./$(OBJ_DIR)/iq/obj/Vtb_issue_queue

test-wakeup: setup
	@mkdir -p $(OBJ_DIR)/wakeup/obj
	$(VERILATOR) --binary $(VFLAGS) --top-module tb_wakeup_select \
		--Mdir $(OBJ_DIR)/wakeup/obj \
		$(PKG) rtl/wakeup_select.sv tb/tb_wakeup_select.sv
	./$(OBJ_DIR)/wakeup/obj/Vtb_wakeup_select

test-prf: setup
	@mkdir -p $(OBJ_DIR)/prf/obj
	$(VERILATOR) --binary $(VFLAGS) --top-module tb_prf \
		--Mdir $(OBJ_DIR)/prf/obj \
		$(PKG) rtl/PRF_ready_table.sv tb/tb_prf.sv
	./$(OBJ_DIR)/prf/obj/Vtb_prf

test-result-buffer: setup
	@mkdir -p $(OBJ_DIR)/result_buffer/obj
	$(VERILATOR) --binary $(VFLAGS) --top-module tb_result_buffer \
		--Mdir $(OBJ_DIR)/result_buffer/obj \
		$(PKG) $(BACKEND_PKG) rtl/result_buffer.sv tb/tb_result_buffer.sv
	./$(OBJ_DIR)/result_buffer/obj/Vtb_result_buffer

test-completion-arbiter: setup
	@mkdir -p $(OBJ_DIR)/completion_arbiter/obj
	$(VERILATOR) --binary $(VFLAGS) --top-module tb_completion_arbiter \
		--Mdir $(OBJ_DIR)/completion_arbiter/obj \
		$(PKG) $(BACKEND_PKG) rtl/completion_arbiter.sv tb/tb_completion_arbiter.sv
	./$(OBJ_DIR)/completion_arbiter/obj/Vtb_completion_arbiter

# -----------------------------------------------------------------------------
# Waveforms and cleanup
# -----------------------------------------------------------------------------
# The directed IQ testbench must contain $dumpfile/$dumpvars to produce a VCD.
waves: test-iq
	@mkdir -p $(OBJ_DIR)/waves
	@rm -f $(OBJ_DIR)/waves/issue_queue.vcd
	./$(OBJ_DIR)/iq/obj/Vtb_issue_queue +trace
	@test -s $(OBJ_DIR)/waves/issue_queue.vcd || { \
		echo 'No VCD generated. Add dumpfile/dumpvars to tb_issue_queue.sv.'; exit 1; }
	@echo 'See $(OBJ_DIR)/waves/issue_queue.vcd'

clean:
	rm -rf $(OBJ_DIR)
