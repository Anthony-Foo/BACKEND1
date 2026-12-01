`timescale 1ns/1ps

module issue_queue #(
    parameter int unsigned IQ_DEPTH = 8
) (
    input  logic clk_i,
    input  logic rst_ni,

    input rv32_ooo_pkg::renamed_bundle_t dispatch_bundle_i,
    input rv32_ooo_pkg::lane_count_t dispatch_accept_count_i,

    input  logic branch_resolve_valid_i,
    input logic branch_mispredict_i,
    input rv32_ooo_pkg::rob_tag_t branch_result_tag_i,

    // Issue interface
    // Grants indicate instructions actually accepted for execution.
    input  logic [IQ_DEPTH-1:0] issue_grant_i,

    // Physical register readiness (from external ready table)
    input  logic [rv32_ooo_pkg::PHYS_REG_COUNT-1:0] phys_ready_i,

    // Two completion channels
    input  logic completion_valid_0_i,
    input  rv32_ooo_pkg::execution_result_t completion_0_i,

    input  logic completion_valid_1_i,
    input  rv32_ooo_pkg::execution_result_t completion_1_i,

    output logic [$clog2(IQ_DEPTH + 1)-1:0] free_slots_o
);

    import rv32_ooo_pkg::*;

    typedef struct packed {
        logic         valid;
        renamed_uop_t uop;
        logic         src1_ready;
        logic         src2_ready;
    } iq_entry_t;

    iq_entry_t entries_q [IQ_DEPTH];
    iq_entry_t entries_d [IQ_DEPTH];

    int first_free;
    int second_free;

    logic wakeup_0;
    logic wakeup_1;

    assign wakeup_0 =
        completion_valid_0_i &&
        completion_0_i.writeback_valid &&
        (completion_0_i.writeback_pdst != '0);

    assign wakeup_1 =
        completion_valid_1_i &&
        completion_1_i.writeback_valid &&
        (completion_1_i.writeback_pdst != '0);


    function automatic logic source_ready_at_entry(
        input logic uses_source,
        input phys_reg_t source_tag
    );
        return !uses_source ||
               (source_tag == '0) ||
               phys_ready_i[source_tag] ||
               (wakeup_0 &&
                completion_0_i.writeback_pdst == source_tag) ||
               (wakeup_1 &&
                completion_1_i.writeback_pdst == source_tag);
    endfunction

    function automatic logic is_younger_than_branch(
        input rob_tag_t instruction_tag,
        input rob_tag_t branch_tag
    );
        rob_tag_flat_t distance;

        distance = rob_tag_distance(instruction_tag, branch_tag);

        return (distance > 0) && (distance < ROB_ENTRY_COUNT);
    endfunction

    always_comb begin
        first_free  = -1;
        second_free = -1;

        for (int i = 0; i < IQ_DEPTH; i++) begin
            if (!entries_q[i].valid || issue_grant_i[i]) begin
                if (first_free == -1)
                    first_free = i;
                else if (second_free == -1)
                    second_free = i;
            end
        end
    end

    always_comb begin

        for (int i = 0; i < IQ_DEPTH; i++) begin
            entries_d[i] = entries_q[i];

            if (entries_q[i].valid) begin

                if (entries_q[i].uop.decoded.uses_rs1 &&
                    ((wakeup_0 &&
                      entries_q[i].uop.psrc1 ==
                      completion_0_i.writeback_pdst) ||
                     (wakeup_1 &&
                      entries_q[i].uop.psrc1 ==
                      completion_1_i.writeback_pdst))) begin

                    entries_d[i].src1_ready = 1'b1;
                end

                if (entries_q[i].uop.decoded.uses_rs2 &&
                    ((wakeup_0 &&
                      entries_q[i].uop.psrc2 ==
                      completion_0_i.writeback_pdst) ||
                     (wakeup_1 &&
                      entries_q[i].uop.psrc2 ==
                      completion_1_i.writeback_pdst))) begin

                    entries_d[i].src2_ready = 1'b1;
                end
            end

            if (issue_grant_i[i] && entries_q[i].valid)
                entries_d[i] = '0;
        end

        if (dispatch_accept_count_i >= 2'd1) begin
            entries_d[first_free].valid = 1'b1;
            entries_d[first_free].uop = dispatch_bundle_i.lane0;

            entries_d[first_free].src1_ready =
                source_ready_at_entry(
                    dispatch_bundle_i.lane0.decoded.uses_rs1,
                    dispatch_bundle_i.lane0.psrc1
                );

            entries_d[first_free].src2_ready =
                source_ready_at_entry(
                    dispatch_bundle_i.lane0.decoded.uses_rs2,
                    dispatch_bundle_i.lane0.psrc2
                );
        end

        if (dispatch_accept_count_i == 2'd2) begin
            entries_d[second_free].valid = 1'b1;
            entries_d[second_free].uop = dispatch_bundle_i.lane1;

            entries_d[second_free].src1_ready =
                source_ready_at_entry(
                    dispatch_bundle_i.lane1.decoded.uses_rs1,
                    dispatch_bundle_i.lane1.psrc1
                ) &&
                // Lane 1 must wait if it depends on lane 0.
                !(dispatch_bundle_i.lane0.has_destination &&
                  dispatch_bundle_i.lane0.pdst != '0 &&
                  dispatch_bundle_i.lane1.decoded.uses_rs1 &&
                  dispatch_bundle_i.lane1.psrc1 ==
                  dispatch_bundle_i.lane0.pdst);

            entries_d[second_free].src2_ready =
                source_ready_at_entry(
                    dispatch_bundle_i.lane1.decoded.uses_rs2,
                    dispatch_bundle_i.lane1.psrc2
                ) &&
                !(dispatch_bundle_i.lane0.has_destination &&
                  dispatch_bundle_i.lane0.pdst != '0 &&
                  dispatch_bundle_i.lane1.decoded.uses_rs2 &&
                  dispatch_bundle_i.lane1.psrc2 ==
                  dispatch_bundle_i.lane0.pdst);
        end

        if (branch_resolve_valid_i) begin
            for (int i = 0; i < IQ_DEPTH; i++) begin
                // Apply recovery to the next state, including simultaneous
                // issue/removal. A correct prediction releases speculation so
                // a later unrelated misprediction cannot kill this work.
                if (entries_d[i].valid) begin
                    if (branch_mispredict_i) begin
                        if (is_younger_than_branch(entries_d[i].uop.rob_tag,
                                                  branch_result_tag_i))
                            entries_d[i] = '0;
                    end else begin
                        entries_d[i].uop.under_unresolved_branch = 1'b0;
                    end
                end
            end
        end
    end

    always_ff @(posedge clk_i or negedge rst_ni) begin
        
        if (!rst_ni) begin
            for (int i = 0; i < IQ_DEPTH; i++)
                entries_q[i] <= '0;
        end
        else begin
            for (int i = 0; i < IQ_DEPTH; i++)
                entries_q[i] <= entries_d[i];
        end
    end

    always_comb begin
        free_slots_o = '0;

        for (int i = 0; i < IQ_DEPTH; i++) begin
            if (!entries_q[i].valid || issue_grant_i[i])
                free_slots_o = free_slots_o + 1'b1;
        end
    end

endmodule
