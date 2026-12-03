
module recovery_control
  import rv32_ooo_pkg::*;
(
    // From the branch lane's RAW E->W valid, not w_fire_o. Feeding the
    // squash-gated valid back here would create a combinational loop.
    input  logic            w_v_br_i,
    input  renamed_uop_t    w_uop_i,
    input  logic [XLEN-1:0] w_next_pc_i,

    // To the frontend (and dispatch_control)
    output logic            branch_resolve_valid_o,
    output logic            branch_mispredict_o,
    output rob_tag_t        branch_result_tag_o,
    output logic [XLEN-1:0] branch_result_pc_o,

    // Broadcast to IQ, pipeline registers, result_buffer
    output logic            squash_o,
    output logic            clear_spec_o
);
    logic resolve, wrong;

    always_comb begin
        resolve      = w_v_br_i && // IS valid branch or jump instruction
                       (w_uop_i.decoded.uop_class == UOP_BRANCH  || 
                        w_uop_i.decoded.uop_class == UOP_JUMP);
        wrong        = (w_next_pc_i != w_uop_i.decoded.predicted_next_pc); // Compute if incorrect PC

        squash_o     = resolve && wrong; // Squash unresolved branches if mispredict
        clear_spec_o = resolve && !wrong; // Clear under_unresolved_branch bit if correct prediction

        // Set outputs
        branch_resolve_valid_o = resolve;
        branch_mispredict_o    = squash_o;
        branch_result_tag_o    = w_uop_i.rob_tag;
        branch_result_pc_o     = w_next_pc_i;
    end
endmodule
