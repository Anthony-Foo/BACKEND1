// Selective IQ squash after a mispredicted branch. Backend must also filter
// already-issued results and coordinate ready-table recovery with frontend.
module recovery_control #(
    parameter int unsigned IQ_DEPTH = 8
) (
    input  logic branch_resolve_valid_i,
    input  logic branch_mispredict_i,
    input  rv32_ooo_pkg::rob_tag_t branch_tag_i,
    input  logic [IQ_DEPTH-1:0] iq_valid_i,
    input  logic [IQ_DEPTH-1:0] iq_under_branch_i,
    input  rv32_ooo_pkg::rob_tag_t iq_rob_tag_i [IQ_DEPTH],
    output logic [IQ_DEPTH-1:0] squash_mask_o
);
    import rv32_ooo_pkg::*;
    always_comb begin
        squash_mask_o = '0;
        for (int i=0; i<IQ_DEPTH; i++) begin
            squash_mask_o[i] = branch_resolve_valid_i && branch_mispredict_i &&
                iq_valid_i[i] && iq_under_branch_i[i] &&
                (rob_tag_distance(iq_rob_tag_i[i], branch_tag_i) > 0) &&
                (rob_tag_distance(iq_rob_tag_i[i], branch_tag_i) <= ROB_ENTRY_COUNT);
        end
    end
endmodule
