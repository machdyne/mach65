/*
 * mach65 shell -- the locked display (sh_video.v) for a machine whose
 * dots are colours already: 15 bits, five each of red, green and blue
 * from the low bits up, as the SNES makes them.
 *
 * As sh_video: the machine starts its lines, each shown twice (H pixel
 * clocks each) a line late from a two-line buffer, 256 dots of two
 * pixel clocks from X0; 240 lines of picture, 5 of front porch, 1 of
 * sync. A line the machine has not drawn into since it began (the
 * SNES's lines after its 224 or 239) is black.
 *
 * Sources: VESA-DMT, DVI-1.0 (as sh_video.v); docs/timing.md.
 */
`default_nettype none
module sh_video15 #(
    parameter H = 800,
    parameter X0 = 64
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [8:0]  m_dot,
    input  wire [8:0]  m_line,
    input  wire        pix_stb,
    input  wire [14:0] pix,
    input  wire [7:0]  pix_x,
    input  wire [7:0]  pix_y,
    output reg  [7:0]  r,
    output reg  [7:0]  g,
    output reg  [7:0]  b,
    output reg         de,
    output reg         hsync,
    output reg         vsync
);
    reg [14:0] lb [0:511];
    reg [14:0] lb_q, c;             // two clocks from position to colour, as sh_video
    integer i0;
    initial for (i0 = 0; i0 < 512; i0 = i0 + 1) lb[i0] = 15'd0;
    reg [1:0]  drawn;               // each half of the buffer: drawn into since its line began
    reg        was0;
    reg [11:0] hc;
    reg [8:0]  ml;
    wire start = (m_dot == 9'd0) && !was0;
    wire        half = (hc >= H);
    wire [11:0] hx = half ? hc - H : hc;
    wire        vact = (ml >= 9'd1 && ml <= 9'd240);
    wire        hact = (hx < 12'd640);
    wire        win  = (hx >= X0 && hx < X0 + 512);
    wire [11:0] wx   = hx - X0;
    reg de1, hs1, vs1, win1, de2, hs2, vs2, win2;
    always @(posedge clk) begin
        if (pix_stb) begin lb[{pix_y[0], pix_x}] <= pix; drawn[pix_y[0]] <= 1'b1; end
        lb_q <= lb[{~ml[0], wx[8:1]}];
        c <= lb_q;
        was0 <= (m_dot == 9'd0);
        if (rst) begin hc <= 12'd0; ml <= 9'd0; drawn <= 2'b00; end
        else if (start) begin
            hc <= 12'd0; ml <= m_line;
            drawn[m_line[0]] <= 1'b0;   // the half this line will draw into
        end else if (hc != 12'hfff) hc <= hc + 12'd1;
        de1 <= vact && hact; win1 <= win && drawn[~ml[0]];
        hs1 <= !(hx >= 12'd656 && hx < 12'd752);
        vs1 <= !(ml == 9'd246);
        de2 <= de1; win2 <= win1; hs2 <= hs1; vs2 <= vs1;
        de <= de2; hsync <= hs2; vsync <= vs2;
        if (de2 && win2) begin
            r <= {c[4:0], c[4:2]};
            g <= {c[9:5], c[9:7]};
            b <= {c[14:10], c[14:12]};
        end else {r, g, b} <= 24'd0;
    end
endmodule
`default_nettype wire
