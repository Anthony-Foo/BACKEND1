`timescale 1ns/1ps
module tb_alu_unit;
    import rv32_ooo_pkg::*;
    logic clk_i=0, rst_ni=0, issue_valid, issue_ready, result_valid, result_ready;
    renamed_uop_t uop;
    execution_result_t result;
    logic [31:0] a,b;
    always #5 clk_i=~clk_i;
    alu_unit dut(.clk_i(clk_i),.rst_ni(rst_ni),.issue_valid_i(issue_valid),
        .issue_ready_o(issue_ready),.issue_uop_i(uop),.rs1_value_i(a),
        .rs2_value_i(b),.result_valid_o(result_valid),
        .result_ready_i(result_ready),.result_o(result));
    initial begin
        uop='0; a=32'd9; b=32'd4; issue_valid=0; result_ready=1;
        repeat(2) @(negedge clk_i);
        rst_ni=1;
        uop.decoded.uop_class = UOP_ALU;
        uop.decoded.alu_op = ALU_ADD;
        uop.decoded.operand_a_sel = OPA_RS1;
        uop.decoded.operand_b_sel = OPB_RS2;
        uop.rob_tag.index = 4'd3;
        uop.pdst=6'd10;
        uop.has_destination=1;
        issue_valid=1;
        @(negedge clk_i);
        issue_valid=0;
        #1;
        assert(result_valid && result.value==32'd13 && result.writeback_pdst==6'd10)
            else $fatal(1,"ALU ADD incorrect");
        @(negedge clk_i);
        #1;
        assert(!result_valid) else $fatal(1,"Result should be consumed");
        $display("PASS: alu_unit ADD and completion handshake");
        $finish;
    end
endmodule
