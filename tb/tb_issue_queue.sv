`timescale 1ns/1ps

// Milestone 1 self-checking SystemVerilog testbench (no C++ harness needed).
module tb_issue_queue;
    logic clk_i = 1'b0;
    logic rst_ni;
    logic [3:0] occupancy_o;

    issue_queue #(.IQ_DEPTH(8)) dut (
        .clk_i       (clk_i),
        .rst_ni      (rst_ni),
        .occupancy_o (occupancy_o)
    );

    // 100 MHz simulation clock.
    always #5 clk_i = ~clk_i;

    initial begin
        if ($test$plusargs("trace")) begin
            $dumpfile("build/waves/issue_queue.vcd");
            $dumpvars(0, tb_issue_queue);
        end

        // Start high then assert low to exercise asynchronous active-low reset.
        rst_ni = 1'b1;
        #2;
        rst_ni = 1'b0;

        repeat (2) @(negedge clk_i);
        #1;
        assert (occupancy_o == 4'd0)
            else $fatal(1, "FAIL: occupancy should be 0 during reset");

        rst_ni = 1'b1;
        repeat (3) @(negedge clk_i);
        #1;
        assert (occupancy_o == 4'd0)
            else $fatal(1, "FAIL: occupancy should remain 0 after reset");

        $display("PASS: issue_queue reset and empty occupancy");
        $finish;
    end
endmodule
