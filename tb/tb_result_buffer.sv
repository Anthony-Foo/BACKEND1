`timescale 1ns/1ps
module tb_result_buffer;
    import rv32_ooo_pkg::*;
    import backend_pkg::*;
    bit clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic resolve, mispredict;
    logic [RB_INPUTS-1:0] valid;
    execution_result_t result_in[RB_INPUTS];
    logic [ROB_ENTRY_COUNT-1:0] grant;
    rb_entry_t entries[ROB_ENTRY_COUNT], expected[ROB_ENTRY_COUNT];
    int checks = 0;
    result_buffer dut(.clk_i(clk), .rst_ni(rst_n),
        .branch_resolve_valid_i(resolve), .branch_mispredict_i(mispredict),
        .result_valid_i(valid), .result_i(result_in), .completion_grant_i(grant), .entry_o(entries));
    task automatic put(input int port_num, tag, input bit speculative);
        valid[port_num] = 1;
        result_in[port_num] = '0;
        result_in[port_num].rob_tag = rob_tag_t'(ROB_TAG_W'(tag));
        result_in[port_num].writeback_valid = (tag % 3 != 0);
        result_in[port_num].writeback_pdst = phys_reg_t'(tag+1);
        result_in[port_num].value = 32'hdead0000 | 32'(tag); // Data is NOT stored here.
        result_in[port_num].under_unresolved_branch = speculative;
    endtask
    task automatic step;
        // Treat each ROB slot as a mailbox. New data replaces a drained slot;
        // recovery applies to both held entries and this edge's arrivals.
        for (int slot = 0; slot < ROB_ENTRY_COUNT; slot++) begin
            if (grant[slot]) expected[slot].valid = 0;
            for (int p = 0; p < RB_INPUTS; p++)
                if (valid[p] && int'(result_in[p].rob_tag.index) == slot)
                    expected[slot] = '{valid:1, rob_tag:result_in[p].rob_tag,
                        writeback_valid:result_in[p].writeback_valid,
                        writeback_pdst:result_in[p].writeback_pdst,
                        under_unresolved_branch:result_in[p].under_unresolved_branch};
            if (resolve && expected[slot].under_unresolved_branch) begin
                if (mispredict) expected[slot].valid = 0;
                else expected[slot].under_unresolved_branch = 0;
            end
            if (!rst_n) expected[slot].valid = 0;
        end
        @(posedge clk); #1;
        for (int slot = 0; slot < ROB_ENTRY_COUNT; slot++) begin
            assert(entries[slot].valid === expected[slot].valid)
                else $fatal(1, "RB validity slot=%0d check=%0d", slot, checks);
            if (expected[slot].valid) assert(entries[slot] === expected[slot])
                else $fatal(1, "RB metadata slot=%0d check=%0d", slot, checks);
        end
        checks++;
        @(negedge clk);
        valid = 0; grant = 0; resolve = 0; mispredict = 0;
    endtask
    initial begin
        valid = 0; grant = 0; resolve = 0; mispredict = 0;
        foreach(result_in[p]) result_in[p] = '0;
        foreach(expected[s]) expected[s] = '0;
        step(); rst_n = 1;
        // Fill all 16 entries, up to five arrivals per edge, across tag wrap.
        for (int base = 0; base < 16; base += 5) begin
            for (int p = 0; p < 5 && base+p < 16; p++) put(p, 56+base+p, 1'((base+p)%2));
            step();
        end
        repeat(4) step(); // No grants: all metadata must hold.
        // Two drains, including replacement at the SAME index/new generation.
        grant[8] = 1; grant[9] = 1; put(0, 24, 0); step();
        // Correct resolution clears old and arriving speculative metadata.
        grant[10] = 1; put(0, 26, 1); resolve = 1; step();
        // Wrong resolution discards held/arriving speculative results, while
        // preserving non-speculative work during simultaneous drain and fill.
        grant[11] = 1; put(0, 27, 1); step();
        grant[12] = 1; put(0, 28, 0); grant[13] = 1; put(1, 29, 1);
        resolve = 1; mispredict = 1; step();
        // Random mailbox traffic: unique input indices; replace only a vacant
        // or granted slot. These are the producer ownership requirements.
        for (int cycle = 0; cycle < 400; cycle++) begin
            int drained;
            drained = 0;
            for (int s = 0; s < 16; s++)
                if (expected[s].valid && drained < 2 && $urandom_range(0,3) == 0) begin
                    grant[s] = 1; drained++;
                end
            for (int p = 0; p < 5; p++) begin
                int s;
                s = (cycle*5+p)%16;
                if ((!expected[s].valid || grant[s]) && ($urandom_range(0,1) != 0))
                    put(p, ((cycle/16)%4)*16+s, 1'($urandom_range(0,1)));
            end
            resolve = ($urandom_range(0,9) == 0); mispredict = 1'($urandom_range(0,1));
            step();
        end
        // Reset with outstanding work and an incoming result drops everything.
        rst_n = 0; put(0, 3, 0); step(); rst_n = 1; step();
        $display("PASS: result buffer, %0d cycles checked across all 16 entries", checks);
        $finish;
    end
    initial begin #20000; $fatal(1, "RB timeout"); end
endmodule
