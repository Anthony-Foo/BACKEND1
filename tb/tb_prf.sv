`timescale 1ns/1ps
// Data-array coverage complements tb_prf_ready_table's speculation and
// allocation/recovery priority tests. Uses the integrated 12R/4W configuration.
module tb_prf;
    import rv32_ooo_pkg::*;
    bit clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    phys_reg_t addr[12], dst[4];
    logic [31:0] data[12], wr_data[4], model[PHYS_REG_COUNT];
    logic [3:0] wr_valid, accepted;
    logic [PHYS_REG_COUNT-1:0] ready_bits, dispatch_ready;
    int checks = 0;
    physical_regfile dut(.clk_i(clk), .rst_ni(rst_n), .read_addr_i(addr), .read_data_o(data),
        .wb_valid_i(wr_valid), .wb_spec_i(4'b0), .wb_pdst_i(dst), .wb_data_i(wr_data),
        .wb_accept_o(accepted), .alloc_mask_i(64'b0), .branch_resolve_valid_i(1'b0),
        .branch_mispredict_i(1'b0), .ready_bits_o(ready_bits), .dispatch_ready_bits_o(dispatch_ready));
    task automatic check_reads;
        #1;
        for (int r = 0; r < 12; r++) begin
            logic [31:0] expected;
            expected = model[addr[r]];
            for (int w = 0; w < 4; w++)
                if (rst_n && wr_valid[w] && dst[w] != 0 && dst[w] == addr[r]) expected = wr_data[w];
            assert(data[r] === expected) else $fatal(1, "PRF data cycle=%0d read=%0d p=%0d", checks, r, addr[r]);
        end
        for (int w = 0; w < 4; w++)
            assert(accepted[w] == (rst_n && wr_valid[w] && dst[w] != 0)) else $fatal(1, "PRF acceptance");
        assert(ready_bits == '1 && dispatch_ready == '1) else $fatal(1, "PRF ready without allocation");
        checks++;
    endtask
    task automatic step;
        check_reads(); // Check combinational write-through before the clock.
        for (int w = 0; w < 4; w++)
            if (accepted[w]) model[dst[w]] = wr_data[w];
        if (!rst_n) foreach(model[p]) model[p] = 0;
        @(posedge clk); #1; wr_valid = 0;
        check_reads(); // And stored values after the write bus disappears.
        @(negedge clk);
    endtask
    initial begin
        wr_valid = 0;
        foreach(model[p]) model[p] = 0;
        foreach(addr[r]) addr[r] = phys_reg_t'(r);
        foreach(dst[w]) begin dst[w] = 0; wr_data[w] = 0; end
        @(posedge clk); #1; @(negedge clk); rst_n = 1;
        // Four-port writes cover all 64 addresses. Patterns include zero,
        // all ones, alternating bits, and each walking one and walking zero.
        for (int pattern = 0; pattern < 68; pattern++) begin
            logic [31:0] value;
            case(pattern)
                0: value = 0;
                1: value = '1;
                2: value = 32'haaaaaaaa;
                3: value = 32'h55555555;
                default: value = pattern < 36 ? (32'b1 << (pattern-4)) : ~(32'b1 << (pattern-36));
            endcase
            for (int base = 0; base < 64; base += 4) begin
                wr_valid = '1;
                foreach(dst[w]) begin dst[w] = phys_reg_t'(base+w); wr_data[w] = value; end
                foreach(addr[r]) addr[r] = phys_reg_t'(base+r%4);
                step();
            end
            // Every physical register is also observed through every read port.
            for (int p = 0; p < 64; p++) begin
                foreach(addr[r]) addr[r] = phys_reg_t'((p+r)%64);
                check_reads();
            end
            @(negedge clk);
        end
        // Colliding write tags exercise deterministic later-port priority;
        // invalid ports and p0 must not override stored or forwarded values.
        for (int c = 0; c < 500; c++) begin
            wr_valid = 4'($urandom);
            foreach(dst[w]) begin dst[w] = phys_reg_t'($urandom_range(0,63)); wr_data[w] = $urandom; end
            if (c%3 == 0) foreach(dst[w]) dst[w] = phys_reg_t'(c%64);
            foreach(addr[r]) addr[r] = r < 4 ? dst[r] : phys_reg_t'($urandom_range(0,63));
            step();
        end
        // Reset takes precedence even if all write ports are asserted.
        rst_n = 0; wr_valid = '1; step(); rst_n = 1;
        foreach(addr[r]) addr[r] = phys_reg_t'(r+40); check_reads();
        $display("PASS: PRF data, %0d checks x 12 reads, all addresses and walking-bit patterns", checks); $finish;
    end
    initial begin #50000; $fatal(1, "PRF data timeout"); end
endmodule
