// Execution half of the backend: everything after an instruction is picked.
// Picks come in as ports, so this can be tested on its own without the scheduler.
// Lanes 0-2 are ALUs, lane 3 is the branch unit, lane 4 is memory/CSR.

module backend_exec
  import rv32_ooo_pkg::*;
  import backend_pkg::*;
(
    input  logic clk_i,
    input  logic rst_ni,

    // From the scheduler (one pick per lane per cycle)
    input  logic         pick_v_i   [NUM_LANES],
    input  logic         pick_u_i   [NUM_LANES],   // Live u bit from the IQ
    input  renamed_uop_t pick_uop_i [NUM_LANES],

    // Destination registers of instructions accepted at dispatch
    input  logic [PHYS_REG_COUNT-1:0] alloc_mask_i,

    // To the scheduler
    output logic [PHYS_REG_COUNT-1:0] ready_bits_o,          // Ready bits for wakeup
    output logic [PHYS_REG_COUNT-1:0] dispatch_ready_bits_o, // Ready bits for same-cycle dispatch
    output logic                      mem_ready_o,           // HIGH if a load/store can be picked
    output logic                      csr_ready_o,           // HIGH if a CSR can be picked

    // Early wakeup info from the ALU lanes' R stage (to wakeup_select)
    output logic [2:0]                early_r_valid_o,
    output logic [2:0]                early_r_to_e_fire_o,
    output renamed_uop_t              early_r_uop_o [3],
    output logic [2:0]                early_e_valid_o,
    output renamed_uop_t              early_e_uop_o [3],

    // PRF writes this cycle (to wakeup_select for late wakeup)
    output logic [PRF_WRITE_PORTS-1:0] prf_wb_valid_o,
    output phys_reg_t                  prf_wb_pdst_o [PRF_WRITE_PORTS],

    // Branch recovery (to the IQ and frontend)
    output logic squash_o,
    output logic clear_spec_o,

    // To / from the frontend
    input  rob_tag_t          rob_head_tag_i,
    input  logic              retire_valid_i,
    input  rob_tag_t          retire_tag_i,

    output logic              branch_resolve_valid_o,
    output logic              branch_mispredict_o,
    output rob_tag_t          branch_result_tag_o,
    output logic [XLEN-1:0]   branch_result_pc_o,

    output logic              completion_valid_0_o,
    output execution_result_t completion_0_o,
    output logic              completion_valid_1_o,
    output execution_result_t completion_1_o,

    // To / from the memory team and accelerator
    backend_memory_if.backend mem,
    csr_accelerator_if.csr    accel
);

    // ---------- PRF and bypass signals ----------
    // Read ports: lane n uses 2n and 2n+1, memory lane uses 8 and 9, completion uses 10 and 11
    // Write ports: ALU lanes use 0-2 (branch shares 2), memory/CSR uses 3
    phys_reg_t                  prf_raddr [PRF_READ_PORTS];
    logic [XLEN-1:0]            prf_rdata [PRF_READ_PORTS];
    logic [PRF_WRITE_PORTS-1:0] wb_valid, wb_spec, wb_accept;
    phys_reg_t                  wb_pdst [PRF_WRITE_PORTS];
    logic [XLEN-1:0]            wb_data [PRF_WRITE_PORTS];

    // Bypass has 2 operands per lane (10 total)
    localparam int unsigned BYP_PORTS = 2 * NUM_LANES;
    phys_reg_t       byp_tag  [BYP_PORTS];   // Source register for each operand
    logic [XLEN-1:0] byp_base [BYP_PORTS];   // Value read from the PRF
    logic [XLEN-1:0] byp_out  [BYP_PORTS];   // Final operand after forwarding

    // Write port 3 is used by CSR results and load results (set further down)
    logic            wr3_valid;
    phys_reg_t       wr3_pdst;
    logic [XLEN-1:0] wr3_data;

    // ---------- Execution lanes (ALU0, ALU1, ALU2, branch) ----------
    logic              x_e_valid   [NUM_EXEC_LANES];
    renamed_uop_t      x_e_uop     [NUM_EXEC_LANES];   // Instruction at E
    logic [XLEN-1:0]   x_value     [NUM_EXEC_LANES];   // ALU or branch result
    logic [XLEN-1:0]   x_next_pc   [NUM_EXEC_LANES];   // Branch target
    logic              x_w_v       [NUM_EXEC_LANES];   // W valid before squash
    logic              x_w_fire    [NUM_EXEC_LANES];   // W valid after squash
    renamed_uop_t      x_w_uop     [NUM_EXEC_LANES];
    logic [XLEN-1:0]   x_w_val     [NUM_EXEC_LANES];
    logic [XLEN-1:0]   x_w_next_pc [NUM_EXEC_LANES];
    execution_result_t x_res       [NUM_EXEC_LANES];   // Result sent to PRF and completion
    logic              x_r_valid   [NUM_EXEC_LANES];   // Instruction in R
    logic              x_r_fire    [NUM_EXEC_LANES];   // Instruction moving from R to E
    renamed_uop_t      x_r_uop     [NUM_EXEC_LANES];   // Instruction in R


    // Instantiate one pipeline lane per execution unit
    for (genvar n = 0; n < NUM_EXEC_LANES; n++) begin : g_lane
        backend_lane u_lane (
            .clk_i          (clk_i),
            .rst_ni         (rst_ni),
            .squash_i       (squash_o),
            .clear_spec_i   (clear_spec_o),
            .pick_v_i       (pick_v_i[n]),
            .pick_u_i       (pick_u_i[n]),
            .pick_uop_i     (pick_uop_i[n]),
            .r_valid_o      (x_r_valid[n]),
            .r_spec_o       (),
            .r_to_e_fire_o  (x_r_fire[n]),
            .r_uop_o        (x_r_uop[n]),
            .r_psrc1_o      (prf_raddr[2*n]),
            .r_psrc2_o      (prf_raddr[2*n+1]),
            .rs1_data_i     (prf_rdata[2*n]),
            .rs2_data_i     (prf_rdata[2*n+1]),
            .e_v_o          (x_e_valid[n]),
            .e_uop_o        (x_e_uop[n]),
            .e_a_o          (byp_base[2*n]),
            .e_b_o          (byp_base[2*n+1]),
            .exec_value_i   (x_value[n]),
            .exec_next_pc_i (x_next_pc[n]),
            .w_v_o          (x_w_v[n]),
            .w_fire_o       (x_w_fire[n]),
            .w_u_o          (),
            .w_uop_o        (x_w_uop[n]),
            .w_val_o        (x_w_val[n]),
            .w_next_pc_o    (x_w_next_pc[n])
        );

        // Send this lane's source registers to the bypass
        assign byp_tag[2*n]   = x_e_uop[n].psrc1;
        assign byp_tag[2*n+1] = x_e_uop[n].psrc2;

        // Branch unit on lane 3, ALU on lanes 0-2
        if (n == LANE_BR) begin : g_branch
            branch_unit u_branch (
                .uop_i        (x_e_uop[n].decoded),
                .rs1_i        (byp_out[2*n]),
                .rs2_i        (byp_out[2*n+1]),
                .taken_o      (),
                .next_pc_o    (x_next_pc[n]),
                .mispredict_o (),
                .link_o       (x_value[n])        // PC+4 for JAL/JALR
            );
        end else begin : g_alu
            alu_unit u_alu (
                .uop_i   (x_e_uop[n].decoded),
                .rs1_i   (byp_out[2*n]),
                .rs2_i   (byp_out[2*n+1]),
                .value_o (x_value[n])
            );
            assign x_next_pc[n] = '0;
        end

        // Build the result (branches only write rd for JAL/JALR)
        always_comb begin
            x_res[n]                         = '0;
            x_res[n].rob_tag                 = x_w_uop[n].rob_tag;
            x_res[n].writeback_valid         = x_w_uop[n].has_destination && (x_w_uop[n].pdst != '0) &&
                                               ((n != LANE_BR) ||
                                                (x_w_uop[n].decoded.branch_op == BR_JAL) ||
                                                (x_w_uop[n].decoded.branch_op == BR_JALR));
            x_res[n].writeback_pdst          = x_w_uop[n].pdst;
            x_res[n].value                   = x_w_val[n];
            x_res[n].under_unresolved_branch = x_w_uop[n].under_unresolved_branch;
        end
    end

    // Send the ALU lanes' R stage to wakeup_select (early wakeup)
    for (genvar n = 0; n < 3; n++) begin : g_early
        assign early_r_valid_o[n]     = x_r_valid[n];
        assign early_r_to_e_fire_o[n] = x_r_fire[n];
        assign early_r_uop_o[n]       = x_r_uop[n];
        assign early_e_valid_o[n]     = x_e_valid[n];
        assign early_e_uop_o[n]       = x_e_uop[n];
    end

    // ---------- Branch recovery ----------
    // Instantiate recovery control, fed by the branch lane at W
    recovery_control u_recovery (
        .w_v_br_i               (rst_ni && x_w_v[LANE_BR]),        // Raw valid, before the W gate
        .w_uop_i                (x_w_uop[LANE_BR]),
        .w_next_pc_i            (x_w_next_pc[LANE_BR]),
        .branch_resolve_valid_o (branch_resolve_valid_o),
        .branch_mispredict_o    (branch_mispredict_o),
        .branch_result_tag_o    (branch_result_tag_o),
        .branch_result_pc_o     (branch_result_pc_o),
        .squash_o               (squash_o),
        .clear_spec_o           (clear_spec_o)
    );

    // ---------- PRF and bypass ----------
    // Compute PRF write ports
    always_comb begin
        for (int p = 0; p < PRF_WRITE_PORTS; p++) begin
            wb_valid[p] = 1'b0;
            wb_spec[p]  = 1'b0;
            wb_pdst[p]  = '0;
            wb_data[p]  = '0;
        end
        // Execution lanes write on wr_port(n), branch shares port 2 with ALU2
        for (int n = 0; n < NUM_EXEC_LANES; n++) begin
            if (x_w_fire[n] && x_res[n].writeback_valid) begin
                wb_valid[wr_port(n)] = 1'b1;
                wb_spec[wr_port(n)]  = x_res[n].under_unresolved_branch;
                wb_pdst[wr_port(n)]  = x_res[n].writeback_pdst;
                wb_data[wr_port(n)]  = x_res[n].value;
            end
        end
        // Port 3: CSR or load result
        wb_valid[WR_MEM] = wr3_valid;
        wb_pdst[WR_MEM]  = wr3_pdst;
        wb_data[WR_MEM]  = wr3_data;
    end

    // Instantiate PRF (also holds the ready bits)
    physical_regfile #(
        .READ_PORTS  (PRF_READ_PORTS),
        .WRITE_PORTS (PRF_WRITE_PORTS)
    ) u_prf (
        .clk_i                  (clk_i),
        .rst_ni                 (rst_ni),
        .read_addr_i            (prf_raddr),
        .read_data_o            (prf_rdata),
        .wb_valid_i             (wb_valid),
        .wb_spec_i              (wb_spec),
        .wb_pdst_i              (wb_pdst),
        .wb_data_i              (wb_data),
        .wb_accept_o            (wb_accept),
        .alloc_mask_i           (alloc_mask_i),
        .branch_resolve_valid_i (branch_resolve_valid_o),
        .branch_mispredict_i    (branch_mispredict_o),
        .ready_bits_o           (ready_bits_o),
        .dispatch_ready_bits_o  (dispatch_ready_bits_o)
    );

    // Instantiate bypass network
    bypass_network #(
        .READ_PORTS  (BYP_PORTS),
        .WRITE_PORTS (PRF_WRITE_PORTS)
    ) u_bypass (
        .source_tag_i (byp_tag),
        .prf_data_i   (byp_base),
        .wb_valid_i   (wb_accept),
        .wb_tag_i     (wb_pdst),
        .wb_data_i    (wb_data),
        .operand_o    (byp_out)
    );

    // Send accepted PRF writes to wakeup_select (late wakeup)
    assign prf_wb_valid_o = wb_accept;
    assign prf_wb_pdst_o  = wb_pdst;

    // ---------- Memory/CSR lane ----------
    logic            mem_e_v;               // Instruction valid
    renamed_uop_t    mem_e_uop;             // The instruction package
    logic [XLEN-1:0] mem_a, mem_b;          // Operand values
    logic            is_csr;                // CSR or load/store?

    // Operands come from the bypass (ports 8 and 9)
    assign mem_a = byp_out[RD_MEM_A];
    assign mem_b = byp_out[RD_MEM_B];
    assign byp_tag[RD_MEM_A] = mem_e_uop.psrc1;
    assign byp_tag[RD_MEM_B] = mem_e_uop.psrc2;

    // CSRs go to csr_control, loads/stores go to memory_issue
    assign is_csr = (mem_e_uop.decoded.uop_class == UOP_CSR);

    // Instantiate memory/CSR pipeline lane
    backend_lane u_mem_lane (
        .clk_i          (clk_i),
        .rst_ni         (rst_ni),
        .squash_i       (squash_o),
        .clear_spec_i   (clear_spec_o),

        .pick_v_i       (pick_v_i   [LANE_MEM]),
        .pick_u_i       (pick_u_i   [LANE_MEM]),
        .pick_uop_i     (pick_uop_i [LANE_MEM]),
        .r_valid_o      ( ),
        .r_spec_o       ( ),
        .r_to_e_fire_o  ( ),
        .r_uop_o        ( ),

        .r_psrc1_o      (prf_raddr[RD_MEM_A]),
        .r_psrc2_o      (prf_raddr[RD_MEM_B]),
        .rs1_data_i     (prf_rdata[RD_MEM_A]),
        .rs2_data_i     (prf_rdata[RD_MEM_B]),

        .e_v_o          (mem_e_v),
        .e_uop_o        (mem_e_uop),
        .e_a_o          (byp_base[RD_MEM_A]),
        .e_b_o          (byp_base[RD_MEM_B]),
        .exec_value_i   ('0),   // Nothing is computed on this lane
        .exec_next_pc_i ('0),

        .w_v_o          ( ),   // Unused, results come from
        .w_fire_o       ( ),   // memory_issue and csr_control
        .w_u_o          ( ),
        .w_uop_o        ( ),
        .w_val_o        ( ),
        .w_next_pc_o    ( )
    );

    // Loads/stores wait in memory_issue until the LSU takes them
    logic mi_busy;

    // Instantiate memory issue unit
    memory_issue u_memory_issue (
        .clk_i         (clk_i),
        .rst_ni        (rst_ni),
        .in_valid_i    (mem_e_v && !is_csr),   // Valid load/store at E
        .in_uop_i      (mem_e_uop),
        .in_s1_i       (mem_a),
        .in_s2_i       (mem_b),
        .issue_valid_o (mem.issue_valid),
        .issue_uop_o   (mem.issue_uop),
        .source_1_o    (mem.source_1),
        .source_2_o    (mem.source_2),
        .issue_ready_i (mem.issue_ready),
        .busy_o        (mi_busy)
    );

    // CSRs read and write the accelerator registers through csr_control
    logic              csr_busy;
    logic              csr_res_v;   // CSR result (old value) valid
    execution_result_t csr_res;     // CSR result (old value)

    // Instantiate CSR control unit
    csr_control u_csr_control (
        .clk_i             (clk_i),
        .rst_ni            (rst_ni),
        .req_valid_i       (mem_e_v && is_csr),   // Valid CSR at E
        .req_uop_i         (mem_e_uop),
        .rs1_value_i       (mem_a),
        .lsu_busy_i        (mem.busy),   // ACTIVATE waits until stores drain
        .retire_valid_i    (retire_valid_i),
        .retire_tag_i      (retire_tag_i),
        .result_valid_o    (csr_res_v),
        .result_o          (csr_res),
        .csr_busy_o        (csr_busy),
        .activate_o        (accel.activate),
        .memory_location_o (accel.memory_location),
        .length_o          (accel.length),
        .done_i            (accel.done),
        .error_i           (accel.error)
    );

    // HIGH if a memory/CSR instruction is in R or E (on its way to memory_issue / csr_control)
    logic mem_in_r, mem_in_e;

    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            mem_in_r <= 1'b0;
            mem_in_e <= 1'b0;
        end else begin
            mem_in_r <= (pick_v_i[LANE_MEM]);   // Picked this cycle, in R next cycle
            mem_in_e <= mem_in_r;   // R moves to E
        end
    end

    // Only allow a new pick when nothing is in the way, so memory_issue never drops an instruction.
    // Loads/stores also wait while a CSR write is pending, so new stores can't keep ACTIVATE waiting.
    assign mem_ready_o = (!mi_busy && !csr_busy && !mem_in_r && !mem_in_e);
    assign csr_ready_o = (!csr_busy && !mem_in_r && !mem_in_e);

    // ---------- Completion ----------
    // Results are stored in the result buffer by ROB entry. Their values are already
    // in the PRF, so the arbiter reads them back on ports 10 and 11 when completing.
    logic [RB_INPUTS-1:0]       rb_valid;
    execution_result_t          rb_result  [RB_INPUTS];
    rb_entry_t                  rb_entries [ROB_ENTRY_COUNT];
    logic [ROB_ENTRY_COUNT-1:0] rb_grant;
    phys_reg_t                  comp_raddr [2];
    logic [XLEN-1:0]            comp_rdata [2];
    logic [1:0]                 comp_valid;
    execution_result_t          comp_result [2];

    // Every execution lane instruction that leaves W completes (branches too)
    for (genvar n = 0; n < NUM_EXEC_LANES; n++) begin : g_rb_in
        assign rb_valid[n]  = x_w_fire[n];
        assign rb_result[n] = x_res[n];
    end

    // Memory/CSR input takes either the CSR result or the LSU result.
    // If both arrive in the same cycle, the CSR goes first (its result only lasts
    // one cycle) and the LSU holds its result until mem.result_ready is HIGH.
    logic mem_res_take;   // HIGH when an LSU result is accepted
    assign rb_valid[LANE_MEM]  = csr_res_v || mem_res_take;
    assign rb_result[LANE_MEM] = csr_res_v ? csr_res : mem.result;
    assign mem.result_ready    = !csr_res_v;   // Buffer has a slot for every ROB entry
    assign mem_res_take        = mem.result_valid && mem.result_ready;

    // Compute PRF write port 3: CSR writes the old value to rd, loads write their data
    always_comb begin
        wr3_valid = 1'b0;
        wr3_pdst  = '0;
        wr3_data  = '0;
        if (csr_res_v && csr_res.writeback_valid) begin
            wr3_valid = 1'b1;
            wr3_pdst  = csr_res.writeback_pdst;
            wr3_data  = csr_res.value;
        end else if (mem_res_take && mem.result.writeback_valid) begin
            wr3_valid = 1'b1;
            wr3_pdst  = mem.result.writeback_pdst;
            wr3_data  = mem.result.value;
        end
    end

    // Instantiate result buffer (one slot per ROB entry)
    result_buffer u_result_buffer (
        .clk_i                  (clk_i),
        .rst_ni                 (rst_ni),
        .branch_resolve_valid_i (branch_resolve_valid_o),
        .branch_mispredict_i    (branch_mispredict_o),
        .result_valid_i         (rb_valid),
        .result_i               (rb_result),
        .completion_grant_i     (rb_grant),
        .entry_o                (rb_entries)
    );

    // Instantiate completion arbiter (completes the 2 oldest, reads values from the PRF)
    completion_arbiter u_completion_arbiter (
        .rst_ni             (rst_ni),
        .rob_head_tag_i     (rob_head_tag_i),
        .entry_i            (rb_entries),
        .completion_grant_o (rb_grant),
        .prf_read_addr_o    (comp_raddr),
        .prf_read_data_i    (comp_rdata),
        .completion_valid_o (comp_valid),
        .completion_o       (comp_result)
    );

    // Completion reads use PRF ports 10 and 11
    assign prf_raddr[RD_RB_0] = comp_raddr[0];
    assign prf_raddr[RD_RB_1] = comp_raddr[1];
    assign comp_rdata[0]      = prf_rdata[RD_RB_0];
    assign comp_rdata[1]      = prf_rdata[RD_RB_1];

    // Set completion outputs to the frontend
    assign completion_valid_0_o = comp_valid[0];
    assign completion_0_o       = comp_result[0];
    assign completion_valid_1_o = comp_valid[1];
    assign completion_1_o       = comp_result[1];

    // Memory team also needs the ROB head
    assign mem.rob_head_tag = rob_head_tag_i;

endmodule
