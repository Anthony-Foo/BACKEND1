`timescale 1ns/1ps
// Presentation vectors use aligned targets; broad tests also exercise bit masks
// and wraparound without claiming instruction-address exception support.
module tb_branch_demo;
    import rv32_ooo_pkg::*;
    decoded_uop_t uop;
    logic [31:0] rs1, rs2, next_pc, link_value, expected_pc;
    logic taken, mispredict, expected_taken;
    int case_id = 0;
    int csv;
    branch_unit dut(.uop_i(uop), .rs1_i(rs1), .rs2_i(rs2), .taken_o(taken),
        .next_pc_o(next_pc), .mispredict_o(mispredict), .link_o(link_value));

    task automatic show_case(input string label_text, input branch_op_e op,
        input logic [31:0] a, b, pc, imm, prediction,
        input bit expected_take, input logic [31:0] expected_target,
        input bit expected_wrong);
        case_id++;
        uop = '0; uop.branch_op = op;
        uop.uop_class = (op == BR_JAL || op == BR_JALR) ? UOP_JUMP : UOP_BRANCH;
        uop.pc = pc; uop.immediate = imm; uop.predicted_next_pc = prediction;
        rs1 = a; rs2 = b; expected_pc = expected_target; expected_taken = expected_take;
        #1;
        assert(taken === expected_taken && next_pc === expected_pc &&
               mispredict === expected_wrong && link_value === (pc + 32'd4))
            else $fatal(1, "%s: take=%b target=%h wrong=%b link=%h",
                        label_text, taken, next_pc, mispredict, link_value);
        $display("PASS BR %02d %-24s taken=%b target=%08h predicted=%08h wrong=%b link=%08h",
                 case_id, label_text, taken, next_pc, prediction, mispredict, link_value);
        $fdisplay(csv, "%0d,%0t,%s,%s,%08h,%08h,%08h,%08h,%08h,%0b,%08h,%0b,%08h,%08h",
                  case_id, $time, label_text, op.name(), rs1, rs2, pc, imm,
                  prediction, taken, next_pc, mispredict, link_value, expected_pc);
        #9;
    endtask

    initial begin
        $timeformat(-9, 0, "", 0);
        $dumpfile("build/demo_branch/branch_demo.vcd"); $dumpvars(0, tb_branch_demo);
        csv = $fopen("build/demo_branch/cases.csv", "w");
        assert(csv != 0) else $fatal(1, "Cannot create branch demo CSV");
        $fdisplay(csv, "case,time_ns,label,op,rs1,rs2,pc,immediate,predicted,taken,actual,mispredict,link,expected");
        show_case("BEQ taken prediction OK", BR_BEQ, 9, 9, 'h100, 16, 'h110, 1, 'h110, 0);
        show_case("BEQ taken prediction bad", BR_BEQ, 9, 9, 'h100, 16, 'h104, 1, 'h110, 1);
        show_case("BEQ not taken", BR_BEQ, 9, 4, 'h100, 16, 'h104, 0, 'h104, 0);
        show_case("BNE taken", BR_BNE, 9, 4, 'h100, 16, 'h110, 1, 'h110, 0);
        show_case("BLT signed -1<1", BR_BLT, '1, 1, 'h100, 16, 'h110, 1, 'h110, 0);
        show_case("BLTU unsigned max<1", BR_BLTU, '1, 1, 'h100, 16, 'h104, 0, 'h104, 0);
        show_case("BGE equal is taken", BR_BGE, 7, 7, 'h100, 16, 'h110, 1, 'h110, 0);
        show_case("BGEU unsigned max>=1", BR_BGEU, '1, 1, 'h100, 16, 'h110, 1, 'h110, 0);
        show_case("JAL negative offset", BR_JAL, 0, 0, 'h100, -32'd16, 'hf0, 1, 'hf0, 0);
        show_case("JAL wrong target", BR_JAL, 0, 0, 'h100, 16, 'h120, 1, 'h110, 1);
        show_case("JALR clears bit zero", BR_JALR, 'h2005, 0, 'h100, -32'd4, 'h2000, 1, 'h2000, 0);
        show_case("JALR wraps to zero", BR_JALR, 'hffffffff, 0, 'h100, 1, 0, 1, 0, 0);
        show_case("Untaken but wrong guess", BR_BNE, 7, 7, 'h100, 16, 'h110, 0, 'h104, 1);
        show_case("BR_NONE inert", BR_NONE, 0, 0, 'h100, 16, 0, 0, 'h104, 0);
        $fclose(csv);
        $display("PASS: branch presentation demo, %0d hand-calculated cases", case_id);
        $finish;
    end
endmodule
