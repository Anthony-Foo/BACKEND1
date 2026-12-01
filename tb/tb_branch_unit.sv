`timescale 1ns/1ps
module tb_branch_unit;
    import rv32_ooo_pkg::*;
    decoded_uop_t uop;
    logic [31:0] rs1, rs2, next_pc, link_value;
    logic taken, mispredict;
    int checks = 0;
    logic [31:0] edges [8] = '{0, 1, 32'hffff_ffff, 32'h8000_0000,
                              32'h7fff_ffff, 32'h8000_0001, 4, 32'hffff_fffc};

    branch_unit dut(.uop_i(uop), .rs1_i(rs1), .rs2_i(rs2),
        .taken_o(taken), .next_pc_o(next_pc), .mispredict_o(mispredict),
        .link_o(link_value));

    // Signed comparison without using the DUT's signed relational operator.
    function automatic bit less_signed(input logic [31:0] a, b);
        return (a[31] != b[31]) ? a[31] : (a < b);
    endfunction

    task automatic check(input bit expected_taken,
                         input logic [31:0] expected_pc,
                         input bit valid_op = 1'b1);
        #1;
        assert(taken === expected_taken && next_pc === expected_pc &&
               link_value === (uop.pc + 32'd4) &&
               mispredict === (valid_op && expected_pc != uop.predicted_next_pc))
            else $fatal(1, "branch op=%0d a=%h b=%h pc=%h imm=%h: taken=%b next=%h link=%h mispredict=%b expected taken=%b next=%h",
                        uop.branch_op, rs1, rs2, uop.pc, uop.immediate,
                        taken, next_pc, link_value, mispredict, expected_taken, expected_pc);
        checks++;
    endtask

    task automatic check_model;
        bit take_ref, valid_ref;
        logic [31:0] pc_ref;
        valid_ref = 1;
        case (uop.branch_op)
            BR_BEQ: take_ref = rs1 == rs2;
            BR_BNE: take_ref = rs1 != rs2;
            BR_BLT: take_ref = less_signed(rs1, rs2);
            BR_BGE: take_ref = !less_signed(rs1, rs2);
            BR_BLTU: take_ref = rs1 < rs2;
            BR_BGEU: take_ref = !(rs1 < rs2);
            BR_JAL, BR_JALR: take_ref = 1;
            default: begin take_ref = 0; valid_ref = 0; end
        endcase
        pc_ref = uop.pc + 32'd4;
        if (take_ref) begin
            pc_ref = ((uop.branch_op == BR_JALR) ? rs1 : uop.pc) + uop.immediate;
            if (uop.branch_op == BR_JALR) pc_ref[0] = 0;
        end
        // Check both a correct prediction and a target mismatch for every case.
        uop.predicted_next_pc = pc_ref;
        check(take_ref, pc_ref, valid_ref);
        uop.predicted_next_pc = pc_ref ^ 32'h4;
        check(take_ref, pc_ref, valid_ref);
    endtask

    initial begin
        uop = '0; rs1 = 0; rs2 = 0;
        // Hand-calculated targets, including negative offsets and 32-bit wrap.
        uop.branch_op = BR_JALR; uop.pc = 'h100; rs1 = 'h2003;
        uop.immediate = -32'd4; uop.predicted_next_pc = 'h1ffe;
        check(1, 'h1ffe);
        rs1 = 32'hffff_ffff; uop.immediate = 3; check(1, 2);
        uop.branch_op = BR_JAL; uop.pc = 'h100; uop.immediate = -32'd16;
        check(1, 'hf0);
        uop.branch_op = BR_BEQ; uop.pc = 32'hffff_fffc;
        rs1 = 1; rs2 = 2; check(0, 0);
        uop.pc = 'h100; uop.branch_op = BR_BLT;
        rs1 = 32'h8000_0000; rs2 = 32'h7fff_ffff; check(1, 'hf0);
        uop.branch_op = BR_BLTU; check(0, 'h104);

        for (int op = 0; op < 16; op++) begin
            uop.branch_op = branch_op_e'(op);
            for (int a = 0; a < 8; a++) begin
                for (int b = 0; b < 8; b++) begin
                    rs1 = edges[a]; rs2 = edges[b];
                    uop.pc = edges[(a+3)%8];
                    uop.immediate = edges[(b+5)%8];
                    check_model();
                end
            end
        end
        repeat (2000) begin
            uop.branch_op = branch_op_e'($urandom_range(0, 8));
            uop.pc = $urandom; uop.immediate = $urandom;
            rs1 = $urandom; rs2 = $urandom;
            check_model();
        end
        $display("PASS: branch_unit %0d checks (all conditions, JAL/JALR, predictions, wraparound)", checks);
        $finish;
    end
endmodule
