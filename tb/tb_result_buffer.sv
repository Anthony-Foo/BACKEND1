`timescale 1ns/1ps

module tb_result_buffer;
    import rv32_ooo_pkg::*;
    import backend_pkg::*;

    logic clk_i = 0, rst_ni = 0;
    logic branch_resolve_valid_i, branch_mispredict_i;
    logic [RB_INPUTS-1:0] result_valid_i;
    execution_result_t [RB_INPUTS-1:0] result_i;
    wire execution_result_t result_port [RB_INPUTS];
    logic [ROB_ENTRY_COUNT-1:0] completion_grant_i;
    rb_entry_t entry_o[ROB_ENTRY_COUNT];

    for (genvar g = 0; g < RB_INPUTS; g++) begin : gen_result_inputs
        assign result_port[g] = result_i[g];
    end

    result_buffer dut (
        .clk_i(clk_i),
        .rst_ni(rst_ni),
        .branch_resolve_valid_i(branch_resolve_valid_i),
        .branch_mispredict_i(branch_mispredict_i),
        .result_valid_i(result_valid_i),
        .result_i(result_port),
        .completion_grant_i(completion_grant_i),
        .entry_o(entry_o)
    );

    task automatic check(input logic ok, input string message);
        if (ok !== 1'b1)
            $fatal(1, "[%0t] FAIL %s", $time, message);
    endtask

    function automatic rob_tag_t tag(input int n);
        return rob_tag_t'(n);
    endfunction

    function automatic execution_result_t result(
        input int n,
        input int dst = 0,
        input logic [XLEN-1:0] value = 0,
        input bit spec = 0
    );
        execution_result_t r;
        r = '0;
        r.rob_tag = tag(n);
        r.writeback_valid = (dst != 0);
        r.writeback_pdst = phys_reg_t'(dst);
        r.value = value;
        r.under_unresolved_branch = spec;
        return r;
    endfunction

    task automatic finish_test(input string name);
        $display("PASS %s (%0d checks)", name);
        $finish;
    endtask

    task automatic tick;
        #2;
        clk_i = 1;
        #2;
        clk_i = 0;
        #1;
    endtask

    task automatic idle;
        result_valid_i = 0;
        result_i = '0;
        completion_grant_i = 0;
        branch_resolve_valid_i = 0;
        branch_mispredict_i = 0;
    endtask

    task automatic put(input int p, n, d = 0, input bit spec = 0);
        result_valid_i[p] = 1;
        result_i[p] = result(n, d, 32'h1234abcd, spec);
    endtask

    task automatic expect_entry(input int n, d, input bit spec = 0);
        int k;
        k = n % ROB_ENTRY_COUNT;
        check(entry_o[k].valid && entry_o[k].rob_tag == tag(n) &&
              entry_o[k].writeback_pdst == phys_reg_t'(d) &&
              entry_o[k].writeback_valid==(d != 0) &&
              entry_o[k].under_unresolved_branch == spec, $sformatf("entry tag %0d", n));
    endtask

    task automatic empty;
        for (int i = 0; i < ROB_ENTRY_COUNT; i++) check(!entry_o[i].valid, "empty slot");
    endtask

    initial begin
        idle();
        tick();
        rst_ni = 1;
        empty();

        $display("CASE: five simultaneous results and registered outputs");
        put(0, 15, 40);
        put(1, 16, 41);
        put(2, 17, 42);
        put(3, 18);
        put(4, 14, 43);
        #1;
        empty();
        tick();
        idle();
        expect_entry(14, 43);
        expect_entry(15, 40);
        expect_entry(16, 41);
        expect_entry(17, 42);
        expect_entry(18, 0);
        completion_grant_i[14] = 1;
        completion_grant_i[15] = 1;
        put(0, 19, 44);
        tick();
        idle();
        check(!entry_o[14].valid && !entry_o[15].valid, "two grants remove");
        expect_entry(19, 44);
        expect_entry(18, 0);

        
        $display("CASE: correct branch resolution");
        put(0, 21, 45, 1);
        tick();
        idle();
        expect_entry(21, 45, 1);
        branch_resolve_valid_i = 1;
        put(0, 22, 46, 1);
        put(3, 20);
        tick();
        idle();
        expect_entry(20, 0);
        expect_entry(21, 45);
        expect_entry(22, 46);


        $display("CASE: misprediction with incoming result");
        put(0, 24, 47, 1);
        tick();
        idle();
        branch_resolve_valid_i = 1;
        branch_mispredict_i = 1;
        put(0, 25, 48, 1);
        put(3, 23);
        tick();
        idle();
        check(!entry_o[8].valid && !entry_o[9].valid, "existing and incoming wrong path discarded");
        expect_entry(23, 0);
        expect_entry(22, 46);
        expect_entry(19, 44);
        rst_ni = 0;
        tick();
        empty();
        rst_ni = 1;


        $display("CASE: ROB slot reuse and full generation");
        put(0, 63, 50);
        tick();
        idle();
        expect_entry(63, 50);
        completion_grant_i[15] = 1;
        tick();
        idle();
        check(!entry_o[15].valid, "drained old generation");
        put(0, 15, 51);
        tick();
        idle();
        expect_entry(15, 51);


        $display("CASE: fill and drain all 16 slots");
        rst_ni = 0;
        tick();
        rst_ni = 1;
        idle();
        for (int base = 0; base < 16; base += 4) begin
            for (int p = 0; p < 4; p++) put(p, 32+base+p, 32+base+p);
            tick();
            idle();
        end
        for (int k = 0; k < 16; k++) expect_entry(32+k, 32+k);
        for (int k = 0; k < 16; k += 2) begin
            completion_grant_i[k] = 1;
            completion_grant_i[k+1] = 1;
            tick();
            idle();
            check(!entry_o[k].valid && !entry_o[k+1].valid, "two entries drained");
        end
        empty();
        finish_test("result_buffer");
    end

    // Simulation watchdog.
    initial begin
        #10_000_000;
        $fatal(1, "Testbench watchdog expired");
    end
endmodule
