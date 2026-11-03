module wakeup_select #(
    parameter int unsigned IQ_DEPTH = 8,
    localparam int unsigned IQ_IDX_W = $clog2(IQ_DEPTH)
) (
    input  logic [IQ_DEPTH-1:0] valid_i,
    input  logic [IQ_DEPTH-1:0] src1_ready_i,
    input  logic [IQ_DEPTH-1:0] src2_ready_i,
    input  rv32_ooo_pkg::rob_tag_t rob_tag_i [IQ_DEPTH],
    input  rv32_ooo_pkg::uop_class_e uop_class_i [IQ_DEPTH],
    input  rv32_ooo_pkg::rob_tag_t rob_head_tag_i,
    input  logic [2:0] alu_ready_i,
    input  logic branch_ready_i,
    input  logic mem_ready_i,
    input  logic csr_ready_i,
    output logic [IQ_DEPTH-1:0] issue_grant_o,
    output logic [1:0] issue_valid_o,
    output logic [IQ_IDX_W-1:0] issue_idx_o [2]
);
    import rv32_ooo_pkg::*;
    int unsigned alu_count;
    logic branch_rsc;
    logic mem_rsc;
    logic csr_rsc;
    int best_index;
    int unsigned best_age;
    int unsigned age;

    logic resource_ready;
    always_comb begin
        issue_grant_o = '0;
        issue_valid_o = '0;
        age = '0;
        resource_ready = 1'b0;
        alu_count = $countones(alu_ready_i);
        branch_rsc = branch_ready_i;
        mem_rsc = mem_ready_i;
        csr_rsc = csr_ready_i;

        for (int slot = 0; slot < 2; slot++) begin
            best_index = -1;
            best_age = '1;

            for (int i = 0; i < IQ_DEPTH; i++) begin
                resource_ready = 1'b0;

                if (valid_i[i] && src1_ready_i[i] && src2_ready_i[i] && !issue_grant_o[i]) begin
                    case (uop_class_i[i])
                        UOP_ALU: resource_ready = alu_count > 0;
                        UOP_BRANCH, UOP_JUMP: resource_ready = branch_rsc;
                        UOP_LOAD, UOP_STORE: resource_ready = mem_rsc;
                        UOP_CSR: resource_ready = csr_rsc;
                        default: resource_ready = 1'b0;
                    endcase
                end 
                if (resource_ready) begin
                    age = rob_tag_distance(
                        rob_tag_i[i],
                        rob_head_tag_i
                    );
                    if (age < best_age) begin
                        best_age = age;
                        best_index = i;
                    end
                end
            end

            if (best_index != -1) begin
                issue_grant_o[best_index] = 1'b1;
                issue_valid_o[slot] = 1'b1;
                issue_idx_o[slot] = IQ_IDX_W'(best_index);
                case (uop_class_i[best_index])
                    UOP_ALU: alu_count--;
                    UOP_BRANCH, UOP_JUMP: branch_rsc = 1'b0;
                    UOP_LOAD, UOP_STORE: mem_rsc = 1'b0;
                    UOP_CSR: csr_rsc = 1'b0;
                    default: ;
                endcase
            end
        end
    end
endmodule
