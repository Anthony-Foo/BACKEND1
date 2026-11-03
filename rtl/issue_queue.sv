// ============================================================================
// issue_queue.sv -- ECE 180DA/DW OoO backend, Milestone 1
//
// CURRENT SCOPE:
//   - Eight-entry storage for renamed micro-operations
//   - Valid bit and two source-ready bits per entry
//   - Reset all entries to invalid
//   - Observable occupied-entry count for unit tests
//
// NOT IMPLEMENTED YET:
//   - Two-lane dispatch acceptance / backpressure
//   - Entry removal on issue
//   - Wakeup and oldest-ready selection
//   - Branch-recovery flushing
//
// Keep this file small until the storage/reset test passes.
// ============================================================================

module issue_queue #(
    parameter int unsigned IQ_DEPTH = 8
) (
    input  logic clk_i,
    input  logic rst_ni,
    output logic [$clog2(IQ_DEPTH + 1)-1:0] occupancy_o
);

    import rv32_ooo_pkg::*;

    typedef struct packed {
        logic         valid;
        renamed_uop_t uop;
        logic         src1_ready;
        logic         src2_ready;
    } iq_entry_t;

    iq_entry_t entries_q [IQ_DEPTH];

    // Step 1: queue state and reset.
    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            for (int i = 0; i < IQ_DEPTH; i++) begin
                entries_q[i] <= '0;
            end
        end
        // TODO Step 2: insert accepted dispatch lanes.
        // TODO Step 3: remove granted issue entries.
        // TODO Step 4: update ready bits on completion/wakeup.
        // TODO Step 5: squash wrong-path entries on misprediction.
    end

    // A small debugging signal.  A full implementation can also expose
    // free-slot count to dispatch control.
    always_comb begin
        occupancy_o = '0;
        for (int i = 0; i < IQ_DEPTH; i++) begin
            if (entries_q[i].valid)
                occupancy_o = occupancy_o + 1'b1;
        end
    end

endmodule
