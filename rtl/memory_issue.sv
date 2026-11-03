// Conservative ROB-head-only pass-through of a selected memory operation.
// The caller must KEEP issue_* stable while valid && !ready.
module memory_issue (
    input  logic candidate_valid_i,
    input  rv32_ooo_pkg::renamed_uop_t candidate_uop_i,
    input  logic [rv32_ooo_pkg::XLEN-1:0] source_1_i,
    input  logic [rv32_ooo_pkg::XLEN-1:0] source_2_i,
    input  rv32_ooo_pkg::rob_tag_t rob_head_tag_i,
    output logic candidate_ready_o,
    backend_memory_if.backend mem
);
    assign mem.issue_valid = candidate_valid_i && (candidate_uop_i.rob_tag == rob_head_tag_i);
    assign mem.issue_uop = candidate_uop_i;
    assign mem.source_1 = source_1_i;
    assign mem.source_2 = source_2_i;
    assign mem.rob_head_tag = rob_head_tag_i;
    assign candidate_ready_o = mem.issue_valid && mem.issue_ready;
    // TODO: connect mem.result_ready from central completion arbiter.
    assign mem.result_ready = 1'b0;
endmodule
