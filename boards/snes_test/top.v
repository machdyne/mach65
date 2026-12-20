/*
 * mach65 -- board top of the SNES test, for the ECP5 boards with SDRAM
 * (Mozart with the ML1 module; pins in boards/<board>.lpf).
 *
 * The machine (rtl/snes/snes.v) runs our test cartridge (roms/snes/
 * test), built into block RAM, with its work RAM in the board's SDRAM
 * on sh_sdram2x: the first step to the SNES on a board. No card, no
 * menu; the sound to the DAC.
 *
 * Clocks, from one PLL: 48 * 21/8 = 126 MHz for the DVI bits, a 25.2
 * MHz pixel clock, and 50.4 MHz for the SDRAM, its edges on the pixel
 * clock's. The machine's master clock is 1364 in every 1600 pixel
 * clocks (21.483 MHz for 21.477: 3 parts in 10000 fast), so that a
 * line of the machine is two lines of the display, of 800.
 *
 * Controllers: the two USB host ports, a pad or a keyboard in either
 * (shell/rtl/sh_pad_snes.v has the keys); F12 on a keyboard is the
 * reset button. The LED blinks with the frames.
 *
 * With CAPTURE_NEG = 0 the SDRAM's answers are taken half a clock
 * earlier (sh_sdram2x.v): try that one if the work RAM check fails.
 *
 * Sources: ECP5-PLL; docs/timing.md; Mach86's rtl/boards/lakritz.v
 * (how the DVI output cells are wired); Zeitlos (how its boards clock
 * the SDRAM).
 */
`default_nettype none
module top #(
    parameter CAPTURE_NEG = 1,
    parameter ROM_HEX = "build/roms/mach65-snes-test.hex"
) (
    input  wire CLK_48,
    output wire LED_B,
    output wire DDMI_CK_P,
    output wire DDMI_D0_P,
    output wire DDMI_D1_P,
    output wire DDMI_D2_P
`ifdef BOARD_PT8211
    , output wire AUD_BCK
    , output wire AUD_WS
    , output wire AUD_DIN
`endif
`ifdef BOARD_USB
    , inout  wire [1:0] usb_host_dp
    , inout  wire [1:0] usb_host_dm
`endif
    , output wire [12:0] sdram_a
    , output wire [1:0]  sdram_ba
    , output wire        sdram_cs_n
    , output wire        sdram_cke
    , output wire        sdram_ras_n
    , output wire        sdram_cas_n
    , output wire        sdram_we_n
    , output wire [1:0]  sdram_dm
    , inout  wire [15:0] sdram_dq
    , output wire        sdram_clock
);
    wire bclk, pclk, clk2, locked;
    sh_pll_ecp5 #(.IDIV(8), .FB(21), .OP(4), .PIXEL(1), .X2(1)) pll (
        .clkin(CLK_48), .bclk(bclk), .pclk(pclk), .clk2(clk2), .locked(locked));

    // ---- reset: until the clocks are locked and the SDRAM is ready ----
    reg [3:0] lk = 4'd0;
    always @(posedge pclk) lk <= {lk[2:0], locked};
    wire rst_p = !lk[3];
    wire ready, reset_btn;
    reg  [2:0] mrst = 3'b111;
    always @(posedge pclk) mrst <= {mrst[1:0], rst_p || !ready || reset_btn};
    wire rst_m = mrst[2];

    // ---- controllers ----
    wire [15:0] pad0, pad1;
`ifdef BOARD_USB
    reg [1:0] div12 = 2'd0;
    always @(posedge CLK_48) div12 <= div12 + 2'd1;
    wire      clk12 = div12[1];
    reg [7:0] upor = 8'd0;
    always @(posedge clk12) if (!upor[7]) upor <= upor + 8'd1;
    wire [15:0] upad [0:1];
    wire [1:0]  ureset;
    genvar gi;
    generate for (gi = 0; gi < 2; gi = gi + 1) begin : usb
        wire [1:0] typ;
        wire [7:0] mod, k1, k2, k3, k4;
        wire [63:0] rep;
        wire gl, gr, gu, gd, ga, gb, gx, gy, gsel, gsta;
        usb_hid_host hid (
            .usbclk(clk12), .usbrst_n(upor[7]),
            .usb_dm(usb_host_dm[gi]), .usb_dp(usb_host_dp[gi]),
            .typ(typ), .report(), .conerr(),
            .key_modifiers(mod), .key1(k1), .key2(k2), .key3(k3), .key4(k4),
            .mouse_btn(), .mouse_dx(), .mouse_dy(),
            .game_l(gl), .game_r(gr), .game_u(gu), .game_d(gd),
            .game_a(ga), .game_b(gb), .game_x(gx), .game_y(gy), .game_sel(gsel), .game_sta(gsta),
            .dbg_hid_report(rep));
        sh_pad_snes pad (
            .typ(typ), .key_modifiers(mod), .key1(k1), .key2(k2), .key3(k3), .key4(k4),
            .game_l(gl), .game_r(gr), .game_u(gu), .game_d(gd),
            .game_a(ga), .game_b(gb), .game_x(gx), .game_y(gy), .game_sel(gsel), .game_sta(gsta),
            .report(rep), .pad(upad[gi]), .reset_key(ureset[gi]));
    end endgenerate
    reg [33:0] s1 = 34'd0, s2 = 34'd0;
    always @(posedge pclk) begin s1 <= {ureset, upad[1], upad[0]}; s2 <= s1; end
    assign pad0 = s2[15:0];
    assign pad1 = s2[31:16];
    assign reset_btn = |s2[33:32];
`else
    assign pad0 = 16'd0;
    assign pad1 = 16'd0;
    assign reset_btn = 1'b0;
`endif

    // ---- the machine and its memory ----
    wire        pix_we, frame_start;
    wire [7:0]  pix_x, pix_line;
    wire [14:0] pix;
    wire [8:0]  vdot, vline;
    snes_sys #(.CAPTURE_NEG(CAPTURE_NEG), .ROM_HEX(ROM_HEX)) sys (
        .pclk(pclk), .clk2(clk2), .rst_p(rst_p), .rst_m(rst_m), .ready(ready), .pad0(pad0), .pad1(pad1),
        .pix_we(pix_we), .pix_x(pix_x), .pix_line(pix_line), .pix(pix), .frame_start(frame_start),
        .vid_dot(vdot), .vid_line(vline),
        .dbg_mce(), .dbg_alate(), .snd_stb(), .snd_l(), .snd_r(),
        .aud_sd_l(), .aud_sd_r(), .aud_bck(a_bck), .aud_ws(a_ws), .aud_din(a_din), .dbg_cyc(), .dbg_addr(), .dbg_wr(), .dbg_io(), .dbg_data(),
        .sd_cke(sdram_cke), .sd_cs_n(sdram_cs_n), .sd_ras_n(sdram_ras_n), .sd_cas_n(sdram_cas_n), .sd_we_n(sdram_we_n),
        .sd_ba(sdram_ba), .sd_a(sdram_a), .sd_dm(sdram_dm), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe), .sd_dq_i(sdram_dq));
    wire [15:0] dq_o;
    wire        dq_oe;
    assign sdram_dq = dq_oe ? dq_o : 16'hzzzz;
    assign sdram_clock = ~clk2;

    // ---- the picture ----
    wire [7:0] vr, vg, vb;
    wire       vde, vhs, vvs;
    sh_video15 #(.H(800), .X0(64)) video (
        .clk(pclk), .rst(rst_m), .m_dot(vdot), .m_line(vline),
        .pix_stb(pix_we), .pix(pix), .pix_x(pix_x), .pix_y(pix_line + 8'd1),
        .ov_show(1'b0), .ov_x(), .ov_y(), .ov_on(1'b0), .ov_hl(1'b0),
        .r(vr), .g(vg), .b(vb), .de(vde), .hsync(vhs), .vsync(vvs));
    wire [1:0] t_r, t_g, t_b, t_c;
    m86_dvi dvi (
        .pclk(pclk), .bclk(bclk), .r(vr), .g(vg), .b(vb), .de(vde), .hsync(vhs), .vsync(vvs),
        .tmds_r(t_r), .tmds_g(t_g), .tmds_b(t_b), .tmds_c(t_c));
    ODDRX1F o_c (.D0(t_c[0]), .D1(t_c[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_CK_P));
    ODDRX1F o_0 (.D0(t_b[0]), .D1(t_b[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_D0_P));
    ODDRX1F o_1 (.D0(t_g[0]), .D1(t_g[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_D1_P));
    ODDRX1F o_2 (.D0(t_r[0]), .D1(t_r[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_D2_P));

    // ---- the LED: changes every 32 frames; on while the SDRAM is not ready ----
    reg [4:0] fcnt = 5'd0;
    reg       blink = 1'b0;
    always @(posedge pclk) if (frame_start) begin fcnt <= fcnt + 5'd1; if (fcnt == 5'd31) blink <= !blink; end
    assign LED_B = ready ? blink : 1'b1;

    wire a_bck, a_ws, a_din;
`ifdef BOARD_PT8211
    assign AUD_BCK = a_bck;
    assign AUD_WS = a_ws;
    assign AUD_DIN = a_din;
`endif
endmodule
`default_nettype wire
