
`timescale 1ns/1ps

module backend_top (
    frontend_backend_if.backend fb,
    backend_memory_if.backend mem,
    csr_accelerator_if.csr accel
);

    import rv32_ooo_pkg::*;

    localparam int unsigned IQ_DEPTH = 8;
    lane_count_t dispatch_accept_count;

    logic [$clog2(IQ_DEPTH+1)-1:0] iq_free_slots;
    logic [IQ_DEPTH-1:0] issue_grant;
    logic [PHYS_REG_COUNT-1:0] phys_ready;

    logic branch_resolve_valid;
    logic branch_mispredict;
    rob_tag_t branch_result_tag;
    logic [XLEN-1:0] branch_result_pc;

    logic completion_valid_0;
    logic completion_valid_1;

    execution_result_t completion_0;
    execution_result_t completion_1;

    // ------------------------------------------------------------
    // Temporary placeholders
    // ------------------------------------------------------------

    // No scheduler implemented yet.
    assign issue_grant = '0;

    // No ready table implemented yet.
    // P0 is handled as always-ready inside issue_queue.
    assign phys_ready = '0;

    // No execution/completion implemented yet.
    assign completion_valid_0 = 1'b0;
    assign completion_valid_1 = 1'b0;
    assign completion_0 = '0;
    assign completion_1 = '0;

    // No branch execution implemented yet.
    assign branch_resolve_valid = 1'b0;
    assign branch_mispredict = 1'b0;
    assign branch_result_tag = '0;
    assign branch_result_pc = '0;

    // ------------------------------------------------------------
    // Dispatch controller
    // ------------------------------------------------------------
    dispatch_control #(
        .IQ_DEPTH(IQ_DEPTH)
    ) u_dispatch_control (
        .dispatch_count_i(fb.dispatch_count),
        .free_slots_i(iq_free_slots),
        .branch_resolve_valid_i(branch_resolve_valid),
        .dispatch_accept_count_o(dispatch_accept_count)
    );

    // ------------------------------------------------------------
    // Issue queue
    // ------------------------------------------------------------
    issue_queue #(
        .IQ_DEPTH(IQ_DEPTH)
    ) u_issue_queue (
        .clk_i(fb.clk_i),
        .rst_ni(fb.rst_ni),

        .dispatch_bundle_i(fb.dispatch_bundle),
        .dispatch_accept_count_i(dispatch_accept_count),

        .branch_resolve_valid_i(branch_resolve_valid),
        .branch_mispredict_i(branch_mispredict),
        .branch_result_tag_i(branch_result_tag),

        .issue_grant_i(issue_grant),

        .phys_ready_i(phys_ready),

        .completion_valid_0_i(completion_valid_0),
        .completion_0_i(completion_0),

        .completion_valid_1_i(completion_valid_1),
        .completion_1_i(completion_1),

        .free_slots_o(iq_free_slots)
    );

    // ------------------------------------------------------------
    // Outputs to frontend
    // ------------------------------------------------------------
    assign fb.dispatch_accept_count = dispatch_accept_count;

    assign fb.completion_valid_0 = completion_valid_0;
    assign fb.completion_valid_1 = completion_valid_1;
    assign fb.completion_0 = completion_0;
    assign fb.completion_1 = completion_1;

    assign fb.branch_resolve_valid = branch_resolve_valid;
    assign fb.branch_mispredict = branch_mispredict;
    assign fb.branch_result_tag = branch_result_tag;
    assign fb.branch_result_pc = branch_result_pc;

    // ------------------------------------------------------------
    // Memory interface placeholders
    // ------------------------------------------------------------
    assign mem.issue_valid = 1'b0;
    assign mem.issue_uop = '0;
    assign mem.source_1 = '0;
    assign mem.source_2 = '0;
    assign mem.rob_head_tag = fb.rob_head_tag;
    assign mem.result_ready = 1'b0;

    // ------------------------------------------------------------
    // CSR controller
    // ------------------------------------------------------------
    csr_control csr (
        .clk_i(fb.clk_i),
        .rst_ni(fb.rst_ni),
        .req_valid_i(1'b0),
        .req_uop_i('0),
        .rs1_value_i('0),
        .lsu_busy_i(mem.busy),
        .retire_valid_i(fb.retire_valid),
        .retire_tag_i(fb.retire_tag),
        .result_valid_o(),
        .result_o(),
        .csr_busy_o(),
        .activate_o(accel.activate),
        .memory_location_o(accel.memory_location),
        .length_o(accel.length),
        .done_i(accel.done),
        .error_i(accel.error)
    );

endmodule
