// Physical-register readiness tracking. TODO: reconcile flush + alloc recovery.
module ready_table (
    input  logic clk_i,
    input  logic rst_ni,
    input  logic [1:0] alloc_valid_i,
    input  rv32_ooo_pkg::phys_reg_t alloc_pdst_i [2],
    input  logic [1:0] wb_valid_i,
    input  rv32_ooo_pkg::phys_reg_t wb_pdst_i [2],
    output logic [rv32_ooo_pkg::PHYS_REG_COUNT-1:0] ready_bits_o
);
    import rv32_ooo_pkg::*;
    // Baseline: existing architectural mappings assumed ready on reset;
    // frontend/backend must agree on reset state and allocation timing.
    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            ready_bits_o <= '1;
        end else begin
            for (int k=0; k<2; k++) begin
                if (alloc_valid_i[k] && alloc_pdst_i[k] != '0)
                    ready_bits_o[alloc_pdst_i[k]] <= 1'b0;
            end
            for (int k=0; k<2; k++) begin
                if (wb_valid_i[k] && wb_pdst_i[k] != '0)
                    ready_bits_o[wb_pdst_i[k]] <= 1'b1;
            end
            ready_bits_o[0] <= 1'b1;
        end
    end
endmodule
