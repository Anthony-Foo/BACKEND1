SHELL := /bin/bash
VERILATOR ?= verilator
OBJ_DIR := build
COMMON := common/rv32_ooo_pkg.sv common/accelerator_pkg.sv common/frontend_backend_if.sv common/backend_memory_if.sv common/csr_accelerator_if.sv
PKG := common/rv32_ooo_pkg.sv
BACKEND_PKG := rtl/backend_pkg.sv
RTL_ALL := rtl/backend_pkg.sv $(filter-out rtl/backend_pkg.sv,$(sort $(wildcard rtl/*.sv)))
EXEC_RTL := rtl/backend_pkg.sv rtl/backend_lane.sv rtl/alu_unit.sv rtl/branch_unit.sv rtl/recovery_control.sv rtl/PRF_ready_table.sv rtl/bypass_network.sv rtl/result_buffer.sv
EXEC_TOP_RTL := $(EXEC_RTL) rtl/completion_arbiter.sv rtl/memory_issue.sv rtl/csr_control.sv rtl/backend_exec.sv
VFLAGS := --sv --timing --assert -Wall -Wno-fatal -j 2

# ----------------------------------------------------------------------------
# Output mode
#   make test-csr        clean output: test results + warnings worth reading
#   make test-csr V=1    full Verilator / compiler / simulator output (old style)
# Full logs are always saved: build/<name>/build.log and build/<name>/sim.log
# ----------------------------------------------------------------------------
V ?= 0
# Reproduce randomized stimulus, e.g. SIM_ARGS='+verilator+seed+180'.
SIM_ARGS ?=

# Warnings hidden in clean mode (known harmless): course files, testbench style
QUIET_WARN := TIMESCALEMOD|UNUSEDPARAM|PROCASSINIT|BLKSEQ|: common/|UNUSEDSIGNAL: tb/

# Build + run one testbench
# $(1) = build folder, $(2) = top module, $(3) = source files
define run_test
	@mkdir -p build/$(1)
	@if [ "$(V)" = "1" ]; then \
		$(VERILATOR) --binary $(VFLAGS) --trace --top-module $(2) --Mdir build/$(1)/obj $(3) && ./build/$(1)/obj/V$(2) $(SIM_ARGS); exit $$?; fi; \
	echo "== $(2) =="; \
	if ! $(VERILATOR) --binary $(VFLAGS) --trace --top-module $(2) --Mdir build/$(1)/obj $(3) > build/$(1)/build.log 2>&1; then \
		cat build/$(1)/build.log; echo "BUILD FAILED: $(2)"; exit 1; fi; \
	grep -E '^%Warning' build/$(1)/build.log | grep -v -E '$(QUIET_WARN)' | sed 's/^/  /'; \
	if ./build/$(1)/obj/V$(2) $(SIM_ARGS) > build/$(1)/sim.log 2>&1 && ! grep -qE '%(Fatal|Error)' build/$(1)/sim.log; then \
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
.PHONY: help setup files lint lint-exec lint-all test-iq test-dispatch test-alu test-branch test-execution test-result-buffer test-prf waves clean test-backend-dispatch test-wakeup test-mi test-csr test-alberto test-completion-arbiter test-prf-ready-table test-backend-top

help:
	@echo 'ECE 180DA/DW - full backend RTL starter'
	@echo 'make test-units      Run all implemented-module regressions (excludes unfinished backend_top)'
	@echo 'make test-backend-exec  Run execution-half integration and completion scoreboard'
	@echo 'make test-bypass     Run all bypass port/tag/priority checks'
	@echo 'make setup           Fetch 4 official shared .sv files'
	@echo 'make files           List every .sv in this project'
	@echo 'make test-iq         Run issue queue storage/reset test'
	@echo 'make test-dispatch   Run dispatch prefix-acceptance test'
	@echo 'make test-alu        Run three-ALU arithmetic and operand-mux tests'
	@echo 'make test-branch     Run branch/jump conditions and targets tests'
	@echo 'make demo-alu        Show 16 ALU examples; save CSV and VCD evidence'
	@echo 'make demo-branch     Show 14 branch examples; save CSV and VCD evidence'
	@echo 'make test-execution  Run execution pipeline, forwarding and recovery tests'
	@echo 'make test-result-buffer  Run ROB-indexed result buffer tests'
	@echo 'make test-prf        Run combined PRF/readiness and speculation tests'
	@echo 'make test-prf-ready-table  Run extra PRF write-through tests'
	@echo 'make test-completion-arbiter  Run completion arbiter tests'
	@echo 'make test-mi         Run memory_issue holding register tests'
	@echo 'make test-csr        Run csr_control read/write/ACTIVATE tests'
	@echo 'make test-exec-directed  Run backend_exec directed tests, one feature at a time'
	@echo 'make test-alberto    Run memory_issue, csr_control and both backend_exec tests'
	@echo 'make lint            Lint the issue-queue milestone'
	@echo 'make lint-exec       Lint backend_exec (execution half)'
	@echo 'make lint-all        Lint all RTL modules with backend_top'
	@echo 'make waves           Produce issue queue VCD'
	@echo 'make clean           Remove build/'
	@echo 'Add V=1 to any target for full output (e.g. make test-csr V=1)'
	@echo "Use SIM_ARGS='+verilator+seed+180' to select a reproducible random seed"

setup:
	@COURSE_COMMON="$(COURSE_COMMON)" bash scripts/setup_common.sh > /dev/null

files:
	@find rtl tb common -name '*.sv' -type f | sort

lint: setup
	$(call run_lint,lint,tb_issue_queue,$(PKG) rtl/dispatch_control.sv rtl/issue_queue.sv tb/tb_issue_queue.sv)

lint-exec: setup
	$(call run_lint,lint_exec,backend_exec,$(COMMON) $(EXEC_TOP_RTL))

lint-all: setup
	$(call run_lint,lint_all,backend_top,$(COMMON) $(RTL_ALL))

test-iq: setup
	@mkdir -p build/iq/waves build/waves
	$(call run_test,iq,tb_issue_queue,$(PKG) rtl/dispatch_control.sv rtl/issue_queue.sv tb/tb_issue_queue.sv)

test-dispatch: setup
	$(call run_test,dispatch,tb_dispatch_control,$(PKG) rtl/dispatch_control.sv tb/tb_dispatch_control.sv)

test-alu: setup
	$(call run_test,alu,tb_alu_unit,$(PKG) rtl/alu_unit.sv tb/tb_alu_unit.sv)

test-branch: setup
	$(call run_test,branch,tb_branch_unit,$(PKG) rtl/branch_unit.sv tb/tb_branch_unit.sv)

test-execution: setup
	$(call run_test,execution,tb_execution_pipeline,$(PKG) $(EXEC_RTL) rtl/completion_arbiter.sv tb/tb_execution_pipeline.sv)

test-result-buffer: setup
	$(call run_test,result_buffer,tb_result_buffer,$(PKG) $(BACKEND_PKG) rtl/result_buffer.sv tb/tb_result_buffer.sv)

test-prf: setup
	$(call run_test,prf,tb_prf,$(PKG) rtl/PRF_ready_table.sv tb/tb_prf.sv)

test-prf-ready-table: setup
	$(call run_test,prf_ready_table,tb_prf_ready_table,$(PKG) rtl/PRF_ready_table.sv tb/tb_prf_ready_table.sv)

test-completion-arbiter: setup
	$(call run_test,completion_arbiter,tb_completion_arbiter,$(PKG) $(BACKEND_PKG) rtl/completion_arbiter.sv tb/tb_completion_arbiter.sv)

test-backend-dispatch: setup
	$(call run_test,backend_dispatch,tb_backend_dispatch,$(COMMON) $(RTL_ALL) tb/tb_backend_dispatch.sv)

test-wakeup: setup
	$(call run_test,wakeup,tb_wakeup_select,$(PKG) rtl/wakeup_select.sv tb/tb_wakeup_select.sv)

test-mi: setup
	$(call run_test,mi,tb_memory_issue,$(PKG) rtl/memory_issue.sv tb/tb_memory_issue.sv)

test-csr: setup
	$(call run_test,csr,tb_csr_control,$(PKG) common/accelerator_pkg.sv rtl/csr_control.sv tb/tb_csr_control.sv)

test-backend-top: setup
	$(call run_test,backend_top,tb_backend_top,$(COMMON) $(RTL_ALL) tb/tb_backend_top.sv)

# All tests covering Alberto's modules
test-alberto: test-mi test-csr test-backend-exec test-exec-directed

# Keep the unfinished backend_top / backend-dispatch milestone opt-in. This
# suite covers implemented RTL plus ALU/branch compatibility after RTL fixes.
.PHONY: test-units test-backend-exec test-exec-directed test-bypass
test-units: test-dispatch test-iq test-wakeup test-prf test-prf-ready-table test-bypass test-result-buffer test-completion-arbiter test-mi test-csr test-alu test-branch test-execution test-backend-exec test-exec-directed

test-backend-exec: setup
	$(call run_test,backend_exec,tb_backend_exec,$(COMMON) $(EXEC_TOP_RTL) tb/tb_backend_exec.sv)

test-exec-directed: setup
	$(call run_test,exec_directed,tb_backend_exec_directed,$(COMMON) $(EXEC_TOP_RTL) tb/tb_backend_exec_directed.sv)

test-bypass: setup
	$(call run_test,bypass,tb_bypass_network,$(PKG) rtl/bypass_network.sv tb/tb_bypass_network.sv)

waves: setup
	@$(MAKE) --no-print-directory test-iq
	@mkdir -p build/waves
	./build/iq/obj/Vtb_issue_queue +trace
	@echo 'See build/waves/issue_queue.vcd'

clean:
	rm -rf build

# Individual execution-unit demonstrations; use the current RTL interfaces.
.PHONY: demo-alu demo-branch

demo-alu: setup
	$(call run_test,demo_alu,tb_alu_demo,$(PKG) rtl/alu_unit.sv tb/tb_alu_demo.sv)

demo-branch: setup
	$(call run_test,demo_branch,tb_branch_demo,$(PKG) rtl/branch_unit.sv tb/tb_branch_demo.sv)
