`timescale 1ns/1ps
module tb_completion_arbiter;
    import rv32_ooo_pkg::*;
    import backend_pkg::*;
    bit rst_n;
    rob_tag_t head;
    rb_entry_t entries[ROB_ENTRY_COUNT];
    logic [ROB_ENTRY_COUNT-1:0] grant;
    phys_reg_t addr[2];
    logic [31:0] data[2];
    logic [1:0] valid;
    execution_result_t result_out[2];
    int checks = 0;
    completion_arbiter dut(.rst_ni(rst_n), .rob_head_tag_i(head), .entry_i(entries),
        .completion_grant_o(grant), .prf_read_addr_o(addr), .prf_read_data_i(data),
        .completion_valid_o(valid), .completion_o(result_out));
    function automatic logic [31:0] reg_value(input phys_reg_t p);
        return p == 0 ? 0 : (32'hface0000 | 32'(p));
    endfunction
    always_comb for (int p = 0; p < 2; p++) data[p] = reg_value(addr[p]);
    task automatic check;
        int winners[2];
        logic [15:0] want_grant;
        execution_result_t want;
        winners[0] = -1; winners[1] = -1; want_grant = 0;
        // Oracle sorts eligible full tags by distance, independently of the
        // DUT's circular index scan. Inputs are legal tags in the live window.
        for (int p = 0; p < 2; p++) begin
            for (int s = 0; s < 16; s++)
                if (rst_n && entries[s].valid && !entries[s].under_unresolved_branch &&
                    (p == 0 || s != winners[0])) begin
                    if (winners[p] < 0) winners[p] = s;
                    else if (rob_tag_distance(entries[s].rob_tag, head) <
                             rob_tag_distance(entries[winners[p]].rob_tag, head)) winners[p] = s;
                end
        end
        #1;
        for (int p = 0; p < 2; p++) begin
            want = '0;
            assert(valid[p] == (winners[p] >= 0)) else $fatal(1, "arbiter count check=%0d", checks);
            if (winners[p] >= 0) begin
                want_grant[winners[p]] = 1;
                want.rob_tag = entries[winners[p]].rob_tag;
                want.writeback_valid = entries[winners[p]].writeback_valid;
                want.writeback_pdst = entries[winners[p]].writeback_pdst;
                want.value = want.writeback_valid ? reg_value(want.writeback_pdst) : 0;
                assert(addr[p] == (want.writeback_valid ? want.writeback_pdst : phys_reg_t'(0)))
                    else $fatal(1, "arbiter PRF routing");
            end else assert(addr[p] == 0) else $fatal(1, "idle PRF address");
            assert(result_out[p] === want) else $fatal(1, "arbiter packet check=%0d port=%0d", checks, p);
        end
        assert(grant == want_grant) else $fatal(1, "arbiter duplicate/wrong grant");
        checks++;
    endtask
    initial begin
        rst_n = 0; head = '0;
        foreach(entries[s]) entries[s] = '0;
        check(); rst_n = 1; check();
        // All full head tags including 63->0 wrap; 0..16 occupied entries;
        // writers/nonwriters; both output ports and every physical slot.
        for (int h = 0; h < 64; h++) begin
            head = rob_tag_t'(ROB_TAG_W'(h));
            for (int count = 0; count <= 16; count++) begin
                for (int age = 0; age < 16; age++) begin
                    int s;
                    s = (h+age)%16;
                    entries[s] = '{valid:(age < count), rob_tag:rob_tag_t'(ROB_TAG_W'(h+age)),
                        writeback_valid:1'(age%2), writeback_pdst:phys_reg_t'(age+1), under_unresolved_branch:0};
                end
                check();
                // Speculative holes must be skipped without blocking older
                // eligible work or sending a speculative packet to frontend.
                foreach(entries[s]) entries[s].under_unresolved_branch = 1'($urandom_range(0,1));
                check();
                rst_n = 0; check(); rst_n = 1; // Reset suppresses all outputs.
            end
        end
        $display("PASS: completion arbiter, %0d cases / all 64 head tags", checks);
        $finish;
    end
    initial begin #10000; $fatal(1, "arbiter timeout"); end
endmodule
