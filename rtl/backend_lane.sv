
module backend_lane
  import rv32_ooo_pkg::*;
  import backend_pkg::*;
(
    input  logic            clk_i,
    input  logic            rst_ni,

    // Broadcast from recovery_control
    input  logic            squash_i,
    input  logic            clear_spec_i,

    // S: pick from wakeup_select
    input  logic            pick_v_i,
    input  logic            pick_u_i,      // live u from the IQ (uop's copy may be stale)
    input  renamed_uop_t    pick_uop_i,

    // Early wakeup observes the live R-stage state, not stale uop metadata.
    output logic            r_valid_o,
    output logic            r_spec_o,
    output logic            r_to_e_fire_o,
    output renamed_uop_t    r_uop_o,

    // R: PRF read
    output phys_reg_t       r_psrc1_o,
    output phys_reg_t       r_psrc2_o,
    input  logic [XLEN-1:0] rs1_data_i,
    input  logic [XLEN-1:0] rs2_data_i,

    // E: to bypass + execute unit, and its results back
    output logic            e_v_o,
    output renamed_uop_t    e_uop_o,
    output logic [XLEN-1:0] e_a_o,
    output logic [XLEN-1:0] e_b_o,
    input  logic [XLEN-1:0] exec_value_i,
    input  logic [XLEN-1:0] exec_next_pc_i,

    // W: results
    output logic            w_v_o,         // raw valid (feeds recovery_control on the branch lane)
    output logic            w_fire_o,      // valid after the W gate (PRF write, result_buffer)
    output logic            w_u_o,
    output renamed_uop_t    w_uop_o,
    output logic [XLEN-1:0] w_val_o,
    output logic [XLEN-1:0] w_next_pc_o
);
    // S->R
    logic            r_v, r_u;
    renamed_uop_t    r_uop;
    // R->E
    logic            e_v, e_u;
    renamed_uop_t    e_uop;
    logic [XLEN-1:0] e_a_q, e_b_q;
    // E->W
    logic            w_v, w_u;
    renamed_uop_t    w_uop;
    logic [XLEN-1:0] w_val, w_next_pc;

    // Valid and u bits: need reset, go through the gates
    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            r_v <= 1'b0;
            r_u <= 1'b0;
            e_v <= 1'b0;
            e_u <= 1'b0;
            w_v <= 1'b0;
            w_u <= 1'b0;
        end else begin
            // S -> R register
            r_v   <= next_v(pick_v_i, pick_u_i, squash_i);
            r_u   <= next_u(pick_u_i, clear_spec_i);
            r_uop <= pick_uop_i;
            r_uop.under_unresolved_branch <= next_u(pick_u_i, clear_spec_i);

            // R -> E register
            e_v   <= next_v(r_v, r_u, squash_i);
            e_u   <= next_u(r_u, clear_spec_i);
            e_uop <= r_uop;
            e_uop.under_unresolved_branch <= next_u(r_u, clear_spec_i);
            e_a_q <= rs1_data_i;
            e_b_q <= rs2_data_i;

            // E -> W register
            w_v   <= next_v(e_v, e_u, squash_i);
            w_u   <= next_u(e_u, clear_spec_i);
            w_uop <= e_uop;
            w_uop.under_unresolved_branch <= next_u(e_u, clear_spec_i);
            w_val <= exec_value_i;
            w_next_pc <= exec_next_pc_i;

        end
    end

    // Set outputs
    always_comb begin
        r_valid_o = r_v;
        r_spec_o = r_u;
        r_uop_o = r_uop;
        // Existing pipeline has no stall input. If stalls are added, this
        // must also require actual E-stage acceptance.
        r_to_e_fire_o = rst_ni && next_v(r_v, r_u, squash_i);

        // Outputs to PRF
        r_psrc1_o = r_uop.psrc1;
        r_psrc2_o = r_uop.psrc2;

        // Outputs to bypass and ALU
        e_v_o   = e_v;
        e_uop_o = e_uop;
        e_a_o   = e_a_q;
        e_b_o   = e_b_q;

        // Outputs to write
        w_v_o       = w_v;
        w_u_o       = w_u;
        w_uop_o     = w_uop;
        w_val_o     = w_val;
        w_next_pc_o = w_next_pc;
        w_fire_o    = rst_ni && next_v(w_v, w_u, squash_i); // Block write-back if squashed speculative instruction
    end
endmodule
