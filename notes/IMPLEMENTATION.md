# Backend implementation and execution-unit handoff

The source of the execution contract is the supplied **Backend CDR**, especially
Architecture Overview, Design Rationale, and the ownership table, together with
**Backend_Block_Diagram_Final** and the checked-in course interfaces. The ownership
table assigns Andre single-stage execution units and branch recovery; primary
pipeline integration is Anthony's deliverable. The current backend top is still
a dispatch-only integration milestone.

## Execution units

`rtl/alu_unit.sv` and `rtl/branch_unit.sv` are combinational E-stage modules.
They deliberately have no clock, ready/valid protocol, completion register, or
extra execution latency: `backend_lane` already supplies S/R, R/E, and E/W
registers. The old ALU holding register and branch scaffold used an earlier
interface that did not match this pipeline. There were no production instances
of those old interfaces in `backend_top`.

Instantiate `alu_unit` three times and `branch_unit` once. Each takes a
`decoded_uop_t` and **forwarded** 32-bit `rs1_i`/`rs2_i` operands. Use the checked-in
package enums, rather than decoding instruction bits again.

| Unit | Outputs | Supported behavior |
| --- | --- | --- |
| ALU | `value_o` | ADD, SUB, SLL, SLT, SLTU, XOR, SRL, SRA, OR, AND, PASS_A, PASS_B |
| Branch | `taken_o`, `next_pc_o`, `mispredict_o`, `link_o` | BEQ/BNE/BLT/BGE/BLTU/BGEU, JAL, JALR |

The ALU selects A from zero/rs1/PC and B from zero/rs2/immediate/four.
The frontend supplies a fully extended immediate, including the upper-immediate
shift for LUI/AUIPC. Arithmetic wraps to 32 bits; shifts use only bits 4:0;
SLT/SRA are signed and SLTU/SRL are unsigned. Reserved ALU operations return
zero; the reserved A mux encoding selects a zero operand.

Conditional branches use the register operands regardless of ALU mux controls.
The untaken next PC and link value are PC+4. Taken branches/JAL use PC+immediate;
JALR uses `(rs1+immediate) & ~1`. `BR_NONE`/reserved branch operations return
not-taken, PC+4, and no diagnostic misprediction. Functional semantics follow
the [RISC-V RV32I specification](https://docs.riscv.org/reference/isa/unpriv/rv32.html).
Illegal/fetch-error instruction handling and instruction-address-misaligned
exceptions require a system-level exception path; the shared completion type
has no exception field. The execute units assume legally decoded issued uops.

## Pipeline and completion connections

`tb/tb_execution_pipeline.sv` contains an executable wiring example with three
ALUs, the branch unit, four `backend_lane` instances, PRF, bypass, recovery, and
a branch completion holding slot. It drives scheduler picks explicitly; it is
not an end-to-end CPU or scheduler test.

The current fixture uses the combined `physical_regfile` declared in
`rtl/PRF_ready_table.sv`, introduced by upstream commit `d41073e`. The previous
`rtl/physical_regfile.sv` was removed because it declared the same module with
an incompatible interface. Keep the new source in build lists. Its parameter
list syntax is corrected and reads now forward accepted writes in the same
cycle, matching the R/W overlap required by the pipeline.

1. Connect each lane's `e_uop_o.decoded` to `uop_i`. Send its physical source
   tags and captured operands through `bypass_network` before the unit inputs.
2. Connect ALU `value_o` to `exec_value_i`. For the branch lane use `link_o`
   for `exec_value_i` and `next_pc_o` for `exec_next_pc_i`.
3. Connect branch **raw** `w_v_o`, `w_uop_o`, and `w_next_pc_o` to
   `recovery_control`. Do not feed back `w_fire_o`: it depends on squash and
   would create a combinational loop. Do not broadcast E-stage `mispredict_o`.
4. Broadcast recovery `squash_o` and `clear_spec_o` to pipeline registers and
   completion storage, and the tagged branch resolution to the IQ/frontend.
   Also connect resolution valid/mispredict to the combined PRF. Dispatch must
   accept zero instructions on every branch resolution.
5. Use `w_fire_o` to qualify PRF writes, forwarding, and completion-buffer
   insertion. It blocks a younger W result in the resolving cycle. Carry the
   complete ROB tag (generation **and** index), destination and updated
   `w_uop_o.under_unresolved_branch` into completion storage.
   Drive PRF `wb_valid_i`, `wb_pdst_i`, `wb_data_i` and `wb_spec_i` from those W
   results; drive `bypass_network.wb_valid_i` from PRF `wb_accept_o`. This excludes
   writes rejected during reset, writes to p0 and squashed speculative writes.
6. Every surviving branch/jump completes, including conditional branches and
   jumps to x0. Only JAL/JALR with `has_destination` and nonzero `pdst` write a
   link register. Non-writing completions can use a zero value.
7. ALU0/1/2 use PRF ports 0/1/2. Destination-writing JAL/JALR share port 2;
   the selector must reserve it by withholding the corresponding ALU2 pick.
   Conditional branches and jumps without a destination need no write port.
8. Build `alloc_mask_i` from the nonzero physical destinations of accepted
   dispatch instructions. Use the combined PRF's `ready_bits_o` for registered
   readiness and `dispatch_ready_bits_o` where next-state readiness is needed.
   Do not also drive these nets from the legacy standalone `ready_table`.

Resolution is a single W-cycle event, independent of when the branch completion
drains. There is one unresolved branch: its own speculation bit is zero, and
younger instructions carry one. `pick_u_i` is the live IQ speculation state;
the copy inside a stored uop can be stale. Pipeline outputs now overwrite that
copy with live stage state, including a same-cycle correct prediction.

The IQ preserves its existing modular full-tag younger-than comparison for
misprediction recovery and now clears speculation on correct resolution.
Recovery operates on its next state after issue/removal. The one-entry
`result_buffer` now takes `squash_i`/`clear_spec_i` in place of the old global
`flush_i`: it retains older work, suppresses speculative completion until
resolution, and handles simultaneous arrivals/replacement. Squash wins over
clear for speculative work. This recovery behavior must be carried over when
the buffer is expanded to the CDR's 16-slot implementation.

## Design discrepancies and remaining team integration

The CDR's Detailed Design and Design Rationale disagree about speculative
storage. The latest teammate implementation makes the choice explicit: the
combined PRF stores speculative W results in each register's `spec_data`, keeping
the prior `data` intact. Reads and readiness can use those shadow values for
dependent execution. Correct resolution promotes them into `data`; a wrong
prediction discards them and suppresses arriving speculative writeback. The
execution fixture now follows this merged implementation. Completions still
wait for resolution before reaching the frontend.

The block diagram labels an 8-entry IQ and 10 PRF reads; the CDR rationale and
`backend_pkg` specify 16 entries and 12 reads. These sizing disagreements do not
change the execution-unit interface and remain for top-level integration.

The current top accepts dispatch into an 8-entry IQ, but still ties scheduling,
execution, branch resolution and completion outputs inactive. Its malformed
dispatch instantiation and obsolete CSR port connection have been repaired so
the milestone can compile. CSR requests remain inactive until the memory/CSR
lane is connected. Shared files in `common/` have not been changed.

Work still required outside this execution-unit deliverable:

- Connect scheduler picks, ready table, PRF, execution lanes and completion
  outputs in `backend_top`; expose the needed IQ entries to the scheduler.
- Update the current two-pick scheduler for the intended lane assignments,
  early wakeup, memory/CSR head-only ordering and ALU2/jump port reservation.
- Implement the 16-slot, five-input result buffer and its two oldest eligible
  drains; the current one-entry buffer cannot absorb five simultaneous results.
- Connect combined PRF allocation/readiness and the intended read-port layout
  in `backend_top`. W-to-E bypass, W-to-R write-through and speculative data
  promotion/discard are covered by the execution and PRF tests.
- Complete memory integration, completion/tag-liveness validation, exception
  handling and frontend/LSU/accelerator end-to-end verification.

The root `branch_unit_example.sv` is a pre-existing, untracked draft with invalid
syntax and a duplicate module name. It is preserved as supplied and excluded
from all Makefile source lists. The compilable implementation is in `rtl/`.

## Verification commands

Use Verilator 5.x, GNU make, g++, and Bash (WSL works on Windows):

```bash
make test
make lint-all
# Focused execution checks:
make test-alu test-branch test-execution test-result-buffer test-prf
```

`make test` includes the existing dispatch, IQ, wakeup/select and backend
dispatch tests as well as the execution and combined PRF tests. The stale IQ test connections
were updated to use the separate dispatch controller; its existing readiness,
capacity, same-cycle insertion and wakeup cases are retained. Bash scripts and
the Makefile use LF line endings through `.gitattributes`.

Coverage includes arithmetic and signed boundaries, every operand mux, all
shift counts, all branch predicates, predicted target matches/mismatches,
negative offsets and address wrap, JALR bit-zero masking, ROB generation wrap,
three parallel ALUs, dependent ALU/JALR forwarding, same-cycle W squash,
speculation clearing in S/R/E/W and the IQ, branch completion backpressure,
selective buffer recovery, x0 jumps, and reset with work in flight.
The merged-PRF cases also exercise four accepted write ports, allocation
readiness, p0 rejection, same-cycle read/write forwarding, speculative reads,
correct-resolution promotion, wrong-resolution discard, and a dependent ALU
reading a speculative value after its producer leaves the forwarding bus.

Validated on 2026-11-30 using Verilator 5.052 in Ubuntu/WSL. This implementation
is based directly on upstream `d41073e`, including its combined PRF. The remote
main SHA was checked against that upstream commit.

| Target | Result |
| --- | --- |
| `test-alu` | PASS: 13,104 reference comparisons plus directed cases, three instances |
| `test-branch` | PASS: 6,054 checks |
| `test-execution` | PASS: combined PRF, W-to-E/W-to-R forwarding, shadow values, recovery and completions |
| `test-result-buffer` | PASS: backpressure, squash/clear, replacement and reset |
| `test-prf` | PASS: accepted-write forwarding, allocation, readiness, speculation, p0 and recovery |
| `test-iq` | PASS: retained readiness/capacity cases and added recovery cases |
| `test-dispatch` | PASS |
| `test-wakeup` | PASS: existing scheduler behavior |
| `test-backend-dispatch` | PASS: dispatch-only top-level milestone |
| `lint-all` | Exit 0; merged syntax and duplicate-module errors resolved, other warnings remain |

Warnings include unused fields/parameters and inactive top-level connections,
mixed reset styles, missing timescales and existing width conversions. The
standalone wakeup/select test also reports a pre-existing latch warning for
`issue_idx_o` when no slot is valid. That scheduler needs its own completion
and integration work; passing its current tests does not verify the CDR's
four-lane scheduling requirements. Execution tests report no inferred latches
or combinational-loop warnings. Current local logs are in ignored
`build/merge-test-all.log`, `build/merge-execution-tests.log` and
`build/merge-lint.log`. The original merge failure is captured in
`build/merge-baseline-lint.log`.
