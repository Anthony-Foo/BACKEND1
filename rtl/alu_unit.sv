// Combinational RV32I execute stage. Instantiate once for each of ALU0/1/2.
// backend_lane owns the R/E and E/W registers, valid bits, tags and recovery.
// rs1_i/rs2_i must be the operands after W->E forwarding. The frontend has
// already extended immediates (including the upper-immediate shift for LUI).
module alu_unit
  import rv32_ooo_pkg::*;
(
    input  decoded_uop_t    uop_i,
    input  logic [XLEN-1:0] rs1_i,
    input  logic [XLEN-1:0] rs2_i,
    output logic [XLEN-1:0] value_o
);
    logic [XLEN-1:0] a, b;

    always_comb begin
        case (uop_i.operand_a_sel)
            OPA_ZERO: a = '0;
            OPA_RS1:  a = rs1_i;
            OPA_PC:   a = uop_i.pc;
            default:  a = '0;
        endcase
        case (uop_i.operand_b_sel)
            OPB_ZERO: b = '0;
            OPB_RS2:  b = rs2_i;
            OPB_IMM:  b = uop_i.immediate;
            OPB_FOUR: b = XLEN'(4);
            default:  b = '0;
        endcase

        // RV32I arithmetic wraps at XLEN; only the low five shift bits count.
        case (uop_i.alu_op)
            ALU_ADD:    value_o = a + b;
            ALU_SUB:    value_o = a - b;
            ALU_SLL:    value_o = a << b[4:0];
            ALU_SLT:    value_o = XLEN'($signed(a) < $signed(b));
            ALU_SLTU:   value_o = XLEN'(a < b);
            ALU_XOR:    value_o = a ^ b;
            ALU_SRL:    value_o = a >> b[4:0];
            ALU_SRA:    value_o = $signed(a) >>> b[4:0];
            ALU_OR:     value_o = a | b;
            ALU_AND:    value_o = a & b;
            ALU_PASS_A: value_o = a;
            ALU_PASS_B: value_o = b;
            default:    value_o = '0;
        endcase
    end
endmodule
