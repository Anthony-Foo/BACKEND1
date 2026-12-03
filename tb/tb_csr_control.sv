`timescale 1ns/1ps
module tb_csr_control;
    import rv32_ooo_pkg::*;
    import accelerator_pkg::*;

    logic clk_i = 1'b0;
    always #5 clk_i = ~clk_i;

    // DUT signals
    logic              rst_ni;
    logic              req_valid_i;
    renamed_uop_t      req_uop_i;
    logic [XLEN-1:0]   rs1_value_i;
    logic              lsu_busy_i;
    logic              retire_valid_i;
    rob_tag_t          retire_tag_i;
    logic              result_valid_o;
    execution_result_t result_o;
    logic              csr_busy_o;
    logic              activate_o;
    logic [31:0]       memory_location_o;
    logic [31:0]       length_o;
    logic              done_i;
    logic              error_i;

    csr_control dut (
        .clk_i(clk_i),
        .rst_ni(rst_ni),
        .req_valid_i(req_valid_i),
        .req_uop_i(req_uop_i),
        .rs1_value_i(rs1_value_i),
        .lsu_busy_i(lsu_busy_i),
        .retire_valid_i(retire_valid_i),
        .retire_tag_i(retire_tag_i),
        .result_valid_o(result_valid_o),
        .result_o(result_o),
        .csr_busy_o(csr_busy_o),
        .activate_o(activate_o),
        .memory_location_o(memory_location_o),
        .length_o(length_o),
        .done_i(done_i),
        .error_i(error_i)
    );

    // Waveform dump (build/csr/csr_control.vcd)
    initial begin
        $dumpfile("build/csr/csr_control.vcd");
        $dumpvars(0, tb_csr_control);
    end

    // Build a CSR uop. rs1_num is the register NUMBER (0 = x0), which decides
    // whether RS/RC write. The register's VALUE goes on rs1_value_i separately.
    function automatic renamed_uop_t mk_csr(
        input csr_cmd_e    cmd,
        input logic [11:0] addr,
        input arch_reg_t   rs1_num,
        input logic [ROB_TAG_W-1:0] tag
    );
        renamed_uop_t u;
        u = '0;
        u.decoded.uop_class   = UOP_CSR;
        u.decoded.csr_cmd     = cmd;
        u.decoded.csr_address = addr;
        u.decoded.rs1         = rs1_num;
        u.rob_tag             = rob_tag_t'(tag);
        u.pdst                = 6'd20;
        u.has_destination     = 1'b1;
        return u;
    endfunction

    // Send one CSR request for one cycle (set, wait, undo)
    task automatic send_csr(input renamed_uop_t uop, input logic [31:0] rs1_val);
        assert(!csr_busy_o) else $fatal(1, "test violated serialized CSR issue contract");
        req_valid_i = 1'b1;
        req_uop_i   = uop;
        rs1_value_i = rs1_val;
        @(negedge clk_i);
        req_valid_i = 1'b0;
        // Every request, including read-only and rd=x0, produces exactly one
        // result carrying the complete ROB tag and destination metadata.
        assert(result_valid_o && result_o.rob_tag == uop.rob_tag &&
            result_o.writeback_valid == uop.has_destination && result_o.writeback_pdst == uop.pdst &&
            !result_o.under_unresolved_branch) else $fatal(1, "CSR result metadata");
    endtask

    // Frontend retires one instruction for one cycle (set, wait, undo)
    task automatic retire(input logic [ROB_TAG_W-1:0] tag);
        retire_valid_i     = 1'b1;
        retire_tag_i       = rob_tag_t'(tag);
        @(negedge clk_i);
        retire_valid_i = 1'b0;
    endtask

    initial begin
        // ---------- Test 1: reset ----------
        rst_ni         = 1'b0;
        req_valid_i    = 1'b0;
        req_uop_i      = '0;
        rs1_value_i    = '0;
        lsu_busy_i     = 1'b0;
        retire_valid_i = 1'b0;
        retire_tag_i   = '0;
        done_i         = 1'b0;
        error_i        = 1'b0;
        repeat (2) @(negedge clk_i);
        rst_ni = 1'b1;
        assert (!activate_o && memory_location_o == 0 && length_o == 0 && !csr_busy_o && !result_valid_o)
            else $fatal(1, "Reset: CSRs should be 0 and unit idle");

        // ---------- Test 2: read only (csrrs x5, LENGTH, x0) ----------
        // RS with rs1 = x0 must NOT write. Result = old value (0), next cycle.
        send_csr(mk_csr(CSR_RS, CSR_ACC_LENGTH, 5'd0, 6'd1), 32'hFFFF_FFFF);
        assert (result_valid_o && result_o.value == 32'd0)
            else $fatal(1, "Read: expected old LENGTH value 0");
        assert (!csr_busy_o)
            else $fatal(1, "Read: rs1 = x0 must not queue a write");

        // ---------- Test 3: RW write waits for retire ----------
        // csrrw LENGTH, value 784, tag 3. Result = old value 0. length_o stays 0
        // and csr_busy_o = 1 until retire(3). One cycle after retire: 784, busy 0.
        send_csr(mk_csr(CSR_RW, CSR_ACC_LENGTH, 5'd5, 6'd3), 32'd784);
        assert (result_valid_o && result_o.value == 32'd0 && result_o.rob_tag == rob_tag_t'(6'd3))
            else $fatal(1, "Write: expected old LENGTH value 0");
        assert (csr_busy_o)
            else $fatal(1, "Write: expected write added to queue");
        repeat (2) @(negedge clk_i);
        assert (length_o == 32'd0)
            else $fatal(1, "Write: expected old LENGTH value 0 to hold");
        retire(6'd3);
        assert (length_o == 32'd784 && !csr_busy_o)
            else $fatal(1, "Write: expected LENGTH value 784");
        
        // ---------- Test 4: RS sets bits, RC clears bits (MEMORY_LOCATION) ----------
        // RW 0x1000, retire. RS 0x00F0, retire -> 0x10F0. RC 0x1000, retire -> 0x00F0.
        send_csr(mk_csr(CSR_RW, CSR_ACC_MEMORY_LOCATION, 5'd6, 6'd4), 32'h1000);
        assert (result_valid_o && result_o.value == 32'd0 && result_o.rob_tag == rob_tag_t'(6'd4))
            else $fatal(1, "Write 2: expected old MEMORY_LOCATION value 0");
        retire(6'd4);
        assert (memory_location_o == 32'h1000)
            else $fatal(1, "Write 2: expected MEMORY_LOCATION value 0x1000");
        
        send_csr(mk_csr(CSR_RS, CSR_ACC_MEMORY_LOCATION, 5'd6, 6'd5), 32'h00F0);
        assert (result_valid_o && result_o.value == 32'h1000 && result_o.rob_tag == rob_tag_t'(6'd5))
            else $fatal(1, "Set: expected old MEMORY_LOCATION value 0x1000");
        retire(6'd5);
        assert (memory_location_o == 32'h10F0)
            else $fatal(1, "Set: expected MEMORY_LOCATION value 0x10F0");

        send_csr(mk_csr(CSR_RC, CSR_ACC_MEMORY_LOCATION, 5'd6, 6'd6), 32'h1000);
        assert (result_valid_o && result_o.value == 32'h10F0 && result_o.rob_tag == rob_tag_t'(6'd6))
            else $fatal(1, "Clear: expected old MEMORY_LOCATION value 0x10F0");
        retire(6'd6);
        assert (memory_location_o == 32'hF0)
            else $fatal(1, "Clear: expected MEMORY_LOCATION value 0x00F0");

        // ---------- Test 5: ACTIVATE waits for LSU to drain ----------
        // lsu_busy_i = 1. RW ACTIVATE = 1, retire. activate_o stays 0 while busy.
        // Drop lsu_busy_i -> activate_o goes 1 next cycle.
        lsu_busy_i = 1'b1;
        send_csr(mk_csr(CSR_RW, CSR_ACC_ACTIVATE, 5'd7, 6'd7), 32'd1);
        assert (result_valid_o && result_o.value == 32'd0 && result_o.rob_tag == rob_tag_t'(6'd7))
            else $fatal(1, "Activate: expected old ACTIVATE value 0");
        retire(6'd7);
        assert (activate_o == 1'b0 && csr_busy_o)
            else $fatal(1, "Activate: expected ACTIVATE value 0 to hold");
        repeat (2) @(negedge clk_i);
        assert (activate_o == 1'b0 && csr_busy_o)
            else $fatal(1, "Activate: expected ACTIVATE value 0 to hold");
        lsu_busy_i = 1'b0;
        @(negedge clk_i);
        assert (activate_o == 1'b1 && !csr_busy_o)
            else $fatal(1, "Activate: expected ACTIVATE value 1");

        // ---------- Test 6: accelerator done with error ----------
        // done_i = 1, error_i = 1 for one cycle -> activate_o = 0.
        // Read ACTIVATE: result value should be 2'b10 (running 0, error 1).
        done_i  = 1'b1;
        error_i = 1'b1;
        @(negedge clk_i);
        done_i  = 1'b0;
        error_i = 1'b0;
        assert (activate_o == 0)
            else $fatal(1, "Activate Error: expected ACTIVATE value 0");
        send_csr(mk_csr(CSR_RS, CSR_ACC_ACTIVATE, 5'd0, 6'd8), 32'hFFFF_FFFF);
        assert (result_valid_o && result_o.value == 32'd2 && !csr_busy_o)
            else $fatal(1, "Activate Error: expected return value 2");

        // ---------- Test 7: all immediate forms and all 32 zimm values ----------
        // Immediate operands must ignore the supplied register VALUE and use
        // zero-extended 5-bit zimm. RS/RC zimm=0 are read-only; RW still writes.
        for (int command = 0; command < 3; command++) begin
            for (int z = 0; z < 32; z++) begin
                renamed_uop_t u;
                logic [31:0] before_value, wanted, operand_value;
                before_value = length_o; operand_value = 32'(z);
                u = mk_csr(CSR_RW, CSR_ACC_LENGTH, 5'd0, 6'd35);
                case(command)
                    0: begin u.decoded.csr_cmd = CSR_RW; wanted = operand_value; end
                    1: begin u.decoded.csr_cmd = CSR_RS; wanted = before_value | operand_value; end
                    2: begin u.decoded.csr_cmd = CSR_RC; wanted = before_value & ~operand_value; end
                endcase
                u.decoded.csr_uses_immediate = 1; u.decoded.csr_immediate = 5'(operand_value);
                send_csr(u, 32'hdeadbeef);
                assert(result_o.value == before_value && length_o == before_value)
                    else $fatal(1, "immediate old value / premature side effect");
                assert(csr_busy_o == (command == 0 || z != 0)) else $fatal(1, "immediate write suppression");
                // Same index with the wrong generation must NOT commit.
                if (csr_busy_o) begin
                    retire(6'd19);
                    assert(csr_busy_o && length_o == before_value) else $fatal(1, "CSR ignored retirement generation");
                    retire(6'd36);
                    assert(csr_busy_o && length_o == before_value) else $fatal(1, "wrong retirement index");
                    retire(6'd35);
                end else @(negedge clk_i);
                assert(length_o == wanted && !csr_busy_o && !result_valid_o)
                    else $fatal(1, "immediate commit / repeated result pulse");
            end
        end
        // ---------- Test 8: register-number rules and nonwriting destination ----------
        // A nonzero register NUMBER containing zero still queues RS/RC writes;
        // x0 suppresses RS/RC even if its supplied value is deliberately nonzero.
        for (int clear_bits = 0; clear_bits < 2; clear_bits++) begin
            renamed_uop_t u;
            u = mk_csr(clear_bits != 0 ? CSR_RC : CSR_RS, CSR_ACC_LENGTH, 0, 6'd63);
            u.pdst = 0; u.has_destination = 0;
            send_csr(u, '1);
            assert(!csr_busy_o && result_o.value == length_o && !result_o.writeback_valid)
                else $fatal(1, "register x0 read-only / rd=x0");
            u.decoded.rs1 = 5'd7; send_csr(u, 0);
            assert(csr_busy_o) else $fatal(1, "zero register value wrongly suppressed CSR write");
            retire(6'd63);
        end
        send_csr(mk_csr(CSR_RW, CSR_ACC_LENGTH, 0, 6'd0), 0); retire(6'd0);
        assert(length_o == 0) else $fatal(1, "CSRRW x0 must write zero");
        // Unsupported addresses currently return zero without pending writes;
        // this backend block does not implement illegal-instruction traps.
        send_csr(mk_csr(CSR_RW, 12'hfff, 1, 6'd1), '1);
        assert(!csr_busy_o && result_o.value == 0) else $fatal(1, "unsupported CSR behavior");

        // ---------- Test 9: ACTIVATE lifecycle and successful completion ----------
        // Idle done/error must not alter status. LSU idle alone cannot launch a
        // job before retirement. Writes while running do not restart/stop it.
        done_i = 1; error_i = 0; @(negedge clk_i); done_i = 0;
        send_csr(mk_csr(CSR_RS, CSR_ACC_ACTIVATE, 0, 6'd2), 0);
        assert(result_o.value == 2) else $fatal(1, "done while idle changed status");
        send_csr(mk_csr(CSR_RW, CSR_ACC_ACTIVATE, 1, 6'd3), 1);
        repeat(3) @(negedge clk_i);
        assert(!activate_o && csr_busy_o && !result_valid_o) else $fatal(1, "ACTIVATE before retire / repeated completion");
        retire(6'd3); assert(activate_o) else $fatal(1, "ACTIVATE launch");
        send_csr(mk_csr(CSR_RW, CSR_ACC_ACTIVATE, 1, 6'd4), 0); retire(6'd4);
        assert(activate_o) else $fatal(1, "write while active interrupted job");
        done_i = 1; error_i = 0; @(negedge clk_i); done_i = 0;
        send_csr(mk_csr(CSR_RS, CSR_ACC_ACTIVATE, 0, 6'd5), 0);
        assert(result_o.value == 0 && !activate_o) else $fatal(1, "successful accelerator completion");

        // ---------- Test 10: reset discards pending and retired-but-blocked writes ----------
        for (int retired = 0; retired < 2; retired++) begin
            lsu_busy_i = 1;
            send_csr(mk_csr(CSR_RW, CSR_ACC_ACTIVATE, 1, 6'd6), 1);
            if (retired != 0) retire(6'd6);
            rst_ni = 0; @(negedge clk_i); rst_ni = 1; lsu_busy_i = 0;
            repeat(2) @(negedge clk_i);
            assert(!activate_o && !csr_busy_o && !result_valid_o && length_o == 0 && memory_location_o == 0)
                else $fatal(1, "reset retained CSR state or pending side effect");
        end
        // Reset while actively running clears run/status and configuration.
        send_csr(mk_csr(CSR_RW, CSR_ACC_ACTIVATE, 1, 6'd7), 1); retire(6'd7);
        assert(activate_o) else $fatal(1, "active reset setup");
        rst_ni = 0; @(negedge clk_i); rst_ni = 1; @(negedge clk_i);
        assert(!activate_o && !csr_busy_o && !result_valid_o) else $fatal(1, "reset while running");
        $display("PASS: csr_control, 10 scenario groups, all 96 immediate command/operand combinations");
        $finish;
    end
    initial begin #10000; $fatal(1, "csr_control timeout"); end
endmodule
