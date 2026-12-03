SHELL := /bin/bash
VERILATOR ?= verilator
OBJ_DIR := build

# Shared definitions must be compiled before modules that import them.
PKG := common/rv32_ooo_pkg.sv
COMMON := $(PKG) common/frontend_backend_if.sv common/backend_memory_if.sv common/csr_accelerator_if.sv
BACKEND_PKG := rtl/backend_pkg.sv
RTL_ALL := $(BACKEND_PKG) $(filter-out $(BACKEND_PKG),$(sort $(wildcard rtl/*.sv)))
VFLAGS := --sv --timing --assert -Wall -Wno-fatal -j 2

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
	@COURSE_COMMON="$(COURSE_COMMON)" bash scripts/setup_common.sh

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
