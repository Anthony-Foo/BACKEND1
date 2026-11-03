SHELL := /bin/bash
VERILATOR ?= verilator
OBJ_DIR := build
COMMON := common/rv32_ooo_pkg.sv common/frontend_backend_if.sv common/backend_memory_if.sv common/csr_accelerator_if.sv
PKG := common/rv32_ooo_pkg.sv
RTL_ALL := $(sort $(wildcard rtl/*.sv))
VFLAGS := --sv --timing --assert -Wall -Wno-fatal -j 2

.DEFAULT_GOAL := help
.PHONY: help setup files lint lint-all test test-iq test-dispatch test-alu waves clean test-backend-dispatch test-weakeup

help:
	@echo 'ECE 180DA/DW - full backend RTL starter'
	@echo 'make setup           Fetch 4 official shared .sv files'
	@echo 'make files           List every .sv in this project'
	@echo 'make test            Run issue queue, dispatch and ALU unit tests'
	@echo 'make test-iq         Run issue queue storage/reset test'
	@echo 'make test-dispatch   Run dispatch prefix-acceptance test'
	@echo 'make test-alu        Run ALU computation/handshake test'
	@echo 'make lint            Lint the issue-queue milestone'
	@echo 'make lint-all        Lint all RTL modules with backend_top'
	@echo 'make waves           Produce issue queue VCD'
	@echo 'make clean           Remove build/'

setup:
	@COURSE_COMMON="$(COURSE_COMMON)" bash scripts/setup_common.sh

files:
	@find rtl tb common -name '*.sv' -type f | sort

lint: setup
	$(VERILATOR) --lint-only $(VFLAGS) --top-module tb_issue_queue $(PKG) rtl/issue_queue.sv tb/tb_issue_queue.sv

lint-all: setup
	$(VERILATOR) --lint-only $(VFLAGS) --top-module backend_top $(COMMON) $(RTL_ALL)

test-iq: setup
	@mkdir -p build/iq/waves
	$(VERILATOR) --binary $(VFLAGS) --trace --top-module tb_issue_queue --Mdir build/iq/obj $(PKG) rtl/issue_queue.sv tb/tb_issue_queue.sv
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

test: test-iq test-dispatch test-alu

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