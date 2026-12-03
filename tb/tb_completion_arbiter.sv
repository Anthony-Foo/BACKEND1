`timescale 1ns/1ps

module tb_completion_arbiter;
    import rv32_ooo_pkg::*;
    import backend_pkg::*;

    logic rst_ni;
    rob_tag_t rob_head_tag_i;
    rb_entry_t [ROB_ENTRY_COUNT-1:0] entry_i;
    wire rb_entry_t entry_port [ROB_ENTRY_COUNT];
    logic [ROB_ENTRY_COUNT-1:0] completion_grant_o;
    phys_reg_t prf_read_addr_o[2];
    logic [1:0][XLEN-1:0] prf_read_data_i;
    wire [XLEN-1:0] prf_read_data_port [2];
    logic [1:0] completion_valid_o;
    execution_result_t completion_o[2];

    for (genvar g = 0; g < ROB_ENTRY_COUNT; g++) begin : gen_entry_inputs
        assign entry_port[g] = entry_i[g];
    end
    for (genvar g = 0; g < 2; g++) begin : gen_prf_inputs
        assign prf_read_data_port[g] = prf_read_data_i[g];
    end

    completion_arbiter dut (
        .rst_ni(rst_ni),
        .rob_head_tag_i(rob_head_tag_i),
        .entry_i(entry_port),
        .completion_grant_o(completion_grant_o),
        .prf_read_addr_o(prf_read_addr_o),
        .prf_read_data_i(prf_read_data_port),
        .completion_valid_o(completion_valid_o),
        .completion_o(completion_o)
    );

    task automatic check(input logic ok, input string message);
        if (ok !== 1'b1)
            $fatal(1, "[%0t] FAIL %s", $time, message);
    endtask

    task automatic finish_test(input string name);
        $display("PASS %s", name);
        $finish;
    endtask

    task automatic put(input int rob, dest, input bit spec = 0);
        int k;
        k = rob % ROB_ENTRY_COUNT;
        entry_i[k] = '{valid:1'b1, rob_tag:rob_tag_t'(rob), writeback_valid:(dest != 0), writeback_pdst:phys_reg_t'(dest), under_unresolved_branch:spec};
    endtask

    task automatic expect_picks(input int a = -1, b = -1);
        int picks[2];
        logic[15:0] buf_grants;
        logic[1:0] valid;
        execution_result_t expected_result;

        picks = '{a,b};
        buf_grants = 0;
        valid = 0;
        #1;
        for (int i = 0; i <2; i++) begin
            expected_result = '0;
            if (picks[i] >= 0) begin
                expected_result.rob_tag = entry_i[picks[i]].rob_tag;
                expected_result.writeback_valid = entry_i[picks[i]].writeback_valid;
                expected_result.writeback_pdst = entry_i[picks[i]].writeback_pdst;
                if (expected_result.writeback_valid)
                    expected_result.value = prf_read_data_i[i];
                buf_grants[picks[i]] = 1'b1;
                valid[i] = 1'b1;
            end
            check (completion_o[i] === expected_result, "completion output value");
            check (prf_read_addr_o[i] === (expected_result.writeback_valid ? expected_result.writeback_pdst : '0), "PRF request is valid");
        end
        check (completion_valid_o === valid && completion_grant_o === buf_grants, "valid bits and buffer mask");
    endtask

    initial begin
        rst_ni = 1;
        entry_i = '0;
        prf_read_data_i[0] = 32'h12345678;
        prf_read_data_i[1] = 32'h89abcdef;
        rob_head_tag_i = rob_tag_t'(60);
        expect_picks();

        
        $display("CASE: completions across wraparound");
        put(61, 40);
        expect_picks(13);
        put(0, 0);
        put(1, 41);
        expect_picks(13, 0);
        entry_i[13].valid = 0;
        expect_picks(0,1);
        entry_i[0].valid = 0;
        expect_picks(1);


        $display("CASE: speculative completion isn't passed until resolution");
        entry_i[1].under_unresolved_branch = 1;
        put(61, 40);
        expect_picks(13);
        entry_i[1].under_unresolved_branch = 0;
        expect_picks(13, 1);
        prf_read_data_i[0] = 32'hfeedbeef;
        prf_read_data_i[1] = 32'h10203040;
        expect_picks(13, 1);
        rst_ni = 0;
        expect_picks();
        rst_ni = 1;
        finish_test("completion_arbiter");
    end

    // Simulation watchdog.
    initial begin
        #10_000_000;
        $fatal(1, "Testbench watchdog expired");
    end
endmodule
