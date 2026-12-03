`timescale 1ns/1ps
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

    // Use full tags and varied metadata so dropping generation/decoded fields
    // is detected by the whole-packet scoreboard below.
    function automatic renamed_uop_t mk_uop(input logic [ROB_TAG_W-1:0] tag, input phys_reg_t dest);
        renamed_uop_t u;
        u = '0;
        u.decoded.uop_class = UOP_LOAD;
        u.rob_tag           = rob_tag_t'(tag);
        u.decoded.pc        = 32'(tag)*4;
        u.decoded.immediate = 32'hfffffffc;
        u.psrc1             = 6'd63;
        u.psrc2             = 6'd31;
        u.pdst              = dest;
        u.has_destination   = 1'b1;
        return u;
    endfunction

    // A one-item transaction scoreboard checks BOTH operands and ALL metadata,
    // including every cycle of a stall. This is not an elastic FIFO: input on
    // a full+drain edge is ignored, so its producer must wait for busy=0.
    bit model_valid = 0;
    renamed_uop_t model_uop;
    logic [31:0] model_s1, model_s2;
    int checked_cycles = 0;
    always @(posedge clk_i) begin
        if (!rst_ni) model_valid = 0;
        else if (model_valid) begin
            if (issue_ready_i) model_valid = 0;
        end else if (in_valid_i) begin
            model_valid = 1; model_uop = in_uop_i; model_s1 = in_s1_i; model_s2 = in_s2_i;
        end
        #1;
        assert(issue_valid_o == model_valid && busy_o == model_valid) else $fatal(1, "memory valid/busy cycle=%0d", checked_cycles);
        if (model_valid)
            assert(issue_uop_o === model_uop && source_1_o === model_s1 && source_2_o === model_s2)
                else $fatal(1, "memory packet/operands cycle=%0d", checked_cycles);
        checked_cycles++;
    end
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
        in_uop_i   = mk_uop(6'd5, 6'd12);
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
        in_uop_i   = mk_uop(6'd9, 6'd10);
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
        in_uop_i      = mk_uop(6'd7, 6'd8);
        in_valid_i    = 1'b1;
        @(negedge clk_i);
        in_valid_i = 1'b0;
        assert (issue_valid_o && busy_o && issue_uop_o.rob_tag.index == 4'd7)
            else $fatal(1, "Capture: tag 7 not loaded");

        // ---------- Test 6: store, long stall, and simultaneous drain/input ----------
        // Finish the preceding load, then hold a full-tag store with both
        // operands changing on the input. None of those changes may leak out.
        @(negedge clk_i);
        in_uop_i = mk_uop(6'd63, 0); in_uop_i.decoded.uop_class = UOP_STORE;
        in_uop_i.has_destination = 0; in_valid_i = 1; issue_ready_i = 0;
        in_s1_i = 32'hfffffff0; in_s2_i = 32'h80000001;
        @(negedge clk_i);
        repeat(12) begin
            in_uop_i = mk_uop(6'($urandom), phys_reg_t'($urandom));
            in_s1_i = $urandom; in_s2_i = $urandom;
            @(negedge clk_i);
        end
        issue_ready_i = 1; // in_valid remains high: full slot must drain only.
        @(negedge clk_i);
        assert(!issue_valid_o) else $fatal(1, "memory unexpectedly replaced on full/drain edge");
        @(negedge clk_i); // Now empty: capture even with ready already high.
        assert(issue_valid_o) else $fatal(1, "empty memory slot did not capture");

        // ---------- Test 7: randomized ready/valid and in-flight reset ----------
        // Inputs deliberately toggle while busy; the scoreboard checks that
        // only empty-slot captures count. This also covers idle ready cycles.
        for (int cycle = 0; cycle < 500; cycle++) begin
            in_valid_i = 1'($urandom); issue_ready_i = 1'($urandom);
            in_uop_i = mk_uop(6'(cycle), phys_reg_t'(cycle));
            if (cycle%2 != 0) begin in_uop_i.decoded.uop_class = UOP_STORE; in_uop_i.has_destination = 0; end
            in_s1_i = $urandom; in_s2_i = $urandom;
            @(negedge clk_i);
        end
        in_valid_i = 0; issue_ready_i = 1; @(negedge clk_i);
        in_valid_i = 1; issue_ready_i = 0; @(negedge clk_i);
        rst_ni = 0; @(negedge clk_i); rst_ni = 1; in_valid_i = 0;
        @(negedge clk_i);
        assert(!issue_valid_o && !busy_o) else $fatal(1, "reset left a held memory request");
        $display("PASS: memory_issue, %0d full-packet scoreboard cycles", checked_cycles);
        $finish;
    end
    initial begin #10000; $fatal(1, "memory_issue timeout"); end
endmodule
