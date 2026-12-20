/*
 * mach65 shell -- stereo sound out, from a machine's signed 16-bit
 * samples (the SNES: 32,000 a second, left and right) to the boards'
 * outputs. All on the pixel clock.
 *
 *   sd_l, sd_r    one-bit sigma-delta signals, one a channel, for a
 *                 resistor and a capacitor each (Lakritz, Konfekt): the
 *                 last sample, held, modulated at the pixel clock
 *   bck, ws, din  for a PT8211 DAC (Mozart): 48,000 frames a second of
 *                 16 bits a channel, framed as sh_audio.v frames them;
 *                 each frame takes the last sample of each channel (no
 *                 filter: the machine's own rate is near enough)
 *
 * Which half of the frame is the left channel (WS high here) is as
 * remembered of the DAC's data sheet: if left and right come out
 * swapped, it is this.
 *
 * NOT RUN ON A BOARD.
 * Sources: PT8211 (the data sheet's timing diagram), through sh_audio.v.
 */
`default_nettype none
module sh_audio_st #(
    parameter CLK_HZ = 25200000
) (
    input  wire        clk,
    input  wire        rst,
    input  wire signed [15:0] snd_l,
    input  wire signed [15:0] snd_r,
    input  wire        snd_stb,
    output reg         sd_l,
    output reg         sd_r,
    output wire        bck,
    output wire        ws,
    output wire        din
);
    reg  signed [15:0] hl, hr;
    reg  [16:0] al, ar;
    always @(posedge clk) begin
        if (rst) begin hl <= 16'sd0; hr <= 16'sd0; al <= 17'd0; ar <= 17'd0; sd_l <= 1'b0; sd_r <= 1'b0; end
        else begin
            if (snd_stb) begin hl <= snd_l; hr <= snd_r; end
            al <= {1'b0, al[15:0]} + {1'b0, hl[15] ^ 1'b1, hl[14:0]};
            ar <= {1'b0, ar[15:0]} + {1'b0, hr[15] ^ 1'b1, hr[14:0]};
            sd_l <= al[16]; sd_r <= ar[16];
        end
    end

    // ---- 48,000 frames a second, as sh_audio.v ----
    localparam [25:0] STEP = 64 * 48000;
    reg  [25:0] acc;
    wire [26:0] sum = {1'b0, acc} + {1'b0, STEP};
    wire        slot = (sum >= CLK_HZ);
    reg  [5:0]  phase;
    reg  [15:0] sr;
    assign bck = phase[0];
    assign ws  = phase[5];
    assign din = sr[15];
    always @(posedge clk) begin
        if (rst) begin acc <= 26'd0; phase <= 6'd0; sr <= 16'd0; end
        else begin
            acc <= slot ? sum[25:0] - CLK_HZ : sum[25:0];
            if (slot) begin
                phase <= phase + 6'd1;
                if (phase[0]) begin
                    // the half about to begin: WS high (phase 32-63) the left
                    if (phase[4:0] == 5'd31) sr <= phase[5] ? hr : hl;
                    else sr <= {sr[14:0], 1'b0};
                end
            end
        end
    end
endmodule
`default_nettype wire
