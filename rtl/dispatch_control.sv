// 2-wide, prefix-only dispatch acceptance. IMPLEMENTED combinational helper.
module dispatch_control #(
    parameter int unsigned IQ_DEPTH = 8
) (
    input  rv32_ooo_pkg::lane_count_t dispatch_count_i,
    input  logic [$clog2(IQ_DEPTH+1)-1:0] free_slots_i,
    input  logic branch_resolve_valid_i,
    output rv32_ooo_pkg::lane_count_t dispatch_accept_count_o
);
    import rv32_ooo_pkg::*;
    always_comb begin
        dispatch_accept_count_o = '0;
        if (!branch_resolve_valid_i) begin
            if (free_slots_i >= 2)
                dispatch_accept_count_o = (dispatch_count_i > 2) ? 2'd2 : dispatch_count_i;
            else if (free_slots_i == 1 && dispatch_count_i != 0)
                dispatch_accept_count_o = 2'd1;
        end
    end
endmodule
