/*
 * mach65 -- board top of the NES display test, for the ECP5 boards
 * (pins in boards/<board>.lpf).
 *
 *   PRECISE = 0   one PLL, the setting Mach86 and Zeitlos run these
 *                 boards with: 48 * 21/8 = 126 MHz, a 25.2 MHz pixel
 *                 clock. The NES then runs 267 parts in a million fast
 *                 (60.1145 pictures a second for 60.0985).
 *   PRECISE = 1   two PLLs in a row: 48 * 31/9 = 165.33 MHz, then
 *                 * 16/21 = 125.968 MHz, a 25.19365 MHz pixel clock:
 *                 15 parts in a million fast (60.0994).
 *   ODD_SKIP = 0  for the test only: every frame the full length, so
 *                 no display line is ever shorter than the others.
 *
 * With -DBOARD_USB the two USB host ports are controllers: a pad or
 * a keyboard in either (shell/rtl/sh_pad.v has the keys); the first
 * port is the first controller, the second the second, and with
 * BOTH_ON_ONE (the default) both work the first controller too. F12
 * on a keyboard is the reset button.
 *
 * With -DCART a file cart.vh on the include path names the cartridge
 * (tools/nes2cart.py writes it); without, it is our test cartridge.
 *
 * Sources: ECP5-PLL; docs/timing.md; Mach86's rtl/boards/lakritz.v
 * (how the DVI output cells are wired).
 */
`default_nettype none
`ifdef CART
`include "cart.vh"
`endif
module top #(
    parameter PRECISE = 1,
    parameter ODD_SKIP = 1,
    parameter BOTH_ON_ONE = 1,
    parameter SDRAM = 0,            // 1: the machine runs from SDRAM (boards with BOARD_SDRAM)
    parameter SD_CAPTURE_NEG = 1    // 0: the SDRAM's answers taken half a period earlier (sh_sdram.v)
) (
    input  wire CLK_48,
    output wire LED_B,
    output wire DDMI_CK_P,
    output wire DDMI_D0_P,
    output wire DDMI_D1_P,
    output wire DDMI_D2_P
`ifdef BOARD_SIGMADELTA
    , output wire AUDIO_L           // sound: one bit, a resistor and a capacitor on the board
    , output wire AUDIO_R
`endif
`ifdef BOARD_PT8211
    , output wire AUD_BCK           // sound: the PT8211 DAC
    , output wire AUD_WS
    , output wire AUD_DIN
`endif
`ifdef BOARD_DDR3
    , output wire ddr3_reset_n      // the DDR3 is not used: held in reset
`endif
`ifdef BOARD_USB
    , inout  wire [1:0] usb_host_dp
    , inout  wire [1:0] usb_host_dm
`endif
`ifdef BOARD_SDRAM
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

    wire [1:0] t_r, t_g, t_b, t_c;
    wire led, s_sd, s_bck, s_ws, s_din;
    // ---- controllers ----
    wire [7:0] pad1, pad2;
    wire       reset_btn;
`ifdef BOARD_USB
    // the USB hosts want 12 MHz: the board's 48 by four
    reg [1:0] div12 = 2'd0;
    always @(posedge CLK_48) div12 <= div12 + 2'd1;
    wire      clk12 = div12[1];
    reg [7:0] upor = 8'd0;
    always @(posedge clk12) if (!upor[7]) upor <= upor + 8'd1;
    wire [7:0] upad [0:1];
    wire [1:0] ureset;
    genvar gi;
    generate for (gi = 0; gi < 2; gi = gi + 1) begin : usb
        wire [1:0] typ;
        wire [7:0] mod, k1, k2, k3, k4;
        wire gl, gr, gu, gd, ga, gb, gsel, gsta;
        usb_hid_host hid (
            .usbclk(clk12), .usbrst_n(upor[7]),
            .usb_dm(usb_host_dm[gi]), .usb_dp(usb_host_dp[gi]),
            .typ(typ), .report(), .conerr(),
            .key_modifiers(mod), .key1(k1), .key2(k2), .key3(k3), .key4(k4),
            .mouse_btn(), .mouse_dx(), .mouse_dy(),
            .game_l(gl), .game_r(gr), .game_u(gu), .game_d(gd),
            .game_a(ga), .game_b(gb), .game_x(), .game_y(), .game_sel(gsel), .game_sta(gsta),
            .dbg_hid_report());
        sh_pad pad (
            .typ(typ), .key_modifiers(mod), .key1(k1), .key2(k2), .key3(k3), .key4(k4),
            .game_l(gl), .game_r(gr), .game_u(gu), .game_d(gd),
            .game_a(ga), .game_b(gb), .game_sel(gsel), .game_sta(gsta),
            .pad(upad[gi]), .reset_key(ureset[gi]), .menu_key());
    end endgenerate
    // onto the pixel clock, through two registers
    reg [17:0] s1 = 18'd0, s2 = 18'd0;
    always @(posedge pclk) begin s1 <= {ureset, upad[1], upad[0]}; s2 <= s1; end
    assign pad1 = BOTH_ON_ONE ? (s2[7:0] | s2[15:8]) : s2[7:0];
    assign pad2 = s2[15:8];
    assign reset_btn = |s2[17:16];
`else
    assign pad1 = 8'd0;
    assign pad2 = 8'd0;
    assign reset_btn = 1'b0;
`endif

    wire [15:0] m_dq_o, m_dq_i;
    wire        m_dq_oe;
    wire [12:0] m_a;
    wire [1:0]  m_ba, m_dm;
    wire        m_cke, m_cs_n, m_ras_n, m_cas_n, m_we_n;
    nes_test #(.H(800), .ODD_SKIP(ODD_SKIP), .CLK_HZ(PRECISE ? 25193651 : 25200000), .SDRAM(SDRAM), .SD_CAPTURE_NEG(SD_CAPTURE_NEG)
`ifdef CART
        , .MAPPER(`CART_MAPPER), .MIRROR(`CART_MIRROR), .PRG_AW(`CART_PRG_AW), .CHR_AW(`CART_CHR_AW), .WRAM(`CART_WRAM)
        , .PRG_HEX(`CART_PRG_HEX), .CHR_HEX(`CART_CHR_HEX)
`endif
    ) sys (
        .pclk(pclk), .bclk(bclk), .locked(locked),
        .pad1(pad1), .pad2(pad2), .reset_btn(reset_btn),
        .tmds_r(t_r), .tmds_g(t_g), .tmds_b(t_b), .tmds_c(t_c), .led(led),
        .snd_sd(s_sd), .snd_bck(s_bck), .snd_ws(s_ws), .snd_din(s_din),
        .sd_cke(m_cke), .sd_cs_n(m_cs_n), .sd_ras_n(m_ras_n), .sd_cas_n(m_cas_n), .sd_we_n(m_we_n),
        .sd_ba(m_ba), .sd_a(m_a), .sd_dm(m_dm), .sd_dq_o(m_dq_o), .sd_dq_oe(m_dq_oe), .sd_dq_i(m_dq_i),
        .vr(), .vg(), .vb(), .vde(), .vhs(), .vvs(), .dot_tick(),
        .snd(), .snd_stb(), .snd_frame(), .snd_frame_stb()
    );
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

`ifdef BOARD_DDR3
    assign ddr3_reset_n = 1'b0;
`endif
`ifdef BOARD_SDRAM
    // The SDRAM's clock is the pixel clock inverted, as Zeitlos clocks
    // it on these boards: what we set at our edge it takes half a
    // period later, and what it answers we take half a period after it.
    assign sdram_clock = ~pclk;
    assign sdram_a = m_a; assign sdram_ba = m_ba; assign sdram_dm = m_dm;
    assign sdram_cke = m_cke; assign sdram_cs_n = m_cs_n;
    assign sdram_ras_n = m_ras_n; assign sdram_cas_n = m_cas_n; assign sdram_we_n = m_we_n;
    assign sdram_dq = m_dq_oe ? m_dq_o : 16'hzzzz;
    assign m_dq_i = sdram_dq;
`else
    assign m_dq_i = 16'd0;
`endif
endmodule
`default_nettype wire
