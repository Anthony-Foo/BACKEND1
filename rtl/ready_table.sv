// SUPERSEDED BY PRF_READY_TABLE.SV. This module is retained for reference and comparison only.

// Global physical-register readiness. Dispatch gets a next-state view so
// it cannot miss a writeback occurring on the same edge as insertion.
module ready_table #(
    parameter int unsigned WB_PORTS = 4
) (
    input logic clk_i,
    input logic rst_ni,
    input logic [1:0] alloc_valid_i,
    input rv32_ooo_pkg::phys_reg_t alloc_pdst_i [2],
    input logic [WB_PORTS-1:0] wb_valid_i,
    input rv32_ooo_pkg::phys_reg_t wb_pdst_i [WB_PORTS],
    output logic [rv32_ooo_pkg::PHYS_REG_COUNT-1:0] ready_bits_o,
    output logic [rv32_ooo_pkg::PHYS_REG_COUNT-1:0] dispatch_ready_bits_o
);
    import rv32_ooo_pkg::*;
    // Same-cycle writes set readiness; new allocations override old writes.
    // The integration contract must still reject stale PRF writes themselves.
    always_comb begin
        dispatch_ready_bits_o = ready_bits_o;
        for (int w = 0; w < WB_PORTS; w++) begin
            if (wb_valid_i[w] && wb_pdst_i[w] != '0)
                dispatch_ready_bits_o[wb_pdst_i[w]] = 1'b1;
        end
        for (int a = 0; a < 2; a++) begin
            if (alloc_valid_i[a] && alloc_pdst_i[a] != '0)
                dispatch_ready_bits_o[alloc_pdst_i[a]] = 1'b0;
        end
        dispatch_ready_bits_o[0] = 1'b1;
    end

    // Preserve the original reset convention (all initial mappings ready).
    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni)
            ready_bits_o <= '1;
        else
            ready_bits_o <= dispatch_ready_bits_o;
    end
endmodule
