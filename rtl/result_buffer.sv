// One-entry elastic completion buffer (ready/valid handshake).
module result_buffer (
    input  logic clk_i,
    input  logic rst_ni,
    input  logic flush_i,
    input  logic input_valid_i,
    output logic input_ready_o,
    input  rv32_ooo_pkg::execution_result_t input_result_i,
    output logic output_valid_o,
    input  logic output_ready_i,
    output rv32_ooo_pkg::execution_result_t output_result_o
);
    import rv32_ooo_pkg::*;
    logic full_q;
    execution_result_t data_q;
    assign input_ready_o = !full_q || output_ready_i;
    assign output_valid_o = full_q && !flush_i;
    assign output_result_o = data_q;
    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            full_q <= 1'b0;
            data_q <= '0;
        end else if (flush_i) begin
            full_q <= 1'b0;
        end else if (input_ready_o) begin
            full_q <= input_valid_i;
            if (input_valid_i) data_q <= input_result_i;
        end
    end
    // TODO: replace global flush with selective younger-than-branch squash.
endmodule
