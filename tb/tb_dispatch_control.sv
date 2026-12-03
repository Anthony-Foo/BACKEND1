`timescale 1ns/1ps
module tb_dispatch_control;
    wire done8, done16;
    dispatch_checker #(.DEPTH(8)) d8(done8);
    dispatch_checker #(.DEPTH(16)) d16(done16);
    initial begin
        wait(done8 && done16);
        $display("PASS: dispatch, 208 combinations across depths 8 and 16");
        $finish;
    end
    initial begin #1000; $fatal(1, "dispatch timeout"); end
endmodule
// Enumerate all control inputs for both the default and integrated depths.
module dispatch_checker #(parameter int DEPTH = 16)(output bit done);
    import rv32_ooo_pkg::*;
    lane_count_t offered, accepted;
    logic [$clog2(DEPTH+1)-1:0] free_slots;
    logic resolve;
    dispatch_control #(.IQ_DEPTH(DEPTH)) dut(
        .dispatch_count_i(offered), .free_slots_i(free_slots),
        .branch_resolve_valid_i(resolve), .dispatch_accept_count_o(accepted));
    initial begin
        done = 0;
        // Count=3 checks defensive clamping; normal dispatch offers <=2.
        // Recovery must block dispatch even when the entire IQ is free.
        for (int recovery = 0; recovery < 2; recovery++)
            for (int slots = 0; slots <= DEPTH; slots++)
                for (int count = 0; count < 4; count++) begin
                    int expected;
                    resolve = 1'(recovery); free_slots = $bits(free_slots)'(slots);
                    offered = lane_count_t'(count);
                    expected = (recovery != 0) ? 0 : ((slots < count) ? slots : count);
                    if (expected > 2) expected = 2;
                    #1;
                    assert(int'(accepted) == expected)
                        else $fatal(1, "dispatch depth=%0d free=%0d offered=%0d recovery=%0d", DEPTH, slots, count, recovery);
                end
        done = 1;
    end
endmodule
