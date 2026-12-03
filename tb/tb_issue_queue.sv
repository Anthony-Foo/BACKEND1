`timescale 1ns/1ps
module tb_issue_queue;
    import rv32_ooo_pkg::*;

    localparam int D = 16;
    logic clk_i = 0, rst_ni = 0;
    renamed_bundle_t dispatch_bundle_i;
    lane_count_t dispatch_accept_count_i;
    logic branch_resolve_valid_i, branch_mispredict_i;
    rob_tag_t branch_result_tag_i;
    logic [D-1:0] issue_grant_i, wakeup_src1_i, wakeup_src2_i;
    logic [PHYS_REG_COUNT-1:0] dispatch_ready_i;
    logic [$clog2(D+1)-1:0] free_slots_o;
    logic [D-1:0] entry_valid_o, entry_src1_ready_o, entry_src2_ready_o;
    renamed_uop_t entry_uop_o[D];

    issue_queue #(.IQ_DEPTH(D)) dut (
        .clk_i(clk_i),
        .rst_ni(rst_ni),
        .dispatch_bundle_i(dispatch_bundle_i),
        .dispatch_accept_count_i(dispatch_accept_count_i),
        .branch_resolve_valid_i(branch_resolve_valid_i),
        .branch_mispredict_i(branch_mispredict_i),
        .branch_result_tag_i(branch_result_tag_i),
        .issue_grant_i(issue_grant_i),
        .dispatch_ready_i(dispatch_ready_i),
        .wakeup_src1_i(wakeup_src1_i),
        .wakeup_src2_i(wakeup_src2_i),
        .free_slots_o(free_slots_o),
        .entry_valid_o(entry_valid_o),
        .entry_src1_ready_o(entry_src1_ready_o),
        .entry_src2_ready_o(entry_src2_ready_o),
        .entry_uop_o(entry_uop_o)
    );

    task automatic check(input logic ok, input string message);
        if (ok !== 1'b1)
            $fatal(1, "[%0t] FAIL %s", $time, message);
    endtask

    function automatic rob_tag_t tag(input int n);
        return rob_tag_t'(n);
    endfunction

    function automatic renamed_uop_t uop(
        input int n,
        input uop_class_e cls,
        input int s1 = 0,
        input int s2 = 0,
        input int dst = 0,
        input bit spec = 0,
        input bit use1 = 1,
        input bit use2 = 1
    );
        renamed_uop_t u;
        u = '0;
        u.rob_tag = tag(n);
        u.decoded.uop_class = cls;
        u.decoded.uses_rs1 = use1;
        u.decoded.uses_rs2 = use2;
        u.decoded.writes_rd = (dst != 0);
        u.psrc1 = phys_reg_t'(s1);
        u.psrc2 = phys_reg_t'(s2);
        u.pdst = phys_reg_t'(dst);
        u.has_destination = (dst != 0);
        u.under_unresolved_branch = spec;
        return u;
    endfunction

    task automatic finish_test(input string name);
        $display("PASS %s", name);
        $finish;
    endtask

    task automatic tick;
        #2;
        clk_i = 1;
        #2;
        clk_i = 0;
        #1;
    endtask

    task automatic reset;
        dispatch_accept_count_i = 0;
        dispatch_bundle_i = '0;
        issue_grant_i = 0;
        wakeup_src1_i = 0;
        wakeup_src2_i = 0;
        branch_resolve_valid_i = 0;
        branch_mispredict_i = 0;
        branch_result_tag_i = '0;
        dispatch_ready_i = '1;
        rst_ni = 0;
        tick();
        rst_ni = 1;
        #1;
        check(entry_valid_o === '0 && free_slots_o == D, "reset empty");
    endtask

    task automatic dispatch(input renamed_uop_t a, input renamed_uop_t b, input lane_count_t count = 2);
        dispatch_bundle_i.lane0 = a;
        dispatch_bundle_i.lane1 = b;
        dispatch_accept_count_i = count;
        tick();
        dispatch_accept_count_i = 0;
        #1;
    endtask
    initial begin
        $display("CASE: dispatch and dependency wakeup");
        reset();
        dispatch_ready_i[40] = 0;
        dispatch(uop(0, UOP_ALU, 0, 0, 40), uop(1, UOP_ALU, 40, 0, 41));
        check(entry_valid_o == 16'h3, "two dispatched properly");
        check(entry_src1_ready_o[0] && !entry_src1_ready_o[1],"same bundle readiness from PRF next state");
        check(entry_src2_ready_o[1],"P0 ready");
        wakeup_src1_i[1] = 1;
        tick();
        wakeup_src1_i = 0;
        check(entry_src1_ready_o[1],"wakeup latched");
        issue_grant_i = 1;
        dispatch_ready_i[42] = 0;
        dispatch(uop(2, UOP_ALU, 42, 42, 43, 0, 0, 0), '0, 1);
        check(entry_uop_o[0].rob_tag == tag(2),"reuse granted slot");
        check(entry_src1_ready_o[0] && entry_src2_ready_o[0],"unused operands ready");
        issue_grant_i = 0;


        $display("CASE: full queue and partial acceptance");
        reset();
        for (int n = 0; n < D; n += 2) dispatch(uop(n, UOP_ALU), uop(n+1, UOP_ALU));
        check(entry_valid_o === '1 && free_slots_o == 0, "full IQ");
        issue_grant_i = 16'h0003;
        #1;
        check(free_slots_o == 2, "same-cycle two free");
        dispatch(uop(16, UOP_ALU), uop(17, UOP_ALU));
        issue_grant_i = 0;
        #1;
        check(entry_valid_o === '1 && entry_uop_o[0].rob_tag == tag(16) && entry_uop_o[1].rob_tag == tag(17),"full reuse");
        issue_grant_i = 16'h0004;
        dispatch(uop(18, UOP_ALU), uop(19, UOP_ALU), 1);
        issue_grant_i = 0;
        #1;
        check(entry_uop_o[2].rob_tag == tag(18) && entry_uop_o[3].rob_tag == tag(3),"partial accept lane0 only despite both being exposed");


        $display("CASE: branch recovery");
        reset();
        dispatch(uop(0, UOP_ALU), uop(1, UOP_BRANCH));
        dispatch(uop(2, UOP_ALU, 0, 0, 40, 1),
                 uop(3, UOP_ALU, 40, 0, 41, 1));
        issue_grant_i = 16'h0002;
        tick();
        issue_grant_i = 0;
        branch_resolve_valid_i = 1;
        branch_mispredict_i = 0;
        tick();
        check(entry_valid_o == 16'h000d && !entry_uop_o[2].under_unresolved_branch && !entry_uop_o[3].under_unresolved_branch, "correct resolution");


        $display("CASE: branch recovery");
        reset();
        dispatch(uop(0, UOP_ALU), uop(1, UOP_BRANCH));
        dispatch(uop(2, UOP_ALU, 0, 0, 40, 1),
                 uop(3, UOP_ALU, 40, 0, 41, 1));
        issue_grant_i = 16'h0002;
        tick();
        issue_grant_i = 0;
        branch_resolve_valid_i = 1;
        branch_mispredict_i = 1;
        issue_grant_i = 1;
        tick();
        check(entry_valid_o == 0, "mispredict drops younger and allows older issue");
        reset();


        $display("CASE: independent source-2 wakeup");
        dispatch_ready_i[40] = 0;
        dispatch_ready_i[41] = 0;
        dispatch(uop(0, UOP_ALU, 40, 41, 42), '0, 1);
        check(!entry_src1_ready_o[0] && !entry_src2_ready_o[0], "both sources initially unavailable");
        wakeup_src2_i = 16'h0001;
        tick();
        wakeup_src2_i = '0;
        check(!entry_src1_ready_o[0] && entry_src2_ready_o[0], "source 2 wakes independently");
        wakeup_src1_i = 16'h0001;
        tick();
        wakeup_src1_i = '0;
        check(entry_src1_ready_o[0] && entry_src2_ready_o[0], "both sources ready");
        reset();
        finish_test("issue_queue");
    end

    // Simulation watchdog.
    initial begin
        #10_000_000;
        $fatal(1, "Testbench watchdog expired");
    end
endmodule
