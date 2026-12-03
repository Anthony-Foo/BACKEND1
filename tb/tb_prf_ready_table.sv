`timescale 1ns/1ps
module tb_prf_ready_table;
    import rv32_ooo_pkg::*;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    phys_reg_t read_addr [4], wb_pdst [4];
    logic [31:0] read_data [4], wb_data [4];
    logic [3:0] wb_valid, wb_spec, wb_accept;
    logic [PHYS_REG_COUNT-1:0] alloc_mask, ready_bits, dispatch_ready_bits;
    logic resolve, mispredict;

    physical_regfile #(.READ_PORTS(4), .WRITE_PORTS(4)) dut (
        .clk_i(clk), .rst_ni(rst_n), .read_addr_i(read_addr), .read_data_o(read_data),
        .wb_valid_i(wb_valid), .wb_spec_i(wb_spec), .wb_pdst_i(wb_pdst),
        .wb_data_i(wb_data), .wb_accept_o(wb_accept), .alloc_mask_i(alloc_mask),
        .branch_resolve_valid_i(resolve), .branch_mispredict_i(mispredict),
        .ready_bits_o(ready_bits), .dispatch_ready_bits_o(dispatch_ready_bits));

    task automatic tick;
        @(posedge clk); #1;
    endtask

    initial begin
        wb_valid = 0; wb_spec = 0; alloc_mask = 0; resolve = 0; mispredict = 0;
        for (int p = 0; p < 4; p++) begin
            read_addr[p] = phys_reg_t'(40+p);
            wb_pdst[p] = phys_reg_t'(40+p);
            wb_data[p] = 32'(10+p);
        end
        tick(); rst_n = 1; #1;
        assert(ready_bits == '1 && wb_accept == 0) else $fatal(1, "PRF reset");
        for (int p = 0; p < 4; p++) assert(read_data[p] == 0)
            else $fatal(1, "PRF data reset");

        // Establish values, then allocate new producer destinations.
        wb_valid = '1; #1;
        assert(wb_accept == '1) else $fatal(1, "four-port acceptance");
        for (int p = 0; p < 4; p++) assert(read_data[p] == 32'(10+p))
            else $fatal(1, "non-speculative same-cycle write-through");
        tick(); wb_valid = 0;
        alloc_mask[43:40] = '1; #1;
        assert(ready_bits[43:40] == '1 && dispatch_ready_bits[43:40] == 0)
            else $fatal(1, "allocation readiness timing");
        tick(); alloc_mask = 0;
        assert(ready_bits[43:40] == 0) else $fatal(1, "allocated destinations stayed ready");

        // Speculative values live in shadow storage and can feed dependents.
        wb_valid = '1; wb_spec = 4'b0011;
        for (int p = 0; p < 4; p++) wb_data[p] = 32'(100+p);
        #1;
        assert(wb_accept == '1 && dispatch_ready_bits[43:40] == '1)
            else $fatal(1, "writeback readiness");
        for (int p = 0; p < 4; p++) assert(read_data[p] == 32'(100+p))
            else $fatal(1, "speculative same-cycle write-through");
        tick(); wb_valid = 0; #1;
        assert(dut.entries_q[40].data == 10 && dut.entries_q[41].data == 11 &&
               dut.entries_q[40].spec_valid && dut.entries_q[41].spec_valid &&
               ready_bits[43:40] == '1) else $fatal(1, "speculation storage/readiness");
        for (int p = 0; p < 4; p++) assert(read_data[p] == 32'(100+p))
            else $fatal(1, "shadow register read");

        // Correct resolution promotes older shadow values; arriving speculative
        // writeback on that edge also becomes non-speculative.
        resolve = 1; wb_valid = 4'b0001; wb_data[0] = 200; #1;
        assert(read_data[0] == 200 && read_data[1] == 101)
            else $fatal(1, "correct-resolution read forwarding");
        tick(); resolve = 0; wb_valid = 0;
        assert(dut.entries_q[40].data == 200 && dut.entries_q[41].data == 101 &&
               !dut.entries_q[40].spec_valid && !dut.entries_q[41].spec_valid)
            else $fatal(1, "shadow promotion with arriving writeback");

        // Reallocate and overwrite speculatively. Wrong prediction must reveal
        // original data immediately and reject a wrong-path bypass/write.
        alloc_mask[43:40] = '1; tick(); alloc_mask = 0;
        wb_valid = '1; wb_spec = '1;
        for (int p = 0; p < 4; p++) wb_data[p] = 32'(300+p);
        tick(); wb_valid = 4'b1001;
        wb_spec = 4'b0001; wb_data[0] = 400; wb_data[3] = 403;
        resolve = 1; mispredict = 1; #1;
        assert(wb_accept == 4'b1000 && read_data[0] == 200 && read_data[1] == 101 &&
               read_data[2] == 102 && read_data[3] == 403)
            else $fatal(1, "squashed value entered read bypass / older write blocked");
        tick(); resolve = 0; mispredict = 0; wb_valid = 0; #1;
        assert(ready_bits[43:40] == 4'b1000 && read_data[0] == 200 && read_data[3] == 403)
            else $fatal(1, "squash must clear shadow readiness and preserve older result");
        for (int p = 40; p <= 43; p++) assert(!dut.entries_q[p].spec_valid)
            else $fatal(1, "shadow survived squash");

        // Allocation wins over writeback readiness in the same cycle.
        wb_valid = 1; wb_spec = 0; wb_data[0] = 500; alloc_mask[40] = 1; #1;
        assert(!dispatch_ready_bits[40]) else $fatal(1, "allocation did not win");
        tick(); wb_valid = 0; alloc_mask = 0;
        assert(!ready_bits[40]) else $fatal(1, "new allocation prematurely ready");

        // Reallocation clears any old shadow even before a subsequent writer.
        wb_valid = 1; wb_spec = 1; wb_data[0] = 600; tick(); wb_valid = 0;
        alloc_mask[40] = 1; tick(); alloc_mask = 0;
        assert(!ready_bits[40] && !dut.entries_q[40].spec_valid)
            else $fatal(1, "reallocated shadow retained");

        // p0 never accepts a write or allocation, including write-through.
        read_addr[0] = 0; wb_pdst[0] = 0; wb_valid = 1; wb_spec = 0;
        wb_data[0] = '1; alloc_mask[0] = 1; #1;
        assert(wb_accept == 0 && read_data[0] == 0 && ready_bits[0] && dispatch_ready_bits[0])
            else $fatal(1, "p0 is not hardwired");
        tick(); wb_valid = 0; alloc_mask = 0;

        // Write-through and storage agree on deterministic later-port priority.
        read_addr[0] = 45; wb_pdst[0] = 45; wb_pdst[3] = 45;
        wb_valid = 4'b1001; wb_data[0] = 700; wb_data[3] = 703; #1;
        assert(read_data[0] == 703) else $fatal(1, "write-through port priority");
        tick(); wb_valid = 0; #1;
        assert(read_data[0] == 703) else $fatal(1, "stored port priority");

        // Dispatch is blocked during resolution. Even if a stale allocation
        // mask is present, recovery must promote the shadow and keep it ready.
        wb_valid = 1; wb_spec = 1; wb_data[0] = 800; tick(); wb_valid = 0;
        resolve = 1; alloc_mask[45] = 1; #1;
        assert(dispatch_ready_bits[45]) else $fatal(1, "allocation incorrectly overrode resolution");
        tick(); resolve = 0; alloc_mask = 0; #1;
        assert(read_data[0] == 800 && ready_bits[45] && !dut.entries_q[45].spec_valid)
            else $fatal(1, "resolution/allocation priority");

        // Reset while populated rejects all current writers and clears data.
        rst_n = 0; wb_valid = '1; #1;
        assert(wb_accept == 0) else $fatal(1, "write accepted during reset");
        tick(); rst_n = 1; wb_valid = 0; #1;
        assert(read_data[0] == 0 && ready_bits == '1) else $fatal(1, "reset while populated");
        $display("PASS: combined PRF/readiness, accepted-write forwarding, allocation, speculation and recovery");
        $finish;
    end
    initial begin #3000; $fatal(1, "PRF test timeout"); end
endmodule
