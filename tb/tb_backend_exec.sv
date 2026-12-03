`timescale 1ns/1ps
// Tests the implemented execution half through its public ports. Picks model
// the scheduler contract: unique live ROB slots, one unresolved branch,
// head-only memory/CSR issue, and ALU2 reserved for writing jumps.
module tb_backend_exec;
    import rv32_ooo_pkg::*;
    import backend_pkg::*;
    import accelerator_pkg::*;
    bit clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic pick_v[NUM_LANES], pick_u[NUM_LANES];
    renamed_uop_t pick[NUM_LANES], early_uop[3];
    logic [PHYS_REG_COUNT-1:0] alloc, ready_bits, dispatch_ready;
    logic mem_ready, csr_ready, squash, clear_spec, resolve, mispredict, retire_valid;
    logic [2:0] early_valid, early_fire;
    logic [3:0] wb_valid;
    phys_reg_t wb_dst[4];
    rob_tag_t head, retire_tag, resolved_tag;
    logic [31:0] resolved_pc;
    logic cv0, cv1;
    execution_result_t c0, c1;
    backend_memory_if mem();
    csr_accelerator_if accel();
    bit pending[64];
    execution_result_t expected[64];
    int completions = 0, resolutions = 0, max_arrivals = 0, max_buffered = 0;
    backend_exec dut(.clk_i(clk), .rst_ni(rst_n), .pick_v_i(pick_v), .pick_u_i(pick_u), .pick_uop_i(pick),
        .alloc_mask_i(alloc), .ready_bits_o(ready_bits), .dispatch_ready_bits_o(dispatch_ready),
        .mem_ready_o(mem_ready), .csr_ready_o(csr_ready), .early_r_valid_o(early_valid),
        .early_r_to_e_fire_o(early_fire), .early_r_uop_o(early_uop), .prf_wb_valid_o(wb_valid),
        .prf_wb_pdst_o(wb_dst), .squash_o(squash), .clear_spec_o(clear_spec),
        .rob_head_tag_i(head), .retire_valid_i(retire_valid), .retire_tag_i(retire_tag),
        .branch_resolve_valid_o(resolve), .branch_mispredict_o(mispredict),
        .branch_result_tag_o(resolved_tag), .branch_result_pc_o(resolved_pc),
        .completion_valid_0_o(cv0), .completion_0_o(c0), .completion_valid_1_o(cv1), .completion_1_o(c1),
        .mem(mem), .accel(accel));
    task automatic expect_result(input renamed_uop_t u, input logic [31:0] value);
        int tag;
        tag = int'(u.rob_tag);
        assert(!pending[tag]) else $fatal(1, "test reused outstanding tag %0d", tag);
        pending[tag] = 1;
        expected[tag] = '0; expected[tag].rob_tag = u.rob_tag;
        expected[tag].writeback_valid = u.has_destination && u.pdst != 0;
        expected[tag].writeback_pdst = u.pdst;
        expected[tag].value = expected[tag].writeback_valid ? value : 0;
    endtask
    task automatic accept_completion(input execution_result_t packet);
        int tag;
        tag = int'(packet.rob_tag);
        assert(pending[tag]) else $fatal(1, "unexpected/duplicate/wrong-path completion tag=%0d", tag);
        assert(packet === expected[tag]) else $fatal(1, "completion packet/value mismatch tag=%0d got=%h expected=%h", tag, packet, expected[tag]);
        pending[tag] = 0; completions++;
    endtask
    // Sample transfers BEFORE the active clock edge drains buffer entries.
    always @(posedge clk) if (rst_n) begin
        int occupied;
        if (cv0) accept_completion(c0);
        if (cv1) accept_completion(c1);
        assert(!cv1 || cv0) else $fatal(1, "completion output has a hole");
        if (cv1) assert(rob_tag_distance(c0.rob_tag,head) < rob_tag_distance(c1.rob_tag,head))
            else $fatal(1, "completion pair not oldest-first");
        if (resolve) resolutions++;
        assert(mem.rob_head_tag == head) else $fatal(1, "head tag not routed to LSU");
        if ($countones(dut.rb_valid) > max_arrivals) max_arrivals = $countones(dut.rb_valid);
        occupied = 0;
        foreach(dut.rb_entries[s]) if (dut.rb_entries[s].valid) occupied++;
        if (occupied > max_buffered) max_buffered = occupied;
    end
    function automatic renamed_uop_t alu(input int tag, dest, value, input bit spec = 0);
        renamed_uop_t u;
        u = '0; u.rob_tag = rob_tag_t'(ROB_TAG_W'(tag)); u.pdst = phys_reg_t'(dest);
        u.has_destination = dest != 0; u.under_unresolved_branch = spec;
        u.decoded.uop_class = UOP_ALU; u.decoded.alu_op = ALU_ADD;
        u.decoded.operand_a_sel = OPA_ZERO; u.decoded.operand_b_sel = OPB_IMM;
        u.decoded.immediate = 32'(value);
        return u;
    endfunction
    function automatic renamed_uop_t branch(input int tag, input bit correct);
        renamed_uop_t u;
        u = alu(tag,0,0); u.decoded.uop_class = UOP_BRANCH; u.decoded.branch_op = BR_BEQ;
        u.decoded.pc = 32'h100; u.decoded.immediate = 16;
        u.decoded.predicted_next_pc = correct ? 32'h110 : 32'h104;
        return u;
    endfunction
    task automatic idle;
        foreach(pick_v[p]) begin pick_v[p] = 0; pick_u[p] = 0; end
    endtask
    task automatic step;
        @(posedge clk); #1; @(negedge clk);
    endtask
    task automatic launch(input int lane, input renamed_uop_t u, input logic [31:0] value, input bit survives = 1);
        pick_v[lane] = 1; pick_u[lane] = u.under_unresolved_branch; pick[lane] = u;
        if (survives) expect_result(u, value);
    endtask
    task automatic drain;
        idle(); repeat(15) step();
        foreach(pending[t]) assert(!pending[t]) else $fatal(1, "lost completion tag=%0d", t);
        assert(!cv0 && !cv1) else $fatal(1, "completion did not drain");
    endtask
    initial begin
        idle(); foreach(pick[p]) pick[p] = '0;
        foreach(pending[t]) pending[t] = 0;
        alloc = 0; head = '0; retire_valid = 0; retire_tag = '0;
        mem.issue_ready = 0; mem.busy = 0; mem.result_valid = 0; mem.result = '0;
        accel.done = 0; accel.error = 0;
        step(); rst_n = 1; step();
        assert(mem_ready && csr_ready && ready_bits == '1) else $fatal(1, "backend reset");

        // Five simultaneous arrivals (3 ALUs + branch + load) must become
        // exactly five completions over three two-wide draining cycles.
        pick[4] = alu(0,1,0); pick[4].decoded.uop_class = UOP_LOAD;
        launch(4,pick[4],32'h12345678); step(); idle();
        assert(!mem_ready && !csr_ready) else $fatal(1, "memory R-stage reservation");
        step(); assert(!mem_ready && !csr_ready) else $fatal(1, "memory E-stage reservation");
        step();
        repeat(4) begin
            assert(mem.issue_valid && !mem_ready && mem.issue_uop === pick[4] && mem.source_1 == 0 && mem.source_2 == 0)
                else $fatal(1, "LSU stalled request stability");
            step();
        end
        mem.issue_ready = 1; step(); mem.issue_ready = 0;
        for (int lane = 0; lane < 3; lane++) launch(lane,alu(lane+1,lane+2,101+lane),32'(101+lane));
        launch(3,branch(4,1),0); step(); idle();
        assert(early_valid == 3'b111 && early_fire == 3'b111) else $fatal(1, "early wakeup R routing");
        foreach(early_uop[p]) assert(early_uop[p].rob_tag == rob_tag_t'(ROB_TAG_W'(p+1)))
            else $fatal(1, "early wakeup tag routing");
        step(); step();
        mem.result = expected[0]; mem.result_valid = 1; #1;
        assert(mem.result_ready && $countones(dut.rb_valid) == 5 && resolve && !mispredict)
            else $fatal(1, "five-arrival setup");
        step(); mem.result_valid = 0; drain();
        assert(completions == 5 && resolutions == 1) else $fatal(1, "burst loss or repeated branch resolution");

        // An older unresolved branch can delay all 15 younger ALU completions.
        // Correct prediction releases the full 16-entry buffer (branch included);
        // misprediction must discard ALL younger entries before frontend sees them.
        for (int wrong = 0; wrong < 2; wrong++) begin
            int before_count, before_resolve, base;
            before_count = completions; before_resolve = resolutions;
            base = wrong == 0 ? 60 : 20; head = rob_tag_t'(ROB_TAG_W'(base));
            alloc[30:16] = '1; step(); alloc = 0;
            for (int batch = 0; batch < 5; batch++) begin
                for (int lane = 0; lane < 3; lane++) begin
                    int age;
                    age = batch*3+lane+1;
                    launch(lane,alu(base+age,15+age,1000+age,1),32'(1000+age),wrong == 0);
                end
                step();
            end
            idle(); repeat(5) step();
            assert(completions == before_count && !cv0 && ready_bits[30:16] == '1)
                else $fatal(1, "speculative completion escaped / shadow data not ready");
            launch(3,branch(base,wrong == 0),0); step(); idle(); step(); step();
            assert(resolve && resolved_tag == head && resolved_pc == 32'h110 &&
                squash == (wrong != 0) && clear_spec == (wrong == 0)) else $fatal(1, "branch recovery outputs");
            step(); drain();
            assert(completions-before_count == (wrong == 0 ? 16 : 1) && resolutions == before_resolve+1)
                else $fatal(1, "buffer recovery count / repeated resolution");
            assert(ready_bits[30:16] == (wrong == 0 ? 15'h7fff : 15'b0))
                else $fatal(1, "PRF recovery readiness");
        end

        // Memory operands use the shared PRF/bypass; stores complete without a
        // destination. Head remains on the store until its result is returned.
        head = rob_tag_t'(6'd40);
        pick[4] = alu(40,0,0); pick[4].decoded.uop_class = UOP_STORE;
        pick[4].psrc1 = 2; pick[4].psrc2 = 3;
        launch(4,pick[4],0); step(); idle(); step(); step();
        assert(mem.issue_valid && mem.source_1 == 101 && mem.source_2 == 102 && mem.issue_uop === pick[4])
            else $fatal(1, "store operands/metadata routing");
        mem.issue_ready = 1; step(); mem.issue_ready = 0;
        mem.result = expected[40]; mem.result_valid = 1; step(); mem.result_valid = 0; drain();

        // CSR completion returns the old value before retirement; its write
        // takes effect only for the matching full tag, including generation.
        head = rob_tag_t'(6'd41); pick[4] = alu(41,32,0);
        pick[4].decoded.uop_class = UOP_CSR; pick[4].decoded.csr_cmd = CSR_RW;
        pick[4].decoded.csr_address = CSR_ACC_LENGTH;
        pick[4].decoded.csr_uses_immediate = 1; pick[4].decoded.csr_immediate = 31;
        launch(4,pick[4],0); step(); idle(); drain();
        assert(!csr_ready && accel.length == 0) else $fatal(1, "CSR committed before retirement");
        retire_valid = 1; retire_tag = rob_tag_t'(6'd25); step();
        assert(!csr_ready && accel.length == 0) else $fatal(1, "CSR retired wrong generation");
        retire_tag = head; step(); retire_valid = 0;
        assert(csr_ready && accel.length == 31) else $fatal(1, "CSR commit routing");
        head = rob_tag_t'(6'd42); pick[4].rob_tag = head; pick[4].pdst = 33;
        pick[4].decoded.csr_cmd = CSR_RS; pick[4].decoded.csr_immediate = 0;
        launch(4,pick[4],31); step(); idle(); drain();

        // ACTIVATE retirement can precede LSU drain. The pending launch must
        // survive a one-cycle retire pulse and occur once busy drops.
        head = rob_tag_t'(6'd43); pick[4].rob_tag = head; pick[4].pdst = 34;
        pick[4].decoded.csr_address = CSR_ACC_ACTIVATE; pick[4].decoded.csr_cmd = CSR_RW;
        pick[4].decoded.csr_immediate = 1; mem.busy = 1;
        launch(4,pick[4],0); step(); idle(); drain();
        retire_valid = 1; retire_tag = head; step(); retire_valid = 0; repeat(3) step();
        assert(!accel.activate && !csr_ready) else $fatal(1, "ACTIVATE did not wait for LSU");
        mem.busy = 0; step(); assert(accel.activate && csr_ready) else $fatal(1, "ACTIVATE lost pending retirement");
        accel.done = 1; accel.error = 1; step(); accel.done = 0;
        assert(!accel.activate) else $fatal(1, "accelerator completion not routed");
        head = rob_tag_t'(6'd44); pick[4].rob_tag = head; pick[4].pdst = 35;
        pick[4].decoded.csr_cmd = CSR_RS; pick[4].decoded.csr_immediate = 0;
        launch(4,pick[4],2); step(); idle(); drain();

        // Reset cancels in-flight execution and a stalled outgoing LSU request.
        head = rob_tag_t'(6'd48); pick[4] = alu(48,36,0); pick[4].decoded.uop_class = UOP_LOAD;
        launch(4,pick[4],0,0); step(); idle(); step(); step();
        launch(0,alu(49,37,99),99,0); step(); idle(); rst_n = 0; step(); rst_n = 1;
        drain();
        assert(!mem.issue_valid && mem_ready && csr_ready && !resolve && ready_bits == '1)
            else $fatal(1, "reset left execution/LSU/CSR state");
        assert(max_arrivals == 5 && max_buffered == 16) else $fatal(1, "required capacity scenarios not reached");
        $display("PASS: backend_exec, %0d exact-once completions, %0d resolutions, peak 5 arrivals / 16 buffered", completions, resolutions);
        $finish;
    end
    initial begin #20000; $fatal(1, "backend_exec timeout"); end
endmodule
