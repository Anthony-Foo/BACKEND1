`timescale 1ns/1ps
module tb_result_buffer;
    import rv32_ooo_pkg::*;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic squash, clear_spec, in_valid, in_ready, out_valid, out_ready;
    execution_result_t in_result, out_result, held_result;
    result_buffer dut(.clk_i(clk), .rst_ni(rst_n), .squash_i(squash),
        .clear_spec_i(clear_spec), .input_valid_i(in_valid), .input_ready_o(in_ready),
        .input_result_i(in_result), .output_valid_o(out_valid),
        .output_ready_i(out_ready), .output_result_o(out_result));
    task automatic tick;
        @(posedge clk); #1;
    endtask
    function automatic execution_result_t packet(input int tag, input bit speculative);
        execution_result_t p;
        p = '0;
        p.rob_tag = rob_tag_t'(ROB_TAG_W'(tag));
        p.writeback_valid = 1; p.writeback_pdst = 40;
        p.value = 32'h1234_5678 + 32'(tag);
        p.under_unresolved_branch = speculative;
        return p;
    endfunction
    initial begin
        squash = 0; clear_spec = 0; in_valid = 0; out_ready = 0; in_result = '0;
        tick(); rst_n = 1;
        assert(!out_valid && in_ready) else $fatal(1, "reset");
        in_result = packet(62, 0); in_valid = 1; tick(); in_valid = 0;
        held_result = out_result;
        repeat (3) begin
            tick(); assert(out_valid && !in_ready && out_result === held_result)
                else $fatal(1, "completion unstable under backpressure");
        end
        // Squash must preserve the older stalled completion.
        squash = 1; #1;
        assert(out_valid && out_result === held_result) else $fatal(1, "older result suppressed");
        tick(); squash = 0;
        // Drain and replace simultaneously; speculative result cannot escape
        // even when the consumer continues asserting ready.
        out_ready = 1; in_valid = 1; in_result = packet(0, 1); tick(); in_valid = 0;
        repeat (3) begin
            tick(); assert(!out_valid && !in_ready) else $fatal(1, "speculative completion escaped");
        end
        // Correct prediction releases it in this cycle, with cleared metadata.
        clear_spec = 1; #1;
        assert(out_valid && !out_result.under_unresolved_branch &&
               out_result.rob_tag == rob_tag_t'(6'd0)) else $fatal(1, "clear did not release");
        tick(); clear_spec = 0;
        assert(!out_valid) else $fatal(1, "duplicate completion");
        // Clear while stalled persists across a later unrelated squash.
        out_ready = 0; in_valid = 1; in_result = packet(1, 1); tick(); in_valid = 0;
        clear_spec = 1; tick(); clear_spec = 0; squash = 1; #1;
        assert(out_valid && !out_result.under_unresolved_branch)
            else $fatal(1, "cleared result killed by later branch");
        tick(); squash = 0; out_ready = 1; tick();
        // Flush buffered younger work while also rejecting an incoming younger
        // result. Squash takes priority if both recovery controls are high.
        in_valid = 1; in_result = packet(2, 1); tick();
        squash = 1; clear_spec = 1; in_result = packet(3, 1); #1;
        assert(!out_valid && in_ready) else $fatal(1, "same-cycle squash gate");
        tick(); squash = 0; clear_spec = 0; in_valid = 0;
        assert(!out_valid && in_ready) else $fatal(1, "incoming wrong-path result retained");
        // A killed speculative slot can accept an older completion that edge.
        in_valid = 1; in_result = packet(4, 1); tick();
        squash = 1; in_result = packet(63, 0); tick(); squash = 0; in_valid = 0;
        assert(out_valid && out_result.rob_tag == rob_tag_t'(6'd63))
            else $fatal(1, "older replacement lost during squash");
        tick();
        // Incoming work during clear is stored with u=0.
        out_ready = 0; in_valid = 1; in_result = packet(5, 1); clear_spec = 1;
        tick(); in_valid = 0; clear_spec = 0;
        assert(out_valid && !out_result.under_unresolved_branch)
            else $fatal(1, "incoming clear not retained");
        rst_n = 0; tick(); rst_n = 1;
        assert(!out_valid && in_ready) else $fatal(1, "reset while occupied");
        $display("PASS: completion buffer backpressure, selective recovery and simultaneous arrivals");
        $finish;
    end
    initial begin #2000; $fatal(1, "result buffer timeout"); end
endmodule
