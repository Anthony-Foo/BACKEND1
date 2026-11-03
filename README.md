# ECE 180DA/DW OoO Backend — All SystemVerilog Source Files

This expands the issue-queue-only Verilator starter into the **full planned backend module tree**. The files are a staged framework for implementing the backend, **not a complete operational CPU**.

## Quick start (Verilator 5.x)

```bash
make setup           # fetch course package + all 3 shared interface .sv files
make files           # list .sv source files
make test            # unit tests for issue queue reset, dispatch control, ALU baseline
make lint-all        # lint integrated RTL skeleton (warnings may exist due to TODOs)
make waves           # issue queue VCD
```

You need `verilator`, `make`, `g++`, and `curl` (or an existing course checkout). `make setup COURSE_COMMON=/path/to/common` copies official course files from a local checkout instead of downloading.

## Contents

- `rtl/` — 14 individual backend `.sv` modules (including `backend_top.sv`)
- `tb/` — issue-queue, dispatch-control, and ALU SystemVerilog testbenches
- `common/` — official shared types/interfaces, populated by `make setup`
- `Makefile`, `scripts/setup_common.sh`, `notes/IMPLEMENTATION.md`

## Implementation status

`issue_queue.sv` currently implements **storage, reset, and occupancy only**. `dispatch_control.sv`, `physical_regfile.sv`, `bypass_network.sv`, `alu_unit.sv`, `result_buffer.sv`, and the baseline completion arbiter contain useful starter behavior; others are incomplete skeletons. See `notes/IMPLEMENTATION.md` for precise status and caveats.

**`backend_top.sv` is not yet connected into a functioning core and intentionally returns zero dispatch acceptance / completion valid.** Continue by integrating dispatch insertion and issue queue removal rather than treating these files as a finished backend.

## Course interfaces

The original course package and 3 interface files are fetched from:

https://github.com/nader-sehat/UCLA-ECE-180DA-DW-2026/tree/main/OoOFinalProject-Files/common

The `frontend_backend_if.backend`, `backend_memory_if.backend`, and `csr_accelerator_if.csr` modports are used where appropriate. Do not independently edit upstream shared interfaces.

## Verification status

Files were authored and structurally inspected, but **Verilator is not installed in the file-generation environment**, so simulation and lint have not been executed here. Run `make test` locally and fix any version-specific compiler diagnostics before integration.
