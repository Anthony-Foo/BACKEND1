`timescale 1ns/1ps
module tb_wakeup_select;
    import rv32_ooo_pkg::*;
    localparam int N = 16;
    logic [N-1:0] valid, ready1, ready2, wake1, wake2, grant;
    renamed_uop_t uop[N], early_uop[3];
    rob_tag_t head;
    logic [2:0] alu_ready, early_valid, early_fire;
    logic branch_ready, mem_ready, csr_ready, resolve, mispredict, early_enable;
    logic [3:0] wb_valid;
    phys_reg_t wb_dst[4];
    logic [4:0] issued;
    logic [3:0] idx[5];
    int checks = 0;
    wakeup_select dut(.valid_i(valid), .src1_ready_i(ready1), .src2_ready_i(ready2),
        .uop_i(uop), .rob_head_tag_i(head), .alu_ready_i(alu_ready), .branch_ready_i(branch_ready),
        .mem_ready_i(mem_ready), .csr_ready_i(csr_ready), .branch_resolve_valid_i(resolve),
        .branch_mispredict_i(mispredict), .wb_valid_i(wb_valid), .wb_pdst_i(wb_dst),
        .wakeup_src1_o(wake1), .wakeup_src2_o(wake2), .early_enable_i(early_enable),
        .r_valid_i(early_valid), .r_to_e_fire_i(early_fire), .r_uop_i(early_uop),
        .issue_grant_o(grant), .issue_valid_o(issued), .issue_idx_o(idx));
    task automatic clear_inputs;
        valid = 0; ready1 = '1; ready2 = '1; head = '0;
        alu_ready = '1; branch_ready = 1; mem_ready = 1; csr_ready = 1;
        resolve = 0; mispredict = 0; early_enable = 0; early_valid = 0; early_fire = 0; wb_valid = 0;
        foreach(wb_dst[p]) wb_dst[p] = phys_reg_t'(p+7);
        foreach(early_uop[p]) begin
            early_uop[p] = '0; early_uop[p].decoded.uop_class = UOP_ALU;
            early_uop[p].has_destination = 1; early_uop[p].pdst = phys_reg_t'(p+7);
        end
        foreach(uop[s]) begin
            uop[s] = '0; uop[s].rob_tag = rob_tag_t'(ROB_TAG_W'(s));
            uop[s].decoded.uop_class = UOP_ALU; uop[s].decoded.uses_rs1 = 1; uop[s].decoded.uses_rs2 = 1;
            uop[s].psrc1 = 7; uop[s].psrc2 = 8;
        end
    endtask
    task automatic check;
        bit eligible[N], consumed[N];
        logic [15:0] want_wake1, want_wake2, want_grant;
        int winner[5];
        want_wake1 = 0; want_wake2 = 0; want_grant = 0;
        foreach(uop[s]) begin
            bit r1, r2;
            r1 = ready1[s]; r2 = ready2[s]; consumed[s] = 0;
            for (int p = 0; p < 4; p++) if (valid[s] && wb_valid[p] && wb_dst[p] != 0) begin
                if (uop[s].decoded.uses_rs1 && uop[s].psrc1 == wb_dst[p]) want_wake1[s] = 1;
                if (uop[s].decoded.uses_rs2 && uop[s].psrc2 == wb_dst[p]) want_wake2[s] = 1;
            end
            r1 |= want_wake1[s]; r2 |= want_wake2[s];
            // Early wakeup is a scheduling promise only: do not persist it as
            // a late mask, and do not apply it to the memory/CSR lane.
            if (uop[s].decoded.uop_class inside {UOP_ALU,UOP_BRANCH,UOP_JUMP})
                for (int p = 0; p < 3; p++)
                    if (early_enable && early_valid[p] && early_fire[p] && early_uop[p].has_destination &&
                        early_uop[p].pdst != 0 && early_uop[p].decoded.uop_class == UOP_ALU) begin
                        r1 |= uop[s].decoded.uses_rs1 && uop[s].psrc1 == early_uop[p].pdst;
                        r2 |= uop[s].decoded.uses_rs2 && uop[s].psrc2 == early_uop[p].pdst;
                    end
            eligible[s] = valid[s] && r1 && r2 &&
                !(resolve && mispredict && uop[s].under_unresolved_branch) &&
                int'(rob_tag_distance(uop[s].rob_tag, head)) < ROB_ENTRY_COUNT;
        end
        foreach(winner[p]) winner[p] = -1;
        // Traverse age order (independent of DUT's min-reduction): branch is
        // assigned first so a writing jump reserves shared ALU2 writeback.
        for (int age = 0; age < 16; age++) foreach(uop[s])
            if (eligible[s] && int'(rob_tag_distance(uop[s].rob_tag, head)) == age &&
                branch_ready && winner[3] < 0 && uop[s].decoded.uop_class inside {UOP_BRANCH,UOP_JUMP})
                winner[3] = s;
        for (int p = 0; p < 3; p++) begin
            bit blocked;
            blocked = 0;
            if (p == 2 && winner[3] >= 0)
                blocked = uop[winner[3]].has_destination && uop[winner[3]].pdst != 0;
            for (int age = 0; age < 16; age++) foreach(uop[s])
                if (alu_ready[p] && !blocked && winner[p] < 0 && eligible[s] && !consumed[s] &&
                    int'(rob_tag_distance(uop[s].rob_tag, head)) == age && uop[s].decoded.uop_class == UOP_ALU) begin
                    winner[p] = s; consumed[s] = 1;
                end
        end
        foreach(uop[s]) if (eligible[s] && uop[s].rob_tag == head &&
            ((mem_ready && uop[s].decoded.uop_class inside {UOP_LOAD,UOP_STORE}) ||
             (csr_ready && uop[s].decoded.uop_class == UOP_CSR))) winner[4] = s;
        #1;
        assert(wake1 == want_wake1 && wake2 == want_wake2) else $fatal(1, "late masks check=%0d", checks);
        foreach(winner[p]) begin
            assert(issued[p] == (winner[p] >= 0)) else $fatal(1, "lane availability check=%0d lane=%0d", checks, p);
            if (winner[p] >= 0) begin
                assert(int'(idx[p]) == winner[p]) else $fatal(1, "oldest selection check=%0d lane=%0d", checks, p);
                want_grant[winner[p]] = 1;
            end else assert(idx[p] == 0) else $fatal(1, "idle index");
        end
        assert(grant == want_grant && $countones(grant) == $countones(issued))
            else $fatal(1, "duplicate/wrong issue grant");
        checks++;
    endtask
    initial begin
        clear_inputs(); check();
        // Max-width issue: three ALUs, one nonwriting branch, one head load.
        valid = 16'h001f; uop[0].decoded.uop_class = UOP_LOAD; uop[4].decoded.uop_class = UOP_BRANCH; check();
        assert(issued == 5'b11111) else $fatal(1, "five-lane setup");
        // Writing jumps reserve ALU2. x0 and an unavailable branch must not.
        uop[4].decoded.uop_class = UOP_JUMP; uop[4].has_destination = 1; uop[4].pdst = 20; check();
        branch_ready = 0; check(); branch_ready = 1; uop[4].pdst = 0; check();
        // All combinations of functional-unit availability, including holes.
        for (int mask = 0; mask < 64; mask++) begin
            {csr_ready,mem_ready,branch_ready,alu_ready} = 6'(mask); check();
        end
        clear_inputs(); valid = 1; ready1 = 0; ready2 = 0;
        // Both operands required: late wakeups from all four ports, invalid
        // ports ignored, p0 never broadcasts, unused operands never get masks.
        for (int p = 0; p < 4; p++) begin
            wb_valid = 4'(1<<p); wb_dst[p] = 7; check();
            uop[0].psrc2 = 7; check(); wb_dst[p] = 0; check(); wb_valid = 0; check();
        end
        clear_inputs(); valid = 1; ready1 = 0; uop[0].psrc2 = 0;
        // Every early port and every qualification bit; fire=0 also models a
        // producer killed by recovery (the lane generates the qualified fire).
        for (int p = 0; p < 3; p++) begin
            uop[0].psrc1 = phys_reg_t'(p+7); early_valid = 3'(1<<p); early_fire = 0; early_enable = 1; check();
            early_fire = early_valid; check(); early_enable = 0; check(); early_enable = 1;
            early_uop[p].has_destination = 0; check(); early_uop[p].has_destination = 1;
            early_uop[p].decoded.uop_class = UOP_LOAD; check(); early_uop[p].decoded.uop_class = UOP_ALU;
            early_uop[p].pdst = 0; check(); early_uop[p].pdst = phys_reg_t'(p+7);
            uop[0].decoded.uop_class = UOP_LOAD; check(); uop[0].decoded.uop_class = UOP_CSR; check();
            uop[0].decoded.uop_class = UOP_BRANCH; check(); uop[0].decoded.uop_class = UOP_JUMP; check();
            uop[0].decoded.uop_class = UOP_ALU;
        end
        // Sweep the live-window boundary, head-only issue rule, and unsupported
        // class explicitly. A same index/different generation is NOT the head.
        clear_inputs(); valid = 1; head = rob_tag_t'(6'd63);
        for (int cls = 0; cls < 7; cls++) begin
            uop[0].decoded.uop_class = uop_class_e'(cls);
            for (int age = 0; age < 64; age++) begin
                uop[0].rob_tag = rob_tag_t'(ROB_TAG_W'(63+age)); check();
            end
        end
        // Both correct and incorrect recovery, with a ready older/younger pair.
        clear_inputs(); valid = 3; uop[1].under_unresolved_branch = 1;
        resolve = 1; check(); mispredict = 1; check();
        // A producer that does not exist cannot wake a consumer, even if its
        // stale fire/tag fields happen to match.
        clear_inputs(); valid = 1; ready1 = 0;
        early_enable = 1; early_fire = 7; early_valid = 0; check();
        // Randomized legal unique tags plus a deliberately stale/out-of-window
        // tag. Permuted slots prove age ordering across all generation wraps.
        for (int c = 0; c < 1000; c++) begin
            clear_inputs(); head = rob_tag_t'(ROB_TAG_W'(c)); valid = 16'($urandom);
            ready1 = 16'($urandom); ready2 = 16'($urandom);
            {csr_ready,mem_ready,branch_ready,alu_ready} = 6'($urandom);
            wb_valid = 4'($urandom); early_valid = 3'($urandom); early_fire = 3'($urandom); early_enable = 1'($urandom);
            resolve = 1'($urandom); mispredict = 1'($urandom);
            foreach(uop[s]) begin
                uop[s].rob_tag = rob_tag_t'(ROB_TAG_W'(c+(s*7)%16));
                case ($urandom_range(0,6))
                    0: uop[s].decoded.uop_class = UOP_BRANCH;
                    1: uop[s].decoded.uop_class = UOP_JUMP;
                    2: uop[s].decoded.uop_class = UOP_LOAD;
                    3: uop[s].decoded.uop_class = UOP_STORE;
                    4: uop[s].decoded.uop_class = UOP_CSR;
                    default: uop[s].decoded.uop_class = UOP_ALU;
                endcase
                uop[s].has_destination = 1'($urandom); uop[s].pdst = phys_reg_t'($urandom_range(0,63));
                uop[s].under_unresolved_branch = 1'($urandom);
                uop[s].decoded.uses_rs1 = 1'($urandom); uop[s].decoded.uses_rs2 = 1'($urandom);
                uop[s].psrc1 = phys_reg_t'($urandom_range(0,10)); uop[s].psrc2 = phys_reg_t'($urandom_range(0,10));
            end
            uop[15].rob_tag = rob_tag_t'(ROB_TAG_W'(c+16)); check();
        end
        $display("PASS: wakeup/select, %0d directed and oracle-checked cases", checks); $finish;
    end
    initial begin #10000; $fatal(1, "wakeup timeout"); end
endmodule
