
module memory_issue 
    import rv32_ooo_pkg::*;
(
    input logic             clk_i,
    input logic             rst_ni,

    // From memory route stage (backend_top)
    input logic             in_valid_i,
    input renamed_uop_t     in_uop_i,
    input  logic [XLEN-1:0] in_s1_i,
    input  logic [XLEN-1:0] in_s2_i,

    // To the LSU (backend_top wires these to backend_memory_if)
    output logic            issue_valid_o,
    output renamed_uop_t    issue_uop_o,
    output logic [XLEN-1:0] source_1_o,
    output logic [XLEN-1:0] source_2_o,
    input  logic            issue_ready_i,

    // To mem_en in backend_top
    output logic            busy_o
);
    // Holding register
    logic            mi_v; // HIGH if register is full
    renamed_uop_t    mi_uop;
    logic [XLEN-1:0] mi_s1, mi_s2;

    logic capture, clear;
    assign capture = !mi_v && in_valid_i; // Capture HIGH if register empty and valid input instruction
    assign clear = mi_v && issue_ready_i; // Clear HIGH when handshake occurs

    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            mi_v   <= 1'b0;
        end else if (clear) begin
            mi_v   <= 1'b0; // Empty after handshake
        end else if (capture) begin
            // Load register with memory instruction and sources if capture HIGH
            mi_v   <= 1'b1;
            mi_uop <= in_uop_i;
            mi_s1  <= in_s1_i;
            mi_s2  <= in_s2_i;
        end
    end

    always_comb begin
        issue_valid_o = mi_v;
        issue_uop_o   = mi_uop;
        source_1_o    = mi_s1;
        source_2_o    = mi_s2;
        busy_o        = mi_v; // Tells mem_en if holding register is full
    end
endmodule
