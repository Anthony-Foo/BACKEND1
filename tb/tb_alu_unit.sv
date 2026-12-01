`timescale 1ns/1ps
module tb_alu_unit;
    import rv32_ooo_pkg::*;
    decoded_uop_t uop [3];
    logic [31:0] rs1 [3], rs2 [3], value [3];
    logic [31:0] edges [9] = '{0, 1, 32'hffff_ffff, 32'h8000_0000,
        32'h7fff_ffff, 31, 32, 33, 32'ha5a5_5a5a};
    int checks = 0;

    for (genvar lane = 0; lane < 3; lane++) begin : g_alu
        alu_unit dut(.uop_i(uop[lane]), .rs1_i(rs1[lane]),
                     .rs2_i(rs2[lane]), .value_o(value[lane]));
    end

    function automatic logic [31:0] reference_alu(
        input alu_op_e op, input logic [31:0] a, b
    );
        logic [31:0] result;
        int shift;
        result = 0;
        shift = int'(b % 32);
        case (op)
            ALU_ADD: result = a + b;
            ALU_SUB: result = a + (~b) + 1;
            ALU_SLT: result = 32'((a[31] != b[31]) ? a[31] : a < b);
            ALU_SLTU: result = 32'(a < b);
            ALU_XOR: result = a ^ b;
            ALU_OR: result = a | b;
            ALU_AND: result = a & b;
            ALU_PASS_A: result = a;
            ALU_PASS_B: result = b;
            // Independent bit-by-bit shift model, including sign extension.
            ALU_SLL: for (int bit_idx = 0; bit_idx < 32; bit_idx++)
                if (bit_idx >= shift) result[bit_idx] = a[bit_idx-shift];
            ALU_SRL, ALU_SRA: for (int bit_idx = 0; bit_idx < 32; bit_idx++)
                result[bit_idx] = (bit_idx+shift < 32) ? a[bit_idx+shift] :
                                 ((op == ALU_SRA) && a[31]);
            default: result = 0;
        endcase
        return result;
    endfunction

    task automatic check_all;
        logic [31:0] a, b, expected_value;
        #1;
        for (int lane = 0; lane < 3; lane++) begin
            a = 0; b = 0;
            if (uop[lane].operand_a_sel == OPA_RS1) a = rs1[lane];
            if (uop[lane].operand_a_sel == OPA_PC) a = uop[lane].pc;
            if (uop[lane].operand_b_sel == OPB_RS2) b = rs2[lane];
            if (uop[lane].operand_b_sel == OPB_IMM) b = uop[lane].immediate;
            if (uop[lane].operand_b_sel == OPB_FOUR) b = 4;
            expected_value = reference_alu(uop[lane].alu_op, a, b);
            assert(value[lane] === expected_value)
                else $fatal(1, "ALU%0d op=%0d a=%h b=%h: got=%h expected=%h",
                            lane, uop[lane].alu_op, a, b, value[lane], expected_value);
            checks++;
        end
    endtask

    initial begin
        for (int lane = 0; lane < 3; lane++) begin
            uop[lane] = '0;
            uop[lane].operand_a_sel = OPA_RS1;
            uop[lane].operand_b_sel = OPB_RS2;
            rs1[lane] = 0; rs2[lane] = 0;
        end
        // Three distinct, simultaneous hand-calculated results.
        uop[0].alu_op = ALU_ADD; rs1[0] = 32'hffff_ffff; rs2[0] = 1;
        uop[1].alu_op = ALU_SRA; rs1[1] = 32'h8000_0000; rs2[1] = 31;
        uop[2].alu_op = ALU_SUB; rs1[2] = 0; rs2[2] = 1;
        #1;
        assert(value[0] === 0 && value[1] === 32'hffff_ffff &&
               value[2] === 32'hffff_ffff) else $fatal(1, "ALU arithmetic edges");
        // LUI, AUIPC and signed-immediate ADDI operand selection.
        uop[0].alu_op = ALU_PASS_B; uop[0].operand_b_sel = OPB_IMM;
        uop[0].immediate = 32'hfedc_b000;
        uop[1].alu_op = ALU_ADD; uop[1].operand_a_sel = OPA_PC;
        uop[1].operand_b_sel = OPB_IMM;
        uop[1].pc = 'h1000; uop[1].immediate = 32'hffff_f000;
        uop[2].alu_op = ALU_ADD; uop[2].operand_b_sel = OPB_IMM;
        rs1[2] = 5; uop[2].immediate = -32'd7;
        #1;
        assert(value[0] === 32'hfedc_b000 && value[1] === 0 &&
               value[2] === 32'hffff_fffe) else $fatal(1, "LUI/AUIPC/ADDI");

        // Every operation and operand mux combination, including reserved
        // encodings, on boundary operands. All three lanes operate in parallel.
        for (int op = 0; op < 16; op++)
            for (int sa = 0; sa < 4; sa++)
                for (int sb = 0; sb < 4; sb++)
                    for (int edge_idx = 0; edge_idx < 9; edge_idx++) begin
                        for (int lane = 0; lane < 3; lane++) begin
                            uop[lane].alu_op = alu_op_e'((op+lane)%16);
                            uop[lane].operand_a_sel = operand_a_sel_e'(sa);
                            uop[lane].operand_b_sel = operand_b_sel_e'(sb);
                            rs1[lane] = edges[(edge_idx+lane)%9];
                            rs2[lane] = edges[(edge_idx+lane+3)%9];
                            uop[lane].pc = edges[(edge_idx+lane+5)%9];
                            uop[lane].immediate = edges[(edge_idx+lane+7)%9];
                        end
                        check_all();
                    end
        // Each shift count, including upper bits that must be ignored.
        for (int shift = 0; shift < 64; shift++) begin
            for (int lane = 0; lane < 3; lane++) begin
                uop[lane].operand_a_sel = OPA_RS1;
                uop[lane].operand_b_sel = OPB_RS2;
                uop[lane].alu_op = (lane == 0) ? ALU_SLL : (lane == 1) ? ALU_SRL : ALU_SRA;
                rs1[lane] = 32'h8000_0001;
                rs2[lane] = 32'hffff_ffc0 | 32'(shift);
            end
            check_all();
        end
        repeat (2000) begin
            for (int lane = 0; lane < 3; lane++) begin
                uop[lane].alu_op = alu_op_e'($urandom_range(0, 11));
                uop[lane].operand_a_sel = operand_a_sel_e'($urandom_range(0, 2));
                uop[lane].operand_b_sel = operand_b_sel_e'($urandom_range(0, 3));
                rs1[lane] = $urandom; rs2[lane] = $urandom;
                uop[lane].pc = $urandom; uop[lane].immediate = $urandom;
            end
            check_all();
        end
        $display("PASS: three ALUs, %0d reference checks plus directed arithmetic/LUI/AUIPC/ADDI", checks);
        $finish;
    end
endmodule
