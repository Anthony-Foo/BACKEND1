`timescale 1ns/1ps

module tb_wakeup_select;
    import rv32_ooo_pkg::*;

    localparam int D = 16;
    logic [D-1:0] valid_i, src1_ready_i, src2_ready_i;
    // Drive packed stimulus, then unpack it into the DUT's original port type.
    renamed_uop_t [D-1:0] uop_i;
    wire renamed_uop_t uop_port [D];
    rob_tag_t rob_head_tag_i;
    logic [2:0] alu_ready_i;
    logic branch_ready_i, mem_ready_i, csr_ready_i;
    logic branch_resolve_valid_i, branch_mispredict_i;
    logic [3:0] wb_valid_i;
    phys_reg_t [3:0] wb_pdst_i;
    wire phys_reg_t wb_pdst_port [4];
    logic [D-1:0] wakeup_src1_o, wakeup_src2_o;
    logic early_enable_i;
    logic [2:0] r_valid_i, r_to_e_fire_i;
    renamed_uop_t [2:0] r_uop_i;
    wire renamed_uop_t r_uop_port [3];
    logic [D-1:0] issue_grant_o;
    logic [4:0] issue_valid_o;
    logic [3:0] issue_idx_o[5];

    for (genvar g = 0; g < D; g++) begin : gen_iq_inputs
        assign uop_port[g] = uop_i[g];
    end
    for (genvar g = 0; g < 4; g++) begin : gen_wb_inputs
        assign wb_pdst_port[g] = wb_pdst_i[g];
    end
    for (genvar g = 0; g < 3; g++) begin : gen_early_inputs
        assign r_uop_port[g] = r_uop_i[g];
    end

    wakeup_select #(.IQ_DEPTH(D)) dut (
        .valid_i(valid_i),
        .src1_ready_i(src1_ready_i),
        .src2_ready_i(src2_ready_i),
        .uop_i(uop_port),
        .rob_head_tag_i(rob_head_tag_i),
        .alu_ready_i(alu_ready_i),
        .branch_ready_i(branch_ready_i),
        .mem_ready_i(mem_ready_i),
        .csr_ready_i(csr_ready_i),
        .branch_resolve_valid_i(branch_resolve_valid_i),
        .branch_mispredict_i(branch_mispredict_i),
        .wb_valid_i(wb_valid_i),
        .wb_pdst_i(wb_pdst_port),
        .wakeup_src1_o(wakeup_src1_o),
        .wakeup_src2_o(wakeup_src2_o),
        .early_enable_i(early_enable_i),
        .r_valid_i(r_valid_i),
        .r_to_e_fire_i(r_to_e_fire_i),
        .r_uop_i(r_uop_port),
        .issue_grant_o(issue_grant_o),
        .issue_valid_o(issue_valid_o),
        .issue_idx_o(issue_idx_o)
    );

    int checks = 0;

    task automatic check(input logic ok, input string message);
        if (ok !== 1'b1)
            $fatal(1, "[%0t] FAIL (check %0d): %s", $time, checks + 1, message);
        checks++;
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
        $display("PASS %s (%0d checks)", name, checks);
        $finish;
    endtask

    task automatic clear_inputs;
        valid_i = '0;
        src1_ready_i = '1;
        src2_ready_i = '1;
        uop_i = '0;
        rob_head_tag_i = tag(0);
        alu_ready_i = '1;
        branch_ready_i = 1;
        mem_ready_i = 1;
        csr_ready_i = 1;
        branch_resolve_valid_i = 0;
        branch_mispredict_i = 0;
        wb_valid_i = '0;
        wb_pdst_i = '0;
        early_enable_i = 0;
        r_valid_i = '0;
        r_to_e_fire_i = '0;
        r_uop_i = '0;
    endtask

    task automatic put(input int idx, input renamed_uop_t u, input bit a = 1, input bit b = 1);
        valid_i[idx] = 1;
        uop_i[idx] = u;
        src1_ready_i[idx] = a;
        src2_ready_i[idx] = b;
    endtask

    task automatic picks(input string name, input int a0 = -1, a1 = -1, a2 = -1, br = -1, m = -1);
        int p[5];
        logic [D-1:0] g;
        logic [4:0] v;
        p = '{a0, a1, a2, br, m};
        g = '0;
        v = '0;
        #1;
        for (int l = 0; l < 5; l++) begin
            if (p[l] >= 0) begin
                g[p[l]] = 1;
                v[l] = 1;
                check(issue_idx_o[l] === 4'(p[l]), $sformatf("%s lane %0d index", name, l));
            end else check(issue_idx_o[l] === '0, $sformatf("%s idle lane %0d", name, l));
        end
        check(issue_valid_o === v, {name, " valid"});
        check(issue_grant_o === g, {name, " grant"});
        check($countones(issue_grant_o)==$countones(issue_valid_o), {name, " no duplicate"});
    endtask
    initial begin
        clear_inputs();
        picks("empty");


        $display("CASE: ROB wraparound and ALU availability");
        rob_head_tag_i = tag(62);
        put(7, uop(62, UOP_ALU, 0, 0, 40));
        put(1, uop(63, UOP_ALU, 0, 0, 41));
        put(4, uop(0, UOP_ALU, 0, 0, 42));
        put(0, uop(61, UOP_ALU, 0, 0, 43));
        picks("wrap and stale tag", 7, 1, 4);
        alu_ready_i = 3'b110;
        picks("unavailable ALU0", -1, 7, 1);


        $display("CASE: shared ALU2 / branch write port");
        clear_inputs();
        put(0, uop(0, UOP_ALU, 0, 0, 40));
        put(1, uop(1, UOP_ALU, 0, 0, 41));
        put(2, uop(2, UOP_ALU, 0, 0, 42));
        put(3, uop(3, UOP_JUMP, 0, 0, 43));
        picks("link reserves shared port", 0, 1, -1, 3);
        valid_i[3] = 0;
        picks("no branch releases port", 0, 1, 2);
        put(3, uop(3, UOP_BRANCH));
        picks("BEQ no write conflict", 0, 1, 2, 3);
        put(3, uop(3, UOP_JUMP));
        picks("JAL x0 no conflict", 0, 1, 2, 3);


        $display("CASE: early and late wakeup");
        clear_inputs();
        put(4, uop(3, UOP_ALU, 40, 41, 42), 0, 0);
        wb_valid_i = 4'b0001;
        wb_pdst_i[0] = 40;
        picks("one operand not enough");
        check(wakeup_src1_o[4] && !wakeup_src2_o[4],"late source masks");
        wb_valid_i = 4'b0011;
        wb_pdst_i[1] = 41;
        picks("both late operands", 4);
        check(wakeup_src2_o[4],"late rs2 mask");
        wb_valid_i = 0;
        picks("invalid WB not a wakeup");
        early_enable_i = 1;
        r_valid_i = 1;
        r_to_e_fire_i = 1;
        r_uop_i[0] = uop(1, UOP_ALU, 0, 0, 40);
        wb_valid_i = 2;
        picks("mixed early and late", 4);
        check(!wakeup_src1_o[4],"early not latched as late mask");
        r_to_e_fire_i = 0;
        picks("nonadvancing R cannot wake");
        r_to_e_fire_i = 1;
        early_enable_i = 0;
        picks("early disabled");
        early_enable_i = 1;
        r_uop_i[0].pdst = 0;
        picks("P0 never early wakes P40");


        $display("CASE: head-only memory / CSR");
        clear_inputs();
        put(0, uop(0, UOP_LOAD, 0, 0, 40));
        put(1, uop(1, UOP_STORE));
        picks("head load only", -1, -1, -1, -1, 0);
        mem_ready_i = 0;
        picks("memory backpressure");
        valid_i[0] = 0;
        rob_head_tag_i = tag(1);
        mem_ready_i = 1;
        picks("head store", -1, -1, -1, -1, 1);
        put(1, uop(1, UOP_CSR));
        csr_ready_i = 0;
        picks("CSR busy");
        csr_ready_i = 1;
        picks("CSR ready", -1, -1, -1, -1, 1);


        $display("CASE: branch recovery");
        clear_inputs();
        put(0, uop(0, UOP_ALU, 0, 0, 40));
        put(1, uop(1, UOP_BRANCH));
        put(2, uop(2, UOP_ALU, 0, 0, 41, 1));
        branch_resolve_valid_i = 1;
        branch_mispredict_i = 1;
        valid_i[1] = 0;
        picks("mispredict preserves older only", 0);
        branch_mispredict_i = 0;
        picks("correct resolution permits younger", 0, 2);
        clear_inputs();
        put(5, uop(4, UOP_ALU, 40, 41, 42, 0, 0, 0), 1, 1);
        wb_valid_i = 4'b0011;
        wb_pdst_i[0] = 40;
        wb_pdst_i[1] = 41;
        picks("unused sources do not wake", 5);
        check(wakeup_src1_o == 0 && wakeup_src2_o == 0, "unused sources ignored");
        clear_inputs();
        put(0, uop(0, UOP_LOAD, 40, 0, 42), 0, 1);
        early_enable_i = 1;
        r_valid_i[0] = 1;
        r_to_e_fire_i[0] = 1;
        r_uop_i[0] = uop(63, UOP_ALU, 0, 0, 40);
        picks("head memory cannot use transient early readiness");
        
        $display("CASE: common producer wakeup");
        clear_inputs();
        put(0, uop(1, UOP_ALU, 40, 0, 41), 0, 1);
        put(1, uop(2, UOP_ALU, 40, 0, 42), 0, 1);
        put(2, uop(3, UOP_ALU, 40, 0, 43), 0, 1);
        picks("waiting on common producer");
        wb_valid_i[0] = 1'b1;
        wb_pdst_i[0] = 40;
        picks("common producer wakeup", 0, 1, 2);
        check(wakeup_src1_o === 16'h0007,
            "all dependent operands awakened");
        check(wakeup_src2_o === 16'h0000,
            "no unintended source-2 wakeup");
        

        $display("CASE: maximum bandwidth");  
        clear_inputs();
        put(0, uop(0, UOP_LOAD, 0, 0, 40));
        put(1, uop(1, UOP_ALU,  0, 0, 41));
        put(2, uop(2, UOP_ALU,  0, 0, 42));
        put(3, uop(3, UOP_ALU,  0, 0, 43));
        put(4, uop(4, UOP_BRANCH));
        picks("all five execution lanes", 1, 2, 3, 4, 0);
        check(issue_valid_o === 5'b11111,
            "maximum issue bandwidth");
        check(issue_grant_o === 16'h001f,
            "all five instructions granted");

        finish_test("wakeup_select");
    end

    // Simulation watchdog.
    initial begin
        #10_000_000;
        $fatal(1, "Testbench watchdog expired");
    end
endmodule
