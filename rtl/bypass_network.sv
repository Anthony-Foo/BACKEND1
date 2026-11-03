// Combinational forwarding. Later write ports have priority if tags collide.
module bypass_network #(
    parameter int unsigned READ_PORTS = 4,
    parameter int unsigned WRITE_PORTS = 2
) (
    input  rv32_ooo_pkg::phys_reg_t source_tag_i [READ_PORTS],
    input  logic [rv32_ooo_pkg::XLEN-1:0] prf_data_i [READ_PORTS],
    input  logic [WRITE_PORTS-1:0] wb_valid_i,
    input  rv32_ooo_pkg::phys_reg_t wb_tag_i [WRITE_PORTS],
    input  logic [rv32_ooo_pkg::XLEN-1:0] wb_data_i [WRITE_PORTS],
    output logic [rv32_ooo_pkg::XLEN-1:0] operand_o [READ_PORTS]
);
    import rv32_ooo_pkg::*;
    always_comb begin
        for (int r=0; r<READ_PORTS; r++) begin
            operand_o[r] = (source_tag_i[r] == '0) ? '0 : prf_data_i[r];
            for (int w=0; w<WRITE_PORTS; w++) begin
                if (wb_valid_i[w] && wb_tag_i[w] != '0 &&
                    wb_tag_i[w] == source_tag_i[r])
                    operand_o[r] = wb_data_i[w];
            end
        end
    end
endmodule
