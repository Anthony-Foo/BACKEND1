`timescale 1ns/1ps
// Small, deterministic presentation demo. Broad regression: tb_alu_unit.sv.
module tb_alu_demo;
    import rv32_ooo_pkg::*;
    decoded_uop_t uop;
    logic [31:0] rs1, rs2, value, expected_value;
    int case_id = 0;
    int csv;
    alu_unit dut(.uop_i(uop), .rs1_i(rs1), .rs2_i(rs2), .value_o(value));

    task automatic show_case(input string label_text, input alu_op_e op,
        input operand_a_sel_e sa, input operand_b_sel_e sb,
        input logic [31:0] a, b, pc, imm, expected);
        case_id++;
        uop = '0; uop.uop_class = UOP_ALU; uop.alu_op = op;
        uop.operand_a_sel = sa; uop.operand_b_sel = sb;
        uop.pc = pc; uop.immediate = imm;
        rs1 = a; rs2 = b; expected_value = expected;
        #1; // Combinational settle, not a modeled hardware cycle or clock delay.
        assert(value === expected_value)
            else $fatal(1, "%s: actual=%08h expected=%08h", label_text, value, expected_value);
        $display("PASS ALU %02d %-23s rs1=%08h rs2=%08h result=%08h expected=%08h",
                 case_id, label_text, rs1, rs2, value, expected_value);
        $fdisplay(csv, "%0d,%0t,%s,%s,%s,%s,%08h,%08h,%08h,%08h,%08h,%08h",
                  case_id, $time, label_text, op.name(), sa.name(), sb.name(),
                  rs1, rs2, pc, imm, value, expected_value);
        #9;
    endtask

    initial begin
        $timeformat(-9, 0, "", 0);
        $dumpfile("build/demo_alu/alu_demo.vcd"); $dumpvars(0, tb_alu_demo);
        csv = $fopen("build/demo_alu/cases.csv", "w");
        assert(csv != 0) else $fatal(1, "Cannot create ALU demo CSV");
        $fdisplay(csv, "case,time_ns,label,op,select_a,select_b,rs1,rs2,pc,immediate,actual,expected");
        show_case("ADD 9+4", ALU_ADD, OPA_RS1, OPB_RS2, 9, 4, 0, 0, 13);
        show_case("ADD wraparound", ALU_ADD, OPA_RS1, OPB_RS2, '1, 1, 0, 0, 0);
        show_case("SUB 0-1", ALU_SUB, OPA_RS1, OPB_RS2, 0, 1, 0, 0, '1);
        show_case("SLT signed -1<1", ALU_SLT, OPA_RS1, OPB_RS2, '1, 1, 0, 0, 1);
        show_case("SLTU unsigned max<1", ALU_SLTU, OPA_RS1, OPB_RS2, '1, 1, 0, 0, 0);
        show_case("SRL zero fill", ALU_SRL, OPA_RS1, OPB_RS2, 'h80000000, 4, 0, 0, 'h08000000);
        show_case("SRA sign fill", ALU_SRA, OPA_RS1, OPB_RS2, 'h80000000, 4, 0, 0, 'hf8000000);
        show_case("SLL count 33 means 1", ALU_SLL, OPA_RS1, OPB_RS2, 1, 33, 0, 0, 2);
        show_case("XOR", ALU_XOR, OPA_RS1, OPB_RS2, 'ha5a5a5a5, 'hffff0000, 0, 0, 'h5a5aa5a5);
        show_case("AND", ALU_AND, OPA_RS1, OPB_RS2, 'hff00ff00, 'h0f0f0f0f, 0, 0, 'h0f000f00);
        show_case("OR", ALU_OR, OPA_RS1, OPB_RS2, 'hff00ff00, 'h0f0f0f0f, 0, 0, 'hff0fff0f);
        show_case("ADDI negative immediate", ALU_ADD, OPA_RS1, OPB_IMM, 5, 999, 0, -32'd7, 'hfffffffe);
        show_case("LUI preformed immediate", ALU_PASS_B, OPA_ZERO, OPB_IMM, 999, 999, 0, 'h12345000, 'h12345000);
        show_case("AUIPC uses PC", ALU_ADD, OPA_PC, OPB_IMM, 999, 999, 'h1000, 'h2000, 'h3000);
        show_case("PC plus four mux", ALU_ADD, OPA_PC, OPB_FOUR, 999, 999, 'h100, 999, 'h104);
        show_case("PASS A with B zero", ALU_PASS_A, OPA_RS1, OPB_ZERO, 'hcafebabe, 999, 0, 0, 'hcafebabe);
        $fclose(csv);
        $display("PASS: ALU presentation demo, %0d hand-calculated cases", case_id);
        $finish;
    end
endmodule
