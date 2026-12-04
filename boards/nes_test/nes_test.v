/*
 * mach65 -- the NES with its cartridge in block RAM, on the locked
 * display, with sound. As built by default it holds our test
 * cartridge (docs/getting-started.md); the parameters make it any
 * cartridge that fits the FPGA's block RAM (docs/getting-started.md). The
 * controllers and the reset button come in as plain bits.
 *
 * Everything runs on the pixel clock; `bclk` (five times it) only
 * serialises.
 */
`default_nettype none
module nes_test #(
    parameter H = 800,              // pixel clocks a display line
    parameter CLK_HZ = 25193651,    // the pixel clock, for the sound's 48,000 frames
    parameter ODD_SKIP = 1,
    parameter SD_CAPTURE_NEG = 1,   // sh_sdram.v
    // the cartridge: its kind (iNES), how its name tables lie, its ROMs'
    // sizes as address lines (CHR_AW 0: patterns in RAM), memory at 6000h
    parameter MAPPER = 0,
    parameter MIRROR = 1,
    parameter PRG_AW = 14,
    parameter CHR_AW = 13,
    parameter WRAM = 0,
    // 1: the machine runs from SDRAM, into which the cartridge is copied
    // from block RAM at power-on (the memory path's test; later a
    // loader's job)
    parameter SDRAM = 0,
    parameter PRG_HEX = "build/roms/nes-test-prg.hex",
    parameter CHR_HEX = "build/roms/nes-test-chr.hex",
    parameter PALETTE_HI = "build/nes_palette_hi.hex",
    parameter PALETTE_LO = "build/nes_palette_lo.hex"
) (
    input  wire       pclk,
    input  wire       bclk,
    input  wire       locked,
    input  wire [7:0] pad1,         // controllers (sh_pad.v has the bits), on this clock
    input  wire [7:0] pad2,
    input  wire       reset_btn,    // the reset button
    output wire [1:0] tmds_r,
    output wire [1:0] tmds_g,
    output wire [1:0] tmds_b,
    output wire [1:0] tmds_c,
    output wire       led,
    output wire       snd_sd,       // sound: one-bit sigma-delta
    output wire       snd_bck, snd_ws, snd_din,     // ... and for a PT8211 DAC
    // the SDRAM (shell/rtl/sh_sdram.v); its clock is this clock inverted
    output wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n,
    output wire [1:0]  sd_ba,
    output wire [12:0] sd_a,
    output wire [1:0]  sd_dm,
    output wire [15:0] sd_dq_o,
    output wire        sd_dq_oe,
    input  wire [15:0] sd_dq_i,
    // for the simulation
    output wire [7:0] vr, vg, vb,
    output wire       vde, vhs, vvs,
    output wire       dot_tick,
    output wire [15:0] snd,
    output wire       snd_stb,
    output wire signed [15:0] snd_frame,
    output wire       snd_frame_stb
);
    // reset: a while after the PLL has locked; with SDRAM, the machine
    // waits on until its cartridge is in there
    reg [15:0] rcnt = 16'd0;
    reg        prst = 1'b1;
    always @(posedge pclk) begin
        if (!locked) begin rcnt <= 16'd0; prst <= 1'b1; end
        else if (!rcnt[15]) rcnt <= rcnt + 16'd1;
        else prst <= 1'b0;
    end
    wire loaded;
    reg  rst = 1'b1;
    always @(posedge pclk) rst <= prst | !loaded;

    wire dot_ce;
    sh_dotclk #(.NUM(341), .DEN(2 * H)) dotclk (.clk(pclk), .rst(rst), .tick(dot_ce));
    assign dot_tick = dot_ce;

    // the cartridge
    localparam CA = (CHR_AW != 0) ? CHR_AW : 1;
    reg [7:0] prg [0:(1 << PRG_AW) - 1];
    reg [7:0] chr [0:(1 << CA) - 1];
    initial $readmemh(PRG_HEX, prg);
    initial $readmemh(CHR_HEX, chr);
    wire [18:0] prg_addr;
    wire [17:0] chr_addr;
    wire        prg_cs, chr_cs;
    wire [18:0] rom_pa;             // the block RAMs' addresses
    wire [17:0] rom_ca;
    reg  [7:0]  prg_q, chr_q;
    always @(posedge pclk) begin
        prg_q <= prg[rom_pa[PRG_AW-1:0]];
        chr_q <= chr[rom_ca[CA-1:0]];
    end
    wire [7:0] prg_d, chr_d;        // what the machine reads

    generate if (SDRAM != 0) begin : mem
        // Program ROM at 0, pattern ROM at 512 KB. The copy: every byte
        // of the two block RAMs, one after the other.
        localparam [19:0] PRG_N = 20'd1 << PRG_AW;
        localparam [19:0] CHR_N = (CHR_AW != 0) ? (20'd1 << CHR_AW) : 20'd0;
        wire       m_ready, w_done;
        reg        done = 1'b0, w_req = 1'b0, in_chr = 1'b0;
        reg [19:0] idx = 20'd0;
        reg [1:0]  wait2 = 2'd0;
        always @(posedge pclk) begin
            if (prst || !m_ready) begin
                done <= 1'b0; w_req <= 1'b0; in_chr <= 1'b0; idx <= 20'd0; wait2 <= 2'd0;
            end else if (!done) begin
                if (!w_req) begin
                    // the block RAM's byte is there two clocks after its address
                    wait2 <= wait2 + 2'd1;
                    if (wait2 == 2'd2) begin
                        if (in_chr && idx == CHR_N) done <= 1'b1;
                        else w_req <= 1'b1;
                    end
                end else if (w_done) begin
                    w_req <= 1'b0; wait2 <= 2'd0;
                    if (!in_chr && idx + 20'd1 == PRG_N) begin in_chr <= 1'b1; idx <= 20'd0; end
                    else idx <= idx + 20'd1;
                end
            end
        end
        assign loaded = done;
        assign rom_pa = idx[18:0];
        assign rom_ca = idx[17:0];
        // a read whenever a ROM's address is new
        reg [18:0] pa_last; reg pa_have;
        reg [17:0] ca_last; reg ca_have;
        wire b_req = !rst && prg_cs && (!pa_have || prg_addr != pa_last);
        wire a_req = !rst && chr_cs && (!ca_have || chr_addr != ca_last);
        always @(posedge pclk) begin
            if (rst) begin pa_have <= 1'b0; ca_have <= 1'b0; end
            else begin
                if (b_req) begin pa_last <= prg_addr; pa_have <= 1'b1; end
                if (a_req) begin ca_last <= chr_addr; ca_have <= 1'b1; end
            end
        end
        sh_sdram #(.CAPTURE_NEG(SD_CAPTURE_NEG)) sdram (
            .clk(pclk), .rst(prst), .ready(m_ready),
            .a_req(a_req), .a_addr({6'b000001, 1'b0, chr_addr}), .a_q(chr_d),
            .b_req(b_req), .b_addr({6'b000000, prg_addr}), .b_q(prg_d),
            .w_req(w_req), .w_addr(in_chr ? {6'b000001, 1'b0, idx[17:0]} : {6'b000000, idx[18:0]}),
            .w_data(in_chr ? chr_q : prg_q), .w_done(w_done),
            .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
            .sd_ba(sd_ba), .sd_a(sd_a), .sd_dm(sd_dm), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq_i)
        );
    end else begin : nomem
        assign loaded = 1'b1;
        assign rom_pa = prg_addr;
        assign rom_ca = chr_addr;
        assign prg_d = prg_q;
        assign chr_d = chr_q;
        assign sd_cke = 1'b0; assign sd_cs_n = 1'b1; assign sd_ras_n = 1'b1; assign sd_cas_n = 1'b1; assign sd_we_n = 1'b1;
        assign sd_ba = 2'd0; assign sd_a = 13'd0; assign sd_dm = 2'b11; assign sd_dq_o = 16'd0; assign sd_dq_oe = 1'b0;
    end endgenerate
    wire [5:0] prg_mask = (6'd1 << (PRG_AW - 13)) - 6'd1;
    wire [7:0] chr_mask = (CHR_AW != 0) ? (8'd1 << (CHR_AW - 10)) - 8'd1 : 8'h07;

    wire       pix_stb, jammed;
    wire [8:0] pix, m_dot, m_line;
    wire [7:0] pix_x, pix_y;
    nes #(.ODD_SKIP(ODD_SKIP)) machine (
        .clk(pclk), .dot_ce(dot_ce), .rst(rst), .soft_rst(reset_btn), .off(1'b0), .running(),
        .sav_req(1'b0), .sav_we(1'b0), .sav_addr(13'd0), .sav_d(8'd0), .sav_q(), .sav_ack(), .sav_dirty(),
        .cfg_mapper(MAPPER[7:0]), .cfg_sub(4'd0), .cfg_mirror(MIRROR[0]), .cfg_alt(1'b0), .cfg_batt(1'b0),
        .cfg_prg_mask(prg_mask), .cfg_chr_mask(chr_mask),
        .cfg_chr_ram(CHR_AW == 0), .cfg_wram(WRAM[0]),
        .pad1(pad1), .pad2(pad2),
        .prg_addr(prg_addr), .prg_cs(prg_cs), .prg_data(prg_d), .chr_addr(chr_addr), .chr_cs(chr_cs), .chr_pre_addr(), .chr_pre_cs(), .chr_pre_tog(), .chr_pre_fast(), .chr_data(chr_d),
        .pix_stb(pix_stb), .pix(pix), .pix_x(pix_x), .pix_y(pix_y),
        .ppu_dot(m_dot), .ppu_line(m_line),
        .snd(snd), .snd_stb(snd_stb), .jammed(jammed),
        .dbg_ce(), .dbg_addr(), .dbg_rw(), .dbg_dout(), .dbg_din()
    );

    sh_audio #(.CLK_HZ(CLK_HZ)) audio (
        .clk(pclk), .rst(rst), .snd(snd), .snd_stb(snd_stb),
        .sd(snd_sd), .bck(snd_bck), .ws(snd_ws), .din(snd_din),
        .frame_sample(snd_frame), .frame_stb(snd_frame_stb)
    );

    sh_video #(.H(H), .PALETTE_HI(PALETTE_HI), .PALETTE_LO(PALETTE_LO)) video (
        .clk(pclk), .rst(rst), .m_dot(m_dot), .m_line(m_line),
        .pix_stb(pix_stb), .pix(pix), .pix_x(pix_x), .pix_y(pix_y),
        .ov_show(1'b0), .ov_x(), .ov_y(), .ov_on(1'b0), .ov_hl(1'b0),
        .r(vr), .g(vg), .b(vb), .de(vde), .hsync(vhs), .vsync(vvs)
    );

    m86_dvi dvi (
        .pclk(pclk), .bclk(bclk), .r(vr), .g(vg), .b(vb), .de(vde), .hsync(vhs), .vsync(vvs),
        .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b), .tmds_c(tmds_c)
    );

    // the LED changes every 64 frames (about once a second): the
    // machine is running. Steady and fast (eight times that): the
    // processor has stopped on an opcode that stops it.
    reg [5:0] fcnt = 6'd0;
    reg       vs_d = 1'b1, blink = 1'b0;
    reg [22:0] fast = 23'd0;
    always @(posedge pclk) begin
        vs_d <= vvs;
        fast <= fast + 23'd1;
        if (vs_d && !vvs) begin
            fcnt <= fcnt + 6'd1;
            if (fcnt == 6'd63) blink <= ~blink;
        end
    end
    assign led = jammed ? fast[21] : blink;
endmodule
`default_nettype wire
