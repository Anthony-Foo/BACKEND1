
`timescale 1ns/1ps

module backend_top
    import rv32_ooo_pkg::*;
    import backend_pkg::*;
(
    frontend_backend_if.backend front,
    backend_memory_if.backend mem,
    csr_accelerator_if.csr accel
);

    localparam int unsigned IQ_IDX_W = $clog2(IQ_DEPTH);
    
    // Dispatch
    lane_count_t dispatch_accept_count;
    logic [$clog2(IQ_DEPTH+1)-1:0] free_slots;
    logic [PHYS_REG_COUNT-1:0] alloc_mask;

    // Execution availability
    logic mem_ready;
    logic csr_ready;

    // Early wakeup
    logic [2:0] early_r_valid;
    logic [2:0] early_r_to_e_fire;
    renamed_uop_t early_r_uop [3];

    logic [2:0] early_e_valid;
    renamed_uop_t early_e_uop [3];

    // Late wakeup
    logic [PRF_WRITE_PORTS-1:0] wb_valid;
    phys_reg_t wb_pdst [PRF_WRITE_PORTS];

    // Branch recovery
    logic squash;
    logic clear_spec;
    logic branch_resolve_valid;
    logic branch_mispredict;
    rob_tag_t branch_result_tag;
    logic [XLEN-1:0] branch_result_pc;

    assign front.branch_resolve_valid = branch_resolve_valid;
    assign front.branch_mispredict = branch_mispredict;
    assign front.branch_result_tag = branch_result_tag;
    assign front.branch_result_pc = branch_result_pc;
    assign front.dispatch_accept_count = dispatch_accept_count;

    // Issue queue outputs
    logic [IQ_DEPTH-1:0] entry_valid;
    logic [IQ_DEPTH-1:0] entry_src1_ready;
    logic [IQ_DEPTH-1:0] entry_src2_ready;
    renamed_uop_t entry_uop [IQ_DEPTH];

    // Wakeup/select outputs
    logic [IQ_DEPTH-1:0] wakeup_src1;
    logic [IQ_DEPTH-1:0] wakeup_src2;
    logic [IQ_DEPTH-1:0] issue_grant;
    logic [NUM_LANES-1:0] issue_valid;
    logic [IQ_IDX_W-1:0] issue_idx [NUM_LANES];

    // Selected instructions
    logic pick_v [NUM_LANES];
    logic pick_u [NUM_LANES];
    renamed_uop_t pick_uop [NUM_LANES];

    // PRF readiness
    logic [PHYS_REG_COUNT-1:0] ready_bits;
    logic [PHYS_REG_COUNT-1:0] dispatch_ready_bits;

    dispatch_control #(
        .IQ_DEPTH(IQ_DEPTH)
    ) u_dispatch_control (
        .dispatch_count_i(front.dispatch_count),
        .free_slots_i(free_slots),
        .branch_resolve_valid_i(branch_resolve_valid),
        .dispatch_accept_count_o(dispatch_accept_count)
    );

    issue_queue #(
        .IQ_DEPTH(IQ_DEPTH)
    ) u_issue_queue (
        .clk_i(front.clk_i),
        .rst_ni(front.rst_ni),

        .dispatch_bundle_i(front.dispatch_bundle),
        .dispatch_accept_count_i(dispatch_accept_count),

        .branch_resolve_valid_i(branch_resolve_valid),
        .branch_mispredict_i(branch_mispredict),
        .branch_result_tag_i(branch_result_tag),

        .issue_grant_i(issue_grant),
        .dispatch_ready_i(dispatch_ready_bits),

        .wakeup_src1_i(wakeup_src1),
        .wakeup_src2_i(wakeup_src2),

        .free_slots_o(free_slots),
        .entry_valid_o(entry_valid),
        .entry_src1_ready_o(entry_src1_ready),
        .entry_src2_ready_o(entry_src2_ready),
        .entry_uop_o(entry_uop)
    );

    wakeup_select #(
        .IQ_DEPTH(IQ_DEPTH),
        .EARLY_PORTS(3),
        .WB_PORTS(PRF_WRITE_PORTS)
    ) u_wakeup_select (
        .valid_i(entry_valid),
        .src1_ready_i(entry_src1_ready),
        .src2_ready_i(entry_src2_ready),
        .uop_i(entry_uop),

        .rob_head_tag_i(front.rob_head_tag),

        // Execution lane availability
        .alu_ready_i(3'b111),
        .branch_ready_i(1'b1),
        .mem_ready_i(mem_ready),
        .csr_ready_i(csr_ready),

        // Branch recovery
        .branch_resolve_valid_i(branch_resolve_valid),
        .branch_mispredict_i(branch_mispredict),

        // PRF writes
        .wb_valid_i(wb_valid),
        .wb_pdst_i(wb_pdst),

        // Late wakeup masks.
        .wakeup_src1_o(wakeup_src1),
        .wakeup_src2_o(wakeup_src2),

        // Early wakeup inputs from ALU R stages
        .early_enable_i(1'b1),
        .r_valid_i(early_r_valid),
        .r_to_e_fire_i(early_r_to_e_fire),
        .r_uop_i(early_r_uop),
        .e_valid_i(early_e_valid),
        .e_uop_i(early_e_uop),

        // IQ entry removal mask
        .issue_grant_o(issue_grant),

        // 0..2 ALU, 3 branch, 4 memory/CSR
        .issue_valid_o(issue_valid),
        .issue_idx_o(issue_idx)
    );

    //Generate picks for execution
    always_comb begin
        for (int n = 0; n < NUM_LANES; n++) begin
            pick_v[n] = issue_valid[n];
            pick_uop[n] = '0;
            pick_u[n] = 1'b0;

            if (issue_valid[n]) begin
                pick_uop[n] = entry_uop[issue_idx[n]];
                pick_u[n] = pick_uop[n].under_unresolved_branch;
            end
        end
    end

    //Allocation Mask (unready destinations)
    always_comb begin
        alloc_mask = '0;

        if (dispatch_accept_count >= 1) begin
            if (front.dispatch_bundle.lane0.has_destination && front.dispatch_bundle.lane0.pdst != '0) begin
                alloc_mask[front.dispatch_bundle.lane0.pdst] = 1'b1;
            end
        end

        if (dispatch_accept_count == 2) begin
            if (front.dispatch_bundle.lane1.has_destination && front.dispatch_bundle.lane1.pdst != '0) begin
                alloc_mask[front.dispatch_bundle.lane1.pdst] = 1'b1;
            end
        end
    end

    backend_exec u_backend_exec (
        .clk_i (front.clk_i),
        .rst_ni (front.rst_ni),

        // Selected instructions
        .pick_v_i(pick_v),
        .pick_u_i(pick_u),
        .pick_uop_i(pick_uop),

        // PRF allocations
        .alloc_mask_i(alloc_mask),

        // Readiness and availability
        .ready_bits_o(ready_bits),
        .dispatch_ready_bits_o(dispatch_ready_bits),
        .mem_ready_o(mem_ready),
        .csr_ready_o(csr_ready),

        // Early wakeup
        .early_r_valid_o(early_r_valid),
        .early_r_to_e_fire_o(early_r_to_e_fire),
        .early_r_uop_o(early_r_uop),
        .early_e_valid_o(early_e_valid),
        .early_e_uop_o(early_e_uop),

        // Late wakeup
        .prf_wb_valid_o(wb_valid),
        .prf_wb_pdst_o(wb_pdst),

        // Recovery
        .squash_o(squash),
        .clear_spec_o(clear_spec),

        // Frontend inputs
        .rob_head_tag_i(front.rob_head_tag),
        .retire_valid_i(front.retire_valid),
        .retire_tag_i(front.retire_tag),

        // Branch results
        .branch_resolve_valid_o(branch_resolve_valid),
        .branch_mispredict_o(branch_mispredict),
        .branch_result_tag_o(branch_result_tag),
        .branch_result_pc_o(branch_result_pc),

        // Frontend completion outputs
        .completion_valid_0_o(front.completion_valid_0),
        .completion_0_o(front.completion_0),
        .completion_valid_1_o(front.completion_valid_1),
        .completion_1_o(front.completion_1),

        // External interfaces
        .mem(mem),
        .accel(accel)
    );

endmodule
