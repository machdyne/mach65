/*
 * mach65 -- the Atari 2600 as a system: the machine (rtl/a2600), main
 * memory (SDRAM or DDR3) for the cartridge's image, the I/O processor
 * with the card and the menu, the locked display, sound. The same
 * ports and parameters as nes_sys.v, so that a board's top takes
 * either (boards/nes/top.v); what a 2600 has no use for is tied off.
 *
 * The display follows the game's frames. A 2600 has no frame of its
 * own: the program makes one with VSYNC, as long as it likes. Here
 * the line VSYNC begins on is the display's sync line, the 240 lines
 * from the 16th after it are the picture (an NTSC game's 192 with 24
 * to spare above and below), and the lines after those are its front
 * porch, however many the game makes. A game that stops making VSYNC
 * (and the machine while it is off, in the menu) gets a 262-line frame
 * of the display's own, as a television would roll; the display waits
 * three such frames before it, so that a game whose frames are longer
 * than 262 lines keeps its own. docs/a2600.md says what monitors may
 * make of a game's odd frame.
 *
 * Everything runs on the pixel clock; `bclk` (five times it) only
 * serialises. Main memory: the image at 0.
 *
 * Sources: A26-FACTS (VSYNC and the frame it ends); the rest is the
 * shell, as in boards/nes/nes_sys.v.
 */
`default_nettype none
module a2600_sys #(
    parameter H = 800,              // pixel clocks a display line
    parameter CLK_HZ = 25193651,    // the pixel clock
    parameter ODD_SKIP = 1,         // (the NES's; not used)
    parameter SD_CAPTURE_NEG = 1,   // sh_sdram.v
    parameter USB_HOST = 1,         // Zeitlos's USB host controller for the I/O processor (sh_usb.v); 0: the pad inputs only
    parameter MEM_DDR3 = 0,         // main memory: 0 SDRAM (sh_sdram.v), 1 DDR3 (sh_ddr3mem.v and Zeitlos's controller and PHY)
    parameter FIRMWARE = "build/fw/iop-a2600.hex",
    parameter FONT = "build/font8x8.hex",
    parameter PALETTE_HI = "build/a2600_palette_hi.hex",
    parameter PALETTE_LO = "build/a2600_palette_lo.hex"
) (
    input  wire       pclk,
    input  wire       bclk,
    input  wire       locked,
    input  wire [7:0] pad1,         // controllers (sh_pad.v has the bits), on this clock
    input  wire [7:0] pad2,
    input  wire       reset_key,    // the reset button
    input  wire       menu_key,
    input  wire       clk48,        // USB_HOST: the board's 48 MHz
    inout  wire [1:0] usb_dp,
    inout  wire [1:0] usb_dm,
    output wire [1:0] tmds_r,
    output wire [1:0] tmds_g,
    output wire [1:0] tmds_b,
    output wire [1:0] tmds_c,
    output wire       led,
    output wire       snd_sd,       // sound: one-bit sigma-delta
    output wire       snd_bck, snd_ws, snd_din,     // ... and for a PT8211 DAC
    // the card, SPI
    output wire       sd_ss, sd_sck, sd_mosi,
    input  wire       sd_miso,
    // the SDRAM (shell/rtl/sh_sdram.v); its clock is this clock inverted
    output wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n,
    output wire [1:0]  sd_ba,
    output wire [12:0] sd_a,
    output wire [1:0]  sd_dm,
    output wire [15:0] sd_dq_o,
    output wire        sd_dq_oe,
    input  wire [15:0] sd_dq_i,
    // the DDR3, where that is main memory: Zeitlos's system clock and
    // what its ddr3_clk.v makes beside it, a reset on that clock, the pins
    input  wire        d_clk, d_rst, d_eclk, d_ddrdel, d_pause, d_phy_rst, d_phy_ready, d_pll_locked,
    output wire [15:0] ddr3_a,
    output wire [2:0]  ddr3_ba,
    output wire        ddr3_ras_n, ddr3_cas_n, ddr3_we_n, ddr3_cs_n, ddr3_cke, ddr3_odt, ddr3_reset_n,
    output wire [1:0]  ddr3_dm,
    inout  wire [15:0] ddr3_dq,
    inout  wire [1:0]  ddr3_dqs_p,
    output wire        ddr3_clk_p,
    // for the simulation
    output wire [7:0] vr, vg, vb,
    output wire       vde, vhs, vvs,
    output wire       running,
    output wire       dot_tick,
    output wire       show_text,
    output wire       dbg_ce,
    output wire [15:0] dbg_addr,
    output wire       dbg_rw,
    output wire [7:0] dbg_pad1,     // the controllers as the machine gets them
    output wire [7:0] dbg_pad2,
    output wire [7:0] dbg_dout, dbg_din,
    output wire       pix_stb,
    output wire [8:0] pix,
    output wire [7:0] pix_x, pix_y,
    output wire [15:0] snd,
    output wire       snd_stb
);
    // reset: a while after the PLL has locked
    reg [15:0] rcnt = 16'd0;
    reg        rst = 1'b1;
    always @(posedge pclk) begin
        if (!locked) begin rcnt <= 16'd0; rst <= 1'b1; end
        else if (!rcnt[15]) rcnt <= rcnt + 16'd1;
        else rst <= 1'b0;
    end

    wire dot_ce;
    sh_dotclk #(.NUM(228), .DEN(2 * H)) dotclk (.clk(pclk), .rst(rst), .tick(dot_ce));
    assign dot_tick = dot_ce;

    // ---- the I/O processor ----
    wire        off, io_led, text_wr, mem_ready, w_req, w_done;
    wire [31:0] cart;
    wire [10:0] text_addr;
    wire [8:0]  text_data;
    wire [24:0] w_addr;
    wire [7:0]  w_data;
    wire        s_req, s_we, s_ack, s_dirty;
    wire [12:0] s_addr;
    wire [7:0]  s_data, s_q;
    wire [7:0]  c_pad1, c_pad2;     // the controllers: the inputs, or what the firmware found on USB
    wire        c_reset, x_usb;
    assign dbg_pad1 = c_pad1; assign dbg_pad2 = c_pad2;
    wire        x_req, x_reg, x_we, x_ack;
    wire [26:0] x_addr;
    wire [31:0] x_wdata, x_rdata;
    wire [3:0]  x_sel;
    sh_iop #(.FIRMWARE(FIRMWARE), .CLK_HZ(CLK_HZ)) iop (
        .clk(pclk), .rst(rst),
        .sd_ss(sd_ss), .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .text_wr(text_wr), .text_addr(text_addr), .text_data(text_data),
        .off(off), .show_text(show_text), .led(io_led), .cart(cart),
        .pad1(pad1), .pad2(pad2), .reset_key(reset_key), .menu_key(menu_key),
        .pad1_o(c_pad1), .pad2_o(c_pad2), .reset_o(c_reset), .x_usb(x_usb),
        .mem_ready(mem_ready), .w_req(w_req), .w_addr(w_addr), .w_data(w_data), .w_done(w_done),
        .s_req(s_req), .s_we(s_we), .s_addr(s_addr), .s_data(s_data), .s_q(s_q), .s_ack(s_ack), .s_dirty(s_dirty),
        .x_req(x_req), .x_reg(x_reg), .x_we(x_we), .x_addr(x_addr), .x_wdata(x_wdata), .x_sel(x_sel), .x_ack(x_ack), .x_rdata(x_rdata)
    );

    // ---- the machine ----
    wire [15:0] rom_addr;
    wire        rom_cs, jammed;
    wire [7:0]  rom_d;
    wire [7:0]  hc;
    wire [8:0]  fline;
    wire [7:0]  m_x;
    a2600 machine (
        .clk(pclk), .cc(dot_ce), .rst(rst), .soft_rst(c_reset), .off(off), .running(running),
        .cfg_scheme({cart[7], cart[2:0]}), .cfg_sc(cart[3]), .cfg_size2k(cart[10:8]),
        .pad1(c_pad1), .pad2(c_pad2), .sw_bw(cart[4]), .sw_diff(cart[6:5]),
        .rom_addr(rom_addr), .rom_cs(rom_cs), .rom_data(rom_d),
        .pix_stb(pix_stb), .pix(pix), .pix_x(m_x), .hc(hc), .fline(fline),
        .snd(snd), .snd_stb(snd_stb), .jammed(jammed),
        .dbg_ce(dbg_ce), .dbg_addr(dbg_addr), .dbg_rw(dbg_rw), .dbg_dout(dbg_dout), .dbg_din(dbg_din)
    );
    // the machine has no memory the card keeps
    assign s_ack = s_req; assign s_q = 8'd0; assign s_dirty = 1'b0;

    // ---- the display's lines, from the game's VSYNC ----
    // A line starts (for the display) as the machine makes its colour
    // clock 0: then its frame line is known, VSYNC written up to that
    // clock counted. L is the line from the one VSYNC began on.
    reg  [8:0] L = 9'd0;
    reg  [1:0] lock = 2'd0;
    reg  [7:0] hc_was = 8'd0;
    always @(posedge pclk) begin
        hc_was <= hc;
        if (hc == 8'd1 && hc_was == 8'd0) begin
            if (running && fline == 9'd0) begin L <= 9'd0; lock <= 2'd3; end
            else if (L == 9'd261 && lock == 2'd0) L <= 9'd0;
            else if (L >= 9'd399) begin L <= 9'd0; if (lock != 2'd0) lock <= lock - 2'd1; end
            else L <= L + 9'd1;
        end
    end
    // as sh_video.v counts lines: 1 to 240 the picture, 241 to 245 the front porch, 246 the sync
    wire [8:0] m_line = (L == 9'd0) ? 9'd246 :
                        (L < 9'd16) ? 9'd300 + L :
                        (L < 9'd256) ? L - 9'd15 :
                        (L < 9'd260) ? 9'd241 + (L - 9'd256) : 9'd245;
    wire [8:0] m_dot = {1'b0, hc - 8'd2};       // 0 a colour clock after L has followed the line (the display takes m_line then)
    assign pix_x = m_x;
    assign pix_y = {7'd0, ~L[0]};               // the line buffer's half: see sh_video.v (it shows line ml - 1 from ~ml[0])

    // ---- the I/O processor's outside bus: main memory's slow way, or the USB host ----
    wire        xm_req = x_req && !x_usb, xu_req = x_req && x_usb;
    wire        xm_ack, xu_ack;
    wire [31:0] xm_rdata, xu_rdata;
    assign x_ack = x_usb ? xu_ack : xm_ack;
    assign x_rdata = x_usb ? xu_rdata : xm_rdata;
    generate if (USB_HOST) begin : usb
        sh_usb host (
            .pclk(pclk), .prst(rst), .s_req(xu_req), .s_we(x_we), .s_addr(x_addr[10:0]), .s_wdata(x_wdata), .s_sel(x_sel),
            .s_ack(xu_ack), .s_rdata(xu_rdata), .clk48(clk48), .usb_dp(usb_dp), .usb_dm(usb_dm));
    end else begin : nousb
        assign xu_ack = xu_req; assign xu_rdata = 32'd0;
    end endgenerate

    // ---- main memory ----
    generate if (MEM_DDR3 == 0) begin : sdr
        // SDRAM: a read whenever a ROM's address is new
        reg [15:0] pa_last; reg pa_have;
        wire b_req = running && rom_cs && (!pa_have || rom_addr != pa_last);
        always @(posedge pclk) begin
            if (!running) pa_have <= 1'b0;
            else if (b_req) begin pa_last <= rom_addr; pa_have <= 1'b1; end
        end
        sh_sdram #(.CAPTURE_NEG(SD_CAPTURE_NEG)) sdram (
            .clk(pclk), .rst(rst), .ready(mem_ready),
            .a_req(1'b0), .a_addr(25'd0), .a_q(),
            .b_req(b_req), .b_addr({9'd0, rom_addr}), .b_q(rom_d),
            .w_req(w_req), .w_addr(w_addr), .w_data(w_data), .w_done(w_done),
            .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
            .sd_ba(sd_ba), .sd_a(sd_a), .sd_dm(sd_dm), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq_i)
        );
        assign xm_ack = xm_req; assign xm_rdata = 32'd0;
        assign ddr3_a = 16'd0; assign ddr3_ba = 3'd0;
        assign {ddr3_ras_n, ddr3_cas_n, ddr3_we_n, ddr3_cs_n} = 4'b1111;
        assign ddr3_cke = 1'b0; assign ddr3_odt = 1'b0; assign ddr3_reset_n = 1'b0; assign ddr3_dm = 2'b00; assign ddr3_clk_p = 1'b0;
    end else begin : ddr
        // DDR3: the image in bank 0, 16 bytes a block; loaded and trained
        // the slow way by the firmware
        wire [26:0] wb_adr; wire [31:0] wb_dat_w, wb_dat_r, reg_dat_w, reg_dat_r;
        wire [3:0]  wb_sel; wire wb_we, wb_stb, wb_ack, reg_we, reg_stb, reg_ack;
        wire [1:0]  reg_adr;
        wire        eng_own, eng_rden, eng_rvalid, init_done;
        wire [3:0]  eng_cmd; wire [15:0] eng_a; wire [2:0] eng_ba; wire [127:0] eng_rdata;
        sh_ddr3mem mem (
            .pclk(pclk), .prst(rst), .fast_want(!off), .run(running), .cpu_tick(dbg_ce),
            .a_cs(1'b0), .a_addr(18'd0), .a_pre_cs(1'b0), .a_pre(18'd0), .a_pre_tog(1'b0), .a_fast(1'b0), .a_q(),
            .b_cs(rom_cs), .b_addr({3'd0, rom_addr}), .b_we(!dbg_rw), .b_q(rom_d),
            .s_req(xm_req), .s_reg(x_reg), .s_we(x_we), .s_addr(x_addr), .s_wdata(x_wdata), .s_sel(x_sel),
            .s_ack(xm_ack), .s_rdata(xm_rdata),
            .clk(d_clk), .rst(d_rst),
            .wb_adr(wb_adr), .wb_dat_w(wb_dat_w), .wb_dat_r(wb_dat_r), .wb_we(wb_we), .wb_sel(wb_sel), .wb_stb(wb_stb), .wb_ack(wb_ack),
            .reg_adr(reg_adr), .reg_dat_w(reg_dat_w), .reg_dat_r(reg_dat_r), .reg_we(reg_we), .reg_stb(reg_stb), .reg_ack(reg_ack),
            .eng_own(eng_own), .eng_cmd(eng_cmd), .eng_a(eng_a), .eng_ba(eng_ba), .eng_rden(eng_rden),
            .eng_rvalid(eng_rvalid), .eng_rdata(eng_rdata), .init_done(init_done)
        );
        ddr3_m65 #(.ROW_BITS(15), .TRFC_NS(260)) ddr3 (
            .clk_i(d_clk), .rst_i(d_rst),
            .eclk_i(d_eclk), .ddrdel_i(d_ddrdel), .pause_i(d_pause), .phy_rst_i(d_phy_rst),
            .phy_ready_i(d_phy_ready), .pll_locked_i(d_pll_locked),
            .wb_adr_i(wb_adr), .wb_dat_i(wb_dat_w), .wb_dat_o(wb_dat_r), .wb_we_i(wb_we), .wb_sel_i(wb_sel),
            .wb_stb_i(wb_stb), .wb_cyc_i(wb_stb), .wb_ack_o(wb_ack),
            .eng_own_i(eng_own), .eng_cmd_i(eng_cmd), .eng_a_i(eng_a), .eng_ba_i(eng_ba), .eng_rden_i(eng_rden),
            .eng_rvalid_o(eng_rvalid), .eng_rdata_o(eng_rdata), .init_done_o(init_done),
            .reg_adr_i(reg_adr), .reg_dat_i(reg_dat_w), .reg_dat_o(reg_dat_r), .reg_we_i(reg_we),
            .reg_stb_i(reg_stb), .reg_cyc_i(reg_stb), .reg_ack_o(reg_ack),
            .ddr3_a(ddr3_a), .ddr3_ba(ddr3_ba), .ddr3_ras_n(ddr3_ras_n), .ddr3_cas_n(ddr3_cas_n), .ddr3_we_n(ddr3_we_n),
            .ddr3_cs_n(ddr3_cs_n), .ddr3_cke(ddr3_cke), .ddr3_odt(ddr3_odt), .ddr3_reset_n(ddr3_reset_n),
            .ddr3_dm(ddr3_dm), .ddr3_dq(ddr3_dq), .ddr3_dqs_p(ddr3_dqs_p), .ddr3_clk_p(ddr3_clk_p)
        );
        assign mem_ready = 1'b1;
        assign w_done = w_req;
        assign sd_cke = 1'b0; assign sd_cs_n = 1'b1; assign sd_ras_n = 1'b1; assign sd_cas_n = 1'b1; assign sd_we_n = 1'b1;
        assign sd_ba = 2'd0; assign sd_a = 13'd0; assign sd_dm = 2'b11; assign sd_dq_o = 16'd0; assign sd_dq_oe = 1'b0;
    end endgenerate

    // ---- sound, picture ----
    sh_audio #(.CLK_HZ(CLK_HZ)) audio (
        .clk(pclk), .rst(rst), .snd(snd), .snd_stb(snd_stb),
        .sd(snd_sd), .bck(snd_bck), .ws(snd_ws), .din(snd_din),
        .frame_sample(), .frame_stb()
    );

    wire [9:0] ov_x;
    wire [8:0] ov_y;
    wire       ov_on, ov_hl;
    sh_text #(.FONT(FONT)) text (
        .clk(pclk), .wr(text_wr), .wr_addr(text_addr), .wr_data(text_data),
        .x(ov_x), .y(ov_y), .on(ov_on), .hl(ov_hl)
    );
    sh_video #(.H(H), .DSH(2), .X0(0), .NDOTS(160), .PALETTE_HI(PALETTE_HI), .PALETTE_LO(PALETTE_LO)) video (
        .clk(pclk), .rst(rst), .m_dot(m_dot), .m_line(m_line),
        .pix_stb(pix_stb), .pix(pix), .pix_x(pix_x), .pix_y(pix_y),
        .ov_show(show_text), .ov_x(ov_x), .ov_y(ov_y), .ov_on(ov_on), .ov_hl(ov_hl),
        .r(vr), .g(vg), .b(vb), .de(vde), .hsync(vhs), .vsync(vvs)
    );
    m86_dvi dvi (
        .pclk(pclk), .bclk(bclk), .r(vr), .g(vg), .b(vb), .de(vde), .hsync(vhs), .vsync(vvs),
        .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b), .tmds_c(tmds_c)
    );

    // The LED: the I/O processor's (on while a game runs); fast when the
    // machine's processor has stopped on an opcode that stops it.
    reg [22:0] fast = 23'd0;
    always @(posedge pclk) fast <= fast + 23'd1;
    assign led = jammed ? fast[21] : io_led;
endmodule
`default_nettype wire
