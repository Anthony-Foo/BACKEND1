`timescale 1ns/1ps
// Execution-component fixture; picks are explicit. A controlled completion
// grant pause tests recovery independently of draining the ROB-indexed buffer.
// tb_backend_exec separately checks the actual, always-draining integration.
module tb_execution_pipeline;
    import rv32_ooo_pkg::*;
    import backend_pkg::*;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic [3:0] pick_v, pick_u, e_v, w_v, w_fire, w_u;
    logic [3:0] r_valid, r_spec, r_fire;
    renamed_uop_t r_uop[4];
    renamed_uop_t pick_uop [4], e_uop [4], w_uop [4];
    logic [31:0] e_a [4], e_b [4], value [4], next_pc [4];
    logic [31:0] w_value [4], w_next_pc [4];
    phys_reg_t read_tag [10], bypass_tag [8], write_tag [4];
    logic [31:0] read_data [10], bypass_base [8], operand [8], write_data [4];
    logic [3:0] write_valid, write_spec, write_accept;
    logic [PHYS_REG_COUNT-1:0] alloc_mask, ready_bits, dispatch_ready_bits;
    execution_result_t results [4];
    logic squash, clear_spec, resolve, mispredict;
    rob_tag_t resolved_tag;
    logic [31:0] resolved_pc;
    logic seed_valid;
    phys_reg_t seed_tag;
    logic [31:0] seed_value;
    logic completion_valid, completion_ready;
    execution_result_t completion;
    logic [RB_INPUTS-1:0] rb_valid;
    execution_result_t rb_input[RB_INPUTS], comp_packet[2];
    rb_entry_t rb_entries[ROB_ENTRY_COUNT];
    logic [ROB_ENTRY_COUNT-1:0] arb_grant, buffer_grant;
    logic [1:0] comp_valid;
    phys_reg_t comp_addr[2];
    logic [31:0] comp_data[2];
    int resolve_count = 0;

    for (genvar lane = 0; lane < 4; lane++) begin : g_lane
        backend_lane pipeline(
            .clk_i(clk), .rst_ni(rst_n), .squash_i(squash), .clear_spec_i(clear_spec),
            .pick_v_i(pick_v[lane]), .pick_u_i(pick_u[lane]), .pick_uop_i(pick_uop[lane]),
            .r_valid_o(r_valid[lane]), .r_spec_o(r_spec[lane]),
            .r_to_e_fire_o(r_fire[lane]), .r_uop_o(r_uop[lane]),
            .r_psrc1_o(read_tag[2*lane]), .r_psrc2_o(read_tag[2*lane+1]),
            .rs1_data_i(read_data[2*lane]), .rs2_data_i(read_data[2*lane+1]),
            .e_v_o(e_v[lane]), .e_uop_o(e_uop[lane]), .e_a_o(e_a[lane]), .e_b_o(e_b[lane]),
            .exec_value_i(value[lane]), .exec_next_pc_i(next_pc[lane]),
            .w_v_o(w_v[lane]), .w_fire_o(w_fire[lane]), .w_u_o(w_u[lane]),
            .w_uop_o(w_uop[lane]), .w_val_o(w_value[lane]), .w_next_pc_o(w_next_pc[lane]));
        assign bypass_tag[2*lane] = e_uop[lane].psrc1;
        assign bypass_tag[2*lane+1] = e_uop[lane].psrc2;
        assign bypass_base[2*lane] = e_a[lane];
        assign bypass_base[2*lane+1] = e_b[lane];
        if (lane < 3) begin : g_alu
            alu_unit alu(.uop_i(e_uop[lane].decoded), .rs1_i(operand[2*lane]),
                         .rs2_i(operand[2*lane+1]), .value_o(value[lane]));
            assign next_pc[lane] = 0;
        end else begin : g_branch
            branch_unit branch(.uop_i(e_uop[lane].decoded), .rs1_i(operand[2*lane]),
                .rs2_i(operand[2*lane+1]), .taken_o(), .next_pc_o(next_pc[lane]),
                .mispredict_o(), .link_o(value[lane]));
        end
        always_comb begin
            results[lane] = '0;
            results[lane].rob_tag = w_uop[lane].rob_tag;
            results[lane].writeback_valid = w_uop[lane].has_destination &&
                (w_uop[lane].pdst != 0) &&
                ((lane < 3) || w_uop[lane].decoded.branch_op == BR_JAL ||
                               w_uop[lane].decoded.branch_op == BR_JALR);
            results[lane].writeback_pdst = w_uop[lane].pdst;
            results[lane].value = results[lane].writeback_valid ? w_value[lane] : 0;
            results[lane].under_unresolved_branch = w_uop[lane].under_unresolved_branch;
        end
    end

    recovery_control recovery(.w_v_br_i(w_v[LANE_BR]), .w_uop_i(w_uop[LANE_BR]),
        .w_next_pc_i(w_next_pc[LANE_BR]), .branch_resolve_valid_o(resolve),
        .branch_mispredict_o(mispredict), .branch_result_tag_o(resolved_tag),
        .branch_result_pc_o(resolved_pc), .squash_o(squash), .clear_spec_o(clear_spec));

    // CDR write ports 0/1/2 plus memory port 3; JAL/JALR reserve port 2.
    always_comb begin
        for (int lane = 0; lane < 3; lane++) begin
            write_valid[lane] = w_fire[lane] && results[lane].writeback_valid;
            write_spec[lane] = results[lane].under_unresolved_branch;
            write_tag[lane] = results[lane].writeback_pdst;
            write_data[lane] = results[lane].value;
        end
        if (w_fire[LANE_BR] && results[LANE_BR].writeback_valid) begin
            write_valid[2] = 1;
            write_spec[2] = results[LANE_BR].under_unresolved_branch;
            write_tag[2] = results[LANE_BR].writeback_pdst;
            write_data[2] = results[LANE_BR].value;
        end
        write_valid[3] = seed_valid;
        write_spec[3] = 0;
        write_tag[3] = seed_tag;
        write_data[3] = seed_value;
    end
    physical_regfile #(.READ_PORTS(10), .WRITE_PORTS(4)) prf(
        .clk_i(clk), .rst_ni(rst_n), .read_addr_i(read_tag), .read_data_o(read_data),
        .wb_valid_i(write_valid), .wb_spec_i(write_spec),
        .wb_pdst_i(write_tag), .wb_data_i(write_data), .wb_accept_o(write_accept),
        .alloc_mask_i(alloc_mask), .branch_resolve_valid_i(resolve),
        .branch_mispredict_i(mispredict), .ready_bits_o(ready_bits),
        .dispatch_ready_bits_o(dispatch_ready_bits));
    bypass_network #(.READ_PORTS(8), .WRITE_PORTS(4)) bypass(
        .source_tag_i(bypass_tag), .prf_data_i(bypass_base), .wb_valid_i(write_accept),
        .wb_tag_i(write_tag), .wb_data_i(write_data), .operand_o(operand));
    // Buffer metadata only; completion data must be read back from the PRF.
    // Only branches enter this focused fixture's buffer. Full five-input
    // traffic and two-output draining are exercised in tb_backend_exec.
    always_comb begin
        rb_valid = '0;
        foreach(rb_input[p]) rb_input[p] = '0;
        rb_valid[LANE_BR] = w_fire[LANE_BR];
        rb_input[LANE_BR] = results[LANE_BR];
    end
    assign buffer_grant = completion_ready ? arb_grant : '0;
    assign read_tag[8] = comp_addr[0];
    assign read_tag[9] = comp_addr[1];
    assign comp_data[0] = read_data[8];
    assign comp_data[1] = read_data[9];
    assign completion_valid = comp_valid[0];
    assign completion = comp_packet[0];
    result_buffer branch_completion(.clk_i(clk), .rst_ni(rst_n),
        .branch_resolve_valid_i(resolve), .branch_mispredict_i(mispredict),
        .result_valid_i(rb_valid), .result_i(rb_input),
        .completion_grant_i(buffer_grant), .entry_o(rb_entries));
    completion_arbiter arbiter(.rst_ni(rst_n), .rob_head_tag_i(rob_tag_t'('0)),
        .entry_i(rb_entries), .completion_grant_o(arb_grant),
        .prf_read_addr_o(comp_addr), .prf_read_data_i(comp_data),
        .completion_valid_o(comp_valid), .completion_o(comp_packet));

    always @(posedge clk) if (rst_n) begin
        if (resolve) resolve_count++;
        assert(!(w_fire[2] && results[2].writeback_valid &&
                 w_fire[3] && results[3].writeback_valid))
            else $fatal(1, "test violated ALU2/jump write-port reservation");
        assert(!comp_valid[1]) else $fatal(1, "fixture expects only one outstanding branch");
    end

    function automatic renamed_uop_t alu_uop(input int tag, dest,
                                              input bit speculative = 0);
        renamed_uop_t u;
        u = '0;
        u.rob_tag = rob_tag_t'(ROB_TAG_W'(tag));
        u.decoded.uop_class = UOP_ALU;
        u.decoded.alu_op = ALU_ADD;
        u.decoded.operand_a_sel = OPA_RS1;
        u.decoded.operand_b_sel = OPB_RS2;
        u.psrc1 = 1; u.psrc2 = 2;
        u.pdst = phys_reg_t'(dest); u.has_destination = (dest != 0);
        u.under_unresolved_branch = speculative;
        return u;
    endfunction
    function automatic renamed_uop_t branch_uop(input int tag,
                                                  input bit predicted_correct);
        renamed_uop_t u;
        u = alu_uop(tag, 0);
        u.decoded.uop_class = UOP_BRANCH;
        u.decoded.branch_op = BR_BEQ;
        u.psrc1 = 1; u.psrc2 = 1;
        u.decoded.pc = 'h100; u.decoded.immediate = 16;
        u.decoded.predicted_next_pc = predicted_correct ? 'h110 : 'h104;
        return u;
    endfunction
    task automatic tick;
        @(posedge clk); #1;
    endtask
    task automatic idle;
        pick_v = 0; pick_u = 0;
    endtask
    task automatic drain;
        idle(); completion_ready = 1;
        repeat (4) tick();
    endtask

    initial begin
        pick_v = 0; pick_u = 0; seed_valid = 0; seed_tag = 0; seed_value = 0;
        completion_ready = 1;
        alloc_mask = '0;
        for (int lane = 0; lane < 4; lane++) pick_uop[lane] = '0;
        repeat (2) tick(); rst_n = 1;
        seed_valid = 1; seed_tag = 1; seed_value = 9; tick();
        seed_tag = 2; seed_value = 4; tick(); seed_valid = 0;

        // Three ALUs execute and preserve full tags independently.
        for (int lane = 0; lane < 3; lane++) pick_uop[lane] = alu_uop(16+lane, 40+lane);
        pick_uop[1].decoded.alu_op = ALU_SUB;
        pick_uop[2].decoded.alu_op = ALU_XOR;
        pick_v = 4'b0111;
        tick(); idle(); tick();
        assert(e_v == 4'b0111 && w_v == 0) else $fatal(1, "R/E latency");
        tick();
        assert(w_fire == 4'b0111 && w_value[0] == 13 && w_value[1] == 5 && w_value[2] == 13)
            else $fatal(1, "three simultaneous ALU results");
        for (int lane = 0; lane < 3; lane++)
            assert(results[lane].rob_tag == rob_tag_t'(ROB_TAG_W'(16+lane)))
                else $fatal(1, "ROB generation/index lost");
        drain();
        assert(prf.entries_q[40].data == 13 && prf.entries_q[41].data == 5 && prf.entries_q[42].data == 13)
            else $fatal(1, "ALU PRF writeback");

        // Consumer selected one cycle after producer: stale R value is
        // replaced by W->E bypass, with no extra ALU holding register.
        pick_uop[0] = alu_uop(20, 43); pick_v = 1; tick();
        pick_uop[0] = alu_uop(21, 44); pick_uop[0].psrc1 = 43;
        pick_uop[0].decoded.alu_op = ALU_SUB; tick(); idle(); tick();
        assert(value[0] == 9 && e_uop[0].rob_tag == rob_tag_t'(6'd21))
            else $fatal(1, "dependent ALU W->E forwarding");
        tick(); assert(w_fire[0] && w_value[0] == 9) else $fatal(1, "dependent result");
        drain();

        // Consumer selected two cycles after producer: R overlaps W. The
        // producer is gone from W by the consumer's E stage, so PRF write-through
        // must capture the value at R/E; the W->E bypass alone is insufficient.
        alloc_mask[58] = 1; alloc_mask[59] = 1; tick(); alloc_mask = 0;
        pick_uop[0] = alu_uop(22, 58); pick_v = 1; tick(); idle(); tick();
        pick_uop[1] = alu_uop(23, 59); pick_uop[1].psrc1 = 58;
        pick_uop[1].decoded.alu_op = ALU_SUB; pick_v = 2; tick(); idle();
        assert(w_fire[0] && read_data[2] == 13 && write_accept[0] &&
               !ready_bits[58] && dispatch_ready_bits[58])
            else $fatal(1, "R/W write-through or readiness interface");
        tick();
        assert(e_v[1] && !w_v[0] && value[1] == 9)
            else $fatal(1, "R-stage consumer captured stale data");
        tick(); assert(w_fire[1] && w_value[1] == 9) else $fatal(1, "R/W dependent result");
        drain();

        // Mispredict and a younger ALU in W together: retain older work,
        // suppress the younger PRF write/completion before the recovery edge.
        pick_uop[0] = alu_uop(62, 45);
        pick_uop[1] = alu_uop(0, 46, 1);
        pick_uop[3] = branch_uop(63, 0);
        pick_v = 4'b1011; pick_u = 4'b0010;
        completion_ready = 0;
        tick(); idle(); tick(); tick();
        assert(resolve && mispredict && squash && !clear_spec &&
               resolved_tag == rob_tag_t'(6'd63) && resolved_pc == 'h110 &&
               w_v[1] && !w_fire[1] && !write_valid[1] && w_fire[0] && w_fire[3])
            else $fatal(1, "same-cycle W recovery or full branch tag");
        tick();
        assert(!resolve && completion_valid && !completion.writeback_valid &&
               completion.rob_tag == rob_tag_t'(6'd63) &&
               prf.entries_q[45].data == 13 && prf.entries_q[46].data == 0)
            else $fatal(1, "branch completion / older PRF preservation");
        repeat (3) begin
            tick();
            assert(!resolve && completion_valid && completion.rob_tag == rob_tag_t'(6'd63))
                else $fatal(1, "resolution repeated while completion stalled");
        end
        assert(resolve_count == 1) else $fatal(1, "branch must resolve exactly once");
        drain();

        // Wrong-path instructions occupy R, E and incoming S on the recovery
        // edge. All must disappear before they can write back.
        pick_uop[3] = branch_uop(5, 0); pick_v = 8; tick();
        idle(); pick_uop[0] = alu_uop(6, 47, 1); pick_v = 1; pick_u = 1; tick();
        pick_uop[0] = alu_uop(7, 48, 1); tick();
        assert(squash && e_v[0] && w_v[3]) else $fatal(1, "recovery setup");
        // Early wakeup must not promise the result of an R-stage producer
        // killed on this recovery edge, even though raw R valid is still high.
        assert(r_valid[0] && r_spec[0] && !r_fire[0] && r_uop[0].rob_tag == rob_tag_t'(6'd7))
            else $fatal(1, "wrong-path R producer advertised early wakeup");
        pick_uop[0] = alu_uop(8, 49, 1); tick(); idle();
        repeat (3) begin tick(); assert(!w_fire[0]) else $fatal(1, "squashed stage escaped"); end
        assert(prf.entries_q[47].data == 0 && prf.entries_q[48].data == 0 && prf.entries_q[49].data == 0)
            else $fatal(1, "wrong-path register write");
        drain();

        // A correct prediction clears live u bits in W/E/R/S, even when the
        // copy inside the selected renamed_uop_t is stale.
        pick_uop[3] = branch_uop(10, 1);
        pick_uop[0] = alu_uop(11, 50, 1); pick_v = 9; pick_u = 1; tick();
        pick_v = 1; pick_uop[0] = alu_uop(12, 51, 1); tick();
        pick_uop[0] = alu_uop(13, 52, 1); tick();
        // The lane now registers the cleared u bit, so E/W still show u = 1 on the
        // resolve edge. The result buffer and PRF clear same-cycle arrivals themselves.
        assert(resolve && clear_spec && !squash && w_fire[0])
            else $fatal(1, "correct prediction setup");
        pick_uop[0] = alu_uop(14, 53, 1); tick(); idle();
        repeat (3) begin
            assert(w_fire[0] && !results[0].under_unresolved_branch)
                else $fatal(1, "speculation returned after correct prediction");
            tick();
        end
        drain();
        for (int p = 50; p <= 53; p++) assert(prf.entries_q[p].data == 13)
            else $fatal(1, "correct-path result lost");

        // JALR takes forwarded rs1 and writes PC+4 through shared port 2.
        pick_uop[0] = alu_uop(25, 54); pick_v = 1; tick();
        idle(); pick_uop[3] = branch_uop(26, 1);
        pick_uop[3].decoded.uop_class = UOP_JUMP;
        pick_uop[3].decoded.branch_op = BR_JALR;
        pick_uop[3].decoded.immediate = 2;
        pick_uop[3].decoded.predicted_next_pc = 14;
        pick_uop[3].psrc1 = 54;
        pick_uop[3].pdst = 55; pick_uop[3].has_destination = 1;
        pick_v = 8; tick(); idle(); tick();
        assert(next_pc[3] == 14) else $fatal(1, "JALR forwarded base or low-bit clearing");
        tick();
        assert(resolve && !mispredict && resolved_pc == 14 && write_valid[2] &&
               write_tag[2] == 55 && write_data[2] == 'h104)
            else $fatal(1, "JALR link/shared port");
        tick();
        assert(completion_valid && completion.writeback_valid && completion.value == 'h104 &&
               completion.rob_tag == rob_tag_t'(6'd26) && prf.entries_q[55].data == 'h104)
            else $fatal(1, "JALR completion packet");
        drain();

        // JAL x0 still completes and resolves, with no PRF write.
        pick_uop[3] = branch_uop(30, 1);
        pick_uop[3].decoded.uop_class = UOP_JUMP;
        pick_uop[3].decoded.branch_op = BR_JAL;
        pick_v = 8; tick(); idle(); tick(); tick();
        assert(resolve && !mispredict && !write_valid[2] && w_fire[3])
            else $fatal(1, "JAL x0 completion/resolve");
        tick(); assert(completion_valid && !completion.writeback_valid)
            else $fatal(1, "JAL x0 ROB completion missing");
        drain();

        // Exercise the merged PRF's shadow storage with real ALU results.
        // Both results finish before the older branch resolves. A consumer
        // reads speculative data after its producer has left the bypass bus.
        seed_valid = 1; seed_tag = 56; seed_value = 77; tick();
        seed_tag = 57; seed_value = 88; tick(); seed_valid = 0;
        alloc_mask[56] = 1; alloc_mask[57] = 1; tick(); alloc_mask = 0;
        pick_uop[0] = alu_uop(41, 56, 1); pick_v = 1; pick_u = 1;
        tick(); idle(); tick(); tick();
        assert(write_spec[0] && write_accept[0]) else $fatal(1, "speculative ALU write metadata");
        tick();
        assert(prf.entries_q[56].data == 77 && prf.entries_q[56].spec_valid && ready_bits[56])
            else $fatal(1, "speculative result replaced committed PRF data");
        pick_uop[1] = alu_uop(42, 57, 1); pick_uop[1].psrc1 = 56;
        pick_uop[1].decoded.alu_op = ALU_SUB; pick_v = 2; pick_u = 2;
        tick(); idle(); tick(); tick();
        assert(w_fire[1] && w_value[1] == 9) else $fatal(1, "consumer missed shadow PRF value");
        tick();
        assert(prf.entries_q[57].data == 88 && prf.entries_q[57].spec_valid)
            else $fatal(1, "dependent speculative result not isolated");
        pick_uop[3] = branch_uop(40, 1); pick_v = 8; tick(); idle(); tick(); tick();
        assert(clear_spec) else $fatal(1, "correct branch did not clear speculation");
        tick();
        assert(prf.entries_q[56].data == 13 && prf.entries_q[57].data == 9 &&
               !prf.entries_q[56].spec_valid && !prf.entries_q[57].spec_valid)
            else $fatal(1, "correct resolution did not promote speculative ALU results");
        drain();

        // Repeat with a wrong prediction. Already-buffered speculative data
        // must disappear while the prior PRF values are preserved.
        alloc_mask[56] = 1; tick(); alloc_mask = 0;
        pick_uop[2] = alu_uop(45, 56, 1); pick_uop[2].decoded.alu_op = ALU_SUB;
        pick_v = 4; pick_u = 4; tick(); idle(); tick(); tick(); tick();
        assert(prf.entries_q[56].spec_valid && prf.entries_q[56].spec_data == 5)
            else $fatal(1, "speculative rollback setup");
        pick_uop[3] = branch_uop(44, 0); pick_v = 8; tick(); idle(); tick(); tick();
        assert(squash) else $fatal(1, "wrong branch did not squash");
        tick();
        assert(prf.entries_q[56].data == 13 && !prf.entries_q[56].spec_valid && !ready_bits[56])
            else $fatal(1, "wrong prediction corrupted PRF data or retained readiness");
        drain();
        // Reset with work in flight removes all valid stages.
        pick_uop[0] = alu_uop(31, 56); pick_v = 1; tick(); idle();
        rst_n = 0; tick(); rst_n = 1; tick();
        assert(w_v == 0 && e_v == 0 && r_valid == 0 && r_fire == 0 && !resolve && !completion_valid)
            else $fatal(1, "reset did not invalidate execution path");
        $display("PASS: execution pipeline (3 ALUs, combined PRF, W->E and W->R forwarding, speculative storage, branch recovery)");
        $finish;
    end
    initial begin #10000; $fatal(1, "execution pipeline timeout"); end
endmodule
