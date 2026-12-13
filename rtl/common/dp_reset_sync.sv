`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_reset_sync
//   Reset synchronizer: asynchronous assertion, synchronous de-assertion.
//   Produces a reset that is safe to use in the destination clock domain.
// -----------------------------------------------------------------------------
module dp_reset_sync (
    input  logic clk,
    input  logic arst,
    output logic srst
);

    logic [1:0] sync_q;

    always_ff @(posedge clk or posedge arst) begin
        if (arst) sync_q <= 2'b11;
        else      sync_q <= {sync_q[0], 1'b0};
    end

    assign srst = sync_q[1];

endmodule
