// 64x32 flip-flop PRF with parameterized asynchronous read ports and 2 writes.
// Physical register 0 is reserved as constant zero by team agreement.
module physical_regfile #(
    parameter int unsigned READ_PORTS = 4,
    parameter int unsigned WRITE_PORTS = 2
) (
    input  logic clk_i,
    input  logic rst_ni,
    input  rv32_ooo_pkg::phys_reg_t read_addr_i [READ_PORTS],
    output logic [rv32_ooo_pkg::XLEN-1:0] read_data_o [READ_PORTS],
    input  logic [WRITE_PORTS-1:0] write_valid_i,
    input  rv32_ooo_pkg::phys_reg_t write_addr_i [WRITE_PORTS],
    input  logic [rv32_ooo_pkg::XLEN-1:0] write_data_i [WRITE_PORTS]
);
    import rv32_ooo_pkg::*;
    logic [XLEN-1:0] regs_q [PHYS_REG_COUNT];
    always_comb begin
        for (int p=0; p<READ_PORTS; p++) begin
            read_data_o[p] = (read_addr_i[p] == '0) ? '0 : regs_q[read_addr_i[p]];
        end
    end
    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            for (int r=0; r<PHYS_REG_COUNT; r++) regs_q[r] <= '0;
        end else begin
            for (int p=0; p<WRITE_PORTS; p++) begin
                if (write_valid_i[p] && write_addr_i[p] != '0)
                    regs_q[write_addr_i[p]] <= write_data_i[p];
            end
        end
    end
    // TODO: define simultaneous same-destination writes and recovery policy.
endmodule
