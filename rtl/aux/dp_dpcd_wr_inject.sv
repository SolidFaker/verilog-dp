`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_dpcd_wr_inject
//   - Verification-only native AUX DPCD byte write, used to check that the sink
//     NACKs invalid link-configuration values and accepts valid ones
//   - Rising-edge start; holds the AUX master request until completion
// -----------------------------------------------------------------------------
module dp_dpcd_wr_inject (
    input  logic         clk,
    input  logic         rst,

    input  logic         start,
    input  logic         rd,
    input  logic         i2c,
    input  logic [19:0]  addr,
    input  logic [7:0]   data,
    input  logic [127:0] rsp_rdata,

    output logic         req_start,
    output logic         req_write,
    output logic         req_i2c,
    output logic [19:0]  req_addr,
    output logic [4:0]   req_len,
    output logic [127:0] req_wdata,
    input  logic         req_done,
    input  logic         req_error,

    output logic         busy,
    output logic         done,
    output logic         error,
    output logic [7:0]   rdata
);

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_WR,
        ST_WAIT,
        ST_DONE
    } state_t;

    state_t state_q;
    logic   start_q;

    assign busy = (state_q != ST_IDLE);

    always_comb begin
        req_start = 1'b0;
        req_write = !rd;
        req_i2c   = i2c;
        req_addr  = addr;
        req_len   = 5'd1;
        req_wdata = {120'h0, data};
        if (state_q == ST_WR)
            req_start = 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q <= ST_IDLE;
            start_q <= 1'b0;
            done    <= 1'b0;
            error   <= 1'b0;
            rdata   <= 8'h00;
        end else begin
            start_q <= start;
            done    <= 1'b0;
            case (state_q)
                ST_IDLE: begin
                    if (start && !start_q) begin
                        error   <= 1'b0;
                        state_q <= ST_WR;
                    end
                end
                ST_WR: begin
                    state_q <= ST_WAIT;
                end
                ST_WAIT: begin
                    if (req_done) begin
                        error   <= req_error;
                        rdata   <= req_error ? 8'h00 : rsp_rdata[7:0];
                        done    <= 1'b1;
                        state_q <= ST_DONE;
                    end
                end
                ST_DONE: begin
                    state_q <= ST_IDLE;
                end
                default: state_q <= ST_IDLE;
            endcase
        end
    end

endmodule
