`timescale 1ns/1ps

// ============================================================================
// tb_backend_dispatch.sv
// Integration test: frontend -> dispatch_control -> issue_queue -> free slots
// Assumes the backend_top from our latest integration draft, with instances
// named u_dispatch_control and u_issue_queue.
//
// Scheduler is still disabled (issue_grant = 0), so instructions only enter.
// No branch unit or PRF ready table is instantiated yet.
// ============================================================================
module tb_backend_dispatch;
    import rv32_ooo_pkg::*;

    localparam int unsigned IQ_DEPTH = 8;

    logic clk_i = 1'b0;
    logic rst_ni = 1'b0;

    always #5 clk_i = ~clk_i;

    // Instantiate the three official shared interfaces.
    frontend_backend_if fb (.clk_i(clk_i), .rst_ni(rst_ni));
    backend_memory_if   mem();
    csr_accelerator_if  accel();

    backend_top dut (
        .fb(fb),
        .mem(mem),
        .accel(accel)
    );

    // Offer 0, 1, or 2 uops for one clock edge and verify acceptance.
    // ROB tags make stored instructions distinguishable in the test.
    task automatic send_bundle(
        input lane_count_t offered,
        input rob_tag_flat_t tag0,
        input rob_tag_flat_t tag1,
        input lane_count_t expected_accept,
        input int unsigned expected_free_after
    );
        @(negedge clk_i);
        fb.dispatch_count = offered;
        fb.dispatch_bundle = '0;
        fb.dispatch_bundle.lane0.rob_tag = rob_tag_t'(tag0);
        fb.dispatch_bundle.lane1.rob_tag = rob_tag_t'(tag1);

        // Populate nonessential metadata so the test mimics valid ALU uops.
        fb.dispatch_bundle.lane0.decoded.uop_class = UOP_ALU;
        fb.dispatch_bundle.lane1.decoded.uop_class = UOP_ALU;

        #1; // allow combinational dispatch_control to settle
        if (fb.dispatch_accept_count !== expected_accept)
            $fatal(1,
                "Dispatch accept mismatch: offered=%0d free_before=%0d got=%0d expected=%0d",
                offered, dut.u_issue_queue.free_slots_o,
                fb.dispatch_accept_count, expected_accept);

        @(posedge clk_i);
        #1; // observe registered issue queue state after NBA updates

        if (dut.u_issue_queue.free_slots_o !== expected_free_after)
            $fatal(1,
                "Free slot mismatch: got=%0d expected=%0d (offered=%0d)",
                dut.u_issue_queue.free_slots_o,
                expected_free_after, offered);

        $display("PASS: offered=%0d accepted=%0d free_after=%0d",
                 offered, expected_accept, expected_free_after);
    endtask

    initial begin
        // Drive all inputs owned by the frontend, memory, and accelerator.
        fb.dispatch_count = '0;
        fb.dispatch_bundle = '0;
        fb.rob_head_tag = '0;
        fb.retire_valid = 1'b0;
        fb.retire_tag = '0;

        mem.issue_ready = 1'b0;
        mem.busy = 1'b0;
        mem.result_valid = 1'b0;
        mem.result = '0;

        accel.done = 1'b0;
        accel.error = 1'b0;

        // Check the queue's asynchronous reset.
        rst_ni = 1'b0;
        repeat (2) @(negedge clk_i);
        #1;
        if (dut.u_issue_queue.free_slots_o !== IQ_DEPTH)
            $fatal(1, "Reset did not empty the issue queue");
        rst_ni = 1'b1;

        // No scheduler yet, so each accepted instruction occupies one slot.
        send_bundle(2'd2, 6'd0, 6'd1, 2'd2, 6);
        send_bundle(2'd0, 6'd0, 6'd0, 2'd0, 6); // idle cycle
        send_bundle(2'd2, 6'd2, 6'd3, 2'd2, 4);
        send_bundle(2'd2, 6'd4, 6'd5, 2'd2, 2);
        send_bundle(2'd1, 6'd6, 6'd0, 2'd1, 1);

        // Only one free entry: lane 0 accepted, lane 1 rejected.
        send_bundle(2'd2, 6'd7, 6'd8, 2'd1, 0);

        // Full queue: neither lane accepted.
        send_bundle(2'd2, 6'd8, 6'd9, 2'd0, 0);

        // Verify the eight stored uops really came from accepted lanes.
        for (int i = 0; i < IQ_DEPTH; i++) begin
            if (!dut.u_issue_queue.entries_q[i].valid)
                $fatal(1, "Entry %0d unexpectedly invalid", i);
            if (flatten_rob_tag(dut.u_issue_queue.entries_q[i].uop.rob_tag)
                !== rob_tag_flat_t'(i))
                $fatal(1, "Entry %0d ROB tag mismatch", i);
        end
        $display("PASS: entries 0..7 contain the eight accepted ROB tags");

        // Place frontend idle and ensure no fabricated completions appear.
        @(negedge clk_i);
        fb.dispatch_count = '0;
        #1;
        if (fb.completion_valid_0 !== 1'b0 ||
            fb.completion_valid_1 !== 1'b0 ||
            mem.issue_valid !== 1'b0)
            $fatal(1, "Placeholder backend unexpectedly emitted an execution event");
        $display("PASS: no fabricated completion or memory issue");

        // Reset while full and verify space is restored.
        rst_ni = 1'b0;
        #1;
        if (dut.u_issue_queue.free_slots_o !== IQ_DEPTH)
            $fatal(1, "Reset while full did not clear queue");
        $display("PASS: reset clears a full queue");

        $display("ALL PASS: backend dispatch + issue queue integration");
        $finish;
    end

    initial begin
        #2000;
        $fatal(1, "Timeout in tb_backend_dispatch");
    end
endmodule
