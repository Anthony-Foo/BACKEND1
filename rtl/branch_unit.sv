// Combinational branch/jump execute stage; no additional pipeline register.
// Carry next_pc_o and link_o through backend_lane's E/W register. Only
// recovery_control may broadcast resolution, using that registered W result.
module branch_unit
  import rv32_ooo_pkg::*;
(
    input  decoded_uop_t    uop_i,
    input  logic [XLEN-1:0] rs1_i,
    input  logic [XLEN-1:0] rs2_i,
    output logic           taken_o,
    output logic [XLEN-1:0] next_pc_o,
    output logic           mispredict_o,
    output logic [XLEN-1:0] link_o
);
    logic valid_op;

    always_comb begin
        valid_op = 1'b1;
        case (uop_i.branch_op)
            BR_BEQ:  taken_o = (rs1_i == rs2_i);
            BR_BNE:  taken_o = (rs1_i != rs2_i);
            BR_BLT:  taken_o = ($signed(rs1_i) < $signed(rs2_i));
            BR_BGE:  taken_o = ($signed(rs1_i) >= $signed(rs2_i));
            BR_BLTU: taken_o = (rs1_i < rs2_i);
            BR_BGEU: taken_o = (rs1_i >= rs2_i);
            BR_JAL, BR_JALR: taken_o = 1'b1;
            default: begin
                taken_o = 1'b0;
                valid_op = 1'b0;
            end
        endcase

        link_o = uop_i.pc + XLEN'(4);
        next_pc_o = link_o;
        if (taken_o) begin
            if (uop_i.branch_op == BR_JALR)
                next_pc_o = (rs1_i + uop_i.immediate) & ~XLEN'(1);
            else
                next_pc_o = uop_i.pc + uop_i.immediate;
        end
        // Diagnostic E-stage comparison only; this is not a resolve pulse.
        // BR_NONE/reserved encodings have deterministic, inert outputs.
        mispredict_o = valid_op && (next_pc_o != uop_i.predicted_next_pc);
    end
endmodule
