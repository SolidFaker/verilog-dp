`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_coding_check
//   Directed, independent-table checks for the 8b/10b encoder/decoder:
//     - TPS4 first symbols must match K28.0-/K28.5-/K28.5+/K28.0-
//     - every data/K byte in both RD states must match the golden table
//     - every transmitted symbol must decode back to its byte/K
//     - invalid 10-bit symbols must be rejected
//   The golden table is a separate package (dp_8b10b_golden_pkg), so a table
//   edit that only updates the RTL is caught here.
// -----------------------------------------------------------------------------
module dp_coding_check (
    input  logic clk,
    input  logic rst,
    input  logic start,
    output logic done,
    output logic fail
);

    import dp_kcodes_pkg::*;
    import dp_tps_pkg::*;
    import dp_8b10b_golden_pkg::*;

    localparam int unsigned K_LEN = 12;
    localparam logic [7:0] K_BYTES [0:K_LEN-1] = '{
        8'h1C, 8'h3C, 8'h5C, 8'h7C, 8'h9C, 8'hBC,
        8'hDC, 8'hFC, 8'hFD, 8'hFE, 8'hF7, 8'hFB
    };

    logic        enc_disp_rst;
    logic [7:0]  enc_data;
    logic        enc_k;
    logic [9:0]  enc_sym;
    logic        enc_disparity;
    logic        enc_valid;

    logic [9:0]  dec_sym;
    logic        dec_rd_rst;
    logic        dec_disp_rst;
    logic [7:0]  dec_data;
    logic        dec_k;
    logic        dec_code_err;
    logic        dec_disp_err;

    logic [10:0] exp_enc;
    logic [11:0] exp_dec;
    logic [7:0]  probe;
    logic        probe_k;

    dp_8b10b_enc #(.SPL(1)) u_enc (
        .clk      (clk),
        .rst      (rst),
        .disp_rst (enc_disp_rst),
        .data     (enc_data),
        .k        (enc_k),
        .sym      (enc_sym),
        .disparity(enc_disparity),
        .k_err    ()
    );

    dp_8b10b_dec #(.SPL(1)) u_dec (
        .clk      (clk),
        .rst      (rst),
        .disp_rst (dec_disp_rst),
        .rd_rst   (dec_rd_rst),
        .sym      (dec_sym),
        .data     (dec_data),
        .k        (dec_k),
        .code_err (dec_code_err),
        .disp_err (dec_disp_err),
        .disparity()
    );

    task automatic fail_msg(input string msg);
        fail = 1'b1;
        $display("DP_CODING_CHECK: FAIL: %s", msg);
    endtask

    // Set the encoder RD state: assert disp_rst, then optionally send K28.5
    // (RD=0 -> RD+) so the target byte is encoded with RD=1.
    task automatic enc_set_rd(input logic rd);
        @(negedge clk);
        enc_disp_rst = 1'b1;
        enc_data     = 8'h00;
        enc_k        = 1'b0;
        @(posedge clk); #1;
        enc_disp_rst = 1'b0;
        if (rd) begin
            @(negedge clk);
            enc_data = 8'hBC; // K28.5
            enc_k    = 1'b1;
            @(posedge clk); #1;
            exp_enc = dp_golden_enc(1'b0, 1'b1, 8'hBC);
            if (enc_sym !== exp_enc[9:0] || enc_disparity !== exp_enc[10])
                fail_msg("K28.5 RD+ setup mismatch");
        end
    endtask

    task automatic check_enc(input logic rd, input logic k, input logic [7:0] b);
        enc_set_rd(rd);
        @(negedge clk);
        enc_data = b;
        enc_k    = k;
        @(posedge clk); #1;
        exp_enc = dp_golden_enc(rd, k, b);
        if (enc_sym !== exp_enc[9:0] || enc_disparity !== exp_enc[10]) begin
            fail_msg($sformatf("enc rd=%b k=%b byte=%02h sym=%03h/%b exp=%03h/%b",
                               rd, k, b, enc_sym, enc_disparity,
                               exp_enc[9:0], exp_enc[10]));
        end
        // Decode the encoded symbol with the same RD setup.
        dec_set_rd(rd);
        @(negedge clk);
        dec_sym = exp_enc[9:0];
        @(posedge clk); #1;
        exp_dec = dp_golden_dec(exp_enc[9:0]);
        if (dec_k !== k || dec_data !== b ||
            dec_code_err || dec_disp_err) begin
            fail_msg($sformatf("dec rd=%b sym=%03h data=%02h k=%b err=%b/%b exp=%02h/%b",
                               rd, exp_enc[9:0], dec_data, dec_k,
                               dec_code_err, dec_disp_err, b, k));
        end
    endtask

    task automatic dec_set_rd(input logic rd);
        @(negedge clk);
        dec_rd_rst  = 1'b1;
        dec_disp_rst = 1'b0;
        dec_sym     = 10'h000;
        @(posedge clk); #1;
        dec_rd_rst = 1'b0;
        if (rd) begin
            @(negedge clk);
            dec_sym = 10'h17C; // K28.5 with RD=0 -> RD+
            @(posedge clk); #1;
        end
    endtask

    initial begin
        done = 1'b0;
        fail = 1'b0;
        enc_disp_rst = 1'b0;
        enc_data     = 8'h00;
        enc_k        = 1'b0;
        dec_rd_rst   = 1'b0;
        dec_disp_rst = 1'b0;
        dec_sym      = 10'h000;

        wait (start && !rst);
        repeat (5) @(posedge clk);

        // TPS4 header: K28.0-, K28.5-, K28.5+, K28.0-
        enc_set_rd(1'b0);
        @(negedge clk); enc_data = 8'h1C; enc_k = 1'b1; @(posedge clk); #1;
        if (enc_sym !== DP_TPS4_SYM[0])
            fail_msg($sformatf("TPS4[0] enc=%03h exp=%03h", enc_sym, DP_TPS4_SYM[0]));
        @(negedge clk); enc_data = 8'hBC; enc_k = 1'b1; @(posedge clk); #1;
        if (enc_sym !== DP_TPS4_SYM[1])
            fail_msg($sformatf("TPS4[1] enc=%03h exp=%03h", enc_sym, DP_TPS4_SYM[1]));
        @(negedge clk); enc_data = 8'hBC; enc_k = 1'b1; @(posedge clk); #1;
        if (enc_sym !== DP_TPS4_SYM[2])
            fail_msg($sformatf("TPS4[2] enc=%03h exp=%03h", enc_sym, DP_TPS4_SYM[2]));
        @(negedge clk); enc_data = 8'h1C; enc_k = 1'b1; @(posedge clk); #1;
        if (enc_sym !== DP_TPS4_SYM[3])
            fail_msg($sformatf("TPS4[3] enc=%03h exp=%03h", enc_sym, DP_TPS4_SYM[3]));

        // All data bytes, both RD states.
        for (int unsigned rd = 0; rd < 2; rd++) begin
            for (int unsigned b = 0; b < 256; b++) begin
                check_enc(rd[0], 1'b0, b[7:0]);
            end
        end

        // K characters, both RD states.
        for (int unsigned rd = 0; rd < 2; rd++) begin
            for (int unsigned i = 0; i < K_LEN; i++) begin
                check_enc(rd[0], 1'b1, K_BYTES[i]);
            end
        end

        // Invalid symbols must be rejected.
        dec_set_rd(1'b0);
        @(negedge clk); dec_sym = 10'h000; @(posedge clk); #1;
        if (!dec_code_err)
            fail_msg("decoder accepted 10'h000");
        dec_set_rd(1'b0);
        @(negedge clk); dec_sym = 10'h3FF; @(posedge clk); #1;
        if (!dec_code_err)
            fail_msg("decoder accepted 10'h3FF");

        done = 1'b1;
        if (!fail) $display("DP_CODING_CHECK: PASS");
    end

endmodule
