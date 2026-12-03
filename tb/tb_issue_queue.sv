`timescale 1ns/1ps
module tb_issue_queue;
    import rv32_ooo_pkg::*;
    localparam int N = 16;
    bit clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    renamed_bundle_t bundle;
    lane_count_t offered, accepted;
    logic resolve, mispredict;
    rob_tag_t branch_tag;
    logic [N-1:0] grant, wake1, wake2, valid, ready1, ready2;
    logic [PHYS_REG_COUNT-1:0] dispatch_ready;
    logic [$clog2(N+1)-1:0] free_slots;
    renamed_uop_t uops[N];
    typedef struct packed { bit valid; renamed_uop_t uop; bit r1; bit r2; } item_t;
    item_t expected[N];
    int checks = 0;
    dispatch_control #(.IQ_DEPTH(N)) dispatch(.dispatch_count_i(offered),
        .free_slots_i(free_slots), .branch_resolve_valid_i(resolve), .dispatch_accept_count_o(accepted));
    issue_queue #(.IQ_DEPTH(N)) dut(.clk_i(clk), .rst_ni(rst_n),
        .dispatch_bundle_i(bundle), .dispatch_accept_count_i(accepted),
        .branch_resolve_valid_i(resolve), .branch_mispredict_i(mispredict),
        .branch_result_tag_i(branch_tag), .issue_grant_i(grant), .dispatch_ready_i(dispatch_ready),
        .wakeup_src1_i(wake1), .wakeup_src2_i(wake2), .free_slots_o(free_slots),
        .entry_valid_o(valid), .entry_src1_ready_o(ready1), .entry_src2_ready_o(ready2), .entry_uop_o(uops));
    function automatic renamed_uop_t make_uop(input int tag);
        renamed_uop_t u;
        u = '0; u.rob_tag = rob_tag_t'(ROB_TAG_W'(tag));
        u.decoded.uop_class = UOP_ALU; u.decoded.pc = 32'(tag*4);
        u.decoded.uses_rs1 = 1; u.decoded.uses_rs2 = 1;
        u.psrc1 = 6'd7; u.psrc2 = 6'd8;
        u.pdst = phys_reg_t'(tag+16); u.has_destination = 1;
        u.under_unresolved_branch = 1'(tag%2);
        return u;
    endfunction
    task automatic step;
        int vacancies, inserted;
        vacancies = 0;
        for (int s = 0; s < N; s++) if (!expected[s].valid || grant[s]) vacancies++;
        #1;
        assert(int'(free_slots) == vacancies) else $fatal(1, "IQ same-cycle credits check=%0d", checks);
        // Scoreboard follows transactions: remove issued entries, wake remaining
        // entries, then insert the accepted prefix into the lowest vacant slots.
        foreach(expected[s]) begin
            if (grant[s]) expected[s] = '0;
            else if (expected[s].valid) begin
                expected[s].r1 |= wake1[s]; expected[s].r2 |= wake2[s];
            end
        end
        inserted = 0;
        foreach(expected[s]) if (!expected[s].valid && inserted < int'(accepted)) begin
            renamed_uop_t u;
            u = (inserted == 0) ? bundle.lane0 : bundle.lane1;
            expected[s] = '{valid:1, uop:u,
                r1:(!u.decoded.uses_rs1 || u.psrc1 == 0 || dispatch_ready[u.psrc1]),
                r2:(!u.decoded.uses_rs2 || u.psrc2 == 0 || dispatch_ready[u.psrc2])};
            inserted++;
        end
        foreach(expected[s]) begin
            if (resolve && mispredict && expected[s].uop.under_unresolved_branch) expected[s] = '0;
            else if (resolve) expected[s].uop.under_unresolved_branch = 0;
            if (!rst_n) expected[s] = '0;
        end
        @(posedge clk); #1;
        foreach(expected[s]) begin
            assert(valid[s] == expected[s].valid) else $fatal(1, "IQ valid slot=%0d check=%0d", s, checks);
            if (expected[s].valid)
                assert(uops[s] === expected[s].uop && ready1[s] == expected[s].r1 && ready2[s] == expected[s].r2)
                    else $fatal(1, "IQ contents/readiness slot=%0d check=%0d", s, checks);
        end
        checks++;
        @(negedge clk);
        offered = 0; grant = 0; wake1 = 0; wake2 = 0; resolve = 0; mispredict = 0;
    endtask
    initial begin
        if ($test$plusargs("trace")) begin
            $dumpfile("build/waves/issue_queue.vcd"); $dumpvars(0, tb_issue_queue);
        end
        bundle = '0; offered = 0; grant = 0; wake1 = 0; wake2 = 0;
        resolve = 0; mispredict = 0; branch_tag = rob_tag_t'(6'd63); dispatch_ready = 0;
        foreach(expected[s]) expected[s] = '0;
        step(); rst_n = 1;
        // Sources that are unused or p0 are ready even when readiness is zero.
        bundle.lane0 = make_uop(62); bundle.lane0.decoded.uses_rs1 = 0; bundle.lane0.psrc2 = 0;
        bundle.lane1 = make_uop(63); offered = 2; step();
        // Independent, sticky wakeups; changing dispatch readiness must not
        // retroactively wake existing entries. Late masks refer to old slots.
        dispatch_ready = '1; wake1[1] = 1; step(); step(); wake2[1] = 1; step();
        // Both wakeups on an issued slot must not leak into its replacement.
        grant[1] = 1; wake1[1] = 1; wake2[1] = 1; dispatch_ready = 0;
        bundle.lane0 = make_uop(0); offered = 1; step();
        // Same-bundle RAW uses allocation-adjusted dispatch_ready from the PRF.
        // IQ is not responsible for deriving that mask or decoding WB packets.
        bundle.lane0 = make_uop(1); bundle.lane0.pdst = 20;
        bundle.lane1 = make_uop(2); bundle.lane1.psrc1 = 20;
        dispatch_ready = '1; dispatch_ready[20] = 0; offered = 2; step();
        // Fill to 16, reject overflow, then accept 1/2 with same-edge issue.
        for (int pair = 0; pair < 6; pair++) begin
            bundle.lane0 = make_uop(3+2*pair); bundle.lane1 = make_uop(4+2*pair); offered = 2; step();
        end
        offered = 2; step(); grant[7] = 1; offered = 2; step();
        grant[0] = 1; grant[15] = 1; offered = 2; step();
        // Recovery blocks dispatch, squashes only u=1 even across 63->0 wrap,
        // and clears surviving u bits on a correct prediction.
        resolve = 1; mispredict = 1; offered = 2; grant[3] = 1; step();
        bundle.lane0 = make_uop(17); offered = 1; step(); resolve = 1; offered = 2; step();
        // Reproducible randomized occupancy/readiness/recovery combinations.
        // The dispatch controller enforces capacity; grants only name live slots.
        for (int c = 0; c < 500; c++) begin
            bundle.lane0 = make_uop(2*c); bundle.lane1 = make_uop(2*c+1);
            bundle.lane0.psrc1 = phys_reg_t'($urandom_range(0,63));
            bundle.lane1.psrc2 = phys_reg_t'($urandom_range(0,63));
            offered = lane_count_t'($urandom_range(0,2));
            dispatch_ready = {$urandom, $urandom};
            foreach(expected[s]) begin
                grant[s] = expected[s].valid && ($urandom_range(0,7) == 0);
                wake1[s] = 1'($urandom_range(0,1)); wake2[s] = 1'($urandom_range(0,1));
            end
            resolve = ($urandom_range(0,19) == 0); mispredict = 1'($urandom_range(0,1));
            step();
        end
        rst_n = 0; offered = 2; step(); rst_n = 1; step(); // Reset while populated.
        $display("PASS: issue queue, %0d scoreboard cycles", checks); $finish;
    end
    initial begin #20000; $fatal(1, "IQ timeout"); end
endmodule
