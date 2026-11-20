
module csr_control
  import rv32_ooo_pkg::*;
  import accelerator_pkg::*;
(
    input  logic                clk_i,
    input  logic                rst_ni,

    // CSR request from the memory/CSR lane
    input  logic                req_valid_i, // A CSR instruction is arriving this cycle
    input  renamed_uop_t        req_uop_i,
    input  logic [XLEN-1:0]     rs1_value_i,

    // From the LSU
    input  logic                lsu_busy_i, // Stores still queued, ACTIVATE must wait

    // Retirement from the frontend
    input  logic                retire_valid_i,
    input  rob_tag_t            retire_tag_i,

    // Result to the result merge (one cycle after the request)
    output logic                result_valid_o,
    output execution_result_t   result_o,

    // To mem_en
    output logic                csr_busy_o,

    // To / from the accelerator (backend_top wires these to csr_accelerator_if)
    output logic                activate_o,
    output logic [31:0]         memory_location_o,
    output logic [31:0]         length_o,
    input  logic                done_i,
    input  logic                error_i
);
    // CSR registers
    logic [1:0]      act_q;     // 0x7c0: bit 0 = running, bit 1 = error
    logic [31:0]     loc_q;     // 0x7c1
    logic [31:0]     len_q;     // 0x7c2
    
    // Result register (stores read old_val)
    logic              res_v;
    execution_result_t res;

    // Pending write register (holds write instruction before committing)
    logic            pend_v;
    logic            pend_retired; // Instruction retired, write still waiting on busy
    logic [11:0]     pend_addr;
    logic [31:0]     pend_val;
    rob_tag_t        pend_tag;

    logic            csr_address_exists;
    logic [31:0]     old_val, op, new_val;
    logic            we;

    always_comb begin
        op                 = '0;
        we                 = 1'b0;
        old_val            = '0;
        new_val            = '0;
        csr_address_exists = 1'b0;

        // Read CSR registers
        case (req_uop_i.decoded.csr_address)
            CSR_ACC_ACTIVATE: begin
                csr_address_exists = 1'b1;
                old_val = 32'(act_q); // Read ACTIVATE
            end
            CSR_ACC_MEMORY_LOCATION: begin
                csr_address_exists = 1'b1;
                old_val = loc_q; // Read MEMORY_LOCATION
            end
            CSR_ACC_LENGTH: begin
                csr_address_exists = 1'b1;
                old_val = len_q; // Read LENGTH
            end
            default: ;
        endcase

        // Identify and store operand
        op = (req_uop_i.decoded.csr_uses_immediate) ? 32'(req_uop_i.decoded.csr_immediate) : rs1_value_i;

        // Compute new value
        case (req_uop_i.decoded.csr_cmd)
            CSR_RW: new_val = op;            // Completely new value = operand
            CSR_RS: new_val = old_val | op;  // Set bits
            CSR_RC: new_val = old_val & ~op; // Clear bits
            default: new_val = '0;
        endcase

        // Compute if instruction writes to a CSR register
        we = (csr_address_exists &&  // Write enabled if read-write or operand source is not zero
             ((req_uop_i.decoded.csr_cmd == CSR_RW) || 
              (req_uop_i.decoded.csr_uses_immediate ? (req_uop_i.decoded.csr_immediate != 0) 
                                                    : req_uop_i.decoded.rs1 != 0)));
    end

    // Compute if allowed to write to register (takes effect next cycle)
    logic commit;
    assign commit = pend_v && retire_valid_i && (retire_tag_i == pend_tag); // Commit if pending value exists and instruction retired

    // Compute if allowed to write and hold ACTIVATE condition
    logic do_write;
    assign do_write = (commit || pend_retired) && !((pend_addr == CSR_ACC_ACTIVATE) && lsu_busy_i);

    // Sequential logic for result register and pending write register
    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            pend_v       <= 1'b0;
            pend_retired <= 1'b0;
            res_v        <= 1'b0;
        end else if (do_write) begin
            pend_v       <= 1'b0;
            pend_retired <= 1'b0;
            res_v        <= 1'b0;
        end else if (commit) begin
            pend_retired <= 1'b1;
            res_v        <= 1'b0;
        end else if (req_valid_i) begin
            // Store values in pending write register
            if (we) begin
                pend_v    <= 1'b1;
                pend_addr <= req_uop_i.decoded.csr_address;
                pend_val  <= new_val;
                pend_tag  <= req_uop_i.rob_tag;
            end

            // Store read value in result register
            res_v                       <= 1'b1;
            res.value                   <= old_val;
            res.rob_tag                 <= req_uop_i.rob_tag;
            res.writeback_valid         <= req_uop_i.has_destination;
            res.writeback_pdst          <= req_uop_i.pdst;
            res.under_unresolved_branch <= 1'b0;
        end else begin
            res_v <= 1'b0;
        end
    end

    // Sequential logic for CSR registers
    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            act_q <= '0;
            loc_q <= '0;
            len_q <= '0;
        end else begin
            if (do_write) begin
                // Write to CSR registers once retired
                case (pend_addr)
                    CSR_ACC_ACTIVATE: if (!act_q[0]) act_q <= {1'b0, pend_val[0]};
                    CSR_ACC_MEMORY_LOCATION: loc_q <= pend_val;
                    CSR_ACC_LENGTH: len_q <= pend_val;
                    default: ;               
                endcase
            end

            // If accelerator is done, record error_i in second bit and clear run (first) bit
            if (done_i && act_q[0]) act_q <= {error_i, 1'b0};
        end
    end

    // Set outputs
    always_comb begin
        result_valid_o    = res_v;
        result_o          = res;
        csr_busy_o        = pend_v;
        activate_o        = act_q[0];
        memory_location_o = loc_q;
        length_o          = len_q;
    end
endmodule
