/*
 * mach65 -- board top of the SNES, for the ECP5 boards with SDRAM
 * (Mozart with the ML1 module; pins in boards/<board>.lpf): the system
 * of snes_sys.v, its PLL, the USB ports as controllers, the card.
 *
 * Clocks, from one PLL: 126 MHz for the DVI bits, the 25.2 MHz pixel
 * clock, and 50.4 MHz for the SDRAM (boards/snes_test/top.v says more).
 *
 * Controllers: a pad or a keyboard on each USB port, read by the small
 * HID hosts (shell/ext/usb_hid_host): sh_pad_snes.v has the SNES's
 * keys, sh_pad.v the menu's (the same arrows, Enter, Z and X; Esc
 * goes back to the menu, F12 resets).
 *
 * NOT RUN ON A BOARD.
 * Sources: ECP5-PLL; Mach86's rtl/boards/lakritz.v (the DVI output
 * cells); Zeitlos (how its boards clock the SDRAM).
 */
`default_nettype none
module top #(
    parameter CAPTURE_NEG = 1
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
    input  wire SD_DAT1,
    input  wire SD_DAT2,
`endif
    inout  wire [1:0] usb_host_dp,
    inout  wire [1:0] usb_host_dm,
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
);
    wire bclk, pclk, clk2, locked;
    sh_pll_ecp5 #(.IDIV(8), .FB(21), .OP(4), .PIXEL(1), .X2(1)) pll (
        .clkin(CLK_48), .bclk(bclk), .pclk(pclk), .clk2(clk2), .locked(locked));

    // ---- controllers: the USB hosts want 12 MHz, the board's 48 by four ----
    reg [1:0] div12 = 2'd0;
    always @(posedge CLK_48) div12 <= div12 + 2'd1;
    wire      clk12 = div12[1];
    reg [7:0] upor = 8'd0;
    always @(posedge clk12) if (!upor[7]) upor <= upor + 8'd1;
    wire [15:0] spad [0:1];
    wire [7:0]  mpad [0:1];
    wire [1:0]  ureset, umenu;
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
        sh_pad_snes sp (
            .typ(typ), .key_modifiers(mod), .key1(k1), .key2(k2), .key3(k3), .key4(k4),
            .game_l(gl), .game_r(gr), .game_u(gu), .game_d(gd),
            .game_a(ga), .game_b(gb), .game_x(gx), .game_y(gy), .game_sel(gsel), .game_sta(gsta),
            .report(rep), .pad(spad[gi]), .reset_key(ureset[gi]));
        sh_pad mp (
            .typ(typ), .key_modifiers(mod), .key1(k1), .key2(k2), .key3(k3), .key4(k4),
            .game_l(gl), .game_r(gr), .game_u(gu), .game_d(gd),
            .game_a(ga), .game_b(gb), .game_sel(gsel), .game_sta(gsta),
            .pad(mpad[gi]), .reset_key(), .menu_key(umenu[gi]));
    end endgenerate
    // onto the pixel clock, through two registers
    reg [51:0] s1 = 52'd0, s2 = 52'd0;
    always @(posedge pclk) begin
        s1 <= {umenu, ureset, mpad[1], mpad[0], spad[1], spad[0]};
        s2 <= s1;
    end

    wire [1:0]  t_r, t_g, t_b, t_c;
    wire [15:0] dq_o;
    wire        dq_oe, led;
    wire        a_sdl, a_sdr, a_bck, a_ws, a_din;
    snes_sys #(.CAPTURE_NEG(CAPTURE_NEG)) sys (
        .pclk(pclk), .clk2(clk2), .bclk(bclk), .locked(locked),
        .pad0(s2[15:0]), .pad1(s2[31:16]), .mpad1(s2[39:32]), .mpad2(s2[47:40]),
        .reset_key(|s2[49:48]), .menu_key(|s2[51:50]),
        .tmds_r(t_r), .tmds_g(t_g), .tmds_b(t_b), .tmds_c(t_c), .led(led),
        .sd_ss(SD_SS), .sd_sck(SD_SCK), .sd_mosi(SD_MOSI), .sd_miso(SD_MISO),
        .sd_cke(sdram_cke), .sd_cs_n(sdram_cs_n), .sd_ras_n(sdram_ras_n), .sd_cas_n(sdram_cas_n), .sd_we_n(sdram_we_n),
        .sd_ba(sdram_ba), .sd_a(sdram_a), .sd_dm(sdram_dm), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe), .sd_dq_i(sdram_dq),
        .running(), .show_text(), .dbg_mce(), .dbg_cyc(), .dbg_addr(), .dbg_wr(), .dbg_io(), .dbg_data(), .dbg_alate(),
        .snd_stb(), .snd_l(), .snd_r(), .aud_sd_l(a_sdl), .aud_sd_r(a_sdr), .aud_bck(a_bck), .aud_ws(a_ws), .aud_din(a_din),
        .pix_we(), .pix_x(), .pix_line(), .pix());
    assign sdram_dq = dq_oe ? dq_o : 16'hzzzz;
    assign sdram_clock = ~clk2;

`ifdef BOARD_SD_DAT
    wire _unused_sd = &{1'b0, SD_DAT1, SD_DAT2};
`endif
`ifdef BOARD_SIGMADELTA
    assign AUDIO_L = a_sdl;
    assign AUDIO_R = a_sdr;
`endif
`ifdef BOARD_PT8211
    assign AUD_BCK = a_bck;
    assign AUD_WS = a_ws;
    assign AUD_DIN = a_din;
`endif
    assign LED_B = led;
    ODDRX1F o_c (.D0(t_c[0]), .D1(t_c[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_CK_P));
    ODDRX1F o_0 (.D0(t_b[0]), .D1(t_b[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_D0_P));
    ODDRX1F o_1 (.D0(t_g[0]), .D1(t_g[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_D1_P));
    ODDRX1F o_2 (.D0(t_r[0]), .D1(t_r[1]), .SCLK(bclk), .RST(1'b0), .Q(DDMI_D2_P));
endmodule
`default_nettype wire
