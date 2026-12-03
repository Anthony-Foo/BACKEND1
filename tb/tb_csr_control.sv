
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
        input logic [3:0]  tag
    );
        renamed_uop_t u;
        u = '0;
        u.decoded.uop_class   = UOP_CSR;
        u.decoded.csr_cmd     = cmd;
        u.decoded.csr_address = addr;
        u.decoded.rs1         = rs1_num;
        u.rob_tag.index       = tag;
        u.pdst                = 6'd20;
        u.has_destination     = 1'b1;
        return u;
    endfunction

    // Send one CSR request for one cycle (set, wait, undo)
    task automatic send_csr(input renamed_uop_t uop, input logic [31:0] rs1_val);
        req_valid_i = 1'b1;
        req_uop_i   = uop;
        rs1_value_i = rs1_val;
        @(negedge clk_i);
        req_valid_i = 1'b0;
    endtask

    // Frontend retires one instruction for one cycle (set, wait, undo)
    task automatic retire(input logic [3:0] tag);
        retire_valid_i     = 1'b1;
        retire_tag_i       = '0;
        retire_tag_i.index = tag;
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
        send_csr(mk_csr(CSR_RS, CSR_ACC_LENGTH, 5'd0, 4'd1), 32'hFFFF_FFFF);
        assert (result_valid_o && result_o.value == 32'd0)
            else $fatal(1, "Read: expected old LENGTH value 0");
        assert (!csr_busy_o)
            else $fatal(1, "Read: rs1 = x0 must not queue a write");

        // ---------- Test 3: RW write waits for retire ----------
        // csrrw LENGTH, value 784, tag 3. Result = old value 0. length_o stays 0
        // and csr_busy_o = 1 until retire(3). One cycle after retire: 784, busy 0.
        send_csr(mk_csr(CSR_RW, CSR_ACC_LENGTH, 5'd5, 4'd3), 32'd784);
        assert (result_valid_o && result_o.value == 32'd0 && result_o.rob_tag.index == 4'd3)
            else $fatal(1, "Write: expected old LENGTH value 0");
        assert (csr_busy_o)
            else $fatal(1, "Write: expected write added to queue");
        repeat (2) @(negedge clk_i);
        assert (length_o == 32'd0)
            else $fatal(1, "Write: expected old LENGTH value 0 to hold");
        retire(4'd3);
        assert (length_o == 32'd784 && !csr_busy_o)
            else $fatal(1, "Write: expected LENGTH value 784");
        
        // ---------- Test 4: RS sets bits, RC clears bits (MEMORY_LOCATION) ----------
        // RW 0x1000, retire. RS 0x00F0, retire -> 0x10F0. RC 0x1000, retire -> 0x00F0.
        send_csr(mk_csr(CSR_RW, CSR_ACC_MEMORY_LOCATION, 5'd6, 4'd4), 32'h1000);
        assert (result_valid_o && result_o.value == 32'd0 && result_o.rob_tag.index == 4'd4)
            else $fatal(1, "Write 2: expected old MEMORY_LOCATION value 0");
        retire(4'd4);
        assert (memory_location_o == 32'h1000)
            else $fatal(1, "Write 2: expected MEMORY_LOCATION value 0x1000");
        
        send_csr(mk_csr(CSR_RS, CSR_ACC_MEMORY_LOCATION, 5'd6, 4'd5), 32'h00F0);
        assert (result_valid_o && result_o.value == 32'h1000 && result_o.rob_tag.index == 4'd5)
            else $fatal(1, "Set: expected old MEMORY_LOCATION value 0x1000");
        retire(4'd5);
        assert (memory_location_o == 32'h10F0)
            else $fatal(1, "Set: expected MEMORY_LOCATION value 0x10F0");

        send_csr(mk_csr(CSR_RC, CSR_ACC_MEMORY_LOCATION, 5'd6, 4'd6), 32'h1000);
        assert (result_valid_o && result_o.value == 32'h10F0 && result_o.rob_tag.index == 4'd6)
            else $fatal(1, "Clear: expected old MEMORY_LOCATION value 0x10F0");
        retire(4'd6);
        assert (memory_location_o == 32'hF0)
            else $fatal(1, "Clear: expected MEMORY_LOCATION value 0x00F0");

        // ---------- Test 5: ACTIVATE waits for LSU to drain ----------
        // lsu_busy_i = 1. RW ACTIVATE = 1, retire. activate_o stays 0 while busy.
        // Drop lsu_busy_i -> activate_o goes 1 next cycle.
        lsu_busy_i = 1'b1;
        send_csr(mk_csr(CSR_RW, CSR_ACC_ACTIVATE, 5'd7, 4'd7), 32'd1);
        assert (result_valid_o && result_o.value == 32'd0 && result_o.rob_tag.index == 4'd7)
            else $fatal(1, "Activate: expected old ACTIVATE value 0");
        retire(4'd7);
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
        send_csr(mk_csr(CSR_RS, CSR_ACC_ACTIVATE, 5'd0, 4'd8), 32'hFFFF_FFFF);
        assert (result_valid_o && result_o.value == 32'd2 && !csr_busy_o)
            else $fatal(1, "Activate Error: expected return value 2");

        $display("PASS: csr_control");
        $finish;
    end
endmodule
