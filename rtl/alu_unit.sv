// One-entry ALU result holder: ready/valid prevents losing completions.
// This is a reference baseline for the integer ALU, not a full backend.
module alu_unit (
    input  logic clk_i,
    input  logic rst_ni,
    input  logic issue_valid_i,
    output logic issue_ready_o,
    input  rv32_ooo_pkg::renamed_uop_t issue_uop_i,
    input  logic [rv32_ooo_pkg::XLEN-1:0] rs1_value_i,
    input  logic [rv32_ooo_pkg::XLEN-1:0] rs2_value_i,
    output logic result_valid_o,
    input  logic result_ready_i,
    output rv32_ooo_pkg::execution_result_t result_o
);
    import rv32_ooo_pkg::*;
    logic full_q;
    execution_result_t result_q, next_result;
    logic [XLEN-1:0] a, b, alu_value;

    always_comb begin
        a = rs1_value_i;
        b = rs2_value_i;
        case (issue_uop_i.decoded.operand_a_sel)
            OPA_ZERO: a = '0;
            OPA_PC:   a = issue_uop_i.decoded.pc;
            default:  a = rs1_value_i;
        endcase
        case (issue_uop_i.decoded.operand_b_sel)
            OPB_ZERO: b = '0;
            OPB_IMM:  b = issue_uop_i.decoded.immediate;
            OPB_FOUR: b = 32'd4;
            default:  b = rs2_value_i;
        endcase
        case (issue_uop_i.decoded.alu_op)
            ALU_ADD:    alu_value = a + b;
            ALU_SUB:    alu_value = a - b;
            ALU_SLL:    alu_value = a << b[4:0];
            ALU_SLT:    alu_value = {31'b0, $signed(a) < $signed(b)};
            ALU_SLTU:   alu_value = {31'b0, a < b};
            ALU_XOR:    alu_value = a ^ b;
            ALU_SRL:    alu_value = a >> b[4:0];
            ALU_SRA:    alu_value = $signed(a) >>> b[4:0];
            ALU_OR:     alu_value = a | b;
            ALU_AND:    alu_value = a & b;
            ALU_PASS_A: alu_value = a;
            ALU_PASS_B: alu_value = b;
            default:    alu_value = '0;
        endcase
        next_result = '0;
        next_result.rob_tag = issue_uop_i.rob_tag;
        next_result.writeback_valid = issue_uop_i.has_destination;
        next_result.writeback_pdst = issue_uop_i.pdst;
        next_result.value = alu_value;
        next_result.under_unresolved_branch = issue_uop_i.under_unresolved_branch;
    end

    assign issue_ready_o = !full_q || result_ready_i;
    assign result_valid_o = full_q;
    assign result_o = result_q;

    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            full_q <= 1'b0;
            result_q <= '0;
        end else if (issue_ready_o) begin
            full_q <= issue_valid_i;
            if (issue_valid_i) result_q <= next_result;
        end
    end
    // TODO: add squash input, live ROB-tag checks, and invalid-op handling.
endmodule
