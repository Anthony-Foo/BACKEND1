
package backend_pkg;

    import rv32_ooo_pkg::*;
    // Sizes
    localparam int unsigned IQ_DEPTH        = 16;
    localparam int unsigned NUM_EXEC_LANES  = 4;    // ALU0, ALU1, ALU2, branch
    localparam int unsigned PRF_READ_PORTS  = 12;
    localparam int unsigned PRF_WRITE_PORTS = 4;
    localparam int unsigned RB_INPUTS       = 5;    // result_buffer: 4 exec lanes + mem/CSR

    // Lane numbers (not port numbers)
    localparam int unsigned LANE_ALU0 = 0;
    localparam int unsigned LANE_ALU1 = 1;
    localparam int unsigned LANE_ALU2 = 2;
    localparam int unsigned LANE_BR   = 3;
    localparam int unsigned LANE_MEM  = 4;    // mem/CSR lane
    localparam int unsigned NUM_LANES = NUM_EXEC_LANES + 1;

    // PRF read ports
    // 0-7:   exec lanes, 2 per lane (see rd_a / rd_b)
    // 8-9:   mem/CSR lane
    // 10-11: result_buffer, reading completion values
    localparam int unsigned RD_MEM_A = 8;
    localparam int unsigned RD_MEM_B = 9;
    localparam int unsigned RD_RB_0  = 10;
    localparam int unsigned RD_RB_1  = 11;

    // Exec lane n reads operand A on port 2n and operand B on port 2n+1
    function automatic int unsigned rd_a(input int unsigned lane);
        return 2 * lane;
    endfunction

    function automatic int unsigned rd_b(input int unsigned lane);
        return 2 * lane + 1;
    endfunction

    // PRF write ports
    // 0-2: exec lanes (branch shares 2 with ALU2: a JAL/JALR pick never comes with an ALU2 pick)
    // 3:   mem/CSR lane
    localparam int unsigned WR_MEM = 3;

    // Exec lane n writes on port n, except the branch lane, which uses ALU2's port
    function automatic int unsigned wr_port(input int unsigned lane);
        return (lane == LANE_BR) ? LANE_ALU2 : lane;
    endfunction

    // Squash / clear_spec gates
    // Used in front of every pipeline register that holds a u bit.

    // Valid bit after the gate: drop the instruction if it's speculative and we squash
    function automatic logic next_v(input logic v, u, squash);
        return v && !(squash && u);
    endfunction

    // u bit after the gate: no longer speculative once its branch resolves correctly
    function automatic logic next_u(input logic u, clear_spec);
        return u && !clear_spec;
    endfunction
    
    typedef struct packed {
        logic       valid;
        rob_tag_t   rob_tag;
        logic       writeback_valid;
        phys_reg_t  writeback_pdst;
        logic       under_unresolved_branch;
    } rb_entry_t;

endpackage
