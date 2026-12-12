`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// dp_tx_vbid
//   - DP 8b/10b SST VB-ID 字节组装（DP 2.0 Table 2-6）
//   - bit0 VerticalBlanking_Flag
//   - bit1 FieldID_Flag
//   - bit2 Interlace_Flag
//   - bit3 NoVideoStream_Flag
//   - bit4 AudioMute_Flag
//   - bit5 HDCP SYNC DETECT
//   - bit6 CompressedStream_Flag
//   - bit7 保留 0
// -----------------------------------------------------------------------------
module dp_tx_vbid (
    input  logic vblank,
    input  logic field_id,
    input  logic interlace,
    input  logic no_video,
    input  logic audio_mute,
    input  logic hdcp_sync,
    input  logic compressed,
    output logic [7:0] vbid
);

    assign vbid = {1'b0, compressed, hdcp_sync, audio_mute,
                   no_video, interlace, field_id, vblank};

endmodule
