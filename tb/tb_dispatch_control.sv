`timescale 1ns/1ps
module tb_dispatch_control;
    import rv32_ooo_pkg::*;
    lane_count_t offered, accepted;
    logic [3:0] free_slots;
    logic branch_resolve;
    dispatch_control #(.IQ_DEPTH(8)) dut (
        .dispatch_count_i(offered), .free_slots_i(free_slots),
        .branch_resolve_valid_i(branch_resolve), .dispatch_accept_count_o(accepted)
    );
    task automatic check(input logic [3:0] free_n, input lane_count_t offered_n,
                         input logic branch_n, input lane_count_t expected);
        free_slots=free_n; offered=offered_n; branch_resolve=branch_n;
        #1;
        assert(accepted==expected) else $fatal(1,"free=%0d offered=%0d got=%0d expected=%0d",free_n,offered_n,accepted,expected);
    endtask
    initial begin
        check(8,2,0,2);
        check(1,2,0,1);
        check(0,2,0,0);
        check(1,1,0,1);
        check(8,2,1,0);
        $display("PASS: dispatch_control prefix acceptance");
        $finish;
    end
endmodule
