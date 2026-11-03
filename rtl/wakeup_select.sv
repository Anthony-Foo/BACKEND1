// TODO: Implement oldest-ready-first multi-pick selection. PLACEHOLDER: For now, this module is a stub that does not grant any instructions.
// Scheduler interface is intentionally explicit; queues need not store data here.
module wakeup_select #(
    parameter int unsigned IQ_DEPTH = 8
) (
    input  logic [IQ_DEPTH-1:0] valid_i,
    input  logic [IQ_DEPTH-1:0] src1_ready_i,
    input  logic [IQ_DEPTH-1:0] src2_ready_i,
    input  rv32_ooo_pkg::rob_tag_t rob_tag_i [IQ_DEPTH],
    input  rv32_ooo_pkg::uop_class_e uop_class_i [IQ_DEPTH],
    input  rv32_ooo_pkg::rob_tag_t rob_head_tag_i,
    input  logic [1:0] alu_slots_i,
    input  logic branch_slot_i,
    input  logic memory_slot_i,
    input  logic csr_slot_i,
    output logic [IQ_DEPTH-1:0] issue_grant_o
);
    // Scaffold deliberately does NOT grant instructions until selected logic
    // and PRF-port arbitration are implemented. See notes/IMPLEMENTATION.md.
    assign issue_grant_o = '0;
endmodule
