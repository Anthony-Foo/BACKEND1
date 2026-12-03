`timescale 1ns/1ps

module tb_issue_queue;
    import rv32_ooo_pkg::*;

    localparam int IQ_DEPTH = 8;

    logic clk_i = 1'b0;
    always #5 clk_i = ~clk_i;

    logic rst_ni;
    lane_count_t dispatch_count_i;
    renamed_bundle_t dispatch_bundle_i;
    logic branch_resolve_valid_i;
    logic branch_mispredict_i;
    rob_tag_t branch_result_tag_i;
    lane_count_t dispatch_accept_count_o;
    logic [IQ_DEPTH-1:0] issue_grant_i;
    logic [PHYS_REG_COUNT-1:0] phys_ready_i;
    logic completion_valid_0_i, completion_valid_1_i;
    execution_result_t completion_0_i, completion_1_i;
    logic [$clog2(IQ_DEPTH+1)-1:0] occupancy_o;
    logic [$clog2(IQ_DEPTH+1)-1:0] free_slots;

    dispatch_control #(.IQ_DEPTH(IQ_DEPTH)) dispatch (
        .dispatch_count_i(dispatch_count_i), .free_slots_i(free_slots),
        .branch_resolve_valid_i(branch_resolve_valid_i),
        .dispatch_accept_count_o(dispatch_accept_count_o));

    issue_queue #(.IQ_DEPTH(IQ_DEPTH)) dut (
        .clk_i(clk_i),
        .rst_ni(rst_ni),
        .dispatch_accept_count_i(dispatch_accept_count_o),
        .dispatch_bundle_i(dispatch_bundle_i),
        .branch_resolve_valid_i(branch_resolve_valid_i),
        .branch_mispredict_i(branch_mispredict_i),
        .branch_result_tag_i(branch_result_tag_i),
        .issue_grant_i(issue_grant_i),
        .phys_ready_i(phys_ready_i),
        .completion_valid_0_i(completion_valid_0_i),
        .completion_0_i(completion_0_i),
        .completion_valid_1_i(completion_valid_1_i),
        .completion_1_i(completion_1_i),
        .free_slots_o(free_slots)
    );

    // Registered occupancy excludes same-cycle issue credits in free_slots.
    always_comb begin
        occupancy_o = '0;
        for (int i = 0; i < IQ_DEPTH; i++)
            occupancy_o += $clog2(IQ_DEPTH+1)'(dut.entries_q[i].valid);
    end

    // Construct a renamed uop with only the fields this unit needs.
    function automatic renamed_uop_t mk_uop(
        input logic [3:0] tag,
        input logic uses1,
        input phys_reg_t src1,
        input logic uses2,
        input phys_reg_t src2,
        input logic has_dest,
        input phys_reg_t dest
    );
        renamed_uop_t u;
        u = '0;
        u.rob_tag.index = tag;
        u.decoded.uses_rs1 = uses1;
        u.decoded.uses_rs2 = uses2;
        u.psrc1 = src1;
        u.psrc2 = src2;
        u.has_destination = has_dest;
        u.pdst = dest;
        return u;
    endfunction

    task automatic reset_queue;
        @(negedge clk_i);
        rst_ni = 1'b0;
        dispatch_count_i = '0;
        dispatch_bundle_i = '0;
        branch_resolve_valid_i = 1'b0;
        branch_mispredict_i = 1'b0;
        branch_result_tag_i = '0;
        issue_grant_i = '0;
        phys_ready_i = '0;
        completion_valid_0_i = 1'b0;
        completion_valid_1_i = 1'b0;
        completion_0_i = '0;
        completion_1_i = '0;

        @(posedge clk_i);
        #1;
        if (occupancy_o !== 0)
            $fatal(1, "Reset failed: occupancy=%0d", occupancy_o);
        @(negedge clk_i);
        rst_ni = 1'b1;
    endtask

    // Drive controls on a falling edge, check combinational acceptance,
    // then check registered occupancy after the rising edge.
    // Set dispatch_bundle_i, phys_ready_i, and completions BEFORE calling.
    task automatic cycle(
        input lane_count_t offered,
        input logic [IQ_DEPTH-1:0] grants,
        input logic resolve,
        input lane_count_t expected_accept,
        input int expected_occupancy
    );
        @(negedge clk_i);
        dispatch_count_i = offered;
        issue_grant_i = grants;
        branch_resolve_valid_i = resolve;
        #1;

        if (dispatch_accept_count_o !== expected_accept)
            $fatal(1, "Acceptance mismatch: got %0d expected %0d",
                   dispatch_accept_count_o, expected_accept);

        @(posedge clk_i);
        #1;
        if (occupancy_o !== expected_occupancy)
            $fatal(1, "Occupancy mismatch: got %0d expected %0d",
                   occupancy_o, expected_occupancy);

        // Do not accidentally repeat a transfer at the next edge.
        dispatch_count_i = '0;
        issue_grant_i = '0;
        branch_resolve_valid_i = 1'b0;
        completion_valid_0_i = 1'b0;
        completion_valid_1_i = 1'b0;
    endtask

    task automatic check_entry(
        input int slot,
        input logic [3:0] expected_tag,
        input logic expected_src1_ready,
        input logic expected_src2_ready
    );
        if (!dut.entries_q[slot].valid)
            $fatal(1, "Entry %0d is unexpectedly invalid", slot);
        if (dut.entries_q[slot].uop.rob_tag.index !== expected_tag)
            $fatal(1, "Entry %0d has wrong ROB tag", slot);
        if (dut.entries_q[slot].src1_ready !== expected_src1_ready ||
            dut.entries_q[slot].src2_ready !== expected_src2_ready)
            $fatal(1, "Entry %0d readiness: got %b%b, expected %b%b",
                   slot, dut.entries_q[slot].src1_ready,
                   dut.entries_q[slot].src2_ready,
                   expected_src1_ready, expected_src2_ready);
    endtask

    initial begin
        rst_ni = 1'b1;
        dispatch_count_i = '0;
        dispatch_bundle_i = '0;
        branch_resolve_valid_i = 1'b0;
        issue_grant_i = '0;
        phys_ready_i = '0;
        completion_valid_0_i = 1'b0;
        completion_valid_1_i = 1'b0;
        completion_0_i = '0;
        completion_1_i = '0;

        $dumpfile("build/waves/issue_queue.vcd");
        $dumpvars(0, tb_issue_queue);

        // TEST 1: Two-lane insertion; ready table; unused source.
        reset_queue();
        phys_ready_i[1] = 1'b1;
        phys_ready_i[2] = 1'b1;
        phys_ready_i[3] = 1'b1;
        dispatch_bundle_i.lane0 = mk_uop(4'd1, 1'b1, 6'd1,
                                           1'b1, 6'd2, 1'b1, 6'd10);
        dispatch_bundle_i.lane1 = mk_uop(4'd2, 1'b1, 6'd3,
                                           1'b0, 6'd0, 1'b1, 6'd11);
        cycle(2'd2, '0, 1'b0, 2'd2, 2);
        check_entry(0, 4'd1, 1'b1, 1'b1);
        check_entry(1, 4'd2, 1'b1, 1'b1);
        $display("PASS: dispatch and initial readiness");

        // TEST 2: Do not wake on non-writeback or wrong tag;
        // then wake source 1 using completion channel 0.
        reset_queue();
        phys_ready_i[3] = 1'b1;
        dispatch_bundle_i.lane0 = mk_uop(4'd3, 1'b1, 6'd10,
                                           1'b1, 6'd3, 1'b1, 6'd12);
        cycle(2'd1, '0, 1'b0, 2'd1, 1);
        check_entry(0, 4'd3, 1'b0, 1'b1);

        completion_valid_0_i = 1'b1;
        completion_0_i.writeback_valid = 1'b0;
        completion_0_i.writeback_pdst = 6'd10;
        cycle(2'd0, '0, 1'b0, 2'd0, 1);
        check_entry(0, 4'd3, 1'b0, 1'b1);

        completion_valid_1_i = 1'b1;
        completion_1_i.writeback_valid = 1'b1;
        completion_1_i.writeback_pdst = 6'd9;
        cycle(2'd0, '0, 1'b0, 2'd0, 1);
        check_entry(0, 4'd3, 1'b0, 1'b1);

        completion_valid_0_i = 1'b1;
        completion_0_i.writeback_valid = 1'b1;
        completion_0_i.writeback_pdst = 6'd10;
        cycle(2'd0, '0, 1'b0, 2'd0, 1);
        check_entry(0, 4'd3, 1'b1, 1'b1);
        $display("PASS: gated wakeup on channel 0");

        // TEST 3: Simultaneous independent wakeups on both channels.
        reset_queue();
        dispatch_bundle_i.lane0 = mk_uop(4'd4, 1'b1, 6'd20,
                                           1'b1, 6'd21, 1'b1, 6'd22);
        cycle(2'd1, '0, 1'b0, 2'd1, 1);
        check_entry(0, 4'd4, 1'b0, 1'b0);

        completion_valid_0_i = 1'b1;
        completion_0_i.writeback_valid = 1'b1;
        completion_0_i.writeback_pdst = 6'd20;
        completion_valid_1_i = 1'b1;
        completion_1_i.writeback_valid = 1'b1;
        completion_1_i.writeback_pdst = 6'd21;
        cycle(2'd0, '0, 1'b0, 2'd0, 1);
        check_entry(0, 4'd4, 1'b1, 1'b1);
        $display("PASS: dual completion wakeup");

        // TEST 4: A completion in the DISPATCH cycle cannot be missed.
        reset_queue();
        dispatch_bundle_i.lane0 = mk_uop(4'd5, 1'b1, 6'd23,
                                           1'b0, 6'd0, 1'b1, 6'd24);
        completion_valid_1_i = 1'b1;
        completion_1_i.writeback_valid = 1'b1;
        completion_1_i.writeback_pdst = 6'd23;
        cycle(2'd1, '0, 1'b0, 2'd1, 1);
        check_entry(0, 4'd5, 1'b1, 1'b1);
        $display("PASS: same-cycle dispatch/writeback bypass");

        // TEST 5: Lane 1 depends on lane 0. A stale ready-table bit
        // must not incorrectly mark lane 1 ready.
        reset_queue();
        phys_ready_i = '1; // Deliberately include stale ready[P30] = 1.
        dispatch_bundle_i.lane0 = mk_uop(4'd6, 1'b1, 6'd1,
                                           1'b1, 6'd2, 1'b1, 6'd30);
        dispatch_bundle_i.lane1 = mk_uop(4'd7, 1'b1, 6'd30,
                                           1'b1, 6'd3, 1'b1, 6'd31);
        cycle(2'd2, '0, 1'b0, 2'd2, 2);
        check_entry(1, 4'd7, 1'b0, 1'b1);

        completion_valid_0_i = 1'b1;
        completion_0_i.writeback_valid = 1'b1;
        completion_0_i.writeback_pdst = 6'd30;
        cycle(2'd0, '0, 1'b0, 2'd0, 2);
        check_entry(1, 4'd7, 1'b1, 1'b1);
        $display("PASS: same-bundle RAW dependency");

        // TEST 6: Full queue, backpressure, issue+dispatch same edge,
        // branch-resolution stall, and single-slot partial acceptance.
        reset_queue();
        phys_ready_i = '1;
        dispatch_bundle_i.lane0 = mk_uop(4'd1, 1'b0, 6'd0,
                                           1'b0, 6'd0, 1'b1, 6'd10);
        dispatch_bundle_i.lane1 = mk_uop(4'd2, 1'b0, 6'd0,
                                           1'b0, 6'd0, 1'b1, 6'd11);
        for (int k = 1; k <= 4; k++)
            cycle(2'd2, '0, 1'b0, 2'd2, 2*k);

        cycle(2'd2, '0, 1'b0, 2'd0, 8); // Full, no issue.

        dispatch_bundle_i.lane0 = mk_uop(4'd14, 1'b0, 6'd0,
                                           1'b0, 6'd0, 1'b1, 6'd14);
        dispatch_bundle_i.lane1 = mk_uop(4'd15, 1'b0, 6'd0,
                                           1'b0, 6'd0, 1'b1, 6'd15);
        cycle(2'd2, 8'b0010_0001, 1'b0, 2'd2, 8);
        check_entry(0, 4'd14, 1'b1, 1'b1);
        check_entry(5, 4'd15, 1'b1, 1'b1);
        check_entry(1, 4'd2, 1'b1, 1'b1); // Unissued entry preserved.

        cycle(2'd0, 8'b1000_0000, 1'b0, 2'd0, 7);
        cycle(2'd2, '0, 1'b1, 2'd0, 7); // Branch resolution blocks dispatch.
        cycle(2'd2, '0, 1'b0, 2'd1, 8); // Only one slot free: lane 0.
        check_entry(7, 4'd14, 1'b1, 1'b1);
        cycle(2'd2, '0, 1'b0, 2'd0, 8);
        $display("PASS: full queue, reuse, partial acceptance, branch stall");

        // TEST 7: P0 is ready even if the ready table says zero.
        reset_queue();
        phys_ready_i = '0;
        dispatch_bundle_i.lane0 = mk_uop(4'd8, 1'b1, 6'd0,
                                           1'b0, 6'd0, 1'b1, 6'd25);
        cycle(2'd1, '0, 1'b0, 2'd1, 1);
        check_entry(0, 4'd8, 1'b1, 1'b1);
        $display("PASS: P0 readiness");

        // Recovery across generation/index wrap: preserve older and resolving
        // instructions, flush younger ones, and block new dispatch that cycle.
        reset_queue();
        dispatch_bundle_i.lane0 = mk_uop(14, 0, 0, 0, 0, 0, 0);
        dispatch_bundle_i.lane0.rob_tag = rob_tag_t'(6'd62);
        dispatch_bundle_i.lane1 = mk_uop(15, 0, 0, 0, 0, 0, 0);
        dispatch_bundle_i.lane1.rob_tag = rob_tag_t'(6'd63);
        cycle(2, '0, 0, 2, 2);
        dispatch_bundle_i.lane0.rob_tag = rob_tag_t'(6'd0);
        dispatch_bundle_i.lane1.rob_tag = rob_tag_t'(6'd1);
        dispatch_bundle_i.lane0.under_unresolved_branch = 1;
        dispatch_bundle_i.lane1.under_unresolved_branch = 1;
        cycle(2, '0, 0, 2, 4);
        branch_mispredict_i = 1;
        branch_result_tag_i = rob_tag_t'(6'd63);
        cycle(2, '0, 1, 0, 2);
        check_entry(0, 14, 1, 1);
        check_entry(1, 15, 1, 1);
        assert(!dut.entries_q[2].valid && !dut.entries_q[3].valid)
            else $fatal(1, "younger IQ entries survived squash");

        // Correct prediction clears speculation while entries wait in the IQ.
        reset_queue();
        dispatch_bundle_i.lane0 = mk_uop(2, 1, 6'd30, 0, 0, 1, 6'd31);
        dispatch_bundle_i.lane0.under_unresolved_branch = 1;
        cycle(1, '0, 0, 1, 1);
        branch_result_tag_i = rob_tag_t'(6'd1);
        cycle(0, '0, 1, 0, 1);
        assert(!dut.entries_q[0].uop.under_unresolved_branch)
            else $fatal(1, "IQ did not clear speculation on correct resolution");
        check_entry(0, 2, 0, 1);
        $display("PASS: selective IQ squash, generation wrap and speculation clear");
        $display("ALL PASS: issue_queue tests");
        $finish;
    end
endmodule
