/*
 * mach65 -- the SNES as a system: the machine (rtl/snes), main memory
 * on SDRAM (sh_sdram2x), the I/O processor with the card and the menu
 * (shell/fw built with MACHINE_SNES), the locked display with the
 * menu's text over it. No cartridge is built in: the I/O processor
 * loads one from the card into main memory (its ROM at 1000000h) and
 * switches the machine on.
 *
 * The pads come in from the board top as the machine wants them (the
 * SNES's twelve buttons, sh_pad_snes.v) and as the menu wants them
 * (eight, sh_pad.v); the I/O processor has no USB host of its own here.
 * The sound: the DSP's samples to sh_audio_st.v.
 *
 * Main memory: the machine's requests (snes.v), or, while the machine
 * is held, the I/O processor's loader: one byte, then `w_done` three
 * clocks later. The cartridge RAM's port for saves (IO_SADDR,
 * IO_SDATA: 40000h on): while the machine is held, a request of its
 * own; while it runs, through the machine's port for another
 * (x_req), in clocks the machine leaves free. IO_SSTAT's bit: the
 * machine wrote to the cartridge RAM.
 *
 * NOT RUN ON A BOARD.
 * Sources: as the modules'; the cartridge word is shell/fw/main.c's.
 */
`default_nettype none
module snes_sys #(
    parameter CLK_HZ = 25200000,
    parameter CAPTURE_NEG = 1,
    parameter FIRMWARE = "build/fw/iop-snes.hex",
    parameter FONT = "build/font8x8.hex"
) (
    input  wire        pclk,
    input  wire        clk2,
    input  wire        bclk,
    input  wire        locked,
    input  wire [15:0] pad0,            // the machine's controllers (on this clock)
    input  wire [15:0] pad1,
    input  wire [7:0]  mpad1,           // the menu's (sh_pad.v's bits)
    input  wire [7:0]  mpad2,
    input  wire        reset_key,
    input  wire        menu_key,
    output wire [1:0]  tmds_r, tmds_g, tmds_b, tmds_c,
    output wire        led,
    // the card, SPI
    output wire        sd_ss, sd_sck, sd_mosi,
    input  wire        sd_miso,
    // the SDRAM: its clock is clk2 inverted
    output wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n,
    output wire [1:0]  sd_ba,
    output wire [12:0] sd_a,
    output wire [1:0]  sd_dm,
    output wire [15:0] sd_dq_o,
    output wire        sd_dq_oe,
    input  wire [15:0] sd_dq_i,
    // for the simulation
    output wire        running,
    output wire        show_text,
    output wire        dbg_mce,
    output wire        dbg_cyc,
    output wire [23:0] dbg_addr,
    output wire        dbg_wr,
    output wire        dbg_io,
    output wire [7:0]  dbg_data,
    output wire        dbg_alate,
    // the sound: the DSP's samples, and the outputs for a PT8211 or two sigma-delta pins
    output wire        snd_stb,
    output wire signed [15:0] snd_l,
    output wire signed [15:0] snd_r,
    output wire        aud_sd_l, aud_sd_r, aud_bck, aud_ws, aud_din,
    output wire        pix_we,
    output wire [7:0]  pix_x,
    output wire [7:0]  pix_line,
    output wire [14:0] pix
);
    // reset: a while after the PLL has locked
    reg [15:0] rcnt = 16'd0;
    reg        rst = 1'b1;
    always @(posedge pclk) begin
        if (!locked) begin rcnt <= 16'd0; rst <= 1'b1; end
        else if (!rcnt[15]) rcnt <= rcnt + 16'd1;
        else rst <= 1'b0;
    end

    // ---- the I/O processor ----
    wire        off, io_led, text_wr, ready, w_req;
    reg         w_done;
    wire [31:0] cart;
    wire [10:0] text_addr;
    wire [8:0]  text_data;
    wire [24:0] w_addr;
    wire [7:0]  w_data;
    wire        s_req, s_we, x_req, c_reset;
    wire [16:0] s_addr;
    wire [7:0]  s_data;
    reg  [7:0]  s_q;
    reg         s_ack;
    reg         s_dirty;
    wire [7:0]  mx_q;           // the machine's port's answer
    wire        mx_ack;
    sh_iop #(.FIRMWARE(FIRMWARE), .CLK_HZ(CLK_HZ), .RAM_KB(40), .SAW(17)) iop (
        .clk(pclk), .rst(rst),
        .sd_ss(sd_ss), .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
        .text_wr(text_wr), .text_addr(text_addr), .text_data(text_data),
        .off(off), .show_text(show_text), .led(io_led), .cart(cart),
        .pad1(mpad1), .pad2(mpad2), .reset_key(reset_key), .menu_key(menu_key),
        .pad1_o(), .pad2_o(), .reset_o(c_reset), .x_usb(),
        .mem_ready(ready), .w_req(w_req), .w_addr(w_addr), .w_data(w_data), .w_done(w_done),
        .s_req(s_req), .s_we(s_we), .s_addr(s_addr), .s_data(s_data), .s_q(s_q), .s_ack(s_ack), .s_dirty(s_dirty),
        .x_req(x_req), .x_reg(), .x_we(), .x_addr(), .x_wdata(), .x_sel(), .x_ack(x_req), .x_rdata(32'd0)
    );

    // ---- the cartridge, as the firmware found it ----
    wire        hirom = cart[0];
    wire [2:0]  ram_n = cart[4:2];
    wire [24:0] rom_size = {cart[24:8], 8'd0};
    reg  [24:0] rom_mask;
    integer k;
    always @* begin
        rom_mask = 25'd0;
        for (k = 0; k < 25; k = k + 1)
            if (rom_size > (25'd1 << k)) rom_mask[k] = 1'b1;
    end
    wire [16:0] sram_mask = (ram_n == 3'd0) ? 17'd0 : ((17'd1024 << ram_n) - 17'd1);

    // ---- the machine ----
    wire rst_m = rst || off || !ready || c_reset;
    assign running = !rst_m;
    wire mce;
    sh_dotclk #(.NUM(1364), .DEN(1600)) mclk (.clk(pclk), .rst(rst_m), .tick(mce));
    assign dbg_mce = mce;
    wire        m_req, m_we, m_rf;
    wire [24:0] m_addr;
    wire [7:0]  m_d, mem_q;
    wire        frame_start;
    wire [8:0]  vdot, vline;
    snes #(.MEMLAT(3)) m (
        .clk(pclk), .rst(rst_m), .mce(mce), .pad0(pad0), .pad1(pad1),
        .hirom(hirom), .rom_size(rom_size), .rom_mask(rom_mask), .sram_mask(sram_mask), .sram_en(ram_n != 3'd0),
        .mem_req(m_req), .mem_we(m_we), .mem_addr(m_addr), .mem_d(m_d), .mem_q(mem_q), .mem_rf(m_rf),
        .x_req(s_req && !rst_m && !s_ack && !mx_ack), .x_we(s_we), .x_addr(25'h40000 + {8'd0, s_addr}), .x_d(s_data), .x_q(mx_q), .x_ack(mx_ack),
        .pix_we(pix_we), .pix_x(pix_x), .pix_line(pix_line), .pix(pix), .frame_start(frame_start),
        .vid_dot(vdot), .vid_line(vline),
        .dbg_cyc(dbg_cyc), .dbg_addr(dbg_addr), .dbg_wr(dbg_wr), .dbg_io(dbg_io), .dbg_data(dbg_data), .dbg_v(), .dbg_h(),
        .dbg_acyc(), .dbg_aaddr(), .dbg_akind(), .dbg_adata(), .dbg_alate(dbg_alate),
        .snd_stb(snd_stb), .snd_l(snd_l), .snd_r(snd_r));
    sh_audio_st #(.CLK_HZ(25200000)) audio (
        .clk(pclk), .rst(rst_m), .snd_l(snd_l), .snd_r(snd_r), .snd_stb(snd_stb),
        .sd_l(aud_sd_l), .sd_r(aud_sd_r), .bck(aud_bck), .ws(aud_ws), .din(aud_din));

    // ---- main memory: the machine's, or the loader's while it is held ----
    reg  [1:0]  lph;            // the loader's write: 0 none, then three clocks to w_done
    wire        l_go = rst_m && w_req && !w_done && lph == 2'd0;
    always @(posedge pclk) begin
        w_done <= 1'b0;
        if (rst) lph <= 2'd0;
        else if (l_go) lph <= 2'd1;
        else if (lph != 2'd0) begin
            lph <= lph + 2'd1;
            if (lph == 2'd3) w_done <= 1'b1;
        end
    end
    reg         l_req;
    always @(posedge pclk) l_req <= l_go;

    // the saves' port: while held, a request of its own (its read's byte
    // MEMLAT clocks on, as the machine's); while running, the machine's
    reg         h_req;
    reg  [3:0]  h_who;
    reg  [24:0] h_addr;
    always @(posedge pclk) begin
        h_req <= 1'b0; s_ack <= 1'b0;
        h_who <= {h_who[2:0], 1'b0};
        s_dirty <= m_req && m_we && !m_rf && m_addr[24:18] == 7'd1;
        if (rst) h_who <= 4'd0;
        else if (rst_m) begin
            if (s_req && !s_ack && h_who == 4'd0 && !h_req && !l_go && !l_req && lph == 2'd0) begin
                h_req <= 1'b1; h_addr <= 25'h40000 + {8'd0, s_addr};
                if (s_we) s_ack <= 1'b1; else h_who[0] <= 1'b1;
            end
            if (h_who[2]) begin s_q <= mem_q; s_ack <= 1'b1; end
        end else if (mx_ack) begin s_q <= mx_q; s_ack <= 1'b1; end
    end
    // (no select by rst_m: the SDRAM's clock samples these half a pixel
    // clock after they change, and the machine asks for nothing while it
    // is held, so each is chosen by a register of its own)
    sh_sdram2x #(.CAPTURE_NEG(CAPTURE_NEG)) sdram (
        .clk(pclk), .clk2(clk2), .rst(rst), .ready(ready),
        .req(m_req | l_req | h_req), .rf(m_rf), .we(m_req ? m_we : h_req ? s_we : 1'b1),
        .addr(m_req ? m_addr : h_req ? h_addr : w_addr), .d(m_req ? m_d : h_req ? s_data : w_data), .q(mem_q),
        .self_ref(rst_m),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
        .sd_ba(sd_ba), .sd_a(sd_a), .sd_dm(sd_dm), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq_i));

    // ---- the picture, the menu's text over it ----
    wire [9:0] ov_x;
    wire [8:0] ov_y;
    wire       ov_on, ov_hl;
    wire [7:0] vr, vg, vb;
    wire       vde, vhs, vvs;
    sh_text #(.FONT(FONT)) text (
        .clk(pclk), .wr(text_wr), .wr_addr(text_addr), .wr_data(text_data),
        .x(ov_x), .y(ov_y), .on(ov_on), .hl(ov_hl));
    // (while the machine is held its line counters stand still: the
    // display then runs on lines of its own, as on the NES's menu)
    reg  [10:0] own_h;
    reg  [8:0]  own_v;
    always @(posedge pclk) begin
        if (own_h == 11'd1599) begin own_h <= 11'd0; own_v <= (own_v == 9'd261) ? 9'd0 : own_v + 9'd1; end
        else own_h <= own_h + 11'd1;
    end
    sh_video15 #(.H(800), .X0(64)) video (
        .clk(pclk), .rst(rst), .m_dot(rst_m ? own_h[10:2] : vdot), .m_line(rst_m ? own_v : vline),
        .pix_stb(pix_we && !rst_m), .pix(pix), .pix_x(pix_x), .pix_y(pix_line + 8'd1),
        .ov_show(show_text), .ov_x(ov_x), .ov_y(ov_y), .ov_on(ov_on), .ov_hl(ov_hl),
        .r(vr), .g(vg), .b(vb), .de(vde), .hsync(vhs), .vsync(vvs));
    m86_dvi dvi (
        .pclk(pclk), .bclk(bclk), .r(vr), .g(vg), .b(vb), .de(vde), .hsync(vhs), .vsync(vvs),
        .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b), .tmds_c(tmds_c));

    assign led = io_led;
    wire _unused = &{1'b0, frame_start, cart[31:25]};
endmodule
`default_nettype wire
