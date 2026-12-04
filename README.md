# ECE 180DA/DW — Out-of-Order Backend

This repository contains Backend1's SystemVerilog implementation of the backend for the RV32I out-of-order processor. The backend handles instruction dispatch, dependency tracking, scheduling, execution, writeback, and completion.

## Architecture

- Two-wide dispatch with partial acceptance
- 16-entry unified issue queue with oldest-ready scheduling
- Three ALUs, one branch unit, and one memory/CSR lane
- 64 × 32-bit physical register file with four write ports
- R/E/W execution pipeline with early wakeup and operand forwarding
- Speculative execution, branch recovery, and writeback suppression
- ROB-head-only memory and CSR issue
- 16-entry result buffer with two-wide completion

## Repository Structure

- `rtl/` — Backend SystemVerilog modules
- `tb/` — Unit and integration testbenches
- `common/` — Shared course packages and interfaces
- `build/` — Simulation outputs and waveforms

## Integration

The backend is integrated through `backend_top.sv` using the shared interfaces provided in the [course repository](https://github.com/nader-sehat/UCLA-ECE-180DA-DW-2026/tree/main/OoOFinalProject-Files/common). Backend-level verification is performed independently of full-processor integration.
