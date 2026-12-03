`timescale 1ns/1ps

module tb_prf_ready_table;
    import rv32_ooo_pkg::*;

    logic clk_i = 0, rst_ni = 0;
    phys_reg_t [11:0] read_addr_i;
    wire phys_reg_t read_addr_port [12];
    logic [31:0] read_data_o[12];
    logic [3:0] wb_valid_i, wb_spec_i, wb_accept_o;
    phys_reg_t [3:0] wb_pdst_i;
    logic [3:0][31:0] wb_data_i;
    wire phys_reg_t wb_pdst_port [4];
    wire [31:0] wb_data_port [4];
    logic [PHYS_REG_COUNT-1:0] alloc_mask_i, ready_bits_o, dispatch_ready_bits_o;
    logic branch_resolve_valid_i, branch_mispredict_i;
    for (genvar r = 0; r < 12; r++) begin : gen_read_inputs
        assign read_addr_port[r] = read_addr_i[r];
    end
    for (genvar w = 0; w < 4; w++) begin : gen_write_inputs
        assign wb_pdst_port[w] = wb_pdst_i[w];
        assign wb_data_port[w] = wb_data_i[w];
    end

    physical_regfile dut (
        .clk_i(clk_i),
        .rst_ni(rst_ni),
        .read_addr_i(read_addr_port),
        .read_data_o(read_data_o),
        .wb_valid_i(wb_valid_i),
        .wb_spec_i(wb_spec_i),
        .wb_pdst_i(wb_pdst_port),
        .wb_data_i(wb_data_port),
        .wb_accept_o(wb_accept_o),
        .alloc_mask_i(alloc_mask_i),
        .branch_resolve_valid_i(branch_resolve_valid_i),
        .branch_mispredict_i(branch_mispredict_i),
        .ready_bits_o(ready_bits_o),
        .dispatch_ready_bits_o(dispatch_ready_bits_o)
    );

    int checks = 0;

    task automatic check(input logic ok, input string message);
        for (int r = 0; r < 12; r++) begin
            if (dut.read_addr_i[r] !== read_addr_i[r])
                $fatal(1, "Read address port %0d: TB=%0d DUT=%0d", r,
                       read_addr_i[r], dut.read_addr_i[r]);
        end
        for (int w = 0; w < 4; w++) begin
            if (dut.wb_pdst_i[w] !== wb_pdst_i[w] ||
                dut.wb_data_i[w] !== wb_data_i[w])
                $fatal(1, "Write port %0d: TB pdst=%0d data=%h DUT pdst=%0d data=%h",
                       w, wb_pdst_i[w], wb_data_i[w],
                       dut.wb_pdst_i[w], dut.wb_data_i[w]);
        end
        if (ok !== 1'b1) begin
            $display("DEBUG: rst=%b wb_valid=%b wb_spec=%b wb_accept=%b alloc=%h",
                     rst_ni, wb_valid_i, wb_spec_i, wb_accept_o, alloc_mask_i);
            $display("DEBUG: ready=%h dispatch_ready=%h resolve=%b mispredict=%b",
                     ready_bits_o, dispatch_ready_bits_o,
                     branch_resolve_valid_i, branch_mispredict_i);
            $fatal(1, "[%0t] FAIL (check %0d): %s", $time, checks + 1, message);
        end
        checks++;
    endtask

    task automatic finish_test(input string name);
        $display("PASS %s (%0d checks)", name, checks);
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
        wb_valid_i = 0;
        wb_spec_i = 0;
        wb_pdst_i = '0;
        wb_data_i = '0;
        alloc_mask_i = 0;
        branch_resolve_valid_i = 0;
        branch_mispredict_i = 0;
    endtask

    task automatic wr(input int p, d, input logic [31:0] value, input bit spec = 0);
        wb_valid_i[p] = 1;
        wb_pdst_i[p] = phys_reg_t'(d);
        wb_data_i[p] = value;
        wb_spec_i[p] = spec;
    endtask

    task automatic alloc(input int a, input int b = 0);
        alloc_mask_i[a] = 1;
        alloc_mask_i[b] = 1;
        #1;
        check(!dispatch_ready_bits_o[a] && dispatch_ready_bits_o[0],"allocation visible before edge and P0 ready");
        tick();
        alloc_mask_i = 0;
        #1;
        check(!ready_bits_o[a],"allocation committed");
    endtask

    initial begin
        $display("CASE: reset and initial data");
        idle();
        read_addr_i = '0;
        tick();
        rst_ni = 1;
        #1;
        check(ready_bits_o === '1, "all ready after reset");
        for (int n = 0; n < 64; n++) begin
            read_addr_i[0] = phys_reg_t'(n);
            #1;
            check(read_data_o[0] === 0, "main reset data");
        end


        $display("CASE: allocation, writeback, and P0");
        alloc(40, 41);
        read_addr_i[0] = 40;
        read_addr_i[1] = 41;
        wr(0, 40, 123);
        wr(1, 41, 456);
        wr(2, 0, 999);
        #1;
        check(wb_accept_o == 4'b0011 && dispatch_ready_bits_o[40] && !ready_bits_o[40],"same-cycle WB readiness + P0 reject");
        tick();
        idle();
        #1;
        check(read_data_o[0] == 123 && read_data_o[1] == 456, "two independent writes");


        $display("CASE: register reuse and correct branch resolution");
        alloc(40, 42);
        check(!ready_bits_o[40],"reallocated old value unready");
        wr(0, 40, 789, 1);
        tick();
        idle();
        #1;
        check(ready_bits_o[40] && read_data_o[0] == 789, "spec value visible");
        branch_resolve_valid_i = 1;
        branch_mispredict_i = 0;
        wr(1, 42, 222, 1);
        tick();
        idle();
        #1;
        read_addr_i[2] = 42;
        #1;
        check(read_data_o[0] == 789 && read_data_o[2] == 222 && ready_bits_o[42],"promotion and same-cycle spec write");
        
        
        $display("CASE: misprediction and simultaneous writeback");
        alloc(45);
        alloc(43, 44);
        read_addr_i[3] = 43;
        read_addr_i[4] = 44;
        wr(0, 43, 333, 1);
        tick();
        idle();
        branch_resolve_valid_i = 1;
        branch_mispredict_i = 1;
        wr(1, 44, 444, 1);
        wr(2, 45, 555, 0);
        #1;
        check(wb_accept_o == 4'b0100, "squash rejects only spec writes");
        check(!dispatch_ready_bits_o[43] && !dispatch_ready_bits_o[44],"wrong-path readiness cleared");
        tick();
        idle();
        read_addr_i[5] = 45;
        #1;
        check(!ready_bits_o[43] && !ready_bits_o[44] && ready_bits_o[45] && read_data_o[5] == 555, "squash leaves older write");
        check(read_data_o[0] == 789, "promoted data survived later squash");


        $display("CASE: four simultaneous writes after recovery");
        alloc(43, 44);
        alloc(46, 47);
        wr(0, 43, 1001);
        wr(1, 44, 1002);
        wr(2, 46, 1003);
        wr(3, 47, 1004);
        tick();
        idle();
        read_addr_i[6] = 46;
        read_addr_i[7] = 47;
        #1;
        check(read_data_o[3] == 1001 && read_data_o[4] == 1002 && read_data_o[6] == 1003 && read_data_o[7] == 1004, "four independent WB ports");
        for (int p = 0; p < 12; p++)
            read_addr_i[p] = phys_reg_t'(43 + (p % 2));
        #1;
        for (int p = 0; p < 12; p++)
            check(read_data_o[p] === (p % 2 == 0 ? 32'd1001 : 32'd1002),
                  $sformatf("read port %0d", p));
        read_addr_i[8] = 0;
        #1;
        check(read_data_o[8] === 0 && ready_bits_o[0],"P0 permanent zero");

        $display("CASE: same-cycle writeback forwarding");
        idle();
        alloc(48, 49);
        alloc(50, 51);

        for (int w = 0; w < 4; w++)
            wr(w, 48 + w, 1000 + w);

        for (int offset = 0; offset < 4; offset++) begin
            for (int r = 0; r < 12; r++)
                read_addr_i[r] = phys_reg_t'(48 + (r + offset) % 4);
            #1;
            for (int r = 0; r < 12; r++)
                check(read_data_o[r] === (32'd1000 + (r + offset) % 4),
                    "same-cycle WB data forwarding");
        end

        tick();
        idle();
        #1;


        rst_ni = 0;
        tick();
        check(ready_bits_o === '1 && read_data_o[0] === 0, "reset after activity");
        finish_test("PRF");
    end

    // Simulation watchdog.
    initial begin
        #10_000_000;
        $fatal(1, "Testbench watchdog expired");
    end
endmodule
