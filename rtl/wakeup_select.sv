// MAKE SURE THE WRITE PORT SELECTION FOR ALU2 IS NOT BLOCKED BY WRITES TO P0
module wakeup_select #(
    parameter int unsigned IQ_DEPTH = 16,
    parameter int unsigned EARLY_PORTS = 3,
    parameter int unsigned WB_PORTS = 4,
    localparam int unsigned IQ_IDX_W =
        (IQ_DEPTH > 1) ? $clog2(IQ_DEPTH) : 1
) (
    input logic [IQ_DEPTH-1:0] valid_i,
    input logic [IQ_DEPTH-1:0] src1_ready_i,
    input logic [IQ_DEPTH-1:0] src2_ready_i,
    input rv32_ooo_pkg::renamed_uop_t uop_i [IQ_DEPTH],

    input rv32_ooo_pkg::rob_tag_t rob_head_tag_i,

    // Execution lane availability
    input logic [2:0] alu_ready_i,
    input logic branch_ready_i,
    input logic mem_ready_i,
    input logic csr_ready_i,

    // Branch recovery
    input logic branch_resolve_valid_i,
    input logic branch_mispredict_i,

    // PRF writes
    input logic [WB_PORTS-1:0] wb_valid_i,
    input rv32_ooo_pkg::phys_reg_t wb_pdst_i [WB_PORTS],

    // Late wakeup masks.
    output logic [IQ_DEPTH-1:0] wakeup_src1_o,
    output logic [IQ_DEPTH-1:0] wakeup_src2_o,

    // Early wakeup inputs from ALU R stages
    input logic early_enable_i,
    input logic [EARLY_PORTS-1:0] r_valid_i,
    input logic [EARLY_PORTS-1:0] r_to_e_fire_i,
    input rv32_ooo_pkg::renamed_uop_t r_uop_i [EARLY_PORTS],
    input logic [EARLY_PORTS-1:0] e_valid_i,
    input rv32_ooo_pkg::renamed_uop_t e_uop_i [EARLY_PORTS],

    // IQ entry removal mask
    output logic [IQ_DEPTH-1:0] issue_grant_o,

    // 0..2 ALU, 3 branch, 4 memory/CSR
    output logic [4:0] issue_valid_o,
    output logic [IQ_IDX_W-1:0] issue_idx_o [5]
);

    import rv32_ooo_pkg::*;

    logic squash;

    logic [EARLY_PORTS-1:0] early_r_valid;
    logic [EARLY_PORTS-1:0] early_e_valid;

    logic [IQ_DEPTH-1:0] ready1_eff;
    logic [IQ_DEPTH-1:0] ready2_eff;

    logic [IQ_DEPTH-1:0] alu_eligible;
    logic [IQ_DEPTH-1:0] branch_eligible;
    logic [IQ_DEPTH-1:0] mem_eligible;

    logic [IQ_DEPTH-1:0] older [IQ_DEPTH];
    logic [IQ_DEPTH-1:0] older_alu [IQ_DEPTH];
    logic [2:0] alu_rank [IQ_DEPTH];

    logic branch_writes;

    rob_tag_flat_t entry_age [IQ_DEPTH];

    logic [IQ_DEPTH-1:0] alu_pick [3];
    logic [IQ_DEPTH-1:0] branch_pick;
    logic [IQ_DEPTH-1:0] mem_pick;
    logic [IQ_DEPTH-1:0] lane_pick [5];

    assign squash = branch_resolve_valid_i && branch_mispredict_i;

// Writeback wakeup (beats ready table by 1 cycle)
    always_comb begin
        wakeup_src1_o = '0;
        wakeup_src2_o = '0;
        for (int i = 0; i < IQ_DEPTH; i++) begin
            if (valid_i[i]) begin
                for (int w = 0; w < WB_PORTS; w++) begin
                    if (wb_valid_i[w] &&
                        wb_pdst_i[w] != '0) begin
                        if (uop_i[i].decoded.uses_rs1 && uop_i[i].psrc1 == wb_pdst_i[w])
                            wakeup_src1_o[i] = 1'b1;

                        if (uop_i[i].decoded.uses_rs2 && uop_i[i].psrc2 == wb_pdst_i[w])
                            wakeup_src2_o[i] = 1'b1;
                    end
                end
            end
        end
    end


//Early Wakeup
    always_comb begin

        for (int k = 0; k < EARLY_PORTS; k++) begin
            early_r_valid[k] =
                early_enable_i &&
                r_valid_i[k] &&
                r_to_e_fire_i[k] &&
                r_uop_i[k].has_destination &&
                r_uop_i[k].pdst != '0 &&
                r_uop_i[k].decoded.uop_class == UOP_ALU;
            
            early_e_valid[k] =
                early_enable_i &&
                e_valid_i[k] &&
                !(squash && e_uop_i[k].under_unresolved_branch) &&
                e_uop_i[k].has_destination &&
                e_uop_i[k].pdst != '0 &&
                e_uop_i[k].decoded.uop_class == UOP_ALU;
        end

        ready1_eff = src1_ready_i;
        ready2_eff = src2_ready_i;

        for (int i = 0; i < IQ_DEPTH; i++) begin
            if (valid_i[i] &&
                (uop_i[i].decoded.uop_class == UOP_ALU ||
                 uop_i[i].decoded.uop_class == UOP_BRANCH ||
                 uop_i[i].decoded.uop_class == UOP_JUMP)) begin

                for (int k = 0; k < EARLY_PORTS; k++) begin
                    if (early_r_valid[k]) begin

                        if (uop_i[i].decoded.uses_rs1 &&
                            uop_i[i].psrc1 == r_uop_i[k].pdst)
                            ready1_eff[i] = 1'b1;

                        if (uop_i[i].decoded.uses_rs2 &&
                            uop_i[i].psrc2 == r_uop_i[k].pdst)
                            ready2_eff[i] = 1'b1;
                    end
                    if (early_e_valid[k]) begin
                        if (uop_i[i].decoded.uses_rs1 &&
                            uop_i[i].psrc1 == e_uop_i[k].pdst)
                            ready1_eff[i] = 1'b1;

                        if (uop_i[i].decoded.uses_rs2 &&
                            uop_i[i].psrc2 == e_uop_i[k].pdst)
                            ready2_eff[i] = 1'b1;
                    end
                end
            end
        end
    end


// Eligible instructions for each functional unit
    always_comb begin
        alu_eligible    = '0;
        branch_eligible = '0;
        mem_eligible    = '0;

        for (int i = 0; i < IQ_DEPTH; i++) begin

            entry_age[i] = rob_tag_distance(
                uop_i[i].rob_tag,
                rob_head_tag_i
            );

            if (valid_i[i] &&
                (ready1_eff[i] || wakeup_src1_o[i]) &&
                (ready2_eff[i] || wakeup_src2_o[i]) &&
                !(squash && uop_i[i].under_unresolved_branch) &&
                entry_age[i] < rob_tag_flat_t'(ROB_ENTRY_COUNT)) begin

                case (uop_i[i].decoded.uop_class)

                    UOP_ALU:
                        alu_eligible[i] = 1'b1;

                    UOP_BRANCH, UOP_JUMP:
                        branch_eligible[i] = 1'b1;

                    UOP_LOAD, UOP_STORE:
                        mem_eligible[i] = mem_ready_i &&
                            (uop_i[i].rob_tag == rob_head_tag_i);
                    UOP_CSR:
                        mem_eligible[i] = csr_ready_i &&
                            (uop_i[i].rob_tag == rob_head_tag_i);

                    default: ;
                endcase
            end
        end
    end


// Oldest eligible instruction selection for each functional unit
    always_comb begin
        for (int i = 0; i < IQ_DEPTH; i++) begin
            older[i][i] = 1'b0;

            for (int j = i + 1; j < IQ_DEPTH; j++) begin
                older[i][j] = entry_age[j] < entry_age[i];
                older[j][i] = !older[i][j];
            end
        end
    end

    function automatic logic [2:0] count_older(
        input logic [IQ_DEPTH-1:0] mask
    );
        localparam int LEVELS = $clog2(IQ_DEPTH);
        localparam int WIDTH = 1 << LEVELS;

        logic [2:0] count [LEVELS+1][WIDTH];
        logic [2:0] left, right;

        // Each bit starts as a group containing zero or one older ALU.
        for (int i = 0; i < IQ_DEPTH; i++)
            count[0][i] = mask[i] ? 3'b010 : 3'b001;

        // Pad unused positions when IQ_DEPTH is not a power of two.
        for (int i = IQ_DEPTH; i < WIDTH; i++)
            count[0][i] = 3'b001;

        // Merge pairs of groups. For 16 entries, there are 8, 4, 2, then 1.
        for (int level = 1; level <= LEVELS; level++) begin
            for (int i = 0; i < (WIDTH >> level); i++) begin
                left  = count[level-1][2*i];
                right = count[level-1][2*i+1];

                // Bit n is set when the two groups contain exactly n ones.
                count[level][i][0] = left[0] && right[0];

                count[level][i][1] = (left[1] && right[0]) ||
                                     (left[0] && right[1]);

                count[level][i][2] = (left[2] && right[0]) ||
                                     (left[1] && right[1]) ||
                                     (left[0] && right[2]);
            end
        end

        return count[LEVELS][0];
    endfunction

    // Select oldest eligible instructions
    always_comb begin
        branch_writes = 1'b0;

        for (int i = 0; i < IQ_DEPTH; i++) begin

            // Select oldest eligible ALU instructions
            older_alu[i] = older[i] & alu_eligible;
            alu_rank[i] = count_older(older_alu[i]);
            alu_pick[0][i] = alu_eligible[i] && alu_rank[i][0];
            alu_pick[1][i] = alu_eligible[i] && alu_rank[i][1];
            alu_pick[2][i] = alu_eligible[i] && alu_rank[i][2];

            branch_pick[i] = branch_ready_i && branch_eligible[i] && ((older[i] & branch_eligible) == '0);
            mem_pick[i] = mem_eligible[i] && ((older[i] & mem_eligible) == '0);

            if (branch_pick[i] && uop_i[i].has_destination && uop_i[i].pdst != '0)
                branch_writes = 1'b1;
        end
    end

    // Assign lanes and generate issue outputs
    always_comb begin
        
        int next_pick;

        next_pick = 0;
        for (int a = 0; a < 3; a++) begin
            lane_pick[a] = '0;

            if (alu_ready_i[a] && !(a == 2 && branch_writes)) begin
                lane_pick[a] = alu_pick[next_pick];
                next_pick++;
            end
        end

        lane_pick[3] = branch_pick;
        lane_pick[4] = mem_pick;

        issue_grant_o = '0;

        for (int lane = 0; lane < 5; lane++) begin
            issue_grant_o = issue_grant_o | lane_pick[lane];
            issue_valid_o[lane] = lane_pick[lane] != '0;
            issue_idx_o[lane] = '0;

            for (int i = 0; i < IQ_DEPTH; i++) begin
                if (lane_pick[lane][i])
                    issue_idx_o[lane] |= IQ_IDX_W'(i);
            end
        end
    end
endmodule
