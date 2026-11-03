// Optional CSR/accelerator integration placeholder. Ownership remains TBD.
// No CSR instruction is accepted in this scaffold; the accelerator stays idle.
module csr_control (
    input logic clk_i,
    input logic rst_ni,
    csr_accelerator_if.csr accel
);
    assign accel.activate = 1'b0;
    assign accel.memory_location = '0;
    assign accel.length = '0;
    // TODO: CSR register map, Zicsr semantics, retirement controlled writes,
    // and accelerator command/status protocol after team agreement.
endmodule
