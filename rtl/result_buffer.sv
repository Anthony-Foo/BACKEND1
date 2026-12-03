module result_buffer 
    import rv32_ooo_pkg::*;
    import backend_pkg::*;
(
    input  logic clk_i,
    input  logic rst_ni,

    input  logic branch_resolve_valid_i,
    input  logic branch_mispredict_i,

    input  logic [RB_INPUTS-1:0] result_valid_i,
    input  execution_result_t result_i [RB_INPUTS],

    input logic [ROB_ENTRY_COUNT-1:0] completion_grant_i,
    output rb_entry_t entry_o [ROB_ENTRY_COUNT]
);

    rb_entry_t entries_q [ROB_ENTRY_COUNT];
    rb_entry_t entries_d [ROB_ENTRY_COUNT];
    assign entry_o = entries_q;

    always_comb begin
        entries_d = entries_q;

        for (int i = 0; i < ROB_ENTRY_COUNT; i++) begin
            if (completion_grant_i[i])
                entries_d[i].valid = 1'b0;
        end

        for (int i = 0; i < RB_INPUTS; i++) begin
            if (result_valid_i[i]) begin
                entries_d[result_i[i].rob_tag.index] = '{
                    valid: 1'b1,
                    rob_tag: result_i[i].rob_tag,
                    writeback_valid: result_i[i].writeback_valid,
                    writeback_pdst: result_i[i].writeback_pdst,
                    under_unresolved_branch:
                        result_i[i].under_unresolved_branch
                };
            end
        end

        if (branch_resolve_valid_i) begin
            for (int i = 0; i < ROB_ENTRY_COUNT; i++) begin
                if (entries_d[i].valid && entries_d[i].under_unresolved_branch) begin
                    if (branch_mispredict_i) begin
                        entries_d[i].valid = 1'b0;
                    end 
                    else begin
                        entries_d[i].under_unresolved_branch = 1'b0;
                    end
                end
            end
        end
    end

    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            for (int i = 0; i < ROB_ENTRY_COUNT; i++)
                entries_q[i].valid <= 1'b0;
        end 
        else begin
            entries_q <= entries_d;
        end
    end
    
    
endmodule
