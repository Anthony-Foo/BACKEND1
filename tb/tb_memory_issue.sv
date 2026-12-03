
module tb_memory_issue;
    import rv32_ooo_pkg::*;

    logic clk_i = 1'b0;
    always #5 clk_i = ~clk_i;

    // DUT signals
    logic            rst_ni;
    logic            in_valid_i;
    renamed_uop_t    in_uop_i;
    logic [XLEN-1:0] in_s1_i, in_s2_i;
    logic            issue_valid_o;
    renamed_uop_t    issue_uop_o;
    logic [XLEN-1:0] source_1_o, source_2_o;
    logic            issue_ready_i;
    logic            busy_o;

    memory_issue dut (
        .clk_i(clk_i),
        .rst_ni(rst_ni),
        .in_valid_i(in_valid_i),
        .in_uop_i(in_uop_i),
        .in_s1_i(in_s1_i),
        .in_s2_i(in_s2_i),
        .issue_valid_o(issue_valid_o),
        .issue_uop_o(issue_uop_o),
        .source_1_o(source_1_o),
        .source_2_o(source_2_o),
        .issue_ready_i(issue_ready_i),
        .busy_o(busy_o)
    );

    // Waveform dump (build/mi/memory_issue.vcd)
    initial begin
        $dumpfile("build/mi/memory_issue.vcd");
        $dumpvars(0, tb_memory_issue);
    end

    // Build a uop with only the fields this test looks at
    function automatic renamed_uop_t mk_uop(input logic [3:0] tag, input phys_reg_t dest);
        renamed_uop_t u;
        u = '0;
        u.decoded.uop_class = UOP_LOAD;
        u.rob_tag.index     = tag;
        u.pdst              = dest;
        u.has_destination   = 1'b1;
        return u;
    endfunction

    initial begin
        // ---------- Test 1: reset ----------
        rst_ni        = 1'b0;
        in_valid_i    = 1'b0;
        in_uop_i      = '0;
        in_s1_i       = '0;
        in_s2_i       = '0;
        issue_ready_i = 1'b0;
        repeat (2) @(negedge clk_i);
        rst_ni = 1'b1;
        assert (!issue_valid_o && !busy_o)
            else $fatal(1, "Reset: register should be empty");

        // ---------- Test 2: capture ----------
        // Drive a load at the negedge, check the register right after the posedge
        in_valid_i = 1'b1;
        in_uop_i   = mk_uop(4'd5, 6'd12);
        in_s1_i    = 32'h1000;
        in_s2_i    = 32'hABCD;
        @(negedge clk_i);
        in_valid_i = 1'b0;
        assert (issue_valid_o && busy_o)
            else $fatal(1, "Capture: valid/busy should be high");
        assert (issue_uop_o.rob_tag.index == 4'd5 && source_1_o == 32'h1000 && source_2_o == 32'hABCD)
            else $fatal(1, "Capture: wrong uop or sources");

        // ---------- Test 3: hold while LSU not ready ----------
        in_valid_i = 1'b1;
        in_uop_i   = mk_uop(4'd9, 6'd10);
        @(negedge clk_i);
        in_valid_i = 1'b0;
        assert (issue_valid_o && busy_o)
            else $fatal(1, "Hold: valid/busy should be high");
        assert (issue_uop_o.rob_tag.index == 4'd5)
            else $fatal(1, "Hold: wrong uop, tag 5 not held");

        // ---------- Test 4: handshake empties the register ----------
        in_uop_i      = '0;
        issue_ready_i = 1'b1;
        @(negedge clk_i);
        assert (!issue_valid_o && !busy_o)
            else $fatal(1, "Handshake: tag 5 not released to memory unit");

        // ---------- Test 5: capture again after emptying ----------
        in_uop_i      = mk_uop(4'd7, 6'd8);
        in_valid_i    = 1'b1;
        @(negedge clk_i);
        in_valid_i = 1'b0;
        assert (issue_valid_o && busy_o && issue_uop_o.rob_tag.index == 4'd7)
            else $fatal(1, "Capture: tag 7 not loaded");

        $display("PASS: memory_issue");
        $finish;
    end
endmodule
