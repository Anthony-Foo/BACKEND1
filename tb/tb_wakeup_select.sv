`timescale 1ns/1ps

module tb_wakeup_select #(
    parameter int unsigned IQ_DEPTH = 8
);
    import rv32_ooo_pkg::*;

    localparam int unsigned IQ_IDX_W = $clog2(IQ_DEPTH);

    logic [IQ_DEPTH-1:0] valid_i;
    logic [IQ_DEPTH-1:0] src1_ready_i;
    logic [IQ_DEPTH-1:0] src2_ready_i;
    rob_tag_t rob_tag_i [IQ_DEPTH];
    uop_class_e uop_class_i [IQ_DEPTH];
    rob_tag_t rob_head_tag_i;

    logic [2:0] alu_ready_i;
    logic branch_ready_i;
    logic mem_ready_i;
    logic csr_ready_i;

    logic [IQ_DEPTH-1:0] issue_grant_o;
    logic [1:0] issue_valid_o;
    logic [IQ_IDX_W-1:0] issue_idx_o [2];

    wakeup_select #(.IQ_DEPTH(IQ_DEPTH)) dut (
        .valid_i(valid_i),
        .src1_ready_i(src1_ready_i),
        .src2_ready_i(src2_ready_i),
        .rob_tag_i(rob_tag_i),
        .uop_class_i(uop_class_i),
        .rob_head_tag_i(rob_head_tag_i),
        .alu_ready_i(alu_ready_i),
        .branch_ready_i(branch_ready_i),
        .mem_ready_i(mem_ready_i),
        .csr_ready_i(csr_ready_i),
        .issue_grant_o(issue_grant_o),
        .issue_valid_o(issue_valid_o),
        .issue_idx_o(issue_idx_o)
    );

    // Flattened ROB tag: generation bits followed by index bits.
    function automatic rob_tag_t tag(input int unsigned flat);
        return rob_tag_t'(ROB_TAG_W'(flat));
    endfunction

    task automatic reset_inputs();
        valid_i         = '0;
        src1_ready_i    = '0;
        src2_ready_i    = '0;
        rob_head_tag_i  = tag(0);
        alu_ready_i     = '0;
        branch_ready_i  = 1'b0;
        mem_ready_i     = 1'b0;
        csr_ready_i     = 1'b0;
        for (int i = 0; i < IQ_DEPTH; i++) begin
            rob_tag_i[i]   = '0;
            uop_class_i[i] = UOP_INVALID;
        end
    endtask

    task automatic add_entry(
        input int idx,
        input int unsigned flat_rob_tag,
        input uop_class_e cls,
        input bit r1 = 1'b1,
        input bit r2 = 1'b1
    );
        valid_i[idx]      = 1'b1;
        src1_ready_i[idx] = r1;
        src2_ready_i[idx] = r2;
        rob_tag_i[idx]    = tag(flat_rob_tag);
        uop_class_i[idx]  = cls;
    endtask

    // Check both the grant mask and the ORDERED issue slots.
    // Pass -1 for an unused issue slot.
    task automatic expect_issue(
        input string test_name,
        input int first_idx,
        input int second_idx
    );
        logic [IQ_DEPTH-1:0] expected_grant;
        logic [1:0] expected_valid;

        expected_grant = '0;
        expected_valid = '0;
        if (first_idx >= 0) begin
            expected_grant[first_idx] = 1'b1;
            expected_valid[0] = 1'b1;
        end
        if (second_idx >= 0) begin
            expected_grant[second_idx] = 1'b1;
            expected_valid[1] = 1'b1;
        end

        // Combinational DUT: allow the outputs to settle.
        #1;

        if (issue_grant_o !== expected_grant)
            $fatal(1, "%s: grant=%b, expected=%b",
                   test_name, issue_grant_o, expected_grant);

        if (issue_valid_o !== expected_valid)
            $fatal(1, "%s: issue_valid=%b, expected=%b",
                   test_name, issue_valid_o, expected_valid);

        if (first_idx >= 0 && issue_idx_o[0] !== IQ_IDX_W'(first_idx))
            $fatal(1, "%s: issue_idx[0]=%0d, expected=%0d",
                   test_name, issue_idx_o[0], first_idx);

        if (second_idx >= 0 && issue_idx_o[1] !== IQ_IDX_W'(second_idx))
            $fatal(1, "%s: issue_idx[1]=%0d, expected=%0d",
                   test_name, issue_idx_o[1], second_idx);

        $display("PASS: %-46s grant=%b valid=%b", test_name,
                 issue_grant_o, issue_valid_o);
    endtask

    initial begin
        if (IQ_DEPTH < 8)
            $fatal(1, "This testbench requires IQ_DEPTH >= 8");

        $display("Testing wakeup_select with IQ_DEPTH=%0d", IQ_DEPTH);

        // 1. No valid IQ entries.
        reset_inputs();
        alu_ready_i = 3'b111;
        branch_ready_i = 1'b1;
        mem_ready_i = 1'b1;
        csr_ready_i = 1'b1;
        expect_issue("empty queue", -1, -1);

        // 2. Single ALU instruction.
        reset_inputs();
        alu_ready_i = 3'b001;
        add_entry(5, 4, UOP_ALU);
        expect_issue("one ready ALU", 5, -1);

        // 3. Two ALUs: selection is by ROB age, not IQ index.
        reset_inputs();
        alu_ready_i = 3'b011;
        add_entry(1, 5, UOP_ALU);
        add_entry(6, 2, UOP_ALU);
        expect_issue("two ALUs, older is at higher IQ index", 6, 1);

        // 4. Three eligible instructions: issue only the two oldest.
        reset_inputs();
        alu_ready_i = 3'b111;
        add_entry(0, 8, UOP_ALU);
        add_entry(3, 3, UOP_ALU);
        add_entry(5, 6, UOP_ALU);
        expect_issue("three ALUs, two oldest win", 3, 5);

        // 5. Only one ALU is free; a younger load uses second slot.
        reset_inputs();
        alu_ready_i = 3'b001;
        mem_ready_i = 1'b1;
        add_entry(0, 1, UOP_ALU);
        add_entry(1, 2, UOP_ALU);
        add_entry(2, 3, UOP_LOAD);
        expect_issue("ALU conflict: select load as second", 0, 2);

        // 6. A source-1 dependency blocks the oldest instruction.
        reset_inputs();
        alu_ready_i = 3'b111;
        add_entry(0, 1, UOP_ALU, 1'b0, 1'b1);
        add_entry(1, 2, UOP_ALU);
        add_entry(2, 3, UOP_ALU);
        expect_issue("unready source 1 is skipped", 1, 2);

        // 7. A source-2 dependency also blocks issue.
        reset_inputs();
        alu_ready_i = 3'b111;
        add_entry(0, 1, UOP_ALU, 1'b1, 1'b0);
        add_entry(1, 2, UOP_ALU);
        expect_issue("unready source 2 is skipped", 1, -1);

        // 8. All units busy: no grant, even though operands are ready.
        reset_inputs();
        add_entry(0, 1, UOP_ALU);
        add_entry(1, 2, UOP_LOAD);
        add_entry(2, 3, UOP_BRANCH);
        expect_issue("all execution units busy", -1, -1);

        // 9. Branch and jump share one branch resource.
        reset_inputs();
        branch_ready_i = 1'b1;
        add_entry(1, 2, UOP_BRANCH);
        add_entry(4, 1, UOP_JUMP);
        expect_issue("branch and jump compete for one unit", 4, -1);

        // 10. Loads and stores share one memory resource.
        reset_inputs();
        mem_ready_i = 1'b1;
        add_entry(2, 3, UOP_STORE);
        add_entry(7, 1, UOP_LOAD);
        expect_issue("load and store compete for one unit", 7, -1);

        // 11. CSR and ALU can issue together.
        reset_inputs();
        alu_ready_i = 3'b001;
        csr_ready_i = 1'b1;
        add_entry(0, 3, UOP_CSR);
        add_entry(6, 1, UOP_ALU);
        expect_issue("CSR and ALU issue together", 6, 0);

        // 12. Modular ROB age calculation across 6-bit tag wraparound.
        // Head=62: tag63 age1, tag0 age2, tag1 age3.
        reset_inputs();
        rob_head_tag_i = tag(62);
        alu_ready_i = 3'b111;
        add_entry(3, 1,  UOP_ALU);
        add_entry(4, 63, UOP_ALU);
        add_entry(7, 0,  UOP_ALU);
        expect_issue("ROB tag wraparound (62,63,0,1)", 4, 7);

        // 13. Ensure entries at the highest index are considered.
        reset_inputs();
        alu_ready_i = 3'b011;
        add_entry(0, 4, UOP_ALU);
        add_entry(IQ_DEPTH-1, 2, UOP_ALU);
        expect_issue("highest IQ index is selectable", IQ_DEPTH-1, 0);

        // 14. Invalid operation class must not issue.
        reset_inputs();
        alu_ready_i = 3'b111;
        add_entry(0, 1, UOP_INVALID);
        add_entry(1, 2, UOP_ALU);
        expect_issue("invalid operation class is excluded", 1, -1);

        // 15. Combinational response to ALU availability changes.
        reset_inputs();
        alu_ready_i = 3'b001;
        add_entry(2, 1, UOP_ALU);
        add_entry(6, 2, UOP_ALU);
        expect_issue("one available ALU", 2, -1);
        alu_ready_i = 3'b101;
        expect_issue("two available ALUs", 2, 6);

        // 16. No instruction may be selected twice.
        reset_inputs();
        alu_ready_i = 3'b111;
        add_entry(0, 1, UOP_ALU);
        expect_issue("one entry cannot occupy both issue slots", 0, -1);

        $display("ALL WAKEUP_SELECT TESTS PASSED (IQ_DEPTH=%0d)", IQ_DEPTH);
        $finish;
    end
endmodule
