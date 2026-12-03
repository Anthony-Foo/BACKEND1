# ECE 180DA/DW OoO Backend

SystemVerilog backend modules for the course RV32I out-of-order processor. The
ALU and branch execution units are implemented and tested against the supplied
CDR. The complete backend is still under integration.

## Run the tests

Use Verilator 5.x, GNU make, g++, and Bash. On Windows, run these commands from
Ubuntu/WSL in this repository:

```bash
make setup           # use checked-in common files, fetch only missing files
make test            # all nine unit/integration test targets
make test-alu        # three parallel ALUs: arithmetic, muxes and edge cases
make test-branch     # branch conditions, targets, JAL/JALR and predictions
make test-execution  # pipeline timing, forwarding, writeback and recovery
make test-result-buffer # completion backpressure and selective recovery
make test-prf        # combined PRF/readiness, write-through and speculation
make lint-all        # parse/lint RTL with backend_top (warnings remain)
make waves           # build/waves/issue_queue.vcd
```

`make test` also runs issue-queue, dispatch-control, wakeup/select and backend
dispatch integration tests. `make setup COURSE_COMMON=/path/to/common` uses a
local course checkout if a shared file is missing.

## Execution-unit status

- `rtl/alu_unit.sv`: combinational RV32I ALU, intended for three instances.
- `rtl/branch_unit.sv`: all six conditional branches plus JAL/JALR, target and
  link calculation, and an E-stage diagnostic prediction comparison.
- `rtl/backend_lane.sv` and `rtl/recovery_control.sv`: pipeline-owned timing
  and W-stage branch resolution; updated speculation metadata reaches consumers.
- IQ and one-entry result buffer: correct-prediction speculation clearing and
  selective misprediction recovery, including simultaneous result arrivals.
- `tb/tb_execution_pipeline.sv`: executable integration example with three ALUs,
  a branch lane, PRF, bypass, recovery and branch completion buffering.
- `rtl/PRF_ready_table.sv`: the merged `physical_regfile` implementation, with
  combined readiness tracking and speculative shadow values. Execution supplies
  `wb_spec_i` and uses `wb_accept_o` for forwarding. The obsolete duplicate
  `rtl/physical_regfile.sv` has been removed.

The execution units use the CDR's combinational interface. Their earlier
ready/valid scaffolds have been replaced because the pipeline already provides
registers. See [implementation notes](notes/IMPLEMENTATION.md) for port mappings,
completion rules, shared ALU2/jump write-port reservations and design assumptions.

The execution test uses the new PRF interface and checks both W-to-E forwarding
and same-cycle W-to-R write-through, plus promotion/discard of speculative ALU
results when the branch resolves. `ready_table.sv` is a legacy standalone module;
new integration should use the readiness outputs of the combined PRF.

**`backend_top.sv` currently integrates dispatch only.** Scheduler/execution
connections, the 16-slot completion buffer, memory integration, and whole-core
verification remain team work. The notes distinguish these gaps from the
completed execution-unit deliverable.

## Verification

On 2026-11-30, all nine `make test` targets passed using Verilator 5.052 in WSL,
after reconciling the execution path with upstream commit `d41073e`.
This includes 13,104 ALU reference comparisons, 6,054 branch checks, and directed
pipeline/forwarding/recovery and combined PRF tests. `make lint-all` completed
without syntax or duplicate-module errors, with other warnings remaining;
remaining diagnostics and verification limits are recorded in the notes.

## Shared interfaces

The files in `common/` come from the
[course repository](https://github.com/nader-sehat/UCLA-ECE-180DA-DW-2026/tree/main/OoOFinalProject-Files/common).
Keep their types and interface contracts aligned with the other teams.
