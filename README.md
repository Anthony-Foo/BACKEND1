# ECE 180DA/DW — Out-of-Order Backend

This repository contains our team's (BACKEND1) SystemVerilog implementation of the backend for the RV32I out-of-order processor.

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

The backend is integrated through `backend_top.sv` using the shared interfaces provided in the course repository.

## Reproducing the Tests

Verified using Ubuntu 22.04.3/WSL, Bash, Verilator 5.052, GNU Make 4.3, and g++ 11.4.0. To reproduce the tested revision:

```bash
git clone https://github.com/Anthony-Foo/BACKEND1.git
cd BACKEND1
git checkout 08c2572af5c171bf4760ec792127a07596a08197
make -k test-units test-backend-top lint-exec lint-all
```

This runs all 16 testbenches and two lint checks.

Build and simulation logs are saved to `build/<name>/build.log` and `build/<name>/sim.log`. Lint logs are saved to `build/lint_exec.log` and `build/lint_all.log`.