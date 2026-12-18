`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_sync_bus
//   Two-flop synchronizer followed by a stable-value filter: the output only
//   updates when two consecutive synchronized samples agree, preventing a
//   multi-bit bus from being sampled while several bits are changing.
// -----------------------------------------------------------------------------
module dp_sync_bus #(
    parameter int unsigned W = 1
) (
    input  logic         clk,
    input  logic         rst,
    input  logic [W-1:0] d,
    output logic [W-1:0] q
);

    logic [W-1:0] s1, s2, q_r;

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            s1  <= '0;
            s2  <= '0;
            q_r <= '0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == s1) q_r <= s1;
        end
    end

    assign q = q_r;

endmodule
