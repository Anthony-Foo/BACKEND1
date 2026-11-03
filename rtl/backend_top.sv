// Integration PLACEHOLDER. Has real shared-interface modports, but DOES NOT
// accept or execute instructions yet. No fabricated completions are emitted.
module backend_top (
    frontend_backend_if.backend fb,
    backend_memory_if.backend mem,
    csr_accelerator_if.csr accel
);
    logic [3:0] occupancy;
    issue_queue #(.IQ_DEPTH(8)) iq (
        .clk_i(fb.clk_i), .rst_ni(fb.rst_ni), .occupancy_o(occupancy)
    );
    assign fb.dispatch_accept_count = '0;
    assign fb.completion_valid_0  = 1'b0;
    assign fb.completion_valid_1  = 1'b0;
    assign fb.completion_0 = '0;
    assign fb.completion_1 = '0;
    assign fb.branch_resolve_valid = 1'b0;
    assign fb.branch_mispredict = 1'b0;
    assign fb.branch_result_tag = '0;
    assign fb.branch_result_pc = '0;

    assign mem.issue_valid = 1'b0;
    assign mem.issue_uop = '0;
    assign mem.source_1 = '0;
    assign mem.source_2 = '0;
    assign mem.rob_head_tag = fb.rob_head_tag;
    assign mem.result_ready = 1'b0;

    csr_control csr (.clk_i(fb.clk_i), .rst_ni(fb.rst_ni), .accel(accel));
    // TODO: connect dispatch, queue, scheduler, PRF, execution and completion.
endmodule
