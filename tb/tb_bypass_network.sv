`timescale 1ns/1ps
module tb_bypass_network;
    import rv32_ooo_pkg::*;
    phys_reg_t src[10], dst[4];
    logic [31:0] base[10], data[4], operand[10];
    logic [3:0] valid;
    int checks = 0;
    bypass_network #(.READ_PORTS(10), .WRITE_PORTS(4)) dut(.source_tag_i(src), .prf_data_i(base),
        .wb_valid_i(valid), .wb_tag_i(dst), .wb_data_i(data), .operand_o(operand));
    task automatic check;
        #1;
        foreach(src[r]) begin
            logic [31:0] expected;
            bit found;
            expected = src[r] == 0 ? 0 : base[r]; found = 0;
            // Search from highest priority, independently of DUT's overwrites.
            for (int p = 3; p >= 0; p--)
                if (!found && valid[p] && src[r] != 0 && dst[p] == src[r]) begin
                    expected = data[p]; found = 1;
                end
            assert(operand[r] === expected) else $fatal(1, "bypass case=%0d read=%0d", checks, r);
        end
        checks++;
    endtask
    initial begin
        // Every tag, all 16 write-valid masks, and every read port. All writes
        // target the same tag to test priority, disabled ports and p0 immunity.
        for (int tag = 0; tag < 64; tag++) begin
            foreach(src[r]) begin src[r] = phys_reg_t'(tag); base[r] = 32'hdead0000+32'(r); end
            foreach(dst[p]) begin dst[p] = phys_reg_t'(tag); data[p] = 32'hface0000+32'(p); end
            for (int mask = 0; mask < 16; mask++) begin valid = 4'(mask); check(); end
        end
        // Independent tags cover unmatched PRF fallback and simultaneous
        // forwarding from different writers into both operands of every lane.
        for (int c = 0; c < 500; c++) begin
            valid = 4'($urandom);
            foreach(dst[p]) begin dst[p] = phys_reg_t'($urandom_range(0,63)); data[p] = $urandom; end
            foreach(src[r]) begin src[r] = r < 4 ? dst[r] : phys_reg_t'($urandom_range(0,63)); base[r] = $urandom; end
            check();
        end
        $display("PASS: bypass, %0d cases x 10 operand ports", checks); $finish;
    end
    initial begin #5000; $fatal(1, "bypass timeout"); end
endmodule
