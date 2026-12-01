SHELL := /bin/bash
VERILATOR ?= verilator
OBJ_DIR := build
COMMON := common/rv32_ooo_pkg.sv common/accelerator_pkg.sv common/frontend_backend_if.sv common/backend_memory_if.sv common/csr_accelerator_if.sv
PKG := common/rv32_ooo_pkg.sv
RTL_ALL := rtl/backend_pkg.sv $(filter-out rtl/backend_pkg.sv,$(sort $(wildcard rtl/*.sv)))
EXEC_RTL := rtl/backend_pkg.sv rtl/backend_lane.sv rtl/alu_unit.sv rtl/branch_unit.sv rtl/recovery_control.sv rtl/PRF_ready_table.sv rtl/bypass_network.sv rtl/result_buffer.sv
VFLAGS := --sv --timing --assert -Wall -Wno-fatal -j 2

.DEFAULT_GOAL := help
.PHONY: help setup files lint lint-all test test-iq test-dispatch test-alu test-branch test-execution test-result-buffer test-prf waves clean test-backend-dispatch test-wakeup

help:
	@echo 'ECE 180DA/DW - full backend RTL starter'
	@echo 'make setup           Fetch 4 official shared .sv files'
	@echo 'make files           List every .sv in this project'
	@echo 'make test            Run all unit and execution/dispatch integration tests'
	@echo 'make test-iq         Run issue queue storage/reset test'
	@echo 'make test-dispatch   Run dispatch prefix-acceptance test'
	@echo 'make test-alu        Run three-ALU arithmetic and operand-mux tests'
	@echo 'make test-branch     Run branch/jump conditions and targets tests'
	@echo 'make test-execution  Run execution pipeline, forwarding and recovery tests'
	@echo 'make test-result-buffer  Run completion backpressure/recovery tests'
	@echo 'make test-prf        Run combined PRF/readiness and speculation tests'
	@echo 'make lint            Lint the issue-queue milestone'
	@echo 'make lint-all        Lint all RTL modules with backend_top'
	@echo 'make waves           Produce issue queue VCD'
	@echo 'make clean           Remove build/'

setup:
	@COURSE_COMMON="$(COURSE_COMMON)" bash scripts/setup_common.sh

files:
	@find rtl tb common -name '*.sv' -type f | sort

lint: setup
	$(VERILATOR) --lint-only $(VFLAGS) --top-module tb_issue_queue $(PKG) rtl/dispatch_control.sv rtl/issue_queue.sv tb/tb_issue_queue.sv

lint-all: setup
	$(VERILATOR) --lint-only $(VFLAGS) --top-module backend_top $(COMMON) $(RTL_ALL)

test-iq: setup
	@mkdir -p build/iq/waves
	$(VERILATOR) --binary $(VFLAGS) --trace --top-module tb_issue_queue --Mdir build/iq/obj $(PKG) rtl/dispatch_control.sv rtl/issue_queue.sv tb/tb_issue_queue.sv
	@mkdir -p build/waves
	./build/iq/obj/Vtb_issue_queue

test-dispatch: setup
	@mkdir -p build/dispatch
	$(VERILATOR) --binary $(VFLAGS) --top-module tb_dispatch_control --Mdir build/dispatch/obj $(PKG) rtl/dispatch_control.sv tb/tb_dispatch_control.sv
	./build/dispatch/obj/Vtb_dispatch_control

test-alu: setup
	@mkdir -p build/alu
	$(VERILATOR) --binary $(VFLAGS) --top-module tb_alu_unit --Mdir build/alu/obj $(PKG) rtl/alu_unit.sv tb/tb_alu_unit.sv
	./build/alu/obj/Vtb_alu_unit

test-branch: setup
	@mkdir -p build/branch
	$(VERILATOR) --binary $(VFLAGS) --top-module tb_branch_unit --Mdir build/branch/obj $(PKG) rtl/branch_unit.sv tb/tb_branch_unit.sv
	./build/branch/obj/Vtb_branch_unit

test-execution: setup
	@mkdir -p build/execution
	$(VERILATOR) --binary $(VFLAGS) --top-module tb_execution_pipeline --Mdir build/execution/obj $(PKG) $(EXEC_RTL) tb/tb_execution_pipeline.sv
	./build/execution/obj/Vtb_execution_pipeline

test-result-buffer: setup
	@mkdir -p build/result_buffer
	$(VERILATOR) --binary $(VFLAGS) --top-module tb_result_buffer --Mdir build/result_buffer/obj $(PKG) rtl/result_buffer.sv tb/tb_result_buffer.sv
	./build/result_buffer/obj/Vtb_result_buffer

test-prf: setup
	@mkdir -p build/prf
	$(VERILATOR) --binary $(VFLAGS) --top-module tb_prf_ready_table --Mdir build/prf/obj $(PKG) rtl/PRF_ready_table.sv tb/tb_prf_ready_table.sv
	./build/prf/obj/Vtb_prf_ready_table

test: test-iq test-dispatch test-alu test-branch test-execution test-result-buffer test-prf test-wakeup test-backend-dispatch

waves: setup
	@$(MAKE) test-iq
	@mkdir -p build/waves
	./build/iq/obj/Vtb_issue_queue +trace
	@echo 'See build/waves/issue_queue.vcd'

clean:
	rm -rf build


test-backend-dispatch: setup
	@mkdir -p build/backend_dispatch/obj
	$(VERILATOR) --binary $(VFLAGS) \
		--top-module tb_backend_dispatch \
		--Mdir build/backend_dispatch/obj \
		$(COMMON) \
		rtl/dispatch_control.sv \
		rtl/issue_queue.sv \
		rtl/csr_control.sv \
		rtl/backend_top.sv \
		tb/tb_backend_dispatch.sv
	./build/backend_dispatch/obj/Vtb_backend_dispatch

test-wakeup: setup
	@mkdir -p build/wakeup/obj
	$(VERILATOR) --binary $(VFLAGS) \
		--top-module tb_wakeup_select \
		--Mdir build/wakeup/obj \
		$(PKG) \
		rtl/wakeup_select.sv \
		tb/tb_wakeup_select.sv
	./build/wakeup/obj/Vtb_wakeup_select
