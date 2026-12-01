// One-entry elastic completion buffer with selective branch recovery.
// Speculative completions wait here until clear_spec_i; squash_i drops only
// speculative work. The planned 16-slot, five-input buffer is a separate task.
module result_buffer (
    input  logic clk_i,
    input  logic rst_ni,
    input  logic squash_i,
    input  logic clear_spec_i,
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
    logic kill_stored, kill_input;
    assign kill_stored = squash_i && data_q.under_unresolved_branch;
    assign kill_input = squash_i && input_result_i.under_unresolved_branch;
    assign output_valid_o = full_q && !kill_stored &&
                           (!data_q.under_unresolved_branch || clear_spec_i);
    assign input_ready_o = !full_q || kill_stored ||
                           (output_valid_o && output_ready_i);
    always_comb begin
        output_result_o = data_q;
        output_result_o.under_unresolved_branch =
            data_q.under_unresolved_branch && !clear_spec_i;
    end
    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            full_q <= 1'b0;
            data_q <= '0;
        end else if (input_ready_o) begin
            full_q <= input_valid_i && !kill_input;
            if (input_valid_i && !kill_input) begin
                data_q <= input_result_i;
                data_q.under_unresolved_branch <=
                    input_result_i.under_unresolved_branch && !clear_spec_i;
            end
        end else if (clear_spec_i) begin
            data_q.under_unresolved_branch <= 1'b0;
        end
    end
endmodule
