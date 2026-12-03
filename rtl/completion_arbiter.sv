`timescale 1ns/1ps

module completion_arbiter
    import rv32_ooo_pkg::*;
    import backend_pkg::*;
(
    input logic rst_ni,

    // ROB head for oldest-first selection
    input rob_tag_t rob_head_tag_i,

    // Result buffer interface
    input rb_entry_t entry_i [ROB_ENTRY_COUNT],
    output logic [ROB_ENTRY_COUNT-1:0] completion_grant_o,

    // PRF read interface
    output phys_reg_t prf_read_addr_o [2],
    input logic [XLEN-1:0] prf_read_data_i [2],

    // Frontend completion interface
    output logic [1:0] completion_valid_o,
    output execution_result_t completion_o [2]
);

    int first_pick;
    int second_pick;
    int idx;
    always_comb begin
        first_pick  = -1;
        second_pick = -1;
        completion_valid_o = '0;
        completion_grant_o = '0;
        prf_read_addr_o[0] = '0;
        prf_read_addr_o[1] = '0;

        for (int i = 0; i < ROB_ENTRY_COUNT; i++) begin
            idx = (int'(rob_head_tag_i.index) + i)
                % ROB_ENTRY_COUNT;

            if (rst_ni && entry_i[idx].valid && !entry_i[idx].under_unresolved_branch) begin
                if (first_pick == -1)
                    first_pick = idx;
                else if (second_pick == -1)
                    second_pick = idx;
            end
        end

        if(first_pick >= 0) begin
            completion_valid_o[0] = 1'b1;
            completion_grant_o[first_pick] = 1'b1;
            if (entry_i[first_pick].writeback_valid)
                prf_read_addr_o[0] = entry_i[first_pick].writeback_pdst;
        end
        if(second_pick >= 0) begin
            completion_valid_o[1] = 1'b1;
            completion_grant_o[second_pick] = 1'b1;
            if (entry_i[second_pick].writeback_valid)
                prf_read_addr_o[1] = entry_i[second_pick].writeback_pdst;
        end
    end

    always_comb begin
        completion_o[0] = '0;
        completion_o[1] = '0;

        if (first_pick >= 0) begin
            completion_o[0].rob_tag =
                entry_i[first_pick].rob_tag;

            completion_o[0].writeback_valid =
                entry_i[first_pick].writeback_valid;

            completion_o[0].writeback_pdst =
                entry_i[first_pick].writeback_pdst;

            completion_o[0].under_unresolved_branch =
                entry_i[first_pick].under_unresolved_branch;

            if (entry_i[first_pick].writeback_valid)
                completion_o[0].value = prf_read_data_i[0];
        end

        if (second_pick >= 0) begin
            completion_o[1].rob_tag =
                entry_i[second_pick].rob_tag;

            completion_o[1].writeback_valid =
                entry_i[second_pick].writeback_valid;

            completion_o[1].writeback_pdst =
                entry_i[second_pick].writeback_pdst;

            completion_o[1].under_unresolved_branch =
                entry_i[second_pick].under_unresolved_branch;

            if (entry_i[second_pick].writeback_valid)
                completion_o[1].value = prf_read_data_i[1];
        end
    end
endmodule

