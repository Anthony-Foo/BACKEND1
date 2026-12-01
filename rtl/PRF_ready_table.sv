`timescale 1ns/1ps

// Combined PRF/readiness implementation. This replaces the earlier standalone
// physical_regfile; execution writes use wb_* and carry their live speculation bit.
module physical_regfile #(
    parameter int unsigned READ_PORTS = 12,
    parameter int unsigned WRITE_PORTS = 4
) (
    input logic clk_i,
    input logic rst_ni,

    input rv32_ooo_pkg::phys_reg_t read_addr_i [READ_PORTS],
    output logic [31:0] read_data_o [READ_PORTS],

    // wb_spec_i is the producer's current speculation status.
    input logic [WRITE_PORTS-1:0] wb_valid_i,
    input logic [WRITE_PORTS-1:0] wb_spec_i,
    input rv32_ooo_pkg::phys_reg_t wb_pdst_i [WRITE_PORTS],
    input logic [31:0] wb_data_i [WRITE_PORTS],
    output logic [WRITE_PORTS-1:0] wb_accept_o,

    // Physical destinations of accepted dispatch instructions only.
    input logic [rv32_ooo_pkg::PHYS_REG_COUNT-1:0] alloc_mask_i, // Produced in backend_top. Should just be the PDST of two arriving instructions. 
    input logic branch_resolve_valid_i,
    input logic branch_mispredict_i,

    output logic [rv32_ooo_pkg::PHYS_REG_COUNT-1:0] ready_bits_o, // Might be redundant, recheck
    output logic [rv32_ooo_pkg::PHYS_REG_COUNT-1:0] dispatch_ready_bits_o
);
    import rv32_ooo_pkg::*;

    typedef struct packed {
        logic [31:0] data;
        logic [31:0] spec_data;
        logic        ready;
        logic        spec_valid;
    } prf_entry_t;

    prf_entry_t entries_q [PHYS_REG_COUNT];
    prf_entry_t entries_d [PHYS_REG_COUNT];

    logic squash;
    logic commit_spec;
    assign squash = branch_resolve_valid_i && branch_mispredict_i;
    assign commit_spec = branch_resolve_valid_i && !branch_mispredict_i;

    always_comb begin
        for (int w = 0; w < WRITE_PORTS; w++) begin
            wb_accept_o[w] = rst_ni && wb_valid_i[w] && (wb_pdst_i[w] != '0) && !(squash && wb_spec_i[w]);
        end
    end

    always_comb begin
        // Clear speculative buffer if a branch resolution occurs. If mispredicted, the values are not sent to main data. Otherwise, they are sent to main data.
        for (int i = 0; i < PHYS_REG_COUNT; i++) begin
            entries_d[i] = entries_q[i];
            if (squash) begin
                entries_d[i].spec_valid = 1'b0;
            end 
            else if (commit_spec) begin
                if (entries_q[i].spec_valid) begin
                    entries_d[i].data = entries_q[i].spec_data;
                    entries_d[i].ready = 1'b1;
                end
                entries_d[i].spec_valid = 1'b0;
            end
        end

        // Writebacks. If a branch resolution is taken, the writeback is directly sent to committed data
        for (int w = 0; w < WRITE_PORTS; w++) begin
            if (wb_accept_o[w]) begin
                if (wb_spec_i[w] && !commit_spec) begin
                    entries_d[wb_pdst_i[w]].spec_data = wb_data_i[w];
                    entries_d[wb_pdst_i[w]].spec_valid = 1'b1;
                    entries_d[wb_pdst_i[w]].ready = 1'b0;
                end 
                else begin
                    entries_d[wb_pdst_i[w]].data = wb_data_i[w];
                    entries_d[wb_pdst_i[w]].ready = 1'b1;
                    entries_d[wb_pdst_i[w]].spec_valid = 1'b0;
                end
            end
        end

        // Allocated registers are unreadied
        if (rst_ni && !branch_resolve_valid_i) begin
            for (int i = 1; i < PHYS_REG_COUNT; i++) begin
                if (alloc_mask_i[i]) begin
                    entries_d[i].ready = 1'b0;
                    entries_d[i].spec_valid = 1'b0;
                end
            end
        end

        // P0 is hardwired and never allocated or written.
        entries_d[0] = '0;
        entries_d[0].ready = 1'b1;
    end

    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            for (int i = 0; i < PHYS_REG_COUNT; i++) begin
                entries_q[i].data <= '0;
                entries_q[i].ready <= 1'b1;
                entries_q[i].spec_valid <= 1'b0;
            end
        end 
        else begin
            entries_q <= entries_d;
        end
    end

    // Ready table
    always_comb begin
        for (int i = 0; i < PHYS_REG_COUNT; i++) begin
            ready_bits_o[i] = entries_q[i].ready | entries_q[i].spec_valid;
            dispatch_ready_bits_o[i] = entries_d[i].ready | entries_d[i].spec_valid;
        end
        ready_bits_o[0] = 1'b1;
        dispatch_ready_bits_o[0] = 1'b1;
    end

    // Combinational read, including write-through for an R-stage consumer
    // sampling on the same edge that its producer writes in W. W->E forwarding
    // handles the following consumer spacing; it cannot repair this R/W case
    // after the producer has left W. Use accepted writes so squashed values and
    // p0 never enter either the register file or its read bypass.
    always_comb begin
        for (int r = 0; r < READ_PORTS; r++) begin
            if (read_addr_i[r] == '0)
                read_data_o[r] = '0;
            else if (entries_q[read_addr_i[r]].spec_valid && !squash)
                read_data_o[r] = entries_q[read_addr_i[r]].spec_data;
            else
                read_data_o[r] = entries_q[read_addr_i[r]].data;

            // Same priority as the sequential write update: later ports win.
            for (int w = 0; w < WRITE_PORTS; w++) begin
                if (wb_accept_o[w] && wb_pdst_i[w] == read_addr_i[r])
                    read_data_o[r] = wb_data_i[w];
            end
        end
    end
endmodule
