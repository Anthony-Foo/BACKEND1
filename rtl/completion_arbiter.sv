// Select up to 2 oldest valid completion packets. Input sources must hold
// valid/data until ready, i.e., implement one-slot holding registers.
module completion_arbiter #(
    parameter int unsigned SOURCES = 5
) (
    input  rv32_ooo_pkg::rob_tag_t rob_head_tag_i,
    input  logic [SOURCES-1:0] src_valid_i,
    input  rv32_ooo_pkg::execution_result_t src_result_i [SOURCES],
    output logic [SOURCES-1:0] src_ready_o,
    output logic completion_valid_0_o,
    output logic completion_valid_1_o,
    output rv32_ooo_pkg::execution_result_t completion_0_o,
    output rv32_ooo_pkg::execution_result_t completion_1_o
);
    import rv32_ooo_pkg::*;
    int first, second;
    rob_tag_flat_t first_age, second_age, age;
    always_comb begin
        first = -1;
        second = -1;
        first_age = '1;
        second_age = '1;
        age = '0;
        src_ready_o = '0;
        completion_valid_0_o = 1'b0;
        completion_valid_1_o = 1'b0;
        completion_0_o = '0;
        completion_1_o = '0;
        for (int i=0; i<SOURCES; i++) begin
            if (src_valid_i[i]) begin
                age = rob_tag_distance(src_result_i[i].rob_tag, rob_head_tag_i);
                if (first == -1 || age < first_age) begin
                    second = first;
                    second_age = first_age;
                    first = i;
                    first_age = age;
                end else if (second == -1 || age < second_age) begin
                    second = i;
                    second_age = age;
                end
            end
        end
        if (first >= 0) begin
            completion_valid_0_o = 1'b1;
            completion_0_o = src_result_i[first];
            src_ready_o[first] = 1'b1;
        end
        if (second >= 0) begin
            completion_valid_1_o = 1'b1;
            completion_1_o = src_result_i[second];
            src_ready_o[second] = 1'b1;
        end
    end
    // TODO: incorporate live-tag validation, flush priority and exceptions.
endmodule
