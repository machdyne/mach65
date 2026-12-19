/*
 * mach65 -- board top of the NES, for the ECP5 boards (pins in
 * boards/<board>.lpf): the system of nes_sys.v, the PLLs, the USB
 * ports as controllers, the card, and the main memory's pins: SDRAM
 * (BOARD_SDRAM, Lakritz) or DDR3 (BOARD_DDR3, Mozart with Sechzig
 * ML2). With DDR3 there is a third PLL and a second clock: the DDR3's
 * 48 MHz, divided from its 96 MHz edge clock by Zeitlos's ddr3_clk.v;
 * the memory's side of the system runs on it (sh_ddr3mem.v), and its
 * reset is Zeitlos's: 4096 cycles after that PLL has locked.
 *
 *   PRECISE = 1   two PLLs in a row: the NES 15 parts in a million fast
 *   PRECISE = 0   one PLL, the setting Mach86 and Zeitlos run these
 *                 boards with: 267 parts in a million fast
 * (boards/nes_test/top.v and docs/timing.md say more.)
 *
 * Controllers: keyboards and game pads on the two USB ports, at low
 * or full speed, also behind a hub: Zeitlos's USB host controller on
 * the board's 48 MHz (shell/rtl/sh_usb.v), served by the I/O
 * processor's firmware (shell/fw/pads.c has the keys). The test
 * bitstreams (boards/nes_test) still have the two small HID hosts.
 *
 * NOT RUN ON A BOARD.
 * Sources: ECP5-PLL; Mach86's rtl/boards/lakritz.v (the DVI output
 * cells); Zeitlos's sdram_kianv.v (the SDRAM's
 * clock inverted) and sysctl.v (the DDR3's clocks and reset).
 */
`default_nettype none
module top #(
    parameter PRECISE = 1,
    parameter ODD_SKIP = 1,
    parameter SD_CAPTURE_NEG = 1    // 0: the SDRAM's answers taken half a period earlier (sh_sdram.v)
) (
    input  wire CLK_48,
    output wire LED_B,
    output wire DDMI_CK_P,
    output wire DDMI_D0_P,
    output wire DDMI_D1_P,
    output wire DDMI_D2_P,
`ifdef BOARD_SIGMADELTA
    output wire AUDIO_L,
    output wire AUDIO_R,
`endif
`ifdef BOARD_PT8211
    output wire AUD_BCK,
    output wire AUD_WS,
    output wire AUD_DIN,
`endif
    output wire SD_SS,
    output wire SD_SCK,
    output wire SD_MOSI,
    input  wire SD_MISO,
`ifdef BOARD_SD_DAT
    input  wire SD_DAT1,            // the card's two other data lines: not used in SPI mode,
    input  wire SD_DAT2,            // held high by the pins' pull-ups (as Mach86 has them)
`endif
`ifdef BOARD_DDR3
    output wire [15:0] ddr3_a,
    output wire [2:0]  ddr3_ba,
    output wire        ddr3_ras_n,
    output wire        ddr3_cas_n,
    output wire        ddr3_we_n,
    output wire        ddr3_cs_n,
    output wire        ddr3_cke,
    output wire        ddr3_odt,
    output wire        ddr3_reset_n,
    output wire [1:0]  ddr3_dm,
    inout  wire [15:0] ddr3_dq,
    inout  wire [1:0]  ddr3_dqs_p,
    output wire        ddr3_clk_p,
`endif
    inout  wire [1:0] usb_host_dp,
    inout  wire [1:0] usb_host_dm
`ifdef BOARD_SDRAM
    ,
    output wire [12:0] sdram_a,
    output wire [1:0]  sdram_ba,
    output wire        sdram_cs_n,
    output wire        sdram_cke,
    output wire        sdram_ras_n,
    output wire        sdram_cas_n,
    output wire        sdram_we_n,
    output wire [1:0]  sdram_dm,
    inout  wire [15:0] sdram_dq,
    output wire        sdram_clock
`endif
);
    wire bclk, pclk, locked;
    generate if (PRECISE) begin : two
        wire mid, lock1, lock2;
        sh_pll_ecp5 #(.IDIV(9), .FB(31), .OP(4), .PIXEL(0)) pll1 (.clkin(CLK_48), .bclk(mid), .pclk(), .locked(lock1));
        sh_pll_ecp5 #(.IDIV(21), .FB(16), .OP(5), .PIXEL(1)) pll2 (.clkin(mid), .bclk(bclk), .pclk(pclk), .locked(lock2));
        assign locked = lock1 & lock2;
    end else begin : one
        sh_pll_ecp5 #(.IDIV(8), .FB(21), .OP(5), .PIXEL(1)) pll (.clkin(CLK_48), .bclk(bclk), .pclk(pclk), .locked(locked));
    end endgenerate

    // ---- controllers: the USB hosts want 12 MHz, the board's 48 by four ----
    wire [1:0] t_r, t_g, t_b, t_c;
    wire led, s_sd, s_bck, s_ws, s_din;
`ifdef BOARD_DDR3
    // The DDR3's clocks (Zeitlos's ddr3_clk.v with its PLL) and reset.
    wire d_clk, d_eclk, d_ddrdel, d_pause, d_phy_rst, d_phy_ready, d_pll_locked;
    ddr3_clk dclk (
        .clk48_i(CLK_48), .rst_i(1'b0), .sys_clk_o(d_clk), .eclk_o(d_eclk), .ddrdel_o(d_ddrdel),
        .pause_o(d_pause), .phy_rst_o(d_phy_rst), .ready_o(d_phy_ready), .locked_o(d_pll_locked));
    reg [11:0] d_rc = 12'd0;
    wire       d_rstn = &d_rc;
    always @(posedge d_clk) begin
        if (!d_pll_locked) d_rc <= 12'd0;
        else if (!d_rstn) d_rc <= d_rc + 12'd1;
    end
    nes_sys #(.H(800), .ODD_SKIP(ODD_SKIP), .MEM_DDR3(1), .FIRMWARE("build/fw/iop-ddr3.hex"), .CLK_HZ(PRECISE ? 25193651 : 25200000)) sys (
        .pclk(pclk), .bclk(bclk), .locked(locked),
        .pad1(8'd0), .pad2(8'd0), .reset_key(1'b0), .menu_key(1'b0),
        .clk48(CLK_48), .usb_dp(usb_host_dp), .usb_dm(usb_host_dm),
        .tmds_r(t_r), .tmds_g(t_g), .tmds_b(t_b), .tmds_c(t_c), .led(led),
        .snd_sd(s_sd), .snd_bck(s_bck), .snd_ws(s_ws), .snd_din(s_din),
        .sd_ss(SD_SS), .sd_sck(SD_SCK), .sd_mosi(SD_MOSI), .sd_miso(SD_MISO),
        .sd_cke(), .sd_cs_n(), .sd_ras_n(), .sd_cas_n(), .sd_we_n(),
        .sd_ba(), .sd_a(), .sd_dm(), .sd_dq_o(), .sd_dq_oe(), .sd_dq_i(16'd0),
        .d_clk(d_clk), .d_rst(!d_rstn), .d_eclk(d_eclk), .d_ddrdel(d_ddrdel), .d_pause(d_pause),
        .d_phy_rst(d_phy_rst), .d_phy_ready(d_phy_ready), .d_pll_locked(d_pll_locked),
        .ddr3_a(ddr3_a), .ddr3_ba(ddr3_ba), .ddr3_ras_n(ddr3_ras_n), .ddr3_cas_n(ddr3_cas_n), .ddr3_we_n(ddr3_we_n),
        .ddr3_cs_n(ddr3_cs_n), .ddr3_cke(ddr3_cke), .ddr3_odt(ddr3_odt), .ddr3_reset_n(ddr3_reset_n),
        .ddr3_dm(ddr3_dm), .ddr3_dq(ddr3_dq), .ddr3_dqs_p(ddr3_dqs_p), .ddr3_clk_p(ddr3_clk_p),
        .vr(), .vg(), .vb(), .vde(), .vhs(), .vvs(), .running(), .dot_tick(), .show_text(),
        .dbg_ce(), .dbg_addr(), .dbg_rw(), .dbg_pad1(), .dbg_pad2(), .dbg_dout(), .dbg_din(),
        .pix_stb(), .pix(), .pix_x(), .pix_y(), .snd(), .snd_stb()
    );
    wire _unused = &{1'b0, SD_CAPTURE_NEG[0]};
`else
    wire [15:0] m_dq_o, m_dq_i;
    wire        m_dq_oe;
    wire [15:0] nc_dq;
    wire [1:0]  nc_dqs;
    nes_sys #(.H(800), .ODD_SKIP(ODD_SKIP), .SD_CAPTURE_NEG(SD_CAPTURE_NEG), .CLK_HZ(PRECISE ? 25193651 : 25200000)) sys (
        .pclk(pclk), .bclk(bclk), .locked(locked),
        .pad1(8'd0), .pad2(8'd0), .reset_key(1'b0), .menu_key(1'b0),
        .clk48(CLK_48), .usb_dp(usb_host_dp), .usb_dm(usb_host_dm),
        .tmds_r(t_r), .tmds_g(t_g), .tmds_b(t_b), .tmds_c(t_c), .led(led),
        .snd_sd(s_sd), .snd_bck(s_bck), .snd_ws(s_ws), .snd_din(s_din),
        .sd_ss(SD_SS), .sd_sck(SD_SCK), .sd_mosi(SD_MOSI), .sd_miso(SD_MISO),
        .sd_cke(sdram_cke), .sd_cs_n(sdram_cs_n), .sd_ras_n(sdram_ras_n), .sd_cas_n(sdram_cas_n), .sd_we_n(sdram_we_n),
        .sd_ba(sdram_ba), .sd_a(sdram_a), .sd_dm(sdram_dm), .sd_dq_o(m_dq_o), .sd_dq_oe(m_dq_oe), .sd_dq_i(m_dq_i),
        .d_clk(1'b0), .d_rst(1'b1), .d_eclk(1'b0), .d_ddrdel(1'b0), .d_pause(1'b0), .d_phy_rst(1'b1), .d_phy_ready(1'b0), .d_pll_locked(1'b0),
        .ddr3_a(), .ddr3_ba(), .ddr3_ras_n(), .ddr3_cas_n(), .ddr3_we_n(), .ddr3_cs_n(), .ddr3_cke(), .ddr3_odt(), .ddr3_reset_n(),
        .ddr3_dm(), .ddr3_dq(nc_dq), .ddr3_dqs_p(nc_dqs), .ddr3_clk_p(),
        .vr(), .vg(), .vb(), .vde(), .vhs(), .vvs(), .running(), .dot_tick(), .show_text(),
        .dbg_ce(), .dbg_addr(), .dbg_rw(), .dbg_pad1(), .dbg_pad2(), .dbg_dout(), .dbg_din(),
        .pix_stb(), .pix(), .pix_x(), .pix_y(), .snd(), .snd_stb()
    );
    assign sdram_clock = ~pclk;
    assign sdram_dq = m_dq_oe ? m_dq_o : 16'hzzzz;
    assign m_dq_i = sdram_dq;
`endif
`ifdef BOARD_SD_DAT
    wire _unused_sd = &{1'b0, SD_DAT1, SD_DAT2};
`endif
`ifdef BOARD_SIGMADELTA
    assign AUDIO_L = s_sd;
    assign AUDIO_R = s_sd;
`endif
`ifdef BOARD_PT8211
    assign AUD_BCK = s_bck;
    assign AUD_WS = s_ws;
    assign AUD_DIN = s_din;
`endif
    assign LED_B = led;

    ODDRX1F o_c (.D0(t_c[0]), .D1(t_c[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_CK_P));
    ODDRX1F o_0 (.D0(t_b[0]), .D1(t_b[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_D0_P));
    ODDRX1F o_1 (.D0(t_g[0]), .D1(t_g[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_D1_P));
    ODDRX1F o_2 (.D0(t_r[0]), .D1(t_r[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_D2_P));
endmodule
`default_nettype wire
