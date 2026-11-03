// Branch execution scaffold; must eventually produce a tagged completion
// AND independent resolution sideband, with coordinated flush semantics.
module branch_unit (
    input  logic clk_i,
    input  logic rst_ni,
    input  logic issue_valid_i,
    output logic issue_ready_o,
    input  rv32_ooo_pkg::renamed_uop_t issue_uop_i,
    input  logic [rv32_ooo_pkg::XLEN-1:0] rs1_value_i,
    input  logic [rv32_ooo_pkg::XLEN-1:0] rs2_value_i,
    output logic branch_resolve_valid_o,
    output logic branch_mispredict_o,
    output rv32_ooo_pkg::rob_tag_t branch_result_tag_o,
    output logic [rv32_ooo_pkg::XLEN-1:0] branch_result_pc_o,
    output logic result_valid_o,
    input  logic result_ready_i,
    output rv32_ooo_pkg::execution_result_t result_o
);
    // TODO: implement compare, target calculation, independent resolve,
    // completion buffering, JAL/JALR link writeback, and mispredict squash.
    assign issue_ready_o         = 1'b0;
    assign branch_resolve_valid_o = 1'b0;
    assign branch_mispredict_o    = 1'b0;
    assign branch_result_tag_o    = '0;
    assign branch_result_pc_o     = '0;
    assign result_valid_o         = 1'b0;
    assign result_o               = '0;
endmodule
