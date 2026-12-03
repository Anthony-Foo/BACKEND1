`timescale 1ns/1ps
// Directed tests for backend_exec, one feature at a time. Picks are driven
// directly (no scheduler), and the memory team's LSU and the accelerator are
// played by the testbench.
// Covers ALU results and forwarding, PRF ready bits, branch recovery,
// JAL writeback, loads/stores through backend_memory_if, and CSRs through
// csr_accelerator_if.

module tb_backend_exec_directed;
    import rv32_ooo_pkg::*;
    import accelerator_pkg::*;
    import backend_pkg::*;

    // Clock: 10 ns period
    logic clk_i = 1'b0;
    always #5 clk_i = ~clk_i;

    // DUT signals
    logic                       rst_ni;
    logic                       pick_v_i   [NUM_LANES];
    logic                       pick_u_i   [NUM_LANES];
    renamed_uop_t               pick_uop_i [NUM_LANES];
    logic [PHYS_REG_COUNT-1:0]  alloc_mask_i;
    logic [PHYS_REG_COUNT-1:0]  ready_bits_o, dispatch_ready_bits_o;
    logic                       mem_ready_o, csr_ready_o;
    logic [2:0]                 early_r_valid_o, early_r_to_e_fire_o;
    renamed_uop_t               early_r_uop_o [3];
    logic [PRF_WRITE_PORTS-1:0] prf_wb_valid_o;
    phys_reg_t                  prf_wb_pdst_o [PRF_WRITE_PORTS];
    logic                       squash_o, clear_spec_o;
    rob_tag_t                   rob_head_tag_i;
    logic                       retire_valid_i;
    rob_tag_t                   retire_tag_i;
    logic                       branch_resolve_valid_o, branch_mispredict_o;
    rob_tag_t                   branch_result_tag_o;
    logic [XLEN-1:0]            branch_result_pc_o;
    logic                       completion_valid_0_o, completion_valid_1_o;
    execution_result_t          completion_0_o, completion_1_o;

    // Memory team and accelerator interfaces (testbench drives the other side)
    backend_memory_if  mem ();
    csr_accelerator_if accel ();

    backend_exec dut (
        .clk_i                  (clk_i),
        .rst_ni                 (rst_ni),
        .pick_v_i               (pick_v_i),
        .pick_u_i               (pick_u_i),
        .pick_uop_i             (pick_uop_i),
        .alloc_mask_i           (alloc_mask_i),
        .ready_bits_o           (ready_bits_o),
        .dispatch_ready_bits_o  (dispatch_ready_bits_o),
        .mem_ready_o            (mem_ready_o),
        .csr_ready_o            (csr_ready_o),
        .early_r_valid_o        (early_r_valid_o),
        .early_r_to_e_fire_o    (early_r_to_e_fire_o),
        .early_r_uop_o          (early_r_uop_o),
        .prf_wb_valid_o         (prf_wb_valid_o),
        .prf_wb_pdst_o          (prf_wb_pdst_o),
        .squash_o               (squash_o),
        .clear_spec_o           (clear_spec_o),
        .rob_head_tag_i         (rob_head_tag_i),
        .retire_valid_i         (retire_valid_i),
        .retire_tag_i           (retire_tag_i),
        .branch_resolve_valid_o (branch_resolve_valid_o),
        .branch_mispredict_o    (branch_mispredict_o),
        .branch_result_tag_o    (branch_result_tag_o),
        .branch_result_pc_o     (branch_result_pc_o),
        .completion_valid_0_o   (completion_valid_0_o),
        .completion_0_o         (completion_0_o),
        .completion_valid_1_o   (completion_valid_1_o),
        .completion_1_o         (completion_1_o),
        .mem                    (mem.backend),
        .accel                  (accel.csr)
    );

    // Waveform dump (build/exec_directed/backend_exec_directed.vcd)
    initial begin
        $dumpfile("build/exec_directed/backend_exec_directed.vcd");
        $dumpvars(0, tb_backend_exec_directed);
    end

    // ---------- Monitor: record what the DUT reports each cycle ----------
    // Completions by ROB index (value and writeback flag of the last one seen)
    int              done_count [ROB_ENTRY_COUNT];
    logic [XLEN-1:0] done_value [ROB_ENTRY_COUNT];
    logic            done_wb    [ROB_ENTRY_COUNT];

    // Branch resolutions (last one seen)
    int              resolve_count;
    logic            last_mispredict;
    logic [3:0]      last_resolve_tag;
    logic [XLEN-1:0] last_resolve_pc;
    int              squash_count, clear_count;

    always @(posedge clk_i) begin
        if (rst_ni) begin
            if (completion_valid_0_o) begin
                done_count[completion_0_o.rob_tag.index]++;
                done_value[completion_0_o.rob_tag.index] = completion_0_o.value;
                done_wb[completion_0_o.rob_tag.index]    = completion_0_o.writeback_valid;
            end
            if (completion_valid_1_o) begin
                done_count[completion_1_o.rob_tag.index]++;
                done_value[completion_1_o.rob_tag.index] = completion_1_o.value;
                done_wb[completion_1_o.rob_tag.index]    = completion_1_o.writeback_valid;
            end
            if (branch_resolve_valid_o) begin
                resolve_count++;
                last_mispredict  = branch_mispredict_o;
                last_resolve_tag = branch_result_tag_o.index;
                last_resolve_pc  = branch_result_pc_o;
            end
            if (squash_o)     squash_count++;
            if (clear_spec_o) clear_count++;
        end
    end

    // ---------- Helpers to build instructions ----------
    // ALU: pdst = (use_rs1 ? psrc1 : 0) + imm
    function automatic renamed_uop_t mk_alu(
        input logic [3:0]      tag,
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
        u.decoded.writes_rd     = 1'b1;
        u.rob_tag.index         = tag;
        u.psrc1                 = use_rs1 ? psrc1 : '0;
        u.pdst                  = pdst;
        u.has_destination       = 1'b1;
        return u;
    endfunction

    // Branch/jump: target = pc + imm, compared against the predicted next PC
    function automatic renamed_uop_t mk_branch(
        input logic [3:0]      tag,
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
        u.decoded.pc                = pc;
        u.decoded.immediate         = imm;
        u.decoded.predicted_next_pc = predicted;
        u.decoded.writes_rd         = (pdst != '0);
        u.rob_tag.index             = tag;
        u.pdst                      = pdst;
        u.has_destination           = (pdst != '0);
        return u;
    endfunction

    // Load/store: source 1 = base register, source 2 = store data
    function automatic renamed_uop_t mk_mem(
        input logic [3:0] tag,
        input logic       is_store,
        input phys_reg_t  pdst,
        input phys_reg_t  psrc1,
        input phys_reg_t  psrc2
    );
        renamed_uop_t u;
        u = '0;
        u.decoded.uop_class = is_store ? UOP_STORE : UOP_LOAD;
        u.decoded.mem_cmd   = is_store ? MEM_STORE : MEM_LOAD;
        u.decoded.mem_size  = MEM_WORD;
        u.decoded.uses_rs1  = 1'b1;
        u.decoded.uses_rs2  = is_store;
        u.decoded.writes_rd = !is_store;
        u.rob_tag.index     = tag;
        u.psrc1             = psrc1;
        u.psrc2             = is_store ? psrc2 : '0;
        u.pdst              = is_store ? '0 : pdst;
        u.has_destination   = !is_store;
        return u;
    endfunction

    // CSR: rs1_num is the register NUMBER (decides if RS/RC write), psrc1 holds its value
    function automatic renamed_uop_t mk_csr(
        input logic [3:0]  tag,
        input csr_cmd_e    cmd,
        input logic [11:0] addr,
        input arch_reg_t   rs1_num,
        input phys_reg_t   psrc1,
        input logic        uses_imm,
        input logic [4:0]  imm,
        input phys_reg_t   pdst
    );
        renamed_uop_t u;
        u = '0;
        u.decoded.uop_class          = UOP_CSR;
        u.decoded.csr_cmd            = cmd;
        u.decoded.csr_address        = addr;
        u.decoded.csr_uses_immediate = uses_imm;
        u.decoded.csr_immediate      = imm;
        u.decoded.rs1                = rs1_num;
        u.decoded.uses_rs1           = !uses_imm;
        u.decoded.writes_rd          = (pdst != '0);
        u.rob_tag.index              = tag;
        u.psrc1                      = uses_imm ? '0 : psrc1;
        u.pdst                       = pdst;
        u.has_destination            = (pdst != '0);
        return u;
    endfunction

    // ---------- Helpers to drive the DUT ----------
    // Clear every pick
    task automatic clear_picks();
        for (int n = 0; n < NUM_LANES; n++) begin
            pick_v_i[n]   = 1'b0;
            pick_u_i[n]   = 1'b0;
            pick_uop_i[n] = '0;
        end
    endtask

    // Put one instruction on a lane (call several times before tick() for a same-cycle pick)
    task automatic set_pick(input int lane, input renamed_uop_t uop, input logic u);
        pick_v_i[lane]   = 1'b1;
        pick_u_i[lane]   = u;
        pick_uop_i[lane] = uop;
        pick_uop_i[lane].under_unresolved_branch = u;
    endtask

    // Advance one cycle, picks and alloc only last that one cycle
    task automatic tick();
        @(negedge clk_i);
        clear_picks();
        alloc_mask_i = '0;
    endtask

    // Wait up to max_cycles for a completion of tag, check its value if asked
    task automatic wait_done(
        input logic [3:0]      tag,
        input logic            check_value,
        input logic [XLEN-1:0] value,
        input string           name
    );
        int n;
        n = 0;
        while (done_count[tag] == 0 && n < 20) begin
            @(negedge clk_i);
            n++;
        end
        assert (done_count[tag] == 1)
            else $fatal(1, "%s: tag %0d completed %0d times (expected 1)", name, tag, done_count[tag]);
        if (check_value)
            assert (done_value[tag] == value)
                else $fatal(1, "%s: tag %0d value %h, expected %h", name, tag, done_value[tag], value);
    endtask

    // Frontend retires one instruction for one cycle
    task automatic retire(input logic [3:0] tag);
        retire_valid_i     = 1'b1;
        retire_tag_i       = '0;
        retire_tag_i.index = tag;
        @(negedge clk_i);
        retire_valid_i = 1'b0;
    endtask

    // Read a PRF register's committed value directly (for checks only)
    function automatic logic [XLEN-1:0] prf_value(input phys_reg_t p);
        return dut.u_prf.entries_q[p].data;
    endfunction

    initial begin
        // ---------- Test 1: reset ----------
        rst_ni           = 1'b0;
        clear_picks();
        alloc_mask_i     = '0;
        rob_head_tag_i   = '0;
        retire_valid_i   = 1'b0;
        retire_tag_i     = '0;
        mem.issue_ready  = 1'b0;
        mem.busy         = 1'b0;
        mem.result_valid = 1'b0;
        mem.result       = '0;
        accel.done       = 1'b0;
        accel.error      = 1'b0;
        resolve_count    = 0;
        squash_count     = 0;
        clear_count      = 0;
        for (int i = 0; i < ROB_ENTRY_COUNT; i++) begin
            done_count[i] = 0;
            done_value[i] = '0;
            done_wb[i]    = 1'b0;
        end
        repeat (2) @(negedge clk_i);
        rst_ni = 1'b1;
        @(negedge clk_i);
        assert (!completion_valid_0_o && !completion_valid_1_o && !branch_resolve_valid_o)
            else $fatal(1, "Reset: nothing should complete or resolve");
        assert (!mem.issue_valid && !accel.activate && accel.length == 0)
            else $fatal(1, "Reset: memory and accelerator outputs should be idle");
        assert (mem_ready_o && csr_ready_o)
            else $fatal(1, "Reset: memory/CSR lane should be ready");
        assert (ready_bits_o == '1)
            else $fatal(1, "Reset: every physical register should start ready");
        $display("PASS: reset");

        // ---------- Test 2: dispatch clears a ready bit ----------
        // p5 is allocated at dispatch, so it isn't ready until something writes it
        alloc_mask_i[5] = 1'b1;
        tick();
        assert (!ready_bits_o[5] && ready_bits_o[6])
            else $fatal(1, "Alloc: p5 should be not ready, p6 untouched");
        $display("PASS: allocation clears the ready bit");

        // ---------- Test 3: single ALU op completes with its value ----------
        // tag 1 on ALU0: p5 = 0 + 42
        set_pick(LANE_ALU0, mk_alu(4'd1, 6'd5, 6'd0, 1'b0, 32'd42), 1'b0);
        tick();
        wait_done(4'd1, 1'b1, 32'd42, "ALU");
        assert (ready_bits_o[5] && prf_value(6'd5) == 32'd42)
            else $fatal(1, "ALU: p5 should be ready and hold 42");
        assert (done_wb[1])
            else $fatal(1, "ALU: completion should report a writeback");
        $display("PASS: ALU op writes the PRF and completes (p5 = 42)");

        // ---------- Test 4: back-to-back dependent ops (forwarding) ----------
        // tag 2 on ALU0: p6 = 0 + 10, tag 3 on ALU1 the next cycle: p7 = p6 + 5.
        // p6 is still in W when tag 3 reaches E, so tag 3 needs the bypass.
        set_pick(LANE_ALU0, mk_alu(4'd2, 6'd6, 6'd0, 1'b0, 32'd10), 1'b0);
        tick();
        set_pick(LANE_ALU1, mk_alu(4'd3, 6'd7, 6'd6, 1'b1, 32'd5), 1'b0);
        tick();
        wait_done(4'd2, 1'b1, 32'd10, "Forward producer");
        wait_done(4'd3, 1'b1, 32'd15, "Forward consumer");
        $display("PASS: dependent op one cycle behind gets the forwarded value (p7 = 15)");

        // ---------- Test 5: three ALUs in the same cycle ----------
        // tags 4, 5, 6 on ALU0/1/2 together. Only 2 can complete per cycle,
        // so the third must wait in the result buffer and still complete.
        set_pick(LANE_ALU0, mk_alu(4'd4, 6'd10, 6'd5, 1'b1, 32'd1), 1'b0);   // 42 + 1
        set_pick(LANE_ALU1, mk_alu(4'd5, 6'd11, 6'd5, 1'b1, 32'd2), 1'b0);   // 42 + 2
        set_pick(LANE_ALU2, mk_alu(4'd6, 6'd12, 6'd5, 1'b1, 32'd3), 1'b0);   // 42 + 3
        tick();
        wait_done(4'd4, 1'b1, 32'd43, "3 ALUs");
        wait_done(4'd5, 1'b1, 32'd44, "3 ALUs");
        wait_done(4'd6, 1'b1, 32'd45, "3 ALUs");
        $display("PASS: three ALUs in one cycle all complete");

        // ---------- Test 6: correct branch prediction ----------
        // tag 7: BEQ p0, p0 (always taken) at PC 0x100 to 0x140, predicted taken.
        // tag 8 is picked one cycle later under the branch (u = 1): it must complete.
        set_pick(LANE_BR, mk_branch(4'd7, BR_BEQ, 32'h100, 32'h40, 32'h140, 6'd0), 1'b0);
        tick();
        set_pick(LANE_ALU0, mk_alu(4'd8, 6'd13, 6'd0, 1'b0, 32'd77), 1'b1);
        tick();
        wait_done(4'd7, 1'b0, '0, "Correct branch");
        wait_done(4'd8, 1'b1, 32'd77, "Speculative op after correct branch");
        assert (resolve_count == 1 && !last_mispredict && last_resolve_tag == 4'd7)
            else $fatal(1, "Correct branch: should resolve once, no mispredict, tag 7");
        assert (clear_count == 1 && squash_count == 0)
            else $fatal(1, "Correct branch: expected one clear_spec and no squash");
        assert (!done_wb[7])
            else $fatal(1, "Correct branch: a BEQ has no destination to write");
        $display("PASS: correct prediction clears speculation and keeps the younger op");

        // ---------- Test 7: mispredicted branch ----------
        // tag 9: BEQ p0, p0 at PC 0x200 to 0x280, but predicted NOT taken (0x204).
        // tag 10 picked one cycle later under the branch (u = 1): it must be squashed,
        // never write p20 and never complete.
        set_pick(LANE_BR, mk_branch(4'd9, BR_BEQ, 32'h200, 32'h80, 32'h204, 6'd0), 1'b0);
        tick();
        set_pick(LANE_ALU0, mk_alu(4'd10, 6'd20, 6'd0, 1'b0, 32'hBAD), 1'b1);
        tick();
        wait_done(4'd9, 1'b0, '0, "Mispredicted branch");
        repeat (10) @(negedge clk_i);
        assert (resolve_count == 2 && last_mispredict && last_resolve_tag == 4'd9)
            else $fatal(1, "Mispredict: should resolve as mispredicted, tag 9");
        assert (last_resolve_pc == 32'h280)
            else $fatal(1, "Mispredict: redirect PC %h, expected 0x280", last_resolve_pc);
        assert (squash_count == 1)
            else $fatal(1, "Mispredict: expected exactly one squash");
        assert (done_count[10] == 0)
            else $fatal(1, "Mispredict: squashed op tag 10 must not complete");
        assert (prf_value(6'd20) == '0 && !dut.u_prf.entries_q[20].spec_valid)
            else $fatal(1, "Mispredict: squashed op must not write p20");
        $display("PASS: misprediction squashes the younger op and redirects to 0x280");

        // ---------- Test 8: JAL writes the return address ----------
        // tag 11: JAL at PC 0x300 to 0x340 (predicted correctly), rd = p21.
        // p21 should get PC + 4 = 0x304, written through the shared port 2.
        set_pick(LANE_BR, mk_branch(4'd11, BR_JAL, 32'h300, 32'h40, 32'h340, 6'd21), 1'b0);
        tick();
        wait_done(4'd11, 1'b1, 32'h304, "JAL");
        assert (prf_value(6'd21) == 32'h304 && done_wb[11])
            else $fatal(1, "JAL: p21 should hold the return address 0x304");
        assert (resolve_count == 3 && !last_mispredict)
            else $fatal(1, "JAL: should resolve as correctly predicted");
        $display("PASS: JAL writes PC+4 to rd and resolves");

        // ---------- Test 9: load through the memory interface ----------
        // tag 12: load with base p5 (42) into p22. LSU holds off issue_ready for 2 cycles.
        set_pick(LANE_MEM, mk_mem(4'd12, 1'b0, 6'd22, 6'd5, 6'd0), 1'b0);
        tick();
        assert (!mem_ready_o)
            else $fatal(1, "Load: lane 4 busy, mem_ready_o should drop right away");
        while (!mem.issue_valid) @(negedge clk_i);
        assert (mem.issue_uop.rob_tag.index == 4'd12 && mem.source_1 == 32'd42)
            else $fatal(1, "Load: wrong uop or base address on the memory interface");
        repeat (2) @(negedge clk_i);
        assert (mem.issue_valid && !mem_ready_o)
            else $fatal(1, "Load: must hold while the LSU isn't ready");
        // LSU accepts
        mem.issue_ready = 1'b1;
        @(negedge clk_i);
        mem.issue_ready = 1'b0;
        assert (!mem.issue_valid && mem_ready_o)
            else $fatal(1, "Load: should release after the handshake");
        // LSU returns the loaded value
        mem.result_valid                = 1'b1;
        mem.result                      = '0;
        mem.result.rob_tag.index        = 4'd12;
        mem.result.writeback_valid      = 1'b1;
        mem.result.writeback_pdst       = 6'd22;
        mem.result.value                = 32'hDEAD_BEEF;
        @(negedge clk_i);
        assert (mem.result_ready)
            else $fatal(1, "Load: result should be accepted (no CSR result competing)");
        mem.result_valid = 1'b0;
        wait_done(4'd12, 1'b1, 32'hDEAD_BEEF, "Load");
        assert (prf_value(6'd22) == 32'hDEAD_BEEF)
            else $fatal(1, "Load: p22 should hold the loaded value");
        $display("PASS: load goes out the memory interface and its result completes");

        // ---------- Test 10: store sends both sources ----------
        // tag 13: store data p7 (15) to base p5 (42). No destination register.
        set_pick(LANE_MEM, mk_mem(4'd13, 1'b1, 6'd0, 6'd5, 6'd7), 1'b0);
        tick();
        while (!mem.issue_valid) @(negedge clk_i);
        assert (mem.source_1 == 32'd42 && mem.source_2 == 32'd15)
            else $fatal(1, "Store: base or data value wrong on the memory interface");
        mem.issue_ready = 1'b1;
        @(negedge clk_i);
        mem.issue_ready = 1'b0;
        // LSU reports the store done (no writeback)
        mem.result_valid           = 1'b1;
        mem.result                 = '0;
        mem.result.rob_tag.index   = 4'd13;
        @(negedge clk_i);
        mem.result_valid = 1'b0;
        wait_done(4'd13, 1'b0, '0, "Store");
        assert (!done_wb[13])
            else $fatal(1, "Store: completion should not report a writeback");
        $display("PASS: store sends base and data, completes without a writeback");

        // ---------- Test 11: CSR write waits for retire ----------
        // tag 14: csrrw x?, LENGTH, x5 with x5 in p7 (15). Old value 0 goes to p23.
        set_pick(LANE_MEM, mk_csr(4'd14, CSR_RW, CSR_ACC_LENGTH, 5'd5, 6'd7, 1'b0, 5'd0, 6'd23), 1'b0);
        tick();
        wait_done(4'd14, 1'b1, 32'd0, "CSR read old value");
        assert (accel.length == 32'd0 && !csr_ready_o && !mem_ready_o)
            else $fatal(1, "CSR: write must wait for retire, lane held while pending");
        repeat (2) @(negedge clk_i);
        assert (accel.length == 32'd0)
            else $fatal(1, "CSR: LENGTH changed before retire");
        retire(4'd14);
        assert (accel.length == 32'd15 && csr_ready_o && mem_ready_o)
            else $fatal(1, "CSR: LENGTH should be 15 after retire and the lane free");
        $display("PASS: CSR returns the old value, writes LENGTH only after retire");

        // ---------- Test 12: ACTIVATE waits for stores to drain ----------
        // tag 15: csrrwi x0, ACTIVATE, 1 while the LSU still has stores (busy = 1)
        mem.busy = 1'b1;
        set_pick(LANE_MEM, mk_csr(4'd15, CSR_RW, CSR_ACC_ACTIVATE, 5'd0, 6'd0, 1'b1, 5'd1, 6'd0), 1'b0);
        tick();
        wait_done(4'd15, 1'b0, '0, "ACTIVATE");
        retire(4'd15);
        repeat (3) @(negedge clk_i);
        assert (!accel.activate)
            else $fatal(1, "ACTIVATE: must wait while the LSU is busy");
        mem.busy = 1'b0;
        @(negedge clk_i);
        assert (accel.activate)
            else $fatal(1, "ACTIVATE: should start once the LSU drains");
        // Accelerator finishes
        accel.done = 1'b1;
        @(negedge clk_i);
        accel.done = 1'b0;
        assert (!accel.activate)
            else $fatal(1, "ACTIVATE: running bit should clear when done");
        $display("PASS: ACTIVATE waits for the LSU, then clears on done");

        // ---------- Test 13: nothing completes twice ----------
        repeat (5) @(negedge clk_i);
        for (int i = 0; i < ROB_ENTRY_COUNT; i++)
            assert (done_count[i] <= 1)
                else $fatal(1, "Tag %0d completed %0d times", i, done_count[i]);
        $display("PASS: every instruction completed at most once");

        // ---------- Test 14: dependent op two cycles behind (PRF write-through) ----------
        // Reuse tags 2 and 3 (both already completed). tag 2: p30 = 0 + 100.
        // tag 3 is picked two cycles later, while tag 2 is in E: p31 = p30 + 1.
        // tag 3 reads the PRF in R the same cycle tag 2 writes it in W, and by
        // its E tag 2 has left W, so it needs the PRF write-through, not the bypass.
        done_count[2] = 0;
        done_count[3] = 0;
        set_pick(LANE_ALU0, mk_alu(4'd2, 6'd30, 6'd0, 1'b0, 32'd100), 1'b0);
        tick();
        tick();
        set_pick(LANE_ALU1, mk_alu(4'd3, 6'd31, 6'd30, 1'b1, 32'd1), 1'b0);
        tick();
        wait_done(4'd2, 1'b1, 32'd100, "Write-through producer");
        wait_done(4'd3, 1'b1, 32'd101, "Write-through consumer");
        $display("PASS: dependent op two cycles behind reads the PRF write-through (p31 = 101)");

        $display("ALL PASS: backend_exec directed tests");
        $finish;
    end
endmodule
