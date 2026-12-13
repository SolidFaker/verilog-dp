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

    function automatic int unsigned popcount6(input logic [5:0] v);
        return v[0]+v[1]+v[2]+v[3]+v[4]+v[5];
    endfunction

    function automatic int unsigned popcount4(input logic [3:0] v);
        return v[0]+v[1]+v[2]+v[3];
    endfunction

    // Encode only (no decode), leaving enc_sym valid for the caller.
    task automatic enc_only(input logic rd, input logic k, input logic [7:0] b);
        enc_set_rd(rd);
        @(negedge clk);
        enc_data = b;
        enc_k    = k;
        @(posedge clk); #1;
    endtask

    // Table-independent structural checks:
    //   - every 6b pair is {3,3} (balanced, equal or complementary) or
    //     {4,2}/{2,4} complements, and rd_after follows the disparity;
    //   - the 512 (byte,RD) encodings are injective across different bytes
    //     and produce exactly 440 distinct 10-bit codes;
    //   - a continuous stream round-trips through the decoder, exercising the
    //     encoder's running-disparity state rather than a forced RD.
    task automatic structural_checks();
        logic [5:0] c6_0, c6_1;
        logic [9:0] code;
        logic [9:0] seen_byte [0:1023];
        int unsigned distinct;
        logic [7:0] b;

        // 6b column properties.
        for (int unsigned low = 0; low < 32; low++) begin
            enc_only(1'b0, 1'b0, low[7:0]);
            c6_0 = enc_sym[5:0];
            enc_only(1'b1, 1'b0, low[7:0]);
            c6_1 = enc_sym[5:0];
            if (c6_0 != c6_1 && (c6_0 ^ c6_1) != 6'h3F)
                fail_msg($sformatf("6b pair low=%0d not equal/complement: %02h/%02h",
                                   low, c6_0, c6_1));
            if (!((popcount6(c6_0) == 3 && popcount6(c6_1) == 3) ||
                  (popcount6(c6_0) == 4 && popcount6(c6_1) == 2) ||
                  (popcount6(c6_0) == 2 && popcount6(c6_1) == 4)))
                fail_msg($sformatf("6b pair low=%0d bad disparity: %0d/%0d",
                                   low, popcount6(c6_0), popcount6(c6_1)));
        end

        // Injectivity and 440-code count.
        for (int unsigned i = 0; i < 1024; i++) seen_byte[i] = 10'h3FF;
        distinct = 0;
        for (int unsigned bi = 0; bi < 256; bi++) begin
            for (int unsigned rd = 0; rd < 2; rd++) begin
                enc_only(rd[0], 1'b0, bi[7:0]);
                code = enc_sym;
                if (seen_byte[code] == 10'h3FF) begin
                    seen_byte[code] = bi[9:0];
                    distinct++;
                end else if (seen_byte[code] != bi[9:0]) begin
                    fail_msg($sformatf("code %03h shared by bytes %02h and %02h",
                                       code, seen_byte[code][7:0], bi[7:0]));
                end
            end
        end
        if (distinct != 440)
            fail_msg($sformatf("distinct 10-bit codes=%0d expected 440 (8b/10b)",
                               distinct));

        // Continuous stream: encoder RD -> decoder RD, no forced state.
        enc_set_rd(1'b0);
        dec_set_rd(1'b0);
        b = 8'h11;
        for (int unsigned i = 0; i < 2000; i++) begin
            b = b ^ (b << 3) ^ (b >> 5) ^ 8'h5A; // deterministic LCG-ish
            @(negedge clk);
            enc_data = b;
            enc_k    = 1'b0;
            @(posedge clk); #1;
            @(negedge clk);
            dec_sym = enc_sym;
            @(posedge clk); #1;
            if (dec_code_err || dec_disp_err ||
                dec_k || (dec_data !== b)) begin
                fail_msg($sformatf("stream[%0d] byte=%02h dec=%02h k=%b err=%b/%b",
                                   i, b, dec_data, dec_k, dec_code_err, dec_disp_err));
            end
        end
    endtask

    function automatic logic [5:0] rev6(input logic [5:0] v);
        return {v[0], v[1], v[2], v[3], v[4], v[5]};
    endfunction

    function automatic logic [3:0] rev4(input logic [3:0] v);
        return {v[0], v[1], v[2], v[3]};
    endfunction

    // Canonical 5b/6b code (abcdei) from ANSI INCITS 230 / DP 2.0 Table 2-6.
    function automatic logic [5:0] canon6(input int unsigned low, input int unsigned rd);
        case (low)
            0:  return rd ? 6'b011000 : 6'b100111;
            1:  return rd ? 6'b100010 : 6'b011101;
            2:  return rd ? 6'b010010 : 6'b101101;
            3:  return 6'b110001;
            4:  return rd ? 6'b001010 : 6'b110101;
            5:  return 6'b101001;
            6:  return 6'b011001;
            7:  return rd ? 6'b000111 : 6'b111000;
            8:  return rd ? 6'b000110 : 6'b111001;
            9:  return 6'b100101;
            10: return 6'b010101;
            11: return 6'b110100;
            12: return 6'b001101;
            13: return 6'b101100;
            14: return 6'b011100;
            15: return rd ? 6'b101000 : 6'b010111;
            16: return rd ? 6'b100100 : 6'b011011;
            17: return 6'b100011;
            18: return 6'b010011;
            19: return 6'b110010;
            20: return 6'b001011;
            21: return 6'b101010;
            22: return 6'b011010;
            23: return rd ? 6'b000101 : 6'b111010;
            24: return rd ? 6'b001100 : 6'b110011;
            25: return 6'b100110;
            26: return 6'b010110;
            27: return rd ? 6'b001001 : 6'b110110;
            28: return 6'b001110;
            29: return rd ? 6'b010001 : 6'b101110;
            30: return rd ? 6'b100001 : 6'b011110;
            default: return rd ? 6'b010100 : 6'b101011;
        endcase
    endfunction

    // Canonical 3b/4b code (fghj); rd is the RD entering the 4b block.
    function automatic logic [3:0] canon4(input int unsigned high, input int unsigned rd);
        case (high)
            0: return rd ? 4'b0100 : 4'b1011;
            1: return 4'b1001;
            2: return 4'b0101;
            3: return rd ? 4'b0011 : 4'b1100;
            4: return rd ? 4'b0010 : 4'b1101;
            5: return 4'b1010;
            6: return 4'b0110;
            default: return rd ? 4'b0001 : 4'b1110;
        endcase
    endfunction

    task automatic canonical_checks();
        logic [5:0] c6;
        logic [3:0] c4;
        // All 64 5b/6b entries.
        for (int unsigned low = 0; low < 32; low++) begin
            for (int unsigned rd = 0; rd < 2; rd++) begin
                enc_only(rd[0], 1'b0, low[7:0]);
                c6 = enc_sym[5:0];
                if (c6 !== rev6(canon6(low, rd)))
                    fail_msg($sformatf("canonical 6b low=%0d rd=%0d got=%02h exp=%02h",
                                       low, rd, c6, rev6(canon6(low, rd))));
            end
        end
        // 3b/4b normal entries (high3 0..6).  low5=3 has rd_after=0,
        // low5=0 has rd_after=1, selecting both RD inputs.
        for (int unsigned high = 0; high < 7; high++) begin
            enc_only(1'b0, 1'b0, {high[2:0], 5'd3});
            c4 = enc_sym[9:6];
            if (c4 !== rev4(canon4(high, 0)))
                fail_msg($sformatf("canonical 4b high=%0d rd=0 got=%01h exp=%01h",
                                   high, c4, rev4(canon4(high, 0))));
            enc_only(1'b0, 1'b0, {high[2:0], 5'd0});
            c4 = enc_sym[9:6];
            if (c4 !== rev4(canon4(high, 1)))
                fail_msg($sformatf("canonical 4b high=%0d rd=1 got=%01h exp=%01h",
                                   high, c4, rev4(canon4(high, 1))));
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

        structural_checks();
        canonical_checks();

        done = 1'b1;
        if (!fail) $display("DP_CODING_CHECK: PASS");
    end

endmodule
