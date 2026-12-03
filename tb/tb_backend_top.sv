`timescale 1ns/1ps
// Simple directed backend_top testbench, in the style of tb_backend_exec_directed.
// All tests are in one initial block. Drive inputs at negedge; observe at posedge.
// Compile with --timing --assert --trace.
module tb_backend_top;
    import rv32_ooo_pkg::*;
    import accelerator_pkg::*;
    import backend_pkg::*;

    logic clk_i = 0, rst_ni = 0;
    always #5 clk_i = ~clk_i;
    frontend_backend_if front(.clk_i(clk_i), .rst_ni(rst_ni));
    backend_memory_if mem();
    csr_accelerator_if accel();
    backend_top dut(.front(front), .mem(mem), .accel(accel));

    localparam int TAGS = 1 << $bits(rob_tag_t);
    localparam int TIMEOUT = 100;
    int done_count[TAGS];
    logic [XLEN-1:0] done_value[TAGS];
    bit done_wb[TAGS];
    int accepted_count, branch_count, lsu_count, response_count;
    rob_tag_t last_branch_tag;
    logic last_wrong;
    logic [XLEN-1:0] last_pc;
    renamed_uop_t last_load;
    logic [XLEN-1:0] last_base;
    string wave_path;

    function automatic int key(rob_tag_t tag);
        return int'($unsigned(rob_tag_flat_t'(tag)));
    endfunction

    // ---------- Helpers to build instructions ----------
    // ALU: pdst = (use_rs1 ? psrc1 : 0) + imm
    function automatic renamed_uop_t mk_alu(
        input int              tag,
        input phys_reg_t       pdst,
        input phys_reg_t       psrc1,
        input logic            use_rs1,
        input logic [XLEN-1:0] imm
    );
        renamed_uop_t u;
        u = '0;
        u.decoded.uop_class     = UOP_ALU;
        u.decoded.alu_op        = ALU_ADD;
        u.decoded.operand_a_sel = use_rs1 ? OPA_RS1 : OPA_ZERO;
        u.decoded.operand_b_sel = OPB_IMM;
        u.decoded.immediate     = imm;
        u.decoded.uses_rs1      = use_rs1;
        u.decoded.writes_rd     = (pdst != '0);
        u.decoded.rd = arch_reg_t'(pdst != 0);
        u.decoded.rs1 = arch_reg_t'(use_rs1 && psrc1 != 0); 
        u.rob_tag = rob_tag_t'(tag);
        u.psrc1                 = use_rs1 ? psrc1 : '0;
        u.pdst                  = pdst;
        u.has_destination       = (pdst != '0);
        return u;
    endfunction

    // Branch/jump: target = pc + imm, compared against the predicted next PC
    function automatic renamed_uop_t mk_branch(
        input int              tag,
        input branch_op_e      op,
        input logic [XLEN-1:0] pc,
        input logic [XLEN-1:0] imm,
        input logic [XLEN-1:0] predicted,
        input phys_reg_t       pdst      // 0 if no destination
    );
        renamed_uop_t u;
        u = '0;
        u.decoded.uop_class         = (op == BR_JAL || op == BR_JALR) ? UOP_JUMP : UOP_BRANCH;
        u.decoded.branch_op         = op;
        u.decoded.uses_rs1          = (op != BR_JAL);
        u.decoded.uses_rs2          = (op != BR_JAL && op != BR_JALR);
        u.decoded.pc                = pc;
        u.decoded.immediate         = imm;
        u.decoded.predicted_next_pc = predicted;
        u.decoded.writes_rd         = (pdst != '0);
        u.decoded.rd = arch_reg_t'(pdst != 0);
        u.rob_tag = rob_tag_t'(tag);
        u.pdst                      = pdst;
        u.has_destination           = (pdst != '0);
        return u;
    endfunction

    // Load/store: source 1 = base register, source 2 = store data
    function automatic renamed_uop_t mk_mem(
        input int         tag,
        input logic       is_store,
        input phys_reg_t  pdst,
        input phys_reg_t  psrc1,
        input phys_reg_t  psrc2,
        input logic [XLEN-1:0] offset = 0
    );
        renamed_uop_t u;
        u = '0;
        u.decoded.uop_class = is_store ? UOP_STORE : UOP_LOAD;
        u.decoded.mem_cmd   = is_store ? MEM_STORE : MEM_LOAD;
        u.decoded.mem_size  = MEM_WORD;
        u.decoded.immediate = offset;
        u.decoded.rs1 = arch_reg_t'(psrc1 != 0);
        u.decoded.rs2 = arch_reg_t'(is_store && psrc2 != 0);
        u.decoded.rd = arch_reg_t'(!is_store && pdst != 0);
        u.decoded.uses_rs1  = 1'b1;
        u.decoded.uses_rs2  = is_store;
        u.decoded.writes_rd = !is_store && pdst != 0;
        u.rob_tag = rob_tag_t'(tag);
        u.psrc1             = psrc1;
        u.psrc2             = is_store ? psrc2 : '0;
        u.pdst              = is_store ? '0 : pdst;
        u.has_destination   = !is_store && pdst != 0;
        return u;
    endfunction

    function automatic renamed_uop_t mk_add(int tag, phys_reg_t dst, s1, s2);
        renamed_uop_t u = mk_alu(tag, dst, s1, 1, 0);
        u.psrc2 = s2;
        u.decoded.uses_rs2 = 1;
        u.decoded.rs2 = arch_reg_t'(s2 != 0);
        u.decoded.operand_b_sel = OPB_RS2;
        return u;
    endfunction

    // BNE src,P0; caller supplies a nonzero src for a taken branch.
    function automatic renamed_uop_t mk_bne(int tag, phys_reg_t src, bit wrong);
        renamed_uop_t u = mk_branch(tag, BR_BNE, 'h100, 'h40,
                                   wrong ? 'h104 : 'h140, 0);
        u.psrc1 = src;
        u.decoded.uses_rs1 = 1;
        u.decoded.uses_rs2 = 1;
        u.decoded.rs1 = arch_reg_t'(src != 0);
        return u;
    endfunction

    function automatic renamed_uop_t spec(renamed_uop_t u);
        u.under_unresolved_branch = 1;
        return u;
    endfunction

    // ---------- Monitor ----------
    task automatic record_done(execution_result_t r);
        int tag = key(r.rob_tag);
        done_count[tag]++;
        done_value[tag] = r.value;
        done_wb[tag] = r.writeback_valid;
        assert (done_count[tag] == 1)
            else $fatal(1, "Duplicate completion: tag %0d", tag);
    endtask

    always @(posedge clk_i) if (rst_ni) begin
        accepted_count = int'(front.dispatch_accept_count);
        if (front.completion_valid_0) record_done(front.completion_0);
        if (front.completion_valid_1) record_done(front.completion_1);
        if (front.branch_resolve_valid) begin
            branch_count++;
            last_branch_tag = front.branch_result_tag;
            last_wrong = front.branch_mispredict;
            last_pc = front.branch_result_pc;
        end
        if (mem.issue_valid) begin
            assert (mem.issue_uop.rob_tag == front.rob_head_tag &&
                    !mem.issue_uop.under_unresolved_branch)
                else $fatal(1, "Illegal LSU request (not head or speculative)");
            if (mem.issue_ready) begin
                lsu_count++;
                last_load = mem.issue_uop;
                last_base = mem.source_1;
            end
        end
        if (mem.result_valid && mem.result_ready) response_count++;
    end

    // ---------- Small input-driving helpers ----------
    task automatic tick(int n=1);
        repeat(n) @(negedge clk_i);
    endtask

    task automatic reset_dut(int head=0);
        tick(); rst_ni=0;
        front.dispatch_count=0; front.dispatch_bundle='0;
        front.rob_head_tag=rob_tag_t'(head);
        front.retire_valid=0; front.retire_tag='0;
        mem.issue_ready=1; mem.busy=0;
        mem.result_valid=0; mem.result='0;
        accel.done=0; accel.error=0;
        accepted_count=0; branch_count=0; lsu_count=0; response_count=0;
        last_branch_tag='0; last_wrong=0; last_pc=0;
        last_load='0; last_base=0;
        foreach (done_count[t]) begin
            done_count[t]=0; done_value[t]=0; done_wb[t]=0;
        end
        tick(2); rst_ni=1; tick();
    endtask

    // Offer for one cycle. These small tests expect all offered uops accepted.
    task automatic dispatch(renamed_uop_t a, renamed_uop_t b='0);
        int count = (b == '0) ? 1 : 2;
        front.dispatch_count=lane_count_t'(count);
        front.dispatch_bundle.lane0=a;
        front.dispatch_bundle.lane1=b;
        tick();
        front.dispatch_count=0; front.dispatch_bundle='0;
        assert (accepted_count == count)
            else $fatal(1, "Dispatch accepted %0d of %0d", accepted_count, count);
    endtask

    task automatic wait_done(int tag, bit check_value, logic [XLEN-1:0] value);
        for (int n=0; n<TIMEOUT && done_count[tag]==0; n++) tick();
        assert (done_count[tag]==1) else $fatal(1, "Missing completion tag %0d",tag);
        if (check_value)
            assert (done_wb[tag] && done_value[tag]===value)
                else $fatal(1, "Tag %0d: got %h expected %h",tag,done_value[tag],value);
    endtask

    task automatic retire(int tag);
        assert (front.rob_head_tag==rob_tag_t'(tag) && done_count[tag]==1)
            else $fatal(1, "Cannot retire tag %0d",tag);
        front.retire_valid=1; front.retire_tag=rob_tag_t'(tag);
        tick(); front.retire_valid=0;
        front.rob_head_tag=rob_tag_t'((tag+1)%TAGS);
    endtask

    // Wait for a request handshake, not merely issue_valid.
    task automatic wait_lsu(int tag);
        for (int n=0; n<TIMEOUT && lsu_count==response_count; n++) tick();
        assert (lsu_count==response_count+1 && last_load.rob_tag==rob_tag_t'(tag))
            else $fatal(1, "Missing/wrong LSU request tag %0d",tag);
    endtask

    // Play the LSU. Hold result_valid until the result is accepted.
    task automatic reply_lsu(int tag, phys_reg_t dst, logic [XLEN-1:0] value);
        int before_count = response_count;
        wait_lsu(tag);
        mem.result='0;
        mem.result.rob_tag=rob_tag_t'(tag);
        mem.result.writeback_valid=(dst!=0);
        mem.result.writeback_pdst=dst;
        mem.result.value=value;
        mem.result_valid=1;
        for (int n=0; n<TIMEOUT && response_count==before_count; n++) tick();
        assert (response_count==before_count+1) else $fatal(1, "LSU response timeout");
        mem.result_valid=0; mem.result='0;
    endtask

    // ---------- TESTS ----------
    initial begin
        if (!$value$plusargs("WAVE=%s",wave_path)) wave_path="backend_top.vcd";
        $dumpfile(wave_path);
        $dumpvars(0,tb_backend_top);

        // Test 1: Single and dual dispatch.
        reset_dut();
        $display("TEST 1: basic dispatch @ %0t",$time);
        dispatch(mk_alu(0,40,0,0,42));
        dispatch(mk_alu(1,41,0,0,10), mk_alu(2,42,0,0,20));
        wait_done(0,1,42); 
        wait_done(1,1,10); 
        wait_done(2,1,20);
        $display("PASS: basic dispatch");

        // Test 2: Same-bundle RAW and two-source dependency.
        reset_dut();
        $display("TEST 2: RAW @ %0t",$time);
        dispatch(mk_alu(0,40,0,0,10), mk_alu(1,41,40,1,5));
        dispatch(mk_add(2,42,40,41));
        wait_done(0,1,10); 
        wait_done(1,1,15); 
        wait_done(2,1,25);
        $display("PASS: RAW");

        // Test 3: Younger independent ALU bypasses a blocked consumer.
        reset_dut();
        $display("TEST 3: out of order @ %0t",$time);
        dispatch(mk_mem(0,0,40,0,0), mk_alu(1,41,40,1,5));
        dispatch(mk_alu(2,42,0,0,77));
        wait_lsu(0);
        wait_done(2,1,77);
        assert (done_count[0]==0 && done_count[1]==0)
            else $fatal(1,"Load/consumer completed before memory returned");
        reply_lsu(0,40,100);
        wait_done(0,1,100); 
        wait_done(1,1,105);
        $display("PASS: out of order");

        // Test 4: Six consumers wake up together. Inspect three-wide issue in VCD.
        reset_dut();
        $display("TEST 4: wakeup burst @ %0t",$time);
        dispatch(mk_mem(0,0,40,0,0));
        wait_lsu(0);
        dispatch(mk_alu(1,41,40,1,1), mk_alu(2,42,40,1,2));
        dispatch(mk_alu(3,43,40,1,3), mk_alu(4,44,40,1,4));
        dispatch(mk_alu(5,45,40,1,5), mk_alu(6,46,40,1,6));
        tick(6);
        for (int t=1;t<=6;t++)
            assert (done_count[t]==0) else $fatal(1,"Premature consumer completion");
        reply_lsu(0,40,200);
        wait_done(0,1,200);
        wait_done(1,1,201); 
        wait_done(2,1,202); 
        wait_done(3,1,203);
        wait_done(4,1,204); 
        wait_done(5,1,205); 
        wait_done(6,1,206);
        $display("PASS: wakeup burst");

        // Test 5: ROB-head gating and LSU backpressure.
        reset_dut();
        $display("TEST 5: memory gating @ %0t",$time);
        mem.issue_ready=0;
        dispatch(mk_alu(0,40,0,0,128), mk_mem(1,0,41,40,0,8));
        wait_done(0,1,128);
        tick(5);
        assert (!mem.issue_valid && lsu_count==0) else $fatal(1,"Load issued before head");
        retire(0);
        for (int n=0;n<TIMEOUT && !mem.issue_valid;n++) tick();
        repeat (4) begin
            assert (mem.issue_valid && mem.issue_uop.rob_tag==rob_tag_t'(1) &&
                    mem.source_1==128 && mem.issue_uop.decoded.immediate==8)
                else $fatal(1,"Load request lost/changed while stalled");
            tick();
        end
        mem.issue_ready=1;
        wait_lsu(1);
        reply_lsu(1,41,77); wait_done(1,1,77);
        assert (lsu_count==1) else $fatal(1,"Duplicate LSU request");
        $display("PASS: memory gating/backpressure");

        // Test 6: Correct prediction releases speculative instructions.
        reset_dut();
        $display("TEST 6: correct branch @ %0t",$time);
        dispatch(mk_mem(0,0,40,0,0), mk_bne(1,40,0));
        dispatch(spec(mk_alu(2,41,0,0,9)), spec(mk_alu(3,42,41,1,3)));
        dispatch(spec(mk_alu(4,43,40,1,5)));
        wait_lsu(0); tick(10);
        assert (branch_count==0 && done_count[2]==0 && done_count[3]==0 && done_count[4]==0)
            else $fatal(1,"Premature speculative completion/resolution");
        reply_lsu(0,40,100);
        wait_done(0,1,100); 
        wait_done(1,0,0);
        wait_done(2,1,9); 
        wait_done(3,1,12); 
        wait_done(4,1,105);
        assert (branch_count==1 && last_branch_tag==rob_tag_t'(1) &&
                !last_wrong && last_pc==32'h140) else $fatal(1,"Wrong branch result");
        $display("PASS: correct branch");

        // Test 7: Wrong prediction kills both ready and blocked younger uops.
        reset_dut();
        $display("TEST 7: wrong branch @ %0t",$time);
        dispatch(mk_mem(0,0,40,0,0), mk_bne(1,40,1));
        dispatch(spec(mk_alu(2,41,0,0,99)), spec(mk_alu(3,42,40,1,5)));
        dispatch(spec(mk_mem(4,1,0,40,0,12)));
        wait_lsu(0); tick(10);
        assert (branch_count==0 && done_count[2]==0 && done_count[3]==0 && done_count[4]==0)
            else $fatal(1,"Premature speculative completion/resolution");
        reply_lsu(0,40,100);
        wait_done(0,1,100); 
        wait_done(1,0,0);
        assert (branch_count==1 && last_branch_tag==rob_tag_t'(1) &&
                last_wrong && last_pc==32'h140) else $fatal(1,"Wrong branch redirect");
        retire(0); retire(1); tick(12);
        assert (done_count[2]==0 && done_count[3]==0 && done_count[4]==0 && lsu_count==1)
            else $fatal(1,"Wrong-path instruction survived");
        // Reuse the squashed tags and physical destinations on the correct path.
        dispatch(mk_alu(2,41,0,0,50), mk_alu(3,42,41,1,5));
        dispatch(mk_alu(4,43,42,1,1));
        wait_done(2,1,50); 
        wait_done(3,1,55); 
        wait_done(4,1,56);
        retire(2); 
        retire(3); 
        retire(4); 
        tick(5);
        assert (lsu_count==1) else $fatal(1,"Squashed store reached LSU");
        $display("PASS: wrong branch");

        // Test 8: Physical register reallocation must clear its old ready bit.
        reset_dut();
        $display("TEST 8: register reuse @ %0t",$time);
        dispatch(mk_alu(0,40,0,0,99)); wait_done(0,1,99); retire(0);
        // Mock frontend has released P40 before allocating it again.
        dispatch(mk_mem(1,0,40,0,0), mk_alu(2,41,40,1,5));
        wait_lsu(1); tick(10);
        assert (done_count[2]==0) else $fatal(1,"Consumer used old P40");
        reply_lsu(1,40,100); wait_done(1,1,100); wait_done(2,1,105);
        $display("PASS: register reuse");

        // Test 9: Packed ROB tags wrap through zero (assumes existing tag encoding).
        reset_dut(TAGS-2);
        $display("TEST 9: ROB wrap @ %0t",$time);
        dispatch(mk_alu(TAGS-2,40,0,0,9), mk_alu(TAGS-1,41,40,1,1));
        dispatch(mk_alu(0,42,41,1,1), mk_alu(1,43,42,1,1));
        wait_done(TAGS-2,1,9); wait_done(TAGS-1,1,10);
        wait_done(0,1,11); wait_done(1,1,12);
        retire(TAGS-2); retire(TAGS-1); retire(0); retire(1);
        tick(8);
        $display("PASS: ROB wrap");

        $display("ALL PASS: backend_top tests");
        $finish;
    end

    initial begin
        #1000000;
        $fatal(1,"Global simulation timeout");
    end
endmodule
